#ifdef __OHOS__
// 读屏：ArkUI 无障碍 provider（`ArkUI_AccessibilityProvider`，API 13+）的节点表和回调。
//
// 无障碍服务的查询线程由系统决定，所以框架的语义树在这里存成 C 数据，用一把递归锁保护：
// MoonBit 在 UI 线程的订阅回调里逐节点写入（`gpui_ohos_a11y_*`），查询回调在加锁后从表里回答。
// 读屏发来的动作和事件不在回调线程处理：排进队列，唤醒 UI 线程，在下一帧之前的
// `gpui_ohos_a11y_drain` 里交给 MoonBit，保证 MoonBit 和 N-API 只在 UI 线程上运行。
#include <stdbool.h>
#include <stdint.h>
#include <arkui/native_interface_accessibility.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include "accessibility.h"

// 和 ohos/accessibility.mbt 的 FLAG_* 一致
enum {
  GPUI_A11Y_ENABLED = 1, GPUI_A11Y_CHECKABLE = 2, GPUI_A11Y_CHECKED = 4, GPUI_A11Y_SELECTED = 8,
  GPUI_A11Y_EDITABLE = 16, GPUI_A11Y_PASSWORD = 32, GPUI_A11Y_SCROLLABLE = 64, GPUI_A11Y_SKIP = 128,
  GPUI_A11Y_CLIPS = 256, GPUI_A11Y_IMPORTANT = 512, GPUI_A11Y_MULTILINE = 1024,
  GPUI_A11Y_FOCUSABLE = 2048, GPUI_A11Y_MULTISELECTABLE = 4096, GPUI_A11Y_HEADING = 8192
};

// 名字来自（0）、说明来自（1）的节点，和 ohos/accessibility.mbt 的 RELATION_* 一致
#define RELATIONS 2
#define RELATION_MAX 4

// ArkUI 约定：根节点的父节点编号，以及系统对根节点的外部标识
#define ROOT_PARENT_ID (-2100000)
#define ROOT_QUERY_ID (-1)
#define BUCKETS 4096

typedef struct Node Node;
struct Node {
  uint64_t nid;
  int32_t aid, parent;
  Node *next_nid, *next_aid;
  char *type, *label, *value, *description, *hint;
  int32_t flags, actions;
  double x0, y0, x1, y1;
  int32_t *children;
  int32_t child_count, child_cap;
  bool has_range, has_selection, has_collection;
  double range_min, range_max, range_value;
  int32_t sel_start, sel_end;
  int32_t rows, columns, row, column, row_span, column_span, position, size;
  int32_t relations[RELATIONS][RELATION_MAX];
  int32_t relation_count[RELATIONS];
  uint32_t mark;
  // 滚动容器的偏移和最大偏移（vp），其它节点全是 0
  double scroll_x, scroll_y, max_x, max_y;
  // 最近一次写入它的更新，下面几项记那次更新带来的变化和写入前的值
  uint32_t written;
  bool added, data_changed, kids_changed;
  double old_scroll_x, old_scroll_y, old_max_x, old_max_y;
  int32_t *old_children;
  int32_t old_count;
  int32_t old_rows, old_columns, old_position, old_size;  // 没有集合信息时是 -1
};

// 排队的动作或事件：`action` 为 0 时只是发 `event`。
typedef struct Pending Pending;
struct Pending {
  Pending *next;
  int64_t nid;
  int32_t aid, action, a, b;
  ArkUI_AccessibilityEventType event;
  char *text;
};

static pthread_once_t once = PTHREAD_ONCE_INIT;
static pthread_mutex_t lock;
static Node *by_nid[BUCKETS], *by_aid[BUCKETS];
static int32_t next_aid = 1;
static uint32_t generation;
static uint64_t focus_nid;
static int32_t accessibility_focus = -1;
static double origin_x, origin_y, scale = 1;
static ArkUI_AccessibilityProvider *provider;
static ArkUI_AccessibilityProviderCallbacks callbacks;
static void (*wake)(void);
static void (*touched)(void);
static GpuiAccessAction access_action;
static Pending *queue_head, *queue_tail;

// 一次更新期间的状态（UI 线程独占，持有锁）
static Node *current;
static int32_t previous_relations[RELATIONS][RELATION_MAX];
static int32_t previous_relation_count[RELATIONS];
static bool full_update, structure_changed, focus_changed, text_changed;
static int32_t text_changed_aid;
static uint32_t update_id;
// 这次更新写过的节点；结束时筛成内容有变化的那些，内容事件发在它们最近的共同祖先上
static int32_t *changed_aids;
static int32_t changed_count, changed_cap;

static void init_lock(void) {
  pthread_mutexattr_t attr;
  pthread_mutexattr_init(&attr);
  pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
  pthread_mutex_init(&lock, &attr);
  pthread_mutexattr_destroy(&attr);
}
static void lock_table(void) {
  pthread_once(&once, init_lock);
  pthread_mutex_lock(&lock);
}
static void unlock_table(void) { pthread_mutex_unlock(&lock); }

// ---------- UTF-8 与 MoonBit 字符串（UTF-16）互转 ----------

static char *moon_to_utf8(moonbit_string_t s) {
  int32_t n = Moonbit_array_length(s);
  if (n == 0) return NULL;
  char *out = malloc((size_t)n * 3 + 1);
  if (!out) return NULL;
  size_t k = 0;
  for (int32_t i = 0; i < n; i++) {
    uint32_t c = s[i];
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n && s[i + 1] >= 0xDC00 && s[i + 1] <= 0xDFFF) {
      c = 0x10000 + ((c - 0xD800) << 10) + (s[++i] - 0xDC00);
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      c = 0xFFFD;
    }
    if (c < 0x80) {
      out[k++] = (char)c;
    } else if (c < 0x800) {
      out[k++] = (char)(0xC0 | (c >> 6));
      out[k++] = (char)(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
      out[k++] = (char)(0xE0 | (c >> 12));
      out[k++] = (char)(0x80 | ((c >> 6) & 0x3F));
      out[k++] = (char)(0x80 | (c & 0x3F));
    } else {
      out[k++] = (char)(0xF0 | (c >> 18));
      out[k++] = (char)(0x80 | ((c >> 12) & 0x3F));
      out[k++] = (char)(0x80 | ((c >> 6) & 0x3F));
      out[k++] = (char)(0x80 | (c & 0x3F));
    }
  }
  out[k] = 0;
  return out;
}

