// Windows、Linux 共用的宿主层：事件队列、JSON 解析、读屏节点表、窗口操作。包含在 native.c 里，
// 在 windows.h.inc / linux.h.inc 之前，和它们共享 `window` 等静态变量。
//
// 线程约定：事件队列的 `host_post` 可以在任意线程调用（辅助技术线程、D-Bus 线程），随后唤醒主线程
// 的事件循环；主线程在每轮事件循环里由 MoonBit 用 `gpui_host_next_event` 取走。读屏节点表由
// `ax_lock` 保护，主线程写、辅助技术线程读。

#include <stdarg.h>
#include <stddef.h>

#if defined(__GNUC__) || defined(__clang__)
#define MB_MAYBE_UNUSED __attribute__((unused))
#else
#define MB_MAYBE_UNUSED
#endif

// ---- 宿主事件队列 ----

typedef struct HostEvent {
  struct HostEvent *next;
  size_t size;
  char text[];
} HostEvent;

static SDL_Mutex *host_lock;
static HostEvent *host_head, *host_tail;

static void host_init(void) {
  if (!host_lock) host_lock = SDL_CreateMutex();
}

// 投递一条事件：`kind\npayload`。任意线程。
static void host_post(const char *kind, const char *payload) {
  if (!host_lock) return;
  size_t k = strlen(kind), p = payload ? strlen(payload) : 0;
  HostEvent *e = SDL_malloc(sizeof(HostEvent) + k + 1 + p + 1);
  if (!e) return;
  e->next = NULL;
  e->size = k + 1 + p;
  memcpy(e->text, kind, k);
  e->text[k] = '\n';
  if (p) memcpy(e->text + k + 1, payload, p);
  e->text[k + 1 + p] = 0;
  SDL_LockMutex(host_lock);
  if (host_tail) host_tail->next = e; else host_head = e;
  host_tail = e;
  SDL_UnlockMutex(host_lock);
  wake_main();
}

static void host_post_fmt(const char *kind, const char *format, ...) SDL_PRINTF_VARARG_FUNC(2);
static void host_post_fmt(const char *kind, const char *format, ...) {
  char *text = NULL;
  va_list args;
  va_start(args, format);
  int n = SDL_vasprintf(&text, format, args);
  va_end(args);
  if (n >= 0 && text) host_post(kind, text);
  SDL_free(text);
}

// 取走最早的一条事件；没有时返回长度为 0 的 Bytes。
moonbit_bytes_t gpui_host_next_event(void) {
  if (!host_lock) return moonbit_empty_int8_array;
  SDL_LockMutex(host_lock);
  HostEvent *e = host_head;
  if (e) {
    host_head = e->next;
    if (!host_head) host_tail = NULL;
  }
  SDL_UnlockMutex(host_lock);
  if (!e) return moonbit_empty_int8_array;
  moonbit_bytes_t result = copy_bytes(e->text, e->size);
  SDL_free(e);
  return result;
}

static void host_shutdown(void) {
  SDL_LockMutex(host_lock);
  while (host_head) {
    HostEvent *e = host_head;
    host_head = e->next;
    SDL_free(e);
  }
  host_tail = NULL;
  SDL_UnlockMutex(host_lock);
}

// ---- JSON ----
// 菜单、托盘、通知、读屏树和原生视图的同步消息都是 MoonBit 一侧生成的 JSON。这里是一个只读的
// 小解析器：节点和字符串都放在同一个竞技场里，`json_free` 一次释放。

typedef enum { J_NULL, J_BOOL, J_NUM, J_STR, J_ARR, J_OBJ } JType;

typedef struct JNode {
  JType type;
  double num;
  const char *str;   // J_STR 的内容（已解码）；J_OBJ 的成员里是键
  struct JNode *child, *next;
  const char *key;
} JNode;

typedef struct JArena {
  struct JArena *next;
  size_t used, cap;
  char data[];
} JArena;

typedef struct JDoc {
  JArena *arena;
  const char *p;
  int failed;
} JDoc;

static void *jalloc(JDoc *d, size_t n) {
  n = (n + 15) & ~(size_t)15;
  if (!d->arena || d->arena->used + n > d->arena->cap) {
    size_t cap = n > 16384 ? n : 16384;
    JArena *a = SDL_malloc(sizeof(JArena) + cap);
    if (!a) { d->failed = 1; return NULL; }
    a->next = d->arena;
    a->used = 0;
    a->cap = cap;
    d->arena = a;
  }
  void *p = d->arena->data + d->arena->used;
  d->arena->used += n;
  return p;
}

static void json_free(JDoc *d) {
  while (d->arena) {
    JArena *a = d->arena;
    d->arena = a->next;
    SDL_free(a);
  }
}

static void jskip(JDoc *d) {
  while (*d->p == ' ' || *d->p == '\t' || *d->p == '\n' || *d->p == '\r') d->p++;
}

static int jhex4(const char *s) {
  int v = 0;
  for (int i = 0; i < 4; ++i) {
    char c = s[i];
    v <<= 4;
    if (c >= '0' && c <= '9') v |= c - '0';
    else if (c >= 'a' && c <= 'f') v |= c - 'a' + 10;
    else if (c >= 'A' && c <= 'F') v |= c - 'A' + 10;
    else return -1;
  }
  return v;
}

static size_t jutf8(char *out, uint32_t cp) {
  if (cp < 0x80) { out[0] = (char)cp; return 1; }
  if (cp < 0x800) { out[0] = (char)(0xC0 | (cp >> 6)); out[1] = (char)(0x80 | (cp & 63)); return 2; }
  if (cp < 0x10000) {
    out[0] = (char)(0xE0 | (cp >> 12)); out[1] = (char)(0x80 | ((cp >> 6) & 63));
    out[2] = (char)(0x80 | (cp & 63)); return 3;
  }
  out[0] = (char)(0xF0 | (cp >> 18)); out[1] = (char)(0x80 | ((cp >> 12) & 63));
  out[2] = (char)(0x80 | ((cp >> 6) & 63)); out[3] = (char)(0x80 | (cp & 63));
  return 4;
}