// 解码一个码点，返回消耗的字节数；非法序列按 U+FFFD 消耗一个字节。
static int decode(const unsigned char *s, uint32_t *code) {
  if (s[0] < 0x80) { *code = s[0]; return 1; }
  int need = s[0] >= 0xF0 ? 3 : s[0] >= 0xE0 ? 2 : s[0] >= 0xC0 ? 1 : 0;
  if (need == 0 || s[0] > 0xF4) { *code = 0xFFFD; return 1; }
  uint32_t c = s[0] & (0x3F >> need);
  for (int i = 1; i <= need; i++) {
    if ((s[i] & 0xC0) != 0x80) { *code = 0xFFFD; return i; }
    c = (c << 6) | (s[i] & 0x3F);
  }
  *code = c > 0x10FFFF ? 0xFFFD : c;
  return need + 1;
}

static moonbit_string_t utf8_to_moon(const char *s) {
  if (!s || !*s) return moonbit_empty_int16_array;
  const unsigned char *p = (const unsigned char *)s;
  int32_t units = 0;
  uint32_t c;
  for (const unsigned char *q = p; *q;) {
    q += decode(q, &c);
    units += c >= 0x10000 ? 2 : 1;
  }
  moonbit_string_t out = moonbit_make_string_raw(units);
  int32_t k = 0;
  for (const unsigned char *q = p; *q;) {
    q += decode(q, &c);
    if (c >= 0x10000) {
      out[k++] = (uint16_t)(0xD800 + ((c - 0x10000) >> 10));
      out[k++] = (uint16_t)(0xDC00 + ((c - 0x10000) & 0x3FF));
    } else {
      out[k++] = (uint16_t)c;
    }
  }
  return out;
}

// ---------- 节点表 ----------

static Node *find_nid(uint64_t nid) {
  for (Node *n = by_nid[nid % BUCKETS]; n; n = n->next_nid) if (n->nid == nid) return n;
  return NULL;
}

static Node *find_aid(int64_t aid) {
  if (aid < 0 || aid > INT32_MAX) return NULL;
  for (Node *n = by_aid[aid % BUCKETS]; n; n = n->next_aid) if (n->aid == aid) return n;
  return NULL;
}

static Node *intern(uint64_t nid) {
  Node *n = find_nid(nid);
  if (n) return n;
  n = calloc(1, sizeof(Node));
  if (!n) return NULL;
  n->nid = nid;
  n->aid = nid == 0 ? 0 : next_aid++;
  n->parent = -1;
  n->next_nid = by_nid[nid % BUCKETS];
  by_nid[nid % BUCKETS] = n;
  n->next_aid = by_aid[n->aid % BUCKETS];
  by_aid[n->aid % BUCKETS] = n;
  return n;
}

static void free_node(Node *n) {
  free(n->type); free(n->label); free(n->value); free(n->description); free(n->hint);
  free(n->children);
  free(n->old_children);
  free(n);
}

static void unlink_node(Node *n) {
  for (Node **slot = &by_nid[n->nid % BUCKETS]; *slot; slot = &(*slot)->next_nid)
    if (*slot == n) { *slot = n->next_nid; break; }
  for (Node **slot = &by_aid[n->aid % BUCKETS]; *slot; slot = &(*slot)->next_aid)
    if (*slot == n) { *slot = n->next_aid; break; }
}

static void clear_table(void) {
  for (int i = 0; i < BUCKETS; i++) {
    Node *n = by_nid[i];
    while (n) { Node *next = n->next_nid; free_node(n); n = next; }
    by_nid[i] = by_aid[i] = NULL;
  }
  current = NULL;
}

static bool skipped(const Node *n) { return (n->flags & GPUI_A11Y_SKIP) != 0; }

static Node *parent_of(const Node *n) { return n->aid == 0 ? NULL : find_aid(n->parent); }

static bool screen_rect(const Node *n, ArkUI_AccessibleRect *r);

// 从根节点标记可达的节点。
static void mark_reachable(Node *n, uint32_t mark) {
  n->mark = mark;
  for (int32_t i = 0; i < n->child_count; i++) {
    Node *child = find_aid(n->children[i]);
    if (child && child->mark != mark) mark_reachable(child, mark);
  }
}

// ---------- 滚动带来的变化 ----------
//
// 虚拟列表滚动时行节点进进出出。为这种进出发内容事件，读屏会丢掉当前焦点、回到开头，所以要和
// 真正的内容变化分开。

static bool moved(double a, double b) { return fabs(a - b) > 0.5; }

// 本次更新里这个节点自己滚动了
static bool scrolled(const Node *n) {
  return n->written == update_id && !n->added &&
         (moved(n->scroll_x, n->old_scroll_x) || moved(n->scroll_y, n->old_scroll_y));
}

// `n` 或祖先本次滚动过，而且沿途的滚动容器内容总宽、总高都没变（变了说明列表数据变了）
static bool moving(const Node *n) {
  bool any = false;
  for (const Node *p = n; p; p = parent_of(p)) {
    if (p->written == update_id && !p->added &&
        (moved(p->max_x, p->old_max_x) || moved(p->max_y, p->old_max_y))) return false;
    any = any || scrolled(p);
  }
  return any;
}

static bool is_added(int32_t aid) {
  const Node *n = find_aid(aid);
  return n && n->written == update_id && n->added;
}

// 子节点只在首尾进出：留下的是新旧列表里连续、顺序相同的一段，这段之外的新列表项都是刚出现的
static bool slid(const Node *n) {
  int32_t j = 0;
  while (j < n->child_count && is_added(n->children[j])) j++;
  if (j == n->child_count) return true;  // 一次滚过一屏以上，整批换掉
  int32_t i = 0;
  while (i < n->old_count && n->old_children[i] != n->children[j]) i++;
  if (i == n->old_count) return false;
  while (i < n->old_count && j < n->child_count && n->old_children[i] == n->children[j]) i++, j++;
  while (j < n->child_count)
    if (!is_added(n->children[j++])) return false;
  return true;
}

// 写过的节点里，哪些是读屏需要重新读取的内容变化（只有边界变化的不算）
static bool real_change(const Node *n) {
  if (n->data_changed) return true;
  if (!n->added && !n->kids_changed) return false;
  return !moving(n) || (!n->added && !slid(n));
}

// 子树里第一个看得见、读屏能停留的节点
static const Node *first_stop(const Node *n) {
  if (!n || skipped(n)) return NULL;
  ArkUI_AccessibleRect r;
  if ((n->flags & GPUI_A11Y_IMPORTANT) && screen_rect(n, &r)) return n;
  for (int32_t i = 0; i < n->child_count; i++) {
    const Node *found = first_stop(find_aid(n->children[i]));
    if (found) return found;
  }
  return NULL;
}

// 读屏焦点所在的行滚出去被回收时接替它的节点：同一个列表里离它现在应在位置最近的可见节点，
// 没有就是列表本身。不是滚动造成的回收返回 -1（那时有内容事件，读屏自己处理）。
static int32_t successor(const Node *lost, uint32_t mark) {
  const Node *list = parent_of(lost);
  while (list && list->mark != mark) list = parent_of(list);
  if (!list || !moving(list)) return -1;
  // 原来的位置跟着内容移动
  double x = (lost->x0 + lost->x1) / 2, y = (lost->y0 + lost->y1) / 2;
  for (const Node *p = list; p; p = parent_of(p))
    if (scrolled(p)) { x -= p->scroll_x - p->old_scroll_x; y -= p->scroll_y - p->old_scroll_y; }
  const Node *best = NULL;
  double nearest = 0;
  for (int32_t i = 0; i < list->child_count; i++) {
    const Node *stop = first_stop(find_aid(list->children[i]));
    if (!stop) continue;
    double distance = fabs((stop->x0 + stop->x1) / 2 - x) + fabs((stop->y0 + stop->y1) / 2 - y);
    if (!best || distance < nearest) { best = stop; nearest = distance; }
  }
  if (best) return best->aid;
  return list->aid ? list->aid : -1;
}

// 释放不再被任何父节点引用的节点。读屏焦点要换到别处时返回那个节点的编号，否则 -1。
static int32_t sweep(void) {
  Node *root = find_nid(0);
  if (!root) return -1;
  uint32_t mark = ++generation;
  mark_reachable(root, mark);
  Node *focus = accessibility_focus >= 0 ? find_aid(accessibility_focus) : NULL;
  int32_t next = focus && focus->mark != mark ? successor(focus, mark) : -1;
  for (int i = 0; i < BUCKETS; i++) {
    Node *n = by_nid[i];
    while (n) {
      Node *after = n->next_nid;
      if (n->mark != mark) {
        if (n->aid == accessibility_focus) accessibility_focus = -1;
        unlink_node(n);
        free_node(n);
      }
      n = after;
    }
  }
  if (next >= 0) accessibility_focus = next;
  return next;
}

// ---------- 写入（UI 线程，MoonBit 的订阅回调） ----------

static void mark_changed(int32_t aid) {
  if (changed_count == changed_cap) {
    int32_t cap = changed_cap ? changed_cap * 2 : 32;
    int32_t *grown = realloc(changed_aids, (size_t)cap * sizeof(int32_t));
    if (!grown) return;
    changed_aids = grown;
    changed_cap = cap;
  }
  changed_aids[changed_count++] = aid;
}

// `aid` 到根节点的路径，从自己开始；返回长度。
static int ancestors(int32_t aid, int32_t *path, int max) {
  int n = 0;
  for (Node *node = find_aid(aid); node && n < max; node = parent_of(node)) path[n++] = node->aid;
  return n;
}

// 变化节点最近的共同祖先（含自己），都被回收了时是根节点。
static int32_t changed_ancestor(void) {
  int32_t common[64], path[64];
  int length = 0;
  for (int32_t i = 0; i < changed_count; i++) {
    int n = ancestors(changed_aids[i], path, 64);
    if (!n) continue;
    if (!length) {
      memcpy(common, path, (size_t)n * sizeof(int32_t));
      length = n;
      continue;
    }
    // 两条路径都以根结尾，从根往下比较公共后缀
    int same = 0;
    while (same < length && same < n && common[length - 1 - same] == path[n - 1 - same]) same++;
    memmove(common, common + length - same, (size_t)same * sizeof(int32_t));
    length = same;
  }
  return length ? common[0] : 0;
}

static void finish_node(void) {
  if (!current) return;
  if (current->old_count != current->child_count ||
      (current->child_count &&
       memcmp(current->old_children, current->children, (size_t)current->child_count * sizeof(int32_t)) != 0)) {
    structure_changed = true;
    current->kids_changed = true;
  }
  if (!current->added) {
    bool has = current->has_collection;
    if (current->old_rows != (has ? current->rows : -1) || current->old_columns != (has ? current->columns : -1) ||
        current->old_position != (has ? current->position : -1) || current->old_size != (has ? current->size : -1))
      current->data_changed = true;
    for (int kind = 0; kind < RELATIONS; kind++) {
      int32_t count = current->relation_count[kind];
      if (count != previous_relation_count[kind] ||
          memcmp(previous_relations[kind], current->relations[kind], (size_t)count * sizeof(int32_t)) != 0)
        current->data_changed = true;
    }
  }
  current = NULL;
}

static bool replace(char **slot, moonbit_string_t text) {
  char *next = moon_to_utf8(text);
  bool same = (*slot == NULL && next == NULL) || (*slot && next && strcmp(*slot, next) == 0);
  if (same) { free(next); return false; }
  free(*slot);
  *slot = next;
  return true;
}