// 解析字符串（当前在开引号处）。结果放在竞技场里，以 NUL 结尾。
static const char *jstring(JDoc *d) {
  d->p++;
  const char *start = d->p;
  size_t len = 0;
  // 先量长度：解码后不会比原文长
  for (const char *q = start; *q && *q != '"'; ++q) {
    if (*q == '\\' && q[1]) ++q;
    ++len;
  }
  char *out = jalloc(d, len + 5);
  if (!out) return NULL;
  size_t n = 0;
  while (*d->p && *d->p != '"') {
    if (*d->p != '\\') { out[n++] = *d->p++; continue; }
    d->p++;
    switch (*d->p) {
      case 'n': out[n++] = '\n'; d->p++; break;
      case 't': out[n++] = '\t'; d->p++; break;
      case 'r': out[n++] = '\r'; d->p++; break;
      case 'b': out[n++] = '\b'; d->p++; break;
      case 'f': out[n++] = '\f'; d->p++; break;
      case 'u': {
        int hi = jhex4(d->p + 1);
        if (hi < 0) { d->failed = 1; return NULL; }
        d->p += 5;
        uint32_t cp = (uint32_t)hi;
        if (hi >= 0xD800 && hi < 0xDC00 && d->p[0] == '\\' && d->p[1] == 'u') {
          int lo = jhex4(d->p + 2);
          if (lo >= 0xDC00 && lo < 0xE000) {
            cp = 0x10000 + (((uint32_t)hi - 0xD800) << 10) + ((uint32_t)lo - 0xDC00);
            d->p += 6;
          }
        }
        // 解码后的长度可能比 `\uXXXX` 的 6 个字符长（4 字节对 12 字符的代理对，3 字节对 6 个，
        // 都不会超出）
        n += jutf8(out + n, cp);
        break;
      }
      case 0: d->failed = 1; return NULL;
      default: out[n++] = *d->p++; break;
    }
  }
  if (*d->p != '"') { d->failed = 1; return NULL; }
  d->p++;
  out[n] = 0;
  return out;
}

static JNode *jvalue(JDoc *d);

static JNode *jnew(JDoc *d, JType type) {
  JNode *n = jalloc(d, sizeof(JNode));
  if (n) { memset(n, 0, sizeof(*n)); n->type = type; }
  return n;
}

static JNode *jvalue(JDoc *d) {
  jskip(d);
  if (d->failed) return NULL;
  char c = *d->p;
  if (c == '"') {
    JNode *n = jnew(d, J_STR);
    if (!n) return NULL;
    n->str = jstring(d);
    return n->str ? n : NULL;
  }
  if (c == '{' || c == '[') {
    JNode *n = jnew(d, c == '{' ? J_OBJ : J_ARR);
    if (!n) return NULL;
    char close = c == '{' ? '}' : ']';
    d->p++;
    JNode **tail = &n->child;
    jskip(d);
    if (*d->p == close) { d->p++; return n; }
    for (;;) {
      jskip(d);
      const char *key = NULL;
      if (c == '{') {
        if (*d->p != '"') { d->failed = 1; return NULL; }
        key = jstring(d);
        if (!key) return NULL;
        jskip(d);
        if (*d->p != ':') { d->failed = 1; return NULL; }
        d->p++;
      }
      JNode *v = jvalue(d);
      if (!v) return NULL;
      v->key = key;
      *tail = v;
      tail = &v->next;
      jskip(d);
      if (*d->p == ',') { d->p++; continue; }
      if (*d->p == close) { d->p++; return n; }
      d->failed = 1;
      return NULL;
    }
  }
  if (!strncmp(d->p, "true", 4)) { JNode *n = jnew(d, J_BOOL); if (n) n->num = 1; d->p += 4; return n; }
  if (!strncmp(d->p, "false", 5)) { JNode *n = jnew(d, J_BOOL); d->p += 5; return n; }
  if (!strncmp(d->p, "null", 4)) { d->p += 4; return jnew(d, J_NULL); }
  if (c == '-' || (c >= '0' && c <= '9')) {
    char *end = NULL;
    JNode *n = jnew(d, J_NUM);
    if (!n) return NULL;
    n->num = SDL_strtod(d->p, &end);
    if (end == d->p) { d->failed = 1; return NULL; }
    d->p = end;
    return n;
  }
  d->failed = 1;
  return NULL;
}

// 解析 NUL 结尾的 UTF-8 JSON。失败返回 NULL（文档仍要 `json_free`）。
static JNode *json_parse(JDoc *d, const char *text) {
  memset(d, 0, sizeof(*d));
  d->p = text;
  JNode *root = jvalue(d);
  return d->failed ? NULL : root;
}

static JNode *jget(const JNode *obj, const char *key) {
  if (!obj || obj->type != J_OBJ) return NULL;
  for (JNode *c = obj->child; c; c = c->next) {
    if (c->key && !strcmp(c->key, key)) return c;
  }
  return NULL;
}

static const char *jstr(const JNode *obj, const char *key, const char *fallback) {
  JNode *n = jget(obj, key);
  return n && n->type == J_STR ? n->str : fallback;
}

static double jnum(const JNode *obj, const char *key, double fallback) {
  JNode *n = jget(obj, key);
  return n && n->type == J_NUM ? n->num : fallback;
}

static int jbool(const JNode *obj, const char *key, int fallback) {
  JNode *n = jget(obj, key);
  return n && n->type == J_BOOL ? (int)n->num : fallback;
}

static int jcount(const JNode *arr) {
  int n = 0;
  if (arr) for (JNode *c = arr->child; c; c = c->next) ++n;
  return n;
}

static uint64_t parse_u64(const char *s) {
  uint64_t v = 0;
  if (!s) return 0;
  while (*s >= '0' && *s <= '9') v = v * 10 + (uint64_t)(*s++ - '0');
  return v;
}

// ---- 窗口外壳（自绘标题栏） ----

static void os_start_move(SDL_Window *target);
static SDL_HitTestResult drag_area_hit(SDL_Window *target, const SDL_Point *at);