void gpui_ohos_a11y_begin(int32_t full, int64_t focus) {
  lock_table();
  if (full) { clear_table(); accessibility_focus = -1; }
  full_update = full;
  structure_changed = full;
  text_changed = false;
  update_id++;
  changed_count = 0;
  focus_changed = focus_nid != (uint64_t)focus;
  focus_nid = (uint64_t)focus;
  current = NULL;
}

void gpui_ohos_a11y_node(int64_t id, moonbit_string_t type, int32_t flags, int32_t actions,
                         double x0, double y0, double x1, double y1, moonbit_string_t label,
                         moonbit_string_t value, moonbit_string_t description, moonbit_string_t hint) {
  finish_node();
  Node *n = intern((uint64_t)id);
  if (!n) return;
  bool added = n->type == NULL;  // 第一次写入（子节点引用只占位，没有类型）
  bool changed = replace(&n->type, type);
  changed |= replace(&n->label, label);
  bool value_changed = replace(&n->value, value);
  changed |= value_changed;
  changed |= replace(&n->description, description);
  changed |= replace(&n->hint, hint);
  // 动作位单独变化不算内容变化（滚动容器离开顶端后多出“向后滚”）：为它发内容事件，读屏会丢掉
  // 当前焦点、回到开头。读屏落到节点上时本来就会重新查询它
  changed |= n->flags != flags;
  if (value_changed && !added && (flags & GPUI_A11Y_EDITABLE)) {
    text_changed = true;
    text_changed_aid = n->aid;
  }
  n->written = update_id;
  n->added = added;
  n->data_changed = !added && changed;
  n->kids_changed = false;
  mark_changed(n->aid);
  n->flags = flags;
  n->actions = actions;
  n->x0 = x0; n->y0 = y0; n->x1 = x1; n->y1 = y1;
  n->old_scroll_x = n->scroll_x; n->old_scroll_y = n->scroll_y;
  n->old_max_x = n->max_x; n->old_max_y = n->max_y;
  n->scroll_x = n->scroll_y = n->max_x = n->max_y = 0;
  n->old_rows = n->has_collection ? n->rows : -1;
  n->old_columns = n->has_collection ? n->columns : -1;
  n->old_position = n->has_collection ? n->position : -1;
  n->old_size = n->has_collection ? n->size : -1;
  n->has_range = n->has_selection = n->has_collection = false;
  free(n->old_children);
  n->old_children = n->children;
  n->old_count = n->child_count;
  n->children = NULL;
  n->child_count = n->child_cap = 0;
  memcpy(previous_relations, n->relations, sizeof(previous_relations));
  memcpy(previous_relation_count, n->relation_count, sizeof(previous_relation_count));
  memset(n->relation_count, 0, sizeof(n->relation_count));
  current = n;
}

void gpui_ohos_a11y_scroll(double x, double y, double max_x, double max_y) {
  if (!current) return;
  current->scroll_x = x; current->scroll_y = y;
  current->max_x = max_x; current->max_y = max_y;
}

void gpui_ohos_a11y_relation(int32_t kind, int64_t id) {
  if (!current || kind < 0 || kind >= RELATIONS || current->relation_count[kind] == RELATION_MAX) return;
  Node *target = intern((uint64_t)id);
  if (target) current->relations[kind][current->relation_count[kind]++] = target->aid;
}

void gpui_ohos_a11y_child(int64_t id) {
  if (!current) return;
  Node *child = intern((uint64_t)id);
  if (!child) return;
  child->parent = current->aid;
  if (current->child_count == current->child_cap) {
    int32_t cap = current->child_cap ? current->child_cap * 2 : 8;
    int32_t *grown = realloc(current->children, (size_t)cap * sizeof(int32_t));
    if (!grown) return;
    current->children = grown;
    current->child_cap = cap;
  }
  current->children[current->child_count++] = child->aid;
}

void gpui_ohos_a11y_range(double min, double max, double value) {
  if (!current) return;
  current->has_range = true;
  current->range_min = min; current->range_max = max; current->range_value = value;
}

void gpui_ohos_a11y_selection(int32_t start, int32_t end) {
  if (!current) return;
  current->has_selection = true;
  current->sel_start = start; current->sel_end = end;
}

void gpui_ohos_a11y_collection(int32_t rows, int32_t columns, int32_t row, int32_t column,
                               int32_t row_span, int32_t column_span, int32_t position, int32_t size) {
  if (!current) return;
  current->has_collection = true;
  current->rows = rows; current->columns = columns; current->row = row; current->column = column;
  current->row_span = row_span; current->column_span = column_span;
  current->position = position; current->size = size;
}

static void event_done(int32_t code) { (void)code; }

// 事件需要一份元素信息；在锁内填好，锁外发送。
static void send_event(ArkUI_AccessibilityEventType type, int32_t aid, const char *announce);

void gpui_ohos_a11y_end(void) {
  finish_node();
  bool full = full_update, focus = focus_changed, text = text_changed;
  // 筛出内容真正变了的节点（要在回收节点之前，判断要看父子关系）
  int32_t kept = 0;
  for (int32_t i = 0; !full && i < changed_count; i++) {
    const Node *n = find_aid(changed_aids[i]);
    if (n && real_change(n)) changed_aids[kept++] = n->aid;
  }
  changed_count = kept;
  int32_t refocus_aid = structure_changed ? sweep() : -1;
  int32_t text_aid = text_changed_aid;
  Node *focused = find_nid(focus_nid);
  int32_t focus_aid = focused ? focused->aid : -1;
  int32_t content_aid = kept ? changed_ancestor() : 0;
  focus_changed = text_changed = structure_changed = full_update = false;
  unlock_table();
  // 整棵树换了是页面状态变化；之后只在语义内容变化时通知，滚动里只有边界变化和行的进出不打扰读屏。
  // 内容事件发在变化的地方而不是根节点上：根节点上的内容事件让读屏丢掉当前焦点、回到第一个节点
  if (full) send_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_PAGE_STATE_UPDATE, 0, NULL);
  else if (kept) send_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_PAGE_CONTENT_UPDATE, content_aid, NULL);
  if (text) send_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_TEXT_UPDATE, text_aid, NULL);
  if (focus && focus_aid > 0) send_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_FOCUS_NODE_UPDATE, focus_aid, NULL);
  if (refocus_aid >= 0)
    send_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_REQUEST_ACCESSIBILITY_FOCUS, refocus_aid, NULL);
}

// ---------- 填充 ArkUI 元素 ----------

static int32_t round_px(double v) { return (int32_t)lround(v); }

// 节点的可见矩形，单位像素，相对 XComponent 左上角：ArkUI 自己把它加上 XComponent 在窗口和
// 屏幕里的位置。祖先里裁剪子节点的容器（滚动视图）把它收到可见范围；完全被裁掉返回 false。
static bool screen_rect(const Node *n, ArkUI_AccessibleRect *r) {
  double x0 = n->x0, y0 = n->y0, x1 = n->x1, y1 = n->y1;
  int depth = 0;
  for (const Node *p = parent_of(n); p && depth < 64; p = parent_of(p), depth++) {
    if (!(p->flags & GPUI_A11Y_CLIPS)) continue;
    if (p->x0 > x0) x0 = p->x0;
    if (p->y0 > y0) y0 = p->y0;
    if (p->x1 < x1) x1 = p->x1;
    if (p->y1 < y1) y1 = p->y1;
  }
  bool visible = x1 > x0 && y1 > y0;
  if (!visible) { x0 = x1 = n->x0; y0 = y1 = n->y0; }
  r->leftTopX = round_px(x0 * scale);
  r->leftTopY = round_px(y0 * scale);
  r->rightBottomX = round_px(x1 * scale);
  r->rightBottomY = round_px(y1 * scale);
  return visible;
}

static const struct { int32_t bit; } action_bits[] = {
  {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_CLICK}, {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_LONG_CLICK},
  {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_GAIN_ACCESSIBILITY_FOCUS},
  {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_CLEAR_ACCESSIBILITY_FOCUS},
  {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SCROLL_FORWARD}, {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SCROLL_BACKWARD},
  {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SELECT_TEXT}, {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_TEXT},
  {ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_CURSOR_POSITION},
};

// 引用节点（名字来自、说明来自）的文字：名字，没有名字时是值。查询时解析，增量更新里只发
// 变化的节点也不会过时。`base` 不为空时放在前面；都没有返回 NULL，结果由调用方释放。
static char *related_text(const Node *n, int kind, const char *base, const char *separator) {
  size_t length = base ? strlen(base) : 0, sep = strlen(separator);
  const char *parts[RELATION_MAX];
  int32_t count = 0;
  for (int32_t i = 0; i < n->relation_count[kind]; i++) {
    const Node *target = find_aid(n->relations[kind][i]);
    const char *text = target ? (target->label ? target->label : target->value) : NULL;
    if (text) {
      parts[count++] = text;
      length += strlen(text) + sep;
    }
  }
  if (!base && !count) return NULL;
  char *out = malloc(length + 1);
  if (!out) return NULL;
  strcpy(out, base ? base : "");
  for (int32_t i = 0; i < count; i++) {
    if (*out) strcat(out, separator);
    strcat(out, parts[i]);
  }
  return out;
}