// 自绘标题栏的窗口没有系统边框：四周用 SDL 的命中测试画出缩放边。标题栏的拖动在 Wayland 上也走这里
// （`drag_area_hit`），其余平台由 `WindowChrome::start_move` 在鼠标按下并移动后调用 `gpui_host_window_op(id, 0)`。
static SDL_HitTestResult SDLCALL frame_hit_test(SDL_Window *win, const SDL_Point *area, void *data) {
  (void)data;
  SDL_WindowFlags flags = SDL_GetWindowFlags(win);
  if (flags & SDL_WINDOW_FULLSCREEN) return SDL_HITTEST_NORMAL;
  if ((flags & SDL_WINDOW_MAXIMIZED) || !(flags & SDL_WINDOW_RESIZABLE)) return drag_area_hit(win, area);
  int w = 0, h = 0;
  SDL_GetWindowSize(win, &w, &h);
  float scale = SDL_GetWindowDisplayScale(win) / SDL_GetWindowPixelDensity(win);
  int edge = (int)SDL_roundf(6 * (scale > 0 ? scale : 1));
  int corner = edge * 2;
  int left = area->x < edge, right = area->x >= w - edge;
  int top = area->y < edge, bottom = area->y >= h - edge;
  if ((area->x < corner && area->y < corner) || (left && top)) return SDL_HITTEST_RESIZE_TOPLEFT;
  if ((area->x >= w - corner && area->y < corner) || (right && top)) return SDL_HITTEST_RESIZE_TOPRIGHT;
  if ((area->x < corner && area->y >= h - corner) || (left && bottom)) return SDL_HITTEST_RESIZE_BOTTOMLEFT;
  if ((area->x >= w - corner && area->y >= h - corner) || (right && bottom)) return SDL_HITTEST_RESIZE_BOTTOMRIGHT;
  if (top) return SDL_HITTEST_RESIZE_TOP;
  if (bottom) return SDL_HITTEST_RESIZE_BOTTOM;
  if (left) return SDL_HITTEST_RESIZE_LEFT;
  if (right) return SDL_HITTEST_RESIZE_RIGHT;
  return drag_area_hit(win, area);
}

// 窗口操作：0 开始系统拖动，1 最小化，2 最大化或还原，3 是否最大化，4 是否全屏，5 切换全屏。
int32_t gpui_host_window_op(int32_t id, int32_t op) {
  SDL_Window *target = SDL_GetWindowFromID((SDL_WindowID)id);
  if (!target) return 0;
  SDL_WindowFlags flags = SDL_GetWindowFlags(target);
  switch (op) {
    case 0: os_start_move(target); return 1;
    case 1: return SDL_MinimizeWindow(target);
    case 2:
      if (flags & SDL_WINDOW_MAXIMIZED) return SDL_RestoreWindow(target);
      return SDL_MaximizeWindow(target);
    case 3: return (flags & SDL_WINDOW_MAXIMIZED) != 0;
    case 4: return (flags & SDL_WINDOW_FULLSCREEN) != 0;
    case 5: return SDL_SetWindowFullscreen(target, !(flags & SDL_WINDOW_FULLSCREEN));
    default: return 0;
  }
}

// ---- 读屏节点表 ----
// 语义树的 JSON（`desktop_ax_update_json`）合并进每个窗口一份的节点表。辅助技术的回调不在
// 主线程，在 `ax_lock` 下读这张表回答查询；动作排回主线程（`host_post("ax_action", ...)`）。

enum {
  AX_PRESS = 1, AX_FOCUS = 2, AX_INCREMENT = 4, AX_DECREMENT = 8, AX_EXPAND = 16, AX_COLLAPSE = 32,
  AX_SET_VALUE = 64, AX_SHOW_MENU = 128, AX_SCROLL_INTO_VIEW = 256, AX_DISMISS = 512
};

// 和 MoonBit 的 `desktop_role` 一致
typedef enum {
  AXR_GROUP, AXR_WINDOW, AXR_BUTTON, AXR_CHECKBOX, AXR_SWITCH, AXR_RADIO, AXR_SLIDER, AXR_PROGRESS,
  AXR_SPIN, AXR_ENTRY, AXR_SEARCH, AXR_PASSWORD, AXR_TEXTAREA, AXR_LINK, AXR_HEADING, AXR_IMAGE,
  AXR_LABEL, AXR_PARAGRAPH, AXR_LIST, AXR_LISTBOX, AXR_LISTITEM, AXR_COMBOBOX, AXR_MENU, AXR_MENUBAR,
  AXR_MENUITEM, AXR_MENUCHECK, AXR_MENURADIO, AXR_TABLE, AXR_ROW, AXR_CELL, AXR_COLUMNHEADER,
  AXR_ROWHEADER, AXR_TREE, AXR_TREEITEM, AXR_TABLIST, AXR_TAB, AXR_TABPANEL, AXR_SCROLLPANE,
  AXR_SCROLLBAR, AXR_SPLITTER, AXR_TOOLBAR, AXR_TOOLTIP, AXR_DIALOG, AXR_ALERTDIALOG, AXR_ALERT,
  AXR_STATUS, AXR_COUNT
} AxRole;

static const char *const ax_role_names[AXR_COUNT] = {
  "group", "window", "button", "checkbox", "switch", "radio", "slider", "progress", "spin", "entry",
  "search", "password", "textarea", "link", "heading", "image", "label", "paragraph", "list", "listbox",
  "listitem", "combobox", "menu", "menubar", "menuitem", "menucheck", "menuradio", "table", "row",
  "cell", "columnheader", "rowheader", "tree", "treeitem", "tablist", "tab", "tabpanel", "scrollpane",
  "scrollbar", "splitter", "toolbar", "tooltip", "dialog", "alertdialog", "alert", "status"
};

static AxRole ax_role_from_name(const char *name) {
  for (int i = 0; i < AXR_COUNT; ++i) {
    if (!strcmp(ax_role_names[i], name)) return (AxRole)i;
  }
  return AXR_GROUP;
}

typedef struct AxNode {
  uint64_t id, parent, old_parent;
  AxRole role;
  char *name, *desc, *help, *value, *placeholder, *url;
  // ARIA 记号，NULL 没有。`current`：true/page/step/location/date/time；`popup`：menu/listbox/tree/grid/dialog；
  // `invalid`：true/grammar/spelling；`sort`：ascending/descending/other
  char *current, *popup, *invalid, *sort;
  // `status`：UIA 没有原生属性的状态的本地化文字；`state_desc`：应用自己给的状态描述
  char *status, *state_desc;
  double nv, nmin, nmax, nstep;
  int has_num, has_min, has_max, has_step;
  int toggled;    // -1 没有，0 未选，1 已选，2 混合
  int expanded;   // -1 没有，0 收起，1 展开
  int selected;   // -1 不可选，0 未选中，1 已选中
  int required, readonly, disabled, hidden, busy, modal, vertical, multi, has_frame;
  int level, position, size;   // 从 1 数起，0 没有
  int rows, cols, row, col;    // 行列数、行列号（号从 0 数起），-1 没有
  int rspan, cspan;
  int container;   // 分组性质的角色：说明节点是它的子元素，不再拼进它的说明
  float fx, fy, fw, fh;   // 窗口逻辑坐标
  unsigned actions;
  uint64_t *children;
  int nchildren;
  uint64_t *described;   // 说明、错误文字指向的节点
  int ndescribed;
  uint64_t *labels;      // 给本节点名字的节点（`labelled_by`）
  int nlabels;
  uint64_t *controls;    // 本节点控制的节点
  int ncontrols;
  char *label_name;      // 没有自己的名字时从 `labels` 的文字拼出的名字，每次树更新后重算
  struct AxNode *next;
} AxNode;