// `absolute`：矩形要带上画布的屏幕位置（键盘焦点事件，ArkUI 不给它加宿主偏移）。
static void fill(ArkUI_AccessibilityElementInfo *e, const Node *n, bool absolute) {
  bool root = n->aid == 0;
  OH_ArkUI_AccessibilityElementInfoSetElementId(e, n->aid);
  OH_ArkUI_AccessibilityElementInfoSetParentId(e, root ? ROOT_PARENT_ID : n->parent);
  OH_ArkUI_AccessibilityElementInfoSetComponentType(e, n->type ? n->type : "Column");
  // 名字（accessibilityText）读屏优先朗读；文本框、静态文字、滑块的当前内容放在 contents
  char *related_label = n->label ? NULL : related_text(n, 0, NULL, " ");
  const char *label = n->label ? n->label : related_label;
  const char *contents = n->value ? n->value : label;
  if (contents) OH_ArkUI_AccessibilityElementInfoSetContents(e, contents);
  if (label) OH_ArkUI_AccessibilityElementInfoSetAccessibilityText(e, label);
  char *description = related_text(n, 1, n->description, ", ");
  if (description) OH_ArkUI_AccessibilityElementInfoSetAccessibilityDescription(e, description);
  if (n->hint) OH_ArkUI_AccessibilityElementInfoSetHintText(e, n->hint);
  free(related_label);
  free(description);

  ArkUI_AccessibleAction actions[sizeof(action_bits) / sizeof(action_bits[0])];
  int32_t count = 0;
  for (size_t i = 0; i < sizeof(action_bits) / sizeof(action_bits[0]); i++) {
    if (n->actions & action_bits[i].bit) {
      actions[count].actionType = (ArkUI_Accessibility_ActionType)action_bits[i].bit;
      actions[count].description = "";
      count++;
    }
  }
  if (count) OH_ArkUI_AccessibilityElementInfoSetOperationActions(e, count, actions);

  ArkUI_AccessibleRect rect;
  bool visible = screen_rect(n, &rect) || root;
  if (absolute) {
    rect.leftTopX += round_px(origin_x);
    rect.leftTopY += round_px(origin_y);
    rect.rightBottomX += round_px(origin_x);
    rect.rightBottomY += round_px(origin_y);
  }
  OH_ArkUI_AccessibilityElementInfoSetScreenRect(e, &rect);
  OH_ArkUI_AccessibilityElementInfoSetVisible(e, visible);
  OH_ArkUI_AccessibilityElementInfoSetEnabled(e, root || (n->flags & GPUI_A11Y_ENABLED));
  OH_ArkUI_AccessibilityElementInfoSetCheckable(e, (n->flags & GPUI_A11Y_CHECKABLE) != 0);
  OH_ArkUI_AccessibilityElementInfoSetChecked(e, (n->flags & GPUI_A11Y_CHECKED) != 0);
  OH_ArkUI_AccessibilityElementInfoSetSelected(e, (n->flags & GPUI_A11Y_SELECTED) != 0);
  OH_ArkUI_AccessibilityElementInfoSetEditable(e, (n->flags & GPUI_A11Y_EDITABLE) != 0);
  OH_ArkUI_AccessibilityElementInfoSetIsPassword(e, (n->flags & GPUI_A11Y_PASSWORD) != 0);
  OH_ArkUI_AccessibilityElementInfoSetScrollable(e, (n->flags & GPUI_A11Y_SCROLLABLE) != 0);
  OH_ArkUI_AccessibilityElementInfoSetFocusable(e, (n->flags & GPUI_A11Y_FOCUSABLE) != 0);
  OH_ArkUI_AccessibilityElementInfoSetFocused(e, !root && n->nid == focus_nid);
  OH_ArkUI_AccessibilityElementInfoSetAccessibilityFocused(e, n->aid == accessibility_focus);
  OH_ArkUI_AccessibilityElementInfoSetClickable(e, (n->actions & ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_CLICK) != 0);
  OH_ArkUI_AccessibilityElementInfoSetLongClickable(e, (n->actions & ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_LONG_CLICK) != 0);
  OH_ArkUI_AccessibilityElementInfoSetAccessibilityLevel(e, !root && (n->flags & GPUI_A11Y_IMPORTANT) ? "yes" : "no");

  // 子节点：隐藏的节点和 TextRun 连同子树当作不存在
  if (n->child_count) {
    int64_t *ids = malloc((size_t)n->child_count * sizeof(int64_t));
    int32_t visible_children = 0;
    if (ids) {
      for (int32_t i = 0; i < n->child_count; i++) {
        Node *child = find_aid(n->children[i]);
        if (child && !skipped(child)) ids[visible_children++] = child->aid;
      }
      if (visible_children) OH_ArkUI_AccessibilityElementInfoSetChildNodeIds(e, visible_children, ids);
      free(ids);
    }
  }
  if (n->has_range) {
    ArkUI_AccessibleRangeInfo range = {n->range_min, n->range_max, n->range_value};
    OH_ArkUI_AccessibilityElementInfoSetRangeInfo(e, &range);
  }
  if (n->has_selection) {
    OH_ArkUI_AccessibilityElementInfoSetSelectedTextStart(e, n->sel_start < n->sel_end ? n->sel_start : n->sel_end);
    OH_ArkUI_AccessibilityElementInfoSetSelectedTextEnd(e, n->sel_start < n->sel_end ? n->sel_end : n->sel_start);
  }
  if (n->has_collection) {
    if (n->rows >= 0 && n->columns >= 0) {
      ArkUI_AccessibleGridInfo grid = {n->rows, n->columns, (n->flags & GPUI_A11Y_MULTISELECTABLE) ? 1 : 0};
      OH_ArkUI_AccessibilityElementInfoSetGridInfo(e, &grid);
    }
    if (n->row >= 0 || n->column >= 0) {
      ArkUI_AccessibleGridItemInfo item = {(n->flags & GPUI_A11Y_HEADING) != 0,
        (n->flags & GPUI_A11Y_SELECTED) != 0,
        n->column < 0 ? 0 : n->column, n->row < 0 ? 0 : n->row,
        n->column_span < 1 ? 1 : n->column_span, n->row_span < 1 ? 1 : n->row_span};
      OH_ArkUI_AccessibilityElementInfoSetGridItemInfo(e, &item);
    }
    if (n->position >= 0) OH_ArkUI_AccessibilityElementInfoSetCurrentItemIndex(e, n->position - 1);
    if (n->size >= 0) OH_ArkUI_AccessibilityElementInfoSetItemCount(e, n->size);
  }
}

static void add_element(ArkUI_AccessibilityElementInfoList *list, const Node *n) {
  ArkUI_AccessibilityElementInfo *e = OH_ArkUI_AddAndGetAccessibilityElementInfo(list);
  if (e) fill(e, n, false);
}

// 系统用 -1 表示根节点。
static Node *element(int64_t id) {
  Node *n = find_aid(id == ROOT_QUERY_ID ? 0 : id);
  return n && !skipped(n) ? n : NULL;
}

// 子树按层序（广度优先）加入列表：系统按列表顺序还原父子关系，深度优先时一个节点的子节点
// 插在它和它后面的兄弟之间，那些兄弟连同子树会整个丢掉。
static void add_descendants(ArkUI_AccessibilityElementInfoList *list, const Node *n, uint32_t mark) {
  const Node **queue = NULL;
  int32_t head = 0, count = 0, cap = 0;
  for (const Node *from = n; from; from = head < count ? queue[head++] : NULL) {
    for (int32_t i = 0; i < from->child_count; i++) {
      Node *child = find_aid(from->children[i]);
      if (!child || skipped(child) || child->mark == mark) continue;
      if (count == cap) {
        int32_t grown = cap ? cap * 2 : 64;
        const Node **next = realloc(queue, (size_t)grown * sizeof(Node *));
        if (!next) break;
        queue = next;
        cap = grown;
      }
      child->mark = mark;
      add_element(list, child);
      queue[count++] = child;
    }
  }
  free(queue);
}

// ---------- 查询回调（任意线程） ----------

static int32_t find_by_id(int64_t id, ArkUI_AccessibilitySearchMode mode, int32_t request,
                          ArkUI_AccessibilityElementInfoList *list) {
  (void)request;
  int32_t result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_FAILED;
  lock_table();
  Node *n = element(id);
  if (n && list) {
    uint32_t mark = ++generation;
    n->mark = mark;
    add_element(list, n);
    if (mode & ARKUI_ACCESSIBILITY_NATIVE_SEARCH_MODE_PREFETCH_PREDECESSORS) {
      int depth = 0;
      for (Node *p = parent_of(n); p && depth < 64; p = parent_of(p), depth++) {
        if (p->mark != mark) { p->mark = mark; add_element(list, p); }
      }
    }
    if (mode & ARKUI_ACCESSIBILITY_NATIVE_SEARCH_MODE_PREFETCH_SIBLINGS) {
      Node *p = parent_of(n);
      for (int32_t i = 0; p && i < p->child_count; i++) {
        Node *sibling = find_aid(p->children[i]);
        if (sibling && !skipped(sibling) && sibling->mark != mark) {
          sibling->mark = mark;
          add_element(list, sibling);
        }
      }
    }
    if (mode & ARKUI_ACCESSIBILITY_NATIVE_SEARCH_MODE_PREFETCH_RECURSIVE_CHILDREN) {
      add_descendants(list, n, mark);
    } else if (mode & ARKUI_ACCESSIBILITY_NATIVE_SEARCH_MODE_PREFETCH_CHILDREN) {
      for (int32_t i = 0; i < n->child_count; i++) {
        Node *child = find_aid(n->children[i]);
        if (child && !skipped(child) && child->mark != mark) {
          child->mark = mark;
          add_element(list, child);
        }
      }
    }
    result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL;
  }
  unlock_table();
  return result;
}

static void search_text(ArkUI_AccessibilityElementInfoList *list, const Node *n, const char *text) {
  for (int32_t i = 0; i < n->child_count; i++) {
    Node *child = find_aid(n->children[i]);
    if (!child || skipped(child)) continue;
    if ((child->label && strstr(child->label, text)) || (child->value && strstr(child->value, text)))
      add_element(list, child);
    search_text(list, child, text);
  }
}

static int32_t find_by_text(int64_t id, const char *text, int32_t request,
                            ArkUI_AccessibilityElementInfoList *list) {
  (void)request;
  int32_t result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_FAILED;
  lock_table();
  Node *n = element(id);
  if (n && list && text) {
    search_text(list, n, text);
    result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL;
  }
  unlock_table();
  return result;
}

static int32_t find_focused(int64_t id, ArkUI_AccessibilityFocusType type, int32_t request,
                            ArkUI_AccessibilityElementInfo *info) {
  (void)id; (void)request;
  int32_t result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_FAILED;
  lock_table();
  Node *n = type == ARKUI_ACCESSIBILITY_NATIVE_FOCUS_TYPE_ACCESSIBILITY ? find_aid(accessibility_focus)
          : type == ARKUI_ACCESSIBILITY_NATIVE_FOCUS_TYPE_INPUT ? find_nid(focus_nid) : NULL;
  if (n && n->aid != 0 && !skipped(n) && info) {
    fill(info, n, false);
    result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL;
  }
  unlock_table();
  return result;
}

// 读屏的遍历顺序：前序遍历里读屏可停留的节点。
static void order(const Node *n, const Node ***out, int32_t *count, int32_t *cap) {
  for (int32_t i = 0; i < n->child_count; i++) {
    Node *child = find_aid(n->children[i]);
    if (!child || skipped(child)) continue;
    if (*count == *cap) {
      int32_t grown = *cap ? *cap * 2 : 64;
      const Node **next = realloc(*out, (size_t)grown * sizeof(Node *));
      if (!next) return;
      *out = next;
      *cap = grown;
    }
    (*out)[(*count)++] = child;
    order(child, out, count, cap);
  }
}

static int32_t find_next(int64_t id, ArkUI_AccessibilityFocusMoveDirection direction, int32_t request,
                         ArkUI_AccessibilityElementInfo *info) {
  (void)request;
  int32_t result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_FAILED;
  lock_table();
  Node *root = find_aid(0), *from = element(id);
  const Node **list = NULL;
  int32_t count = 0, cap = 0;
  if (root && from && info) {
    order(root, &list, &count, &cap);
    bool forward = direction == ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_FORWARD ||
                   direction == ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_DOWN ||
                   direction == ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_RIGHT;
    int32_t index = -1;
    for (int32_t i = 0; i < count; i++) if (list[i] == from) { index = i; break; }
    // 从根节点往回走要回到最后一个节点
    int32_t i = index < 0 ? (forward ? 0 : count - 1) : index + (forward ? 1 : -1);
    for (; i >= 0 && i < count; i += forward ? 1 : -1) {
      if (list[i]->flags & GPUI_A11Y_IMPORTANT) {
        fill(info, list[i], false);
        result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL;
        break;
      }
    }
  }
  free(list);
  unlock_table();
  return result;
}

static int32_t clear_focused(void) {
  lock_table();
  accessibility_focus = -1;
  unlock_table();
  return ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL;
}

static int32_t cursor_position(int64_t id, int32_t request, int32_t *index) {
  (void)request;
  int32_t result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_FAILED;
  lock_table();
  Node *n = element(id);
  if (n && index) {
    *index = n->has_selection ? n->sel_end : 0;
    result = ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL;
  }
  unlock_table();
  return result;
}

// ---------- 动作和事件 ----------

static void enqueue(Pending *p) {
  lock_table();
  p->next = NULL;
  if (queue_tail) queue_tail->next = p; else queue_head = p;
  queue_tail = p;
  unlock_table();
  if (wake) wake();
}

static char *argument(ArkUI_AccessibilityActionArguments *arguments, const char *key) {
  char *value = NULL;
  if (!arguments || OH_ArkUI_FindAccessibilityActionArgumentByKey(arguments, key, &value) !=
                        ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL) return NULL;
  return value;
}

static ArkUI_AccessibilityEventType event_for(ArkUI_Accessibility_ActionType action) {
  switch (action) {
    case ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_CLICK: return ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_CLICKED;
    case ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_LONG_CLICK: return ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_LONG_CLICKED;
    case ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SCROLL_FORWARD:
    case ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SCROLL_BACKWARD: return ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_SCROLLED;
    case ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_TEXT: return ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_TEXT_UPDATE;
    default: return ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_INVALID;
  }
}