#define AX_BUCKETS 256

// 一次更新里变化的东西，辅助技术前端据此发事件。`AXC_ATTR`：当前项、排序、位置、行列这类对象属性
enum {
  AXC_NAME = 1, AXC_VALUE = 2, AXC_STATE = 4, AXC_CHILDREN = 8, AXC_BOUNDS = 16, AXC_ADDED = 32, AXC_REMOVED = 64,
  AXC_ATTR = 128, AXC_BUSY = 256, AXC_INVALID = 512
};

typedef struct AxChange {
  uint64_t id;
  uint64_t parent;   // 节点被移除时它原来的父节点
  unsigned flags;
} AxChange;

typedef struct AxWindow {
  struct AxWindow *next;
  int id;
  AxNode *buckets[AX_BUCKETS];
  uint64_t focus;
  int have_tree;
  char *title;
  // 窗口内容区在屏幕上的位置（SDL 窗口坐标）和逻辑像素到窗口坐标的倍数
  int ox, oy;
  float unit;
  AxChange *changes;
  int nchanges, cap_changes;
  uint64_t prev_focus;
  int announce_pending;
} AxWindow;

static SDL_Mutex *ax_lock;
static AxWindow *ax_windows;
// 某个窗口收到了树。Windows 的读屏线程在树重建期间等它
static SDL_Condition *ax_tree_ready;

static void ax_init(void) {
  if (!ax_lock) ax_lock = SDL_CreateMutex();
  if (!ax_tree_ready) ax_tree_ready = SDL_CreateCondition();
}

// 调用者持有 ax_lock
static AxWindow *ax_find_window(int id) {
  for (AxWindow *w = ax_windows; w; w = w->next) {
    if (w->id == id) return w;
  }
  return NULL;
}

static void ax_free_node(AxNode *n) {
  SDL_free(n->name); SDL_free(n->desc); SDL_free(n->help); SDL_free(n->value);
  SDL_free(n->placeholder); SDL_free(n->url); SDL_free(n->children);
  SDL_free(n->current); SDL_free(n->popup); SDL_free(n->invalid); SDL_free(n->sort);
  SDL_free(n->status); SDL_free(n->state_desc); SDL_free(n->described);
  SDL_free(n->labels); SDL_free(n->controls); SDL_free(n->label_name);
  SDL_free(n);
}

// JSON 里的节点编号列表。返回的数组调用者 `SDL_free`
static uint64_t *ax_ids(const JNode *list, int *count) {
  int n = list ? jcount(list) : 0;
  uint64_t *ids = n ? SDL_malloc((size_t)n * sizeof(uint64_t)) : NULL;
  *count = 0;
  if (ids) for (JNode *c = list->child; c; c = c->next) ids[(*count)++] = c->type == J_STR ? parse_u64(c->str) : 0;
  return ids;
}

static int ax_same_ids(const uint64_t *a, int na, const uint64_t *b, int nb) {
  return na == nb && (!na || !memcmp(a, b, (size_t)na * sizeof(uint64_t)));
}

// 没有显式名字时拿自己的文字当名字的角色
static int ax_names_from_content(AxRole r) {
  return r == AXR_LABEL || r == AXR_PARAGRAPH || r == AXR_HEADING || r == AXR_LINK;
}

static void ax_clear_nodes(AxWindow *w) {
  for (int i = 0; i < AX_BUCKETS; ++i) {
    while (w->buckets[i]) {
      AxNode *n = w->buckets[i];
      w->buckets[i] = n->next;
      ax_free_node(n);
    }
  }
  w->have_tree = 0;
}

static AxNode *ax_get(AxWindow *w, uint64_t id) {
  for (AxNode *n = w->buckets[id % AX_BUCKETS]; n; n = n->next) {
    if (n->id == id) return n;
  }
  return NULL;
}

static char *ax_dup(const char *s) {
  return s && *s ? SDL_strdup(s) : NULL;
}

static int ax_same(const char *a, const char *b) {
  return (a ? a : "")[0] == (b ? b : "")[0] && !strcmp(a ? a : "", b ? b : "");
}

static void ax_note(AxWindow *w, uint64_t id, unsigned flags) {
  for (int i = 0; i < w->nchanges; ++i) {
    if (w->changes[i].id == id) { w->changes[i].flags |= flags; return; }
  }
  if (w->nchanges == w->cap_changes) {
    int cap = w->cap_changes ? w->cap_changes * 2 : 32;
    AxChange *grown = SDL_realloc(w->changes, (size_t)cap * sizeof(AxChange));
    if (!grown) return;
    w->changes = grown;
    w->cap_changes = cap;
  }
  w->changes[w->nchanges].id = id;
  w->changes[w->nchanges].parent = 0;
  w->changes[w->nchanges].flags = flags;
  w->nchanges++;
}

static void ax_note_removed(AxWindow *w, uint64_t id, uint64_t parent) {
  ax_note(w, id, AXC_REMOVED);
  for (int i = 0; i < w->nchanges; ++i) {
    if (w->changes[i].id == id) w->changes[i].parent = parent;
  }
}

static unsigned ax_action_bits(const JNode *list) {
  unsigned bits = 0;
  if (!list) return 0;
  for (JNode *a = list->child; a; a = a->next) {
    if (a->type != J_STR) continue;
    if (!strcmp(a->str, "press")) bits |= AX_PRESS;
    else if (!strcmp(a->str, "focus")) bits |= AX_FOCUS;
    else if (!strcmp(a->str, "increment")) bits |= AX_INCREMENT;
    else if (!strcmp(a->str, "decrement")) bits |= AX_DECREMENT;
    else if (!strcmp(a->str, "expand")) bits |= AX_EXPAND;
    else if (!strcmp(a->str, "collapse")) bits |= AX_COLLAPSE;
    else if (!strcmp(a->str, "set_value")) bits |= AX_SET_VALUE;
    else if (!strcmp(a->str, "show_menu")) bits |= AX_SHOW_MENU;
    else if (!strcmp(a->str, "scroll_into_view")) bits |= AX_SCROLL_INTO_VIEW;
    else if (!strcmp(a->str, "dismiss")) bits |= AX_DISMISS;
  }
  return bits;
}