static int32_t execute(int64_t id, ArkUI_Accessibility_ActionType action,
                       ArkUI_AccessibilityActionArguments *arguments, int32_t request) {
  (void)request;
  lock_table();
  Node *n = element(id);
  int32_t aid = n ? n->aid : -1, mask = n ? n->actions : 0;
  int64_t nid = n ? (int64_t)n->nid : 0;
  if (n && action == ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_GAIN_ACCESSIBILITY_FOCUS) accessibility_focus = aid;
  if (n && action == ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_CLEAR_ACCESSIBILITY_FOCUS &&
      accessibility_focus == aid) accessibility_focus = -1;
  unlock_table();
  if (!n || !(mask & action)) return ARKUI_ACCESSIBILITY_NATIVE_RESULT_FAILED;
  Pending *p = calloc(1, sizeof(Pending));
  if (!p) return ARKUI_ACCESSIBILITY_NATIVE_RESULT_FAILED;
  p->nid = nid;
  p->aid = aid;
  switch (action) {
    case ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_GAIN_ACCESSIBILITY_FOCUS:
      // 系统读屏不会替第三方内容滚动：动作照样交给框架，把节点滚进可见范围
      p->action = action;
      p->event = ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_ACCESSIBILITY_FOCUSED;
      break;
    case ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_CLEAR_ACCESSIBILITY_FOCUS:
      p->event = ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_ACCESSIBILITY_FOCUS_CLEARED;
      break;
    default: {
      p->action = action;
      p->event = event_for(action);
      // 读屏用字符串传参数，键名见系统的 accessibility_constants
      if (action == ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_TEXT) {
        char *text = argument(arguments, "setText");
        if (text) p->text = strdup(text);
      } else if (action == ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_CURSOR_POSITION) {
        char *offset = argument(arguments, "offset");
        p->a = offset ? atoi(offset) : 0;
      } else if (action == ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SELECT_TEXT) {
        char *begin = argument(arguments, "selectTextBegin");
        char *end = argument(arguments, "selectTextEnd");
        p->a = begin ? atoi(begin) : 0;
        p->b = end ? atoi(end) : p->a;
      }
    }
  }
  enqueue(p);
  return ARKUI_ACCESSIBILITY_NATIVE_RESULT_SUCCESSFUL;
}

static void send_event(ArkUI_AccessibilityEventType type, int32_t aid, const char *announce) {
  lock_table();
  ArkUI_AccessibilityProvider *target = provider;
  Node *n = find_aid(aid);
  ArkUI_AccessibilityElementInfo *info = NULL;
  ArkUI_AccessibilityEventInfo *event = NULL;
  if (target && n) {
    info = OH_ArkUI_CreateAccessibilityElementInfo();
    event = OH_ArkUI_CreateAccessibilityEventInfo();
    if (info && event) {
      fill(info, n, type == ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_FOCUS_NODE_UPDATE);
      OH_ArkUI_AccessibilityEventSetEventType(event, type);
      OH_ArkUI_AccessibilityEventSetElementInfo(event, info);
      if (announce) OH_ArkUI_AccessibilityEventSetTextAnnouncedForAccessibility(event, announce);
      if (type == ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_REQUEST_ACCESSIBILITY_FOCUS)
        OH_ArkUI_AccessibilityEventSetRequestFocusId(event, aid);
    }
  }
  unlock_table();
  if (info && event) OH_ArkUI_SendAccessibilityAsyncEvent(target, event, event_done);
  if (event) OH_ArkUI_DestoryAccessibilityEventInfo(event);
  if (info) OH_ArkUI_DestoryAccessibilityElementInfo(info);
}

void gpui_ohos_a11y_announce(moonbit_string_t text, int32_t assertive) {
  (void)assertive;  // C API 只有一种公告事件，打断与否由系统决定
  char *utf8 = moon_to_utf8(text);
  if (utf8) send_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_ANNOUNCE_FOR_ACCESSIBILITY, 0, utf8);
  free(utf8);
}

void gpui_ohos_a11y_drain(void) {
  lock_table();
  Pending *p = queue_head;
  queue_head = queue_tail = NULL;
  unlock_table();
  while (p) {
    Pending *next = p->next;
    bool ok = true;
    if (p->action && access_action) {
      // 读屏焦点移动不算用户操作，不能因此弹出软键盘
      if (touched && p->action != ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_GAIN_ACCESSIBILITY_FOCUS) touched();
      ok = access_action(p->nid, p->action, utf8_to_moon(p->text), p->a, p->b) != 0;
    }
    if (ok && p->event != ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_INVALID) send_event(p->event, p->aid, NULL);
    free(p->text);
    free(p);
    p = next;
  }
}

// ---------- 注册 ----------

void gpui_ohos_a11y_setup(void (*wake_ui)(void), void (*before_action)(void), GpuiAccessAction action) {
  wake = wake_ui;
  touched = before_action;
  access_action = action;
}

int32_t gpui_ohos_a11y_provide(ArkUI_AccessibilityProvider *next) {
  if (!next) return -1;
  callbacks.findAccessibilityNodeInfosById = find_by_id;
  callbacks.findAccessibilityNodeInfosByText = find_by_text;
  callbacks.findFocusedAccessibilityNode = find_focused;
  callbacks.findNextFocusAccessibilityNode = find_next;
  callbacks.executeAccessibilityAction = execute;
  callbacks.clearFocusedFocusAccessibilityNode = clear_focused;
  callbacks.getAccessibilityNodeCursorPosition = cursor_position;
  if (OH_ArkUI_AccessibilityProviderRegisterCallback(next, &callbacks) != 0) return -1;
  lock_table();
  provider = next;
  unlock_table();
  return 0;
}

void gpui_ohos_a11y_release(void) {
  lock_table();
  provider = NULL;
  accessibility_focus = -1;
  unlock_table();
}

void gpui_ohos_a11y_geometry(double x, double y, double factor) {
  lock_table();
  origin_x = x;
  origin_y = y;
  scale = factor > 0 ? factor : 1;
  unlock_table();
}

int32_t gpui_ohos_a11y_available(void) {
  lock_table();
  int32_t ok = provider != NULL;
  unlock_table();
  return ok;
}
#endif