// 把一个节点的 JSON 合并进节点表，记下变化。调用者持有 ax_lock。
static void ax_merge_node(AxWindow *w, const JNode *j) {
  uint64_t id = parse_u64(jstr(j, "id", "0"));
  AxNode *n = ax_get(w, id);
  unsigned flags = 0;
  AxNode fresh;
  memset(&fresh, 0, sizeof(fresh));
  fresh.id = id;
  fresh.role = ax_role_from_name(jstr(j, "role", "group"));
  fresh.name = (char *)jstr(j, "name", NULL);
  fresh.desc = (char *)jstr(j, "desc", NULL);
  fresh.help = (char *)jstr(j, "help", NULL);
  fresh.value = (char *)jstr(j, "value", NULL);
  fresh.placeholder = (char *)jstr(j, "ph", NULL);
  fresh.url = (char *)jstr(j, "url", NULL);
  fresh.current = (char *)jstr(j, "cur", NULL);
  fresh.popup = (char *)jstr(j, "popup", NULL);
  fresh.invalid = (char *)jstr(j, "inv", NULL);
  fresh.sort = (char *)jstr(j, "sort", NULL);
  fresh.status = (char *)jstr(j, "status", NULL);
  fresh.state_desc = (char *)jstr(j, "sdesc", NULL);
  JNode *nv = jget(j, "nv");
  fresh.has_num = nv != NULL;
  fresh.nv = nv ? nv->num : 0;
  fresh.has_min = jget(j, "nmin") != NULL;
  fresh.nmin = jnum(j, "nmin", 0);
  fresh.has_max = jget(j, "nmax") != NULL;
  fresh.nmax = jnum(j, "nmax", 0);
  fresh.has_step = jget(j, "nstep") != NULL;
  fresh.nstep = jnum(j, "nstep", 0);
  fresh.toggled = jget(j, "tg") ? (int)jnum(j, "tg", 0) : -1;
  JNode *exp = jget(j, "exp");
  fresh.expanded = exp ? (int)exp->num : -1;
  fresh.selected = jget(j, "sel") ? jbool(j, "sel", 0) : -1;
  fresh.multi = jbool(j, "multi", 0);
  fresh.position = (int)jnum(j, "pos", 0);
  fresh.size = (int)jnum(j, "size", 0);
  fresh.rows = (int)jnum(j, "rows", -1);
  fresh.cols = (int)jnum(j, "cols", -1);
  fresh.row = (int)jnum(j, "row", -1);
  fresh.col = (int)jnum(j, "col", -1);
  fresh.rspan = (int)jnum(j, "rspan", 1);
  fresh.cspan = (int)jnum(j, "cspan", 1);
  fresh.container = jbool(j, "cont", 0);
  fresh.required = jbool(j, "req", 0);
  fresh.readonly = jbool(j, "ro", 0);
  fresh.disabled = jbool(j, "dis", 0);
  fresh.hidden = jbool(j, "hid", 0);
  fresh.busy = jbool(j, "busy", 0);
  fresh.modal = jbool(j, "modal", 0);
  fresh.vertical = jbool(j, "vertical", 0);
  fresh.level = (int)jnum(j, "level", 0);
  JNode *frame = jget(j, "f");
  if (frame && frame->type == J_ARR && jcount(frame) == 4) {
    JNode *c = frame->child;
    fresh.fx = (float)c->num; c = c->next;
    fresh.fy = (float)c->num; c = c->next;
    fresh.fw = (float)c->num; c = c->next;
    fresh.fh = (float)c->num;
    fresh.has_frame = 1;
  }
  fresh.actions = ax_action_bits(jget(j, "act"));
  JNode *ch = jget(j, "ch");
  int count = jcount(ch);
  int ndescribed, nlabels, ncontrols;
  uint64_t *described = ax_ids(jget(j, "descby"), &ndescribed);
  uint64_t *labels = ax_ids(jget(j, "labby"), &nlabels);
  uint64_t *controls = ax_ids(jget(j, "ctrls"), &ncontrols);
  if (!n) {
    n = SDL_calloc(1, sizeof(AxNode));
    if (!n) { SDL_free(described); SDL_free(labels); SDL_free(controls); return; }
    n->id = id;
    n->next = w->buckets[id % AX_BUCKETS];
    w->buckets[id % AX_BUCKETS] = n;
    flags |= AXC_ADDED | AXC_NAME | AXC_VALUE | AXC_STATE | AXC_CHILDREN | AXC_BOUNDS | AXC_ATTR;
  } else {
    if (n->role != fresh.role || !ax_same(n->name, fresh.name) || !ax_same(n->desc, fresh.desc)) flags |= AXC_NAME;
    if (!ax_same(n->value, fresh.value) || n->nv != fresh.nv || n->has_num != fresh.has_num) flags |= AXC_VALUE;
    if (n->toggled != fresh.toggled || n->expanded != fresh.expanded || n->selected != fresh.selected ||
        n->disabled != fresh.disabled || n->hidden != fresh.hidden || n->readonly != fresh.readonly ||
        n->required != fresh.required || n->busy != fresh.busy || n->actions != fresh.actions ||
        n->multi != fresh.multi || !ax_same(n->invalid, fresh.invalid) || !ax_same(n->popup, fresh.popup))
      flags |= AXC_STATE;
    if (!ax_same(n->current, fresh.current) || !ax_same(n->popup, fresh.popup) || !ax_same(n->invalid, fresh.invalid) ||
        !ax_same(n->sort, fresh.sort) || !ax_same(n->status, fresh.status) || !ax_same(n->state_desc, fresh.state_desc) ||
        n->level != fresh.level || n->position != fresh.position || n->size != fresh.size || n->rows != fresh.rows ||
        n->cols != fresh.cols || n->row != fresh.row || n->col != fresh.col || n->rspan != fresh.rspan ||
        n->cspan != fresh.cspan || !ax_same_ids(n->described, n->ndescribed, described, ndescribed) ||
        !ax_same_ids(n->labels, n->nlabels, labels, nlabels) ||
        !ax_same_ids(n->controls, n->ncontrols, controls, ncontrols))
      flags |= AXC_ATTR;
    if (n->has_frame != fresh.has_frame || n->fx != fresh.fx || n->fy != fresh.fy || n->fw != fresh.fw ||
        n->fh != fresh.fh) flags |= AXC_BOUNDS;
    if (n->nchildren != count) flags |= AXC_CHILDREN;
    if (n->busy != fresh.busy) flags |= AXC_BUSY;
    if (!ax_same(n->invalid, fresh.invalid)) flags |= AXC_INVALID;
    // 名字就是内容的节点，文字变了就是名字变了
    if (!fresh.name && ax_names_from_content(fresh.role) && !ax_same(n->value, fresh.value)) flags |= AXC_NAME;
  }
  char *name = ax_dup(fresh.name), *desc = ax_dup(fresh.desc), *help = ax_dup(fresh.help);
  char *value = fresh.value ? SDL_strdup(fresh.value) : NULL, *ph = ax_dup(fresh.placeholder), *url = ax_dup(fresh.url);
  uint64_t *children = count ? SDL_malloc((size_t)count * sizeof(uint64_t)) : NULL;
  int i = 0;
  if (ch) for (JNode *c = ch->child; c && children; c = c->next, ++i) {
    children[i] = c->type == J_STR ? parse_u64(c->str) : 0;
    if (!(flags & AXC_CHILDREN) && (i >= n->nchildren || n->children[i] != children[i])) flags |= AXC_CHILDREN;
  }
  char *current = ax_dup(fresh.current), *popup = ax_dup(fresh.popup), *invalid = ax_dup(fresh.invalid);
  char *sort = ax_dup(fresh.sort), *status = ax_dup(fresh.status), *state_desc = ax_dup(fresh.state_desc);
  SDL_free(n->name); SDL_free(n->desc); SDL_free(n->help); SDL_free(n->value);
  SDL_free(n->placeholder); SDL_free(n->url); SDL_free(n->children);
  SDL_free(n->current); SDL_free(n->popup); SDL_free(n->invalid); SDL_free(n->sort);
  SDL_free(n->status); SDL_free(n->state_desc); SDL_free(n->described);
  SDL_free(n->labels); SDL_free(n->controls);
  uint64_t parent = n->parent, old_parent = n->old_parent;
  char *label_name = n->label_name;
  AxNode *next = n->next;
  *n = fresh;
  n->parent = parent;
  n->old_parent = old_parent;
  n->label_name = label_name;
  n->next = next;
  n->name = name; n->desc = desc; n->help = help; n->value = value; n->placeholder = ph; n->url = url;
  n->children = children;
  n->nchildren = children ? count : 0;
  n->current = current; n->popup = popup; n->invalid = invalid; n->sort = sort;
  n->status = status; n->state_desc = state_desc;
  n->described = described;
  n->ndescribed = ndescribed;
  n->labels = labels;
  n->nlabels = nlabels;
  n->controls = controls;
  n->ncontrols = ncontrols;
  ax_note(w, id, flags);
}

// 子节点列表里没有了的节点释放，并重算父子关系。调用者持有 ax_lock。
static void ax_relink(AxWindow *w, uint64_t root) {
  // 清父节点后从根往下重标；标不到的节点是孤儿，释放
  for (int b = 0; b < AX_BUCKETS; ++b) {
    for (AxNode *n = w->buckets[b]; n; n = n->next) { n->old_parent = n->parent; n->parent = UINT64_MAX; }
  }
  AxNode *r = ax_get(w, root);
  if (!r) return;
  r->parent = root;
  uint64_t *stack = NULL;
  int depth = 0, cap = 0;
  #define AX_PUSH(value) do { \
      if (depth == cap) { cap = cap ? cap * 2 : 64; uint64_t *g = SDL_realloc(stack, (size_t)cap * sizeof(uint64_t)); \
        if (!g) { SDL_free(stack); return; } stack = g; } \
      stack[depth++] = (value); } while (0)
  AX_PUSH(root);
  while (depth) {
    AxNode *n = ax_get(w, stack[--depth]);
    if (!n) continue;
    for (int i = 0; i < n->nchildren; ++i) {
      AxNode *c = ax_get(w, n->children[i]);
      if (c && c->parent == UINT64_MAX) {
        c->parent = n->id;
        AX_PUSH(c->id);
      }
    }
  }
  #undef AX_PUSH
  SDL_free(stack);
  for (int b = 0; b < AX_BUCKETS; ++b) {
    AxNode **link = &w->buckets[b];
    while (*link) {
      AxNode *n = *link;
      if (n->parent == UINT64_MAX) {
        if (n->old_parent != UINT64_MAX) ax_note_removed(w, n->id, n->old_parent);
        *link = n->next;
        ax_free_node(n);
      } else {
        link = &n->next;
      }
    }
  }
}

// 窗口逻辑坐标 -> 屏幕（SDL 窗口坐标）。调用者持有 ax_lock。
static void ax_screen_rect(AxWindow *w, const AxNode *n, int *x, int *y, int *width, int *height) {
  float unit = w->unit > 0 ? w->unit : 1;
  *x = w->ox + (int)SDL_roundf(n->fx / unit);
  *y = w->oy + (int)SDL_roundf(n->fy / unit);
  *width = (int)SDL_roundf(n->fw / unit);
  *height = (int)SDL_roundf(n->fh / unit);
}

// 窗口内容区左上角在屏幕上的位置（各平台的实现在 windows_host.h.inc、linux_host.h.inc）
static void os_client_origin(SDL_Window *target, int *x, int *y);

// 窗口位置和缩放变了（主线程）。
static void ax_cache_geometry(SDL_Window *target) {
  if (!ax_lock || !target) return;
  float unit = SDL_GetWindowPixelDensity(target) / SDL_GetWindowDisplayScale(target);
  int x = 0, y = 0;
  os_client_origin(target, &x, &y);
  SDL_LockMutex(ax_lock);
  AxWindow *w = ax_find_window((int)SDL_GetWindowID(target));
  if (w) { w->ox = x; w->oy = y; w->unit = unit > 0 ? unit : 1; }
  SDL_UnlockMutex(ax_lock);
}

static void ax_resolve_labels(AxWindow *w);

// 应用一份树更新。返回 1 表示整棵树换过（辅助技术前端要发“树变了”）。
static int ax_apply_update(AxWindow *w, const JNode *doc) {
  int full = jbool(doc, "full", 0);
  const char *title = jstr(doc, "title", NULL);
  if (title && (!w->title || strcmp(w->title, title))) {
    SDL_free(w->title);
    w->title = SDL_strdup(title);
  }
  if (full) ax_clear_nodes(w);
  JNode *nodes = jget(doc, "nodes");
  if (nodes) for (JNode *j = nodes->child; j; j = j->next) ax_merge_node(w, j);
  ax_relink(w, parse_u64(jstr(doc, "root", "0")));
  ax_resolve_labels(w);
  w->prev_focus = w->focus;
  w->focus = parse_u64(jstr(doc, "focus", "0"));
  w->have_tree = 1;
  SDL_BroadcastCondition(ax_tree_ready);
  return full;
}

// ---- 节点的通用查询（UIA 和 AT-SPI 前端共用，调用者持有 ax_lock） ----

MB_MAYBE_UNUSED static int ax_is_text_role(AxRole r) {
  return r == AXR_ENTRY || r == AXR_SEARCH || r == AXR_PASSWORD || r == AXR_TEXTAREA || r == AXR_LABEL ||
      r == AXR_PARAGRAPH || r == AXR_HEADING;
}
static int ax_is_editable_role(AxRole r) {
  return r == AXR_ENTRY || r == AXR_SEARCH || r == AXR_PASSWORD || r == AXR_TEXTAREA;
}
// 有数值的滑块类角色；别的角色带数值又能增减（评分、分隔条……）也按数值控件报
static int ax_is_value_role(AxRole r, const AxNode *n) {
  return n->has_num && (r == AXR_SLIDER || r == AXR_PROGRESS || r == AXR_SPIN || r == AXR_SCROLLBAR ||
      (n->actions & (AX_INCREMENT | AX_DECREMENT)));
}

// 节点的 UTF-8 文字（文本框的值、标签的内容）
static const char *ax_node_text(const AxNode *n) { return n->value ? n->value : ""; }

static const char *ax_node_name(const AxNode *n) {
  if (n->name) return n->name;
  if (n->label_name) return n->label_name;
  if (ax_names_from_content(n->role)) return ax_node_text(n);
  return "";
}

// 可见的子节点（隐藏的连同子树读屏都不可达）。返回个数，`out` 最多放 `cap` 个。
static int ax_visible_children(AxWindow *w, const AxNode *n, uint64_t *out, int cap) {
  int k = 0;
  for (int i = 0; i < n->nchildren; ++i) {
    AxNode *c = ax_get(w, n->children[i]);
    if (!c || c->hidden) continue;
    if (k < cap) out[k] = c->id;
    ++k;
  }
  return k;
}

static AxNode *ax_hit(AxWindow *w, AxNode *n, int px, int py) {
  int x, y, wd, ht;
  ax_screen_rect(w, n, &x, &y, &wd, &ht);
  if (n->has_frame && (px < x || py < y || px >= x + wd || py >= y + ht) && n->role != AXR_WINDOW) return NULL;
  for (int i = n->nchildren - 1; i >= 0; --i) {
    AxNode *c = ax_get(w, n->children[i]);
    if (!c || c->hidden) continue;
    AxNode *hit = ax_hit(w, c, px, py);
    if (hit) return hit;
  }
  return n->has_frame || n->role == AXR_WINDOW ? n : NULL;
}

// ---- 表格、选择、说明（UIA 和 AT-SPI 前端共用，调用者持有 ax_lock） ----

static AxNode *ax_parent_of(AxWindow *w, const AxNode *n) {
  return n->parent == n->id ? NULL : ax_get(w, n->parent);
}

static AxNode *ax_ancestor(AxWindow *w, const AxNode *n, AxRole role) {
  for (AxNode *p = ax_parent_of(w, n); p; p = ax_parent_of(w, p)) {
    if (p->role == role) return p;
  }
  return NULL;
}

// 深度优先（按子节点顺序）遍历 `root` 的可见后代，`visit` 返回非 0 时停下并返回那个节点
typedef int (*AxVisit)(AxWindow *w, const AxNode *n, void *data);
static AxNode *ax_search(AxWindow *w, const AxNode *root, AxVisit visit, void *data) {
  for (int i = 0; i < root->nchildren; ++i) {
    AxNode *c = ax_get(w, root->children[i]);
    if (!c || c->hidden) continue;
    if (visit(w, c, data)) return c;
    AxNode *found = ax_search(w, c, visit, data);
    if (found) return found;
  }
  return NULL;
}

static int ax_is_cell_role(AxRole r) { return r == AXR_CELL || r == AXR_COLUMNHEADER || r == AXR_ROWHEADER; }

// 单元格的行号（从 0 数起）：自己没带时用所在行的；-1 不知道
static int ax_cell_row(AxWindow *w, const AxNode *n) {
  if (n->row >= 0) return n->row;
  AxNode *row = ax_ancestor(w, n, AXR_ROW);
  return row ? row->row : -1;
}

// 单元格所在的表；不是单元格、行列号不全的返回 NULL
static AxNode *ax_cell_table(AxWindow *w, const AxNode *n) {
  if (!ax_is_cell_role(n->role) || n->col < 0 || ax_cell_row(w, n) < 0) return NULL;
  return ax_ancestor(w, n, AXR_TABLE);
}

// 表里覆盖第 `row` 行、第 `column` 列的单元格（-1 表示不限），`role` 为 `AXR_GROUP` 时不限角色。
// 虚拟化的表只有画出来的行。
typedef struct { const AxNode *table; int row, column; AxRole role; } AxCellQuery;
static int ax_visit_cell(AxWindow *w, const AxNode *n, void *data) {
  const AxCellQuery *q = data;
  if (q->role != AXR_GROUP && n->role != q->role) return 0;
  if (ax_cell_table(w, n) != q->table) return 0;
  int row = ax_cell_row(w, n);
  return (q->row < 0 || (q->row >= row && q->row < row + n->rspan)) &&
      (q->column < 0 || (q->column >= n->col && q->column < n->col + n->cspan));
}
static AxNode *ax_cell_at(AxWindow *w, const AxNode *table, int row, int column, AxRole role) {
  AxCellQuery q = { table, row, column, role };
  return ax_search(w, table, ax_visit_cell, &q);
}

// 行列数：表自己给了用给的，没给的按单元格里最大的行列号算
typedef struct { const AxNode *table; int rows, cols; } AxExtent;
static int ax_visit_extent(AxWindow *w, const AxNode *n, void *data) {
  AxExtent *e = data;
  if (ax_cell_table(w, n) == e->table) {
    int rows = ax_cell_row(w, n) + n->rspan, cols = n->col + n->cspan;
    if (rows > e->rows) e->rows = rows;
    if (cols > e->cols) e->cols = cols;
  }
  return 0;
}
static void ax_table_size(AxWindow *w, const AxNode *table, int *rows, int *cols) {
  AxExtent e = { table, 0, 0 };
  if (table->rows < 0 || table->cols < 0) ax_search(w, table, ax_visit_extent, &e);
  *rows = table->rows >= 0 ? table->rows : e.rows;
  *cols = table->cols >= 0 ? table->cols : e.cols;
}

static int ax_visit_selectable(AxWindow *w, const AxNode *n, void *data) {
  (void)w; (void)data;
  return n->selected >= 0;
}

// 能报告选中项的容器
static int ax_is_selection_container(AxWindow *w, const AxNode *n) {
  if (n->multi) return 1;
  if (n->role != AXR_LIST && n->role != AXR_LISTBOX && n->role != AXR_TREE && n->role != AXR_TABLE &&
      n->role != AXR_TABLIST) return 0;
  return ax_search(w, n, ax_visit_selectable, NULL) != NULL;
}

// 只有 UIA 要回答“选中项属于哪个容器”
MB_MAYBE_UNUSED static AxNode *ax_selection_container(AxWindow *w, const AxNode *n) {
  for (AxNode *p = ax_parent_of(w, n); p; p = ax_parent_of(w, p)) {
    if (ax_is_selection_container(w, p)) return p;
  }
  return NULL;
}

// 容器里选中的项：返回个数，`out` 最多放 `cap` 个
typedef struct { uint64_t *out; int cap, count; } AxSelected;
static int ax_visit_selected(AxWindow *w, const AxNode *n, void *data) {
  (void)w;
  AxSelected *s = data;
  if (n->selected == 1) {
    if (s->count < s->cap) s->out[s->count] = n->id;
    ++s->count;
  }
  return 0;
}
static int ax_selected_items(AxWindow *w, const AxNode *container, uint64_t *out, int cap) {
  AxSelected s = { out, cap, 0 };
  ax_search(w, container, ax_visit_selected, &s);
  return s.count;
}

// 用空格把 `more` 接到 `*text` 后面
static void ax_append(char **text, const char *more) {
  if (!more || !*more) return;
  char *joined = NULL;
  if (SDL_asprintf(&joined, "%s%s%s", *text ? *text : "", *text ? " " : "", more) < 0) return;
  SDL_free(*text);
  *text = joined;
}

// 节点的文字：名字、值；都没有时取子节点的
static void ax_append_text(AxWindow *w, const AxNode *n, char **text) {
  const char *own = n->name ? n->name : n->value;
  if (own && *own) { ax_append(text, own); return; }
  for (int i = 0; i < n->nchildren; ++i) {
    AxNode *c = ax_get(w, n->children[i]);
    if (c) ax_append_text(w, c, text);
  }
}

// 没有自己名字的节点从 `labelled_by` 指向的节点取名（静态文字的内容在 `value`）。整窗重算：只有被引用节点的
// 文字变了时，引用它的节点也要发名字变化
static void ax_resolve_labels(AxWindow *w) {
  for (int b = 0; b < AX_BUCKETS; ++b) {
    for (AxNode *n = w->buckets[b]; n; n = n->next) {
      if (!n->nlabels && !n->label_name) continue;
      char *text = NULL;
      for (int i = 0; !n->name && i < n->nlabels; ++i) {
        AxNode *target = ax_get(w, n->labels[i]);
        if (target && target != n) ax_append_text(w, target, &text);
      }
      if (ax_same(n->label_name, text)) { SDL_free(text); continue; }
      SDL_free(n->label_name);
      n->label_name = text;
      ax_note(w, n->id, AXC_NAME);
    }
  }
}

// 节点的说明：自带的；没有时取它指向的说明节点的文字（分组除外）。结果可能为 NULL，调用者 `SDL_free`
static char *ax_description(AxWindow *w, const AxNode *n) {
  char *text = NULL;
  if (n->desc) ax_append(&text, n->desc);
  else if (!n->container) {
    for (int i = 0; i < n->ndescribed; ++i) {
      AxNode *target = ax_get(w, n->described[i]);
      if (target) ax_append_text(w, target, &text);
    }
  }
  return text;
}

static int ax_utf8_length(const char *s) {
  int n = 0;
  for (; *s; ++s) if (((unsigned char)*s & 0xC0) != 0x80) ++n;
  return n;
}

// 按码点偏移取子串（不拆开 UTF-8 序列）
MB_MAYBE_UNUSED static char *ax_substring(const char *s, int start, int end) {
  int count = ax_utf8_length(s);
  if (end < 0 || end > count) end = count;
  if (start < 0) start = 0;
  if (start > end) start = end;
  const char *from = s, *to = s;
  int i = 0;
  for (const char *p = s;; ++p) {
    if (!*p || ((unsigned char)*p & 0xC0) != 0x80) {
      if (i == start) from = p;
      if (i == end) { to = p; break; }
      ++i;
      if (!*p) { to = p; break; }
    }
  }
  size_t n = (size_t)(to - from);
  char *copy = SDL_malloc(n + 1);
  if (!copy) return NULL;
  memcpy(copy, from, n);
  copy[n] = 0;
  return copy;
}

// 动作码和 MoonBit 的 `ax_perform` 一致：0 点击，1 聚焦，2 增，3 减，4 设数值，5 设文字，6 菜单，
// 7 关闭，8 滚入视野，9 展开，10 收起。排回主线程执行。
static void ax_post_action(int window_id, uint64_t node, int code, double number, const char *text) {
  char *payload = NULL;
  if (SDL_asprintf(&payload, "%d\t%llu\t%d\t%.17g\t%s", window_id, (unsigned long long)node, code, number,
          text ? text : "") >= 0 && payload) {
    host_post("ax_action", payload);
  }
  SDL_free(payload);
}

// 辅助技术是否在用：前端设置，主线程用 `gpui_host_ax_wanted` 读。
static SDL_AtomicInt ax_wanted_flag;

MB_MAYBE_UNUSED static void ax_set_wanted(int wanted) {
  if (SDL_SetAtomicInt(&ax_wanted_flag, wanted) != wanted) host_post("ax_wanted", wanted ? "1" : "0");
}
