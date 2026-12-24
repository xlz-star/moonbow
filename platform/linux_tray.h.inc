// Linux：系统通知（org.freedesktop.Notifications）、托盘（StatusNotifierItem + com.canonical.dbusmenu）、
// 系统设置变化（org.freedesktop.portal.Settings）和辅助技术开关（org.a11y.Status）。
// 都在会话总线上，收发由 `linux_dbus.h.inc` 的后台线程完成；用户的操作投递成宿主事件。

static char lx_app_name[128] = "Moonbow";
static SDL_AtomicInt lx_a11y_enabled;     // org.a11y.Status 的 IsEnabled 或 ScreenReaderEnabled
static SDL_AtomicInt lx_a11y_status_read; // 已经读过一次属性

// ---- 通知 ----

typedef struct LxNote {
  struct LxNote *next;
  char *moon_id;
  uint32_t server_id;
  uint32_t serial;   // Notify 调用的序号，应答里的 reply_serial 与之对应
} LxNote;

static LxNote *lx_notes;
static int lx_notify_markup, lx_notify_actions;

static void lx_note_trim(void) {
  // 只保留最近 64 条的对应关系
  int n = 0;
  for (LxNote *e = lx_notes; e; e = e->next) ++n;
  while (n-- > 64) {
    LxNote **link = &lx_notes;
    while ((*link)->next) link = &(*link)->next;
    LxNote *old = *link;
    *link = NULL;
    SDL_free(old->moon_id);
    SDL_free(old);
  }
}

static void lx_escape_markup(SDL_IOStream *out, const char *s) {
  for (; s && *s; ++s) {
    if (*s == '&') SDL_WriteIO(out, "&amp;", 5);
    else if (*s == '<') SDL_WriteIO(out, "&lt;", 4);
    else if (*s == '>') SDL_WriteIO(out, "&gt;", 4);
    else SDL_WriteIO(out, s, 1);
  }
}

static char *lx_text(SDL_IOStream *stream) {
  SDL_WriteIO(stream, "", 1);
  const void *data = SDL_GetPointerProperty(SDL_GetIOProperties(stream), SDL_PROP_IOSTREAM_DYNAMIC_MEMORY_POINTER, NULL);
  char *copy = data ? SDL_strdup((const char *)data) : NULL;
  SDL_CloseIO(stream);
  return copy;
}

int32_t gpui_host_notify_init(void) {
  if (!lx_session) return 0;
  if (!dbus.bus_name_has_owner(lx_session, "org.freedesktop.Notifications", NULL)) return 0;
  DBusMessage *call = dbus.message_new_method_call("org.freedesktop.Notifications", "/org/freedesktop/Notifications",
      "org.freedesktop.Notifications", "GetCapabilities");
  DBusMessage *reply = lx_call(lx_session, call, 500);
  if (call) dbus.message_unref(call);
  if (!reply) return 0;
  LxIter it;
  if (dbus.iter_init(reply, &it) && rd_type(&it) == 'a') {
    LxIter list;
    dbus.iter_recurse(&it, &list);
    while (rd_type(&list) == 's') {
      const char *cap = rd_str(&list);
      if (cap && !strcmp(cap, "body-markup")) lx_notify_markup = 1;
      if (cap && !strcmp(cap, "actions")) lx_notify_actions = 1;
    }
  }
  dbus.message_unref(reply);
  return 1;
}

void gpui_host_notify_post(moonbit_bytes_t json) {
  if (!lx_session) return;
  JDoc doc;
  JNode *root = json_parse(&doc, (const char *)json);
  if (!root) { json_free(&doc); return; }
  const char *id = jstr(root, "id", "");
  const char *title = jstr(root, "title", "");
  const char *subtitle = jstr(root, "subtitle", "");
  const char *body = jstr(root, "body", "");
  int silent = jbool(root, "silent", 0);
  SDL_IOStream *stream = SDL_IOFromDynamicMem();
  if (stream) {
    if (*subtitle) {
      if (lx_notify_markup) lx_escape_markup(stream, subtitle); else SDL_WriteIO(stream, subtitle, strlen(subtitle));
      SDL_WriteIO(stream, "\n", 1);
    }
    if (lx_notify_markup) lx_escape_markup(stream, body); else SDL_WriteIO(stream, body, strlen(body));
  }
  char *text = stream ? lx_text(stream) : NULL;
  uint32_t replaces = 0;
  SDL_LockMutex(lx_lock);
  for (LxNote *e = lx_notes; e; e = e->next) {
    if (!strcmp(e->moon_id, id)) { replaces = e->server_id; break; }
  }
  SDL_UnlockMutex(lx_lock);
  DBusMessage *msg = dbus.message_new_method_call("org.freedesktop.Notifications", "/org/freedesktop/Notifications",
      "org.freedesktop.Notifications", "Notify");
  if (msg) {
    LxIter it, sub, dict, entry;
    dbus.iter_init_append(msg, &it);
    ap_str(&it, lx_app_name);
    ap_u32(&it, replaces);
    ap_str(&it, "");                        // 图标：交给通知服务按应用名找
    ap_str(&it, title);
    ap_str(&it, text ? text : "");
    ap_open(&it, 'a', "s", &sub);
    if (lx_notify_actions) { ap_str(&sub, "default"); ap_str(&sub, "Open"); }
    ap_close(&it, &sub);
    ap_open(&it, 'a', "{sv}", &dict);
    if (silent) {
      ap_open(&dict, 'e', NULL, &entry);
      ap_str(&entry, "suppress-sound");
      ap_var_bool(&entry, 1);
      ap_close(&dict, &entry);
    }
    ap_close(&it, &dict);
    ap_i32(&it, -1);
    uint32_t serial = 0;
    dbus.connection_send(lx_session, msg, &serial);
    dbus.connection_flush(lx_session);
    dbus.message_unref(msg);
    SDL_LockMutex(lx_lock);
    LxNote *note = NULL;
    for (LxNote *e = lx_notes; e; e = e->next) {
      if (!strcmp(e->moon_id, id)) { note = e; break; }
    }
    if (!note) {
      note = SDL_calloc(1, sizeof(LxNote));
      if (note) {
        note->moon_id = SDL_strdup(id);
        note->next = lx_notes;
        lx_notes = note;
        lx_note_trim();
      }
    }
    if (note) { note->serial = serial; note->server_id = replaces; }
    SDL_UnlockMutex(lx_lock);
  }
  SDL_free(text);
  json_free(&doc);
}

// ---- 托盘：菜单树 ----

typedef struct LxMenuItem {
  int id;
  char *moon_id, *label;
  int kind;                 // 0 普通，1 分隔线，2 子菜单
  int enabled, checked;
  char **shortcut;
  int nshortcut;
  struct LxMenuItem **children;
  int nchildren;
} LxMenuItem;

static LxMenuItem *lx_menu;          // 根（编号 0）
static uint32_t lx_menu_revision = 1;
static int lx_menu_next_id;
static LxMenuItem **lx_menu_index;   // 编号 -> 项
static int lx_menu_count;

static void lx_menu_free(LxMenuItem *item) {
  if (!item) return;
  for (int i = 0; i < item->nchildren; ++i) lx_menu_free(item->children[i]);
  for (int i = 0; i < item->nshortcut; ++i) SDL_free(item->shortcut[i]);
  SDL_free(item->shortcut);
  SDL_free(item->children);
  SDL_free(item->moon_id);
  SDL_free(item->label);
  SDL_free(item);
}

static LxMenuItem *lx_menu_build(const JNode *j) {
  LxMenuItem *item = SDL_calloc(1, sizeof(LxMenuItem));
  if (!item) return NULL;
  item->id = lx_menu_next_id++;
  item->moon_id = SDL_strdup(jstr(j, "id", ""));
  item->label = SDL_strdup(jstr(j, "label", ""));
  const char *kind = jstr(j, "kind", "normal");
  item->kind = !strcmp(kind, "separator") ? 1 : !strcmp(kind, "submenu") ? 2 : 0;
  item->enabled = jbool(j, "enabled", 1);
  item->checked = jbool(j, "checked", 0);
  JNode *sc = jget(j, "shortcut");
  int ns = jcount(sc);
  if (ns) {
    item->shortcut = SDL_calloc((size_t)ns, sizeof(char *));
    for (JNode *t = sc->child; t && item->shortcut; t = t->next) {
      if (t->type == J_STR) item->shortcut[item->nshortcut++] = SDL_strdup(!strcmp(t->str, "Ctrl") ? "Control" : t->str);
    }
  }
  JNode *children = jget(j, "children");
  int n = jcount(children);
  if (n) {
    item->children = SDL_calloc((size_t)n, sizeof(LxMenuItem *));
    for (JNode *c = children->child; c && item->children; c = c->next) {
      LxMenuItem *child = lx_menu_build(c);
      if (child) item->children[item->nchildren++] = child;
    }
  }
  return item;
}

static void lx_menu_index_fill(LxMenuItem *item) {
  if (item->id < lx_menu_count) lx_menu_index[item->id] = item;
  for (int i = 0; i < item->nchildren; ++i) lx_menu_index_fill(item->children[i]);
}

static LxMenuItem *lx_menu_find(int id) {
  return id >= 0 && id < lx_menu_count && lx_menu_index ? lx_menu_index[id] : NULL;
}

// dbusmenu 的标签里 `_` 是助记符前缀，`__` 才是一个下划线
static char *lx_menu_label(const char *label) {
  size_t n = strlen(label), extra = 0;
  for (size_t i = 0; i < n; ++i) if (label[i] == '_') ++extra;
  char *out = SDL_malloc(n + extra + 1);
  if (!out) return NULL;
  size_t k = 0;
  for (size_t i = 0; i < n; ++i) {
    out[k++] = label[i];
    if (label[i] == '_') out[k++] = '_';
  }
  out[k] = 0;
  return out;
}

// 一项的属性字典 a{sv}；`names` 为空数组或 NULL 时全部给出
static int lx_wanted(const char *const *names, int count, const char *key) {
  if (!count) return 1;
  for (int i = 0; i < count; ++i) if (!strcmp(names[i], key)) return 1;
  return 0;
}

static void lx_menu_props(LxIter *out, const LxMenuItem *item, int root, const char *const *names, int count) {
  LxIter dict, e;
  ap_open(out, 'a', "{sv}", &dict);
  #define LX_PROP(key) if (lx_wanted(names, count, key)) { ap_open(&dict, 'e', NULL, &e); ap_str(&e, key);
  #define LX_END ap_close(&dict, &e); }
  if (root) {
    LX_PROP("children-display") ap_var_str(&e, "submenu"); LX_END
  } else if (item->kind == 1) {
    LX_PROP("type") ap_var_str(&e, "separator"); LX_END
  } else {
    char *label = lx_menu_label(item->label);
    LX_PROP("label") ap_var_str(&e, label ? label : ""); LX_END
    SDL_free(label);
    LX_PROP("enabled") ap_var_bool(&e, item->enabled); LX_END
    if (item->checked) {
      LX_PROP("toggle-type") ap_var_str(&e, "checkmark"); LX_END
      LX_PROP("toggle-state") ap_var_i32(&e, 1); LX_END
    }
    if (item->kind == 2) {
      LX_PROP("children-display") ap_var_str(&e, "submenu"); LX_END
    }
    if (item->nshortcut && lx_wanted(names, count, "shortcut")) {
      ap_open(&dict, 'e', NULL, &e);
      ap_str(&e, "shortcut");
      LxIter v, outer, inner;
      ap_variant(&e, "aas", &v);
      ap_open(&v, 'a', "as", &outer);
      ap_open(&outer, 'a', "s", &inner);
      for (int i = 0; i < item->nshortcut; ++i) ap_str(&inner, item->shortcut[i]);
      ap_close(&outer, &inner);
      ap_close(&v, &outer);
      ap_close(&e, &v);
      ap_close(&dict, &e);
    }
  }
  #undef LX_PROP
  #undef LX_END
  ap_close(out, &dict);
}

// 单个属性的变体（GetProperty 用）；不认识或这一项没有这个属性返回 0
static int lx_menu_prop_variant(LxIter *out, const LxMenuItem *item, int root, const char *name) {
  if (!strcmp(name, "children-display")) {
    if (!root && item->kind != 2) return 0;
    ap_var_str(out, "submenu");
    return 1;
  }
  if (root) return 0;
  if (!strcmp(name, "type")) { ap_var_str(out, item->kind == 1 ? "separator" : "standard"); return 1; }
  if (item->kind == 1) return 0;
  if (!strcmp(name, "label")) { char *label = lx_menu_label(item->label); ap_var_str(out, label ? label : ""); SDL_free(label); return 1; }
  if (!strcmp(name, "enabled")) { ap_var_bool(out, item->enabled); return 1; }
  if (!strcmp(name, "visible")) { ap_var_bool(out, 1); return 1; }
  if (item->checked && !strcmp(name, "toggle-type")) { ap_var_str(out, "checkmark"); return 1; }
  if (item->checked && !strcmp(name, "toggle-state")) { ap_var_i32(out, 1); return 1; }
  return 0;
}

// (i id, a{sv} props, av children)，depth < 0 取全部层级
static void lx_menu_layout(LxIter *out, const LxMenuItem *item, int root, int depth, const char *const *names, int count) {
  LxIter s, kids, v;
  ap_open(out, 'r', NULL, &s);
  ap_i32(&s, item->id);
  lx_menu_props(&s, item, root, names, count);
  ap_open(&s, 'a', "v", &kids);
  if (depth != 0) {
    for (int i = 0; i < item->nchildren; ++i) {
      ap_variant(&kids, "(ia{sv}av)", &v);
      lx_menu_layout(&v, item->children[i], 0, depth - 1, names, count);
      ap_close(&kids, &v);
    }
  }
  ap_close(&s, &kids);
  ap_close(out, &s);
}

// ---- 托盘：图标和状态 ----

#define LX_ICON_PATH "/StatusNotifierItem"
#define LX_MENU_PATH "/MenuBar"

static char lx_sni_name[96];
static int lx_sni_owned, lx_sni_registered;
static char *lx_tray_id, *lx_tray_title, *lx_tray_tooltip;
static int lx_tray_clickable, lx_tray_has_menu;
static int lx_icon_w, lx_icon_h;
static uint8_t *lx_icon_argb;         // ARGB32，网络字节序（A R G B）
static char *lx_icon_text;            // 没有图片时的文字图标
static uint8_t *lx_png_pixels;        // `gpui_host_tray_set_image` 解出来的像素，等 `tray_set` 取用
static int lx_png_w, lx_png_h;

// 5x7 点阵字体：数字和大写字母，文字图标用
static const uint8_t lx_font[36][7] = {
  {0x0E,0x11,0x13,0x15,0x19,0x11,0x0E},{0x04,0x0C,0x04,0x04,0x04,0x04,0x0E},{0x0E,0x11,0x01,0x02,0x04,0x08,0x1F},
  {0x1F,0x02,0x04,0x02,0x01,0x11,0x0E},{0x02,0x06,0x0A,0x12,0x1F,0x02,0x02},{0x1F,0x10,0x1E,0x01,0x01,0x11,0x0E},
  {0x06,0x08,0x10,0x1E,0x11,0x11,0x0E},{0x1F,0x01,0x02,0x04,0x08,0x08,0x08},{0x0E,0x11,0x11,0x0E,0x11,0x11,0x0E},
  {0x0E,0x11,0x11,0x0F,0x01,0x02,0x0C},
  {0x0E,0x11,0x11,0x1F,0x11,0x11,0x11},{0x1E,0x11,0x11,0x1E,0x11,0x11,0x1E},{0x0E,0x11,0x10,0x10,0x10,0x11,0x0E},
  {0x1E,0x11,0x11,0x11,0x11,0x11,0x1E},{0x1F,0x10,0x10,0x1E,0x10,0x10,0x1F},{0x1F,0x10,0x10,0x1E,0x10,0x10,0x10},
  {0x0E,0x11,0x10,0x17,0x11,0x11,0x0F},{0x11,0x11,0x11,0x1F,0x11,0x11,0x11},{0x0E,0x04,0x04,0x04,0x04,0x04,0x0E},
  {0x07,0x02,0x02,0x02,0x02,0x12,0x0C},{0x11,0x12,0x14,0x18,0x14,0x12,0x11},{0x10,0x10,0x10,0x10,0x10,0x10,0x1F},
  {0x11,0x1B,0x15,0x15,0x11,0x11,0x11},{0x11,0x11,0x19,0x15,0x13,0x11,0x11},{0x0E,0x11,0x11,0x11,0x11,0x11,0x0E},
  {0x1E,0x11,0x11,0x1E,0x10,0x10,0x10},{0x0E,0x11,0x11,0x11,0x15,0x12,0x0D},{0x1E,0x11,0x11,0x1E,0x14,0x12,0x11},
  {0x0F,0x10,0x10,0x0E,0x01,0x01,0x1E},{0x1F,0x04,0x04,0x04,0x04,0x04,0x04},{0x11,0x11,0x11,0x11,0x11,0x11,0x0E},
  {0x11,0x11,0x11,0x11,0x11,0x0A,0x04},{0x11,0x11,0x11,0x15,0x15,0x15,0x0A},{0x11,0x11,0x0A,0x04,0x0A,0x11,0x11},
  {0x11,0x11,0x0A,0x04,0x04,0x04,0x04},{0x1F,0x01,0x02,0x04,0x08,0x10,0x1F}
};

static void lx_icon_clear(void) {
  SDL_free(lx_icon_argb);
  lx_icon_argb = NULL;
  lx_icon_w = lx_icon_h = 0;
}

// 画文字图标：圆角的蓝底、白色点阵字符（最多两个，非 ASCII 字母数字的字符用实心方块代替）
static void lx_icon_from_text(const char *text) {
  lx_icon_clear();
  const int size = 22;
  uint8_t *px = SDL_calloc((size_t)size * size, 4);
  if (!px) return;
  for (int y = 0; y < size; ++y) {
    for (int x = 0; x < size; ++x) {
      int dx = x < 3 ? 3 - x : x >= size - 3 ? x - (size - 4) : 0;
      int dy = y < 3 ? 3 - y : y >= size - 3 ? y - (size - 4) : 0;
      if (dx * dx + dy * dy > 9) continue;
      uint8_t *p = px + ((size_t)y * size + x) * 4;
      p[0] = 255; p[1] = 0x2B; p[2] = 0x6C; p[3] = 0xD9;   // A R G B
    }
  }
  int count = 0;
  const char *s = text;
  int glyphs[2] = {-2, -2};
  while (s && *s && count < 2) {
    unsigned char c = (unsigned char)*s;
    int g = -1;
    if (c >= '0' && c <= '9') g = c - '0';
    else if (c >= 'A' && c <= 'Z') g = 10 + c - 'A';
    else if (c >= 'a' && c <= 'z') g = 10 + c - 'a';
    glyphs[count++] = g;
    s += c < 0x80 ? 1 : c < 0xE0 ? 2 : c < 0xF0 ? 3 : 4;
  }
  int scale = count > 1 ? 1 : 2;
  int width = count * 5 * scale + (count - 1) * scale;
  int x0 = (size - width) / 2, y0 = (size - 7 * scale) / 2;
  for (int k = 0; k < count; ++k) {
    for (int row = 0; row < 7; ++row) {
      for (int col = 0; col < 5; ++col) {
        int on = glyphs[k] >= 0 ? (lx_font[glyphs[k]][row] >> (4 - col)) & 1 : (row > 0 && row < 6 && col > 0 && col < 4);
        if (!on) continue;
        for (int dy = 0; dy < scale; ++dy) for (int dx = 0; dx < scale; ++dx) {
          int x = x0 + k * 6 * scale + col * scale + dx, y = y0 + row * scale + dy;
          uint8_t *p = px + ((size_t)y * size + x) * 4;
          p[0] = 255; p[1] = 255; p[2] = 255; p[3] = 255;
        }
      }
    }
  }
  lx_icon_argb = px;
  lx_icon_w = lx_icon_h = size;
}

#if SDL_VERSION_ATLEAST(3, 4, 0)
// PNG -> 像素（ARGB32）。托盘、Windows 托盘图标共用 SDL 的解码。
static uint8_t *lx_png_decode(const void *png, size_t size, int *w, int *h) {
  SDL_IOStream *io = SDL_IOFromConstMem(png, size);
  SDL_Surface *surface = io ? SDL_LoadSurface_IO(io, true) : NULL;
  if (!surface) return NULL;
  SDL_Surface *argb = SDL_ConvertSurface(surface, SDL_PIXELFORMAT_ARGB32);
  SDL_DestroySurface(surface);
  if (!argb) return NULL;
  uint8_t *out = SDL_malloc((size_t)argb->w * argb->h * 4);
  if (out) {
    for (int y = 0; y < argb->h; ++y) memcpy(out + (size_t)y * argb->w * 4, (uint8_t *)argb->pixels + (size_t)y * argb->pitch, (size_t)argb->w * 4);
    *w = argb->w;
    *h = argb->h;
  }
  SDL_DestroySurface(argb);
  return out;
}
#else
static uint8_t *lx_png_decode(const void *png, size_t size, int *w, int *h) { (void)png; (void)size; (void)w; (void)h; return NULL; }
#endif

void gpui_host_tray_set_image(moonbit_bytes_t png) {
  SDL_free(lx_png_pixels);
  lx_png_pixels = lx_png_decode(png, Moonbit_array_length(png), &lx_png_w, &lx_png_h);
}

static void lx_sni_signal(const char *name) {
  if (!lx_session || !lx_sni_owned) return;
  DBusMessage *s = dbus.message_new_signal(LX_ICON_PATH, "org.kde.StatusNotifierItem", name);
  lx_send(lx_session, s);
  if (s) dbus.message_unref(s);
}

static void lx_sni_register(void) {
  if (!lx_session || !lx_sni_owned || lx_sni_registered) return;
  if (!dbus.bus_name_has_owner(lx_session, "org.kde.StatusNotifierWatcher", NULL)) return;
  DBusMessage *call = dbus.message_new_method_call("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
      "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem");
  if (!call) return;
  LxIter it;
  dbus.iter_init_append(call, &it);
  ap_str(&it, lx_sni_name);
  DBusMessage *reply = lx_call(lx_session, call, 500);
  dbus.message_unref(call);
  if (reply) { lx_sni_registered = 1; dbus.message_unref(reply); }
}

static void lx_sni_own(void) {
  if (lx_sni_owned || !lx_session) return;
  SDL_snprintf(lx_sni_name, sizeof(lx_sni_name), "org.kde.StatusNotifierItem-%d-1", (int)getpid());
  LxError err;
  dbus.error_init(&err);
  int r = dbus.bus_request_name(lx_session, lx_sni_name, 4 /* DO_NOT_QUEUE */, &err);
  dbus.error_free(&err);
  lx_sni_owned = r == 1 || r == 4;
}

void gpui_host_tray_set(moonbit_bytes_t json) {
  if (!lx_session) return;
  JDoc doc;
  JNode *root = json_parse(&doc, (const char *)json);
  if (!root) { json_free(&doc); return; }
  JNode *icon = jget(root, "icon");
  SDL_LockMutex(lx_lock);
  SDL_free(lx_tray_id); SDL_free(lx_tray_title); SDL_free(lx_tray_tooltip);
  lx_tray_id = SDL_strdup(jstr(root, "id", "tray"));
  lx_tray_title = SDL_strdup(jstr(root, "title", ""));
  lx_tray_tooltip = SDL_strdup(jstr(root, "tooltip", ""));
  lx_tray_clickable = jbool(root, "clickable", 0);
  if (!strcmp(jstr(icon, "kind", "text"), "image") && lx_png_pixels) {
    lx_icon_clear();
    lx_icon_argb = lx_png_pixels;
    lx_icon_w = lx_png_w;
    lx_icon_h = lx_png_h;
    lx_png_pixels = NULL;
  } else {
    lx_icon_from_text(jstr(icon, "text", "M"));
  }
  JNode *menu = jget(root, "menu");
  lx_menu_free(lx_menu);
  lx_menu = SDL_calloc(1, sizeof(LxMenuItem));
  lx_menu_next_id = 1;
  if (lx_menu) {
    lx_menu->kind = 2;
    for (JNode *c = menu ? menu->child : NULL; c; c = c->next) {
      LxMenuItem *item = lx_menu_build(c);
      if (!item) continue;
      LxMenuItem **grown = SDL_realloc(lx_menu->children, (size_t)(lx_menu->nchildren + 1) * sizeof(LxMenuItem *));
      if (!grown) { lx_menu_free(item); continue; }
      lx_menu->children = grown;
      lx_menu->children[lx_menu->nchildren++] = item;
    }
    SDL_free(lx_menu_index);
    lx_menu_count = lx_menu_next_id;
    lx_menu_index = SDL_calloc((size_t)lx_menu_count, sizeof(LxMenuItem *));
    if (lx_menu_index) lx_menu_index_fill(lx_menu);
  }
  lx_tray_has_menu = lx_menu && lx_menu->nchildren > 0;
  lx_menu_revision++;
  SDL_UnlockMutex(lx_lock);
  json_free(&doc);
  int fresh = !lx_sni_owned;
  lx_sni_own();
  if (fresh) {
    lx_sni_register();
  } else {
    lx_sni_signal("NewIcon");
    lx_sni_signal("NewTitle");
    lx_sni_signal("NewToolTip");
    DBusMessage *s = dbus.message_new_signal(LX_MENU_PATH, "com.canonical.dbusmenu", "LayoutUpdated");
    if (s) {
      LxIter it;
      dbus.iter_init_append(s, &it);
      ap_u32(&it, lx_menu_revision);
      ap_i32(&it, 0);
      lx_finish(lx_session, s);
    }
  }
}

void gpui_host_tray_remove(void) {
  if (!lx_session || !lx_sni_owned) return;
  DBusMessage *call = dbus.message_new_method_call("org.freedesktop.DBus", "/org/freedesktop/DBus",
      "org.freedesktop.DBus", "ReleaseName");
  if (call) {
    LxIter it;
    dbus.iter_init_append(call, &it);
    ap_str(&it, lx_sni_name);
    DBusMessage *reply = lx_call(lx_session, call, 500);
    dbus.message_unref(call);
    if (reply) dbus.message_unref(reply);
  }
  lx_sni_owned = lx_sni_registered = 0;
  SDL_LockMutex(lx_lock);
  lx_menu_free(lx_menu);
  lx_menu = NULL;
  SDL_free(lx_menu_index);
  lx_menu_index = NULL;
  lx_menu_count = 0;
  lx_tray_has_menu = 0;
  SDL_UnlockMutex(lx_lock);
}

// ---- 属性读取（org.freedesktop.DBus.Properties） ----

static const char *const lx_sni_props[] = {
  "Category", "Id", "Title", "Status", "WindowId", "IconName", "IconPixmap", "OverlayIconName", "OverlayIconPixmap",
  "AttentionIconName", "AttentionIconPixmap", "AttentionMovieName", "ToolTip", "ItemIsMenu", "Menu", NULL
};

// 往 `out` 追加属性 `name` 的变体；不认识返回 0。调用者持有 lx_lock。
static int lx_sni_prop(LxIter *out, const char *name) {
  LxIter v, arr, px, bytes;
  if (!strcmp(name, "Category")) { ap_var_str(out, "ApplicationStatus"); return 1; }
  if (!strcmp(name, "Id")) { ap_var_str(out, lx_app_name); return 1; }
  if (!strcmp(name, "Title")) { ap_var_str(out, lx_tray_title && *lx_tray_title ? lx_tray_title : lx_app_name); return 1; }
  if (!strcmp(name, "Status")) { ap_var_str(out, "Active"); return 1; }
  if (!strcmp(name, "WindowId")) { ap_var_u32(out, 0); return 1; }
  if (!strcmp(name, "IconName") || !strcmp(name, "OverlayIconName") || !strcmp(name, "AttentionIconName") ||
      !strcmp(name, "AttentionMovieName")) { ap_var_str(out, ""); return 1; }
  if (!strcmp(name, "IconPixmap") || !strcmp(name, "OverlayIconPixmap") || !strcmp(name, "AttentionIconPixmap")) {
    ap_variant(out, "a(iiay)", &v);
    ap_open(&v, 'a', "(iiay)", &arr);
    if (!strcmp(name, "IconPixmap") && lx_icon_argb) {
      ap_open(&arr, 'r', NULL, &px);
      ap_i32(&px, lx_icon_w);
      ap_i32(&px, lx_icon_h);
      ap_open(&px, 'a', "y", &bytes);
      const uint8_t *data = lx_icon_argb;
      dbus.iter_append_fixed_array(&bytes, 'y', &data, lx_icon_w * lx_icon_h * 4);
      ap_close(&px, &bytes);
      ap_close(&arr, &px);
    }
    ap_close(&v, &arr);
    ap_close(out, &v);
    return 1;
  }
  if (!strcmp(name, "ToolTip")) {
    LxIter st, pix;
    ap_variant(out, "(sa(iiay)ss)", &v);
    ap_open(&v, 'r', NULL, &st);
    ap_str(&st, "");
    ap_open(&st, 'a', "(iiay)", &pix);
    ap_close(&st, &pix);
    ap_str(&st, lx_tray_title && *lx_tray_title ? lx_tray_title : lx_app_name);
    ap_str(&st, lx_tray_tooltip);
    ap_close(&v, &st);
    ap_close(out, &v);
    return 1;
  }
  if (!strcmp(name, "ItemIsMenu")) { ap_var_bool(out, lx_tray_has_menu && !lx_tray_clickable); return 1; }
  if (!strcmp(name, "Menu")) { ap_var_path(out, lx_tray_has_menu ? LX_MENU_PATH : "/"); return 1; }
  return 0;
}

// ---- 会话总线的消息处理 ----

// org.freedesktop.DBus.Properties：Get、GetAll；`names` 以 NULL 结尾
static void lx_serve_properties(DBusConnection *conn, DBusMessage *m, const char *iface, const char *const *names,
    int (*get)(LxIter *, const char *)) {
  const char *member = lx_member(m);
  LxIter in;
  if (!dbus.iter_init(m, &in)) { lx_reply_unknown(conn, m); return; }
  const char *want_iface = rd_str(&in);
  if (!strcmp(member, "Get")) {
    const char *name = rd_str(&in);
    LxIter out;
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (!ret) return;
    if (!want_iface || !name || strcmp(want_iface, iface) || !get(&out, name)) {
      dbus.message_unref(ret);
      lx_reply_error(conn, m, "org.freedesktop.DBus.Error.UnknownProperty", "unknown property");
      return;
    }
    lx_finish(conn, ret);
  } else if (!strcmp(member, "GetAll")) {
    LxIter out, dict, e;
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (!ret) return;
    ap_open(&out, 'a', "{sv}", &dict);
    if (want_iface && !strcmp(want_iface, iface)) {
      for (int i = 0; names[i]; ++i) {
        ap_open(&dict, 'e', NULL, &e);
        ap_str(&e, names[i]);
        get(&e, names[i]);
        ap_close(&dict, &e);
      }
    }
    ap_close(&out, &dict);
    lx_finish(conn, ret);
  } else {
    lx_reply_error(conn, m, "org.freedesktop.DBus.Error.PropertyReadOnly", "read only");
  }
}

static void lx_read_names(LxIter *in, const char **names, int *count, int cap) {
  *count = 0;
  if (rd_type(in) != 'a') return;
  LxIter arr;
  dbus.iter_recurse(in, &arr);
  while (rd_type(&arr) == 's' && *count < cap) names[(*count)++] = rd_str(&arr);
}

static void lx_dbusmenu_event(int id, const char *event) {
  if (!event || strcmp(event, "clicked")) return;
  SDL_LockMutex(lx_lock);
  LxMenuItem *item = lx_menu_find(id);
  char *moon = item && item->kind == 0 && item->enabled ? SDL_strdup(item->moon_id) : NULL;
  SDL_UnlockMutex(lx_lock);
  if (moon) host_post("tray_menu", moon);
  SDL_free(moon);
}

static void lx_serve_menu(DBusMessage *m) {
  const char *iface = lx_iface(m), *member = lx_member(m);
  if (!strcmp(iface, "org.freedesktop.DBus.Properties")) {
    lx_reply_error(lx_session, m, "org.freedesktop.DBus.Error.UnknownProperty", "unknown property");
    return;
  }
  if (strcmp(iface, "com.canonical.dbusmenu")) { lx_reply_unknown(lx_session, m); return; }
  LxIter in, out;
  dbus.iter_init(m, &in);
  if (!strcmp(member, "GetLayout")) {
    int parent = rd_int(&in, 0), depth = rd_int(&in, -1);
    const char *names[32];
    int count = 0;
    lx_read_names(&in, names, &count, 32);
    SDL_LockMutex(lx_lock);
    LxMenuItem *item = lx_menu_find(parent);
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (ret && item) {
      ap_u32(&out, lx_menu_revision);
      lx_menu_layout(&out, item, parent == 0, depth, names, count);
      SDL_UnlockMutex(lx_lock);
      lx_finish(lx_session, ret);
    } else {
      SDL_UnlockMutex(lx_lock);
      if (ret) dbus.message_unref(ret);
      lx_reply_error(lx_session, m, "org.freedesktop.DBus.Error.InvalidArgs", "no such menu item");
    }
  } else if (!strcmp(member, "GetGroupProperties")) {
    int ids[256], nids = 0;
    if (rd_type(&in) == 'a') {
      LxIter arr;
      dbus.iter_recurse(&in, &arr);
      while (rd_type(&arr) == 'i' && nids < 256) ids[nids++] = rd_int(&arr, 0);
    }
    dbus.iter_next(&in);
    const char *names[32];
    int count = 0;
    lx_read_names(&in, names, &count, 32);
    LxIter arr, st;
    SDL_LockMutex(lx_lock);
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (ret) {
      ap_open(&out, 'a', "(ia{sv})", &arr);
      int total = nids ? nids : lx_menu_count;
      for (int i = 0; i < total; ++i) {
        LxMenuItem *item = lx_menu_find(nids ? ids[i] : i);
        if (!item) continue;
        ap_open(&arr, 'r', NULL, &st);
        ap_i32(&st, item->id);
        lx_menu_props(&st, item, item->id == 0, names, count);
        ap_close(&arr, &st);
      }
      ap_close(&out, &arr);
    }
    SDL_UnlockMutex(lx_lock);
    lx_finish(lx_session, ret);
  } else if (!strcmp(member, "GetProperty")) {
    int id = rd_int(&in, 0);
    const char *name = rd_str(&in);
    SDL_LockMutex(lx_lock);
    LxMenuItem *item = lx_menu_find(id);
    DBusMessage *ret = lx_begin_reply(m, &out);
    int ok = ret && item && name && lx_menu_prop_variant(&out, item, id == 0, name);
    SDL_UnlockMutex(lx_lock);
    if (ok) {
      lx_finish(lx_session, ret);
    } else {
      if (ret) dbus.message_unref(ret);
      lx_reply_error(lx_session, m, "org.freedesktop.DBus.Error.UnknownProperty", "no such property");
    }
  } else if (!strcmp(member, "Event")) {
    int id = rd_int(&in, 0);
    const char *event = rd_str(&in);
    lx_dbusmenu_event(id, event);
    lx_reply_empty(lx_session, m);
  } else if (!strcmp(member, "EventGroup")) {
    if (rd_type(&in) == 'a') {
      LxIter arr, st;
      dbus.iter_recurse(&in, &arr);
      while (rd_type(&arr) == 'r') {
        dbus.iter_recurse(&arr, &st);
        int id = rd_int(&st, 0);
        const char *event = rd_str(&st);
        lx_dbusmenu_event(id, event);
        dbus.iter_next(&arr);
      }
    }
    LxIter arr;
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (ret) { ap_open(&out, 'a', "i", &arr); ap_close(&out, &arr); }
    lx_finish(lx_session, ret);
  } else if (!strcmp(member, "AboutToShow")) {
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (ret) ap_bool(&out, 0);
    lx_finish(lx_session, ret);
  } else if (!strcmp(member, "AboutToShowGroup")) {
    LxIter a, b;
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (ret) { ap_open(&out, 'a', "i", &a); ap_close(&out, &a); ap_open(&out, 'a', "i", &b); ap_close(&out, &b); }
    lx_finish(lx_session, ret);
  } else {
    lx_reply_unknown(lx_session, m);
  }
}

static int lx_dbusmenu_prop(LxIter *out, const char *name) {
  if (!strcmp(name, "Version")) { ap_var_u32(out, 3); return 1; }
  if (!strcmp(name, "TextDirection")) { ap_var_str(out, "ltr"); return 1; }
  if (!strcmp(name, "Status")) { ap_var_str(out, "normal"); return 1; }
  if (!strcmp(name, "IconThemePath")) { LxIter v, a; ap_variant(out, "as", &v); ap_open(&v, 'a', "s", &a); ap_close(&v, &a); ap_close(out, &v); return 1; }
  return 0;
}

static int lx_sni_get(LxIter *out, const char *name) { return lx_sni_prop(out, name); }

static void lx_serve_item(DBusMessage *m) {
  const char *iface = lx_iface(m), *member = lx_member(m);
  if (!strcmp(iface, "org.freedesktop.DBus.Properties")) {
    SDL_LockMutex(lx_lock);
    lx_serve_properties(lx_session, m, "org.kde.StatusNotifierItem", lx_sni_props, lx_sni_get);
    SDL_UnlockMutex(lx_lock);
    return;
  }
  if (strcmp(iface, "org.kde.StatusNotifierItem")) { lx_reply_unknown(lx_session, m); return; }
  if (!strcmp(member, "Activate")) {
    if (lx_tray_clickable) host_post("tray_click", "left");
    lx_reply_empty(lx_session, m);
  } else if (!strcmp(member, "ContextMenu")) {
    // 没有菜单的托盘：右键交给应用的 `on_click`
    if (lx_tray_clickable && !lx_tray_has_menu) host_post("tray_click", "right");
    lx_reply_empty(lx_session, m);
  } else if (!strcmp(member, "SecondaryActivate") || !strcmp(member, "Scroll")) {
    lx_reply_empty(lx_session, m);
  } else {
    lx_reply_unknown(lx_session, m);
  }
}

static void lx_status_changed(LxIter *dict) {
  if (rd_type(dict) != 'a') return;
  LxIter arr;
  dbus.iter_recurse(dict, &arr);
  while (rd_type(&arr) == 'e') {
    LxIter e, v;
    dbus.iter_recurse(&arr, &e);
    const char *key = rd_str(&e);
    if (key && rd_type(&e) == 'v' && (!strcmp(key, "IsEnabled") || !strcmp(key, "ScreenReaderEnabled"))) {
      dbus.iter_recurse(&e, &v);
      if (rd_type(&v) == 'b') {
        lx_bool b = 0;
        dbus.iter_get_basic(&v, &b);
        // 两项里任何一项为真都算开：保守起见只在 IsEnabled 变化时关闭
        if (!strcmp(key, "IsEnabled") || b) SDL_SetAtomicInt(&lx_a11y_enabled, b ? 1 : 0);
      }
    }
    dbus.iter_next(&arr);
  }
}

static void lx_read_a11y_status(void) {
  if (!lx_session || !dbus.bus_name_has_owner(lx_session, "org.a11y.Bus", NULL)) return;
  static const char *const names[] = { "IsEnabled", "ScreenReaderEnabled" };
  int enabled = 0;
  for (int i = 0; i < 2; ++i) {
    DBusMessage *call = dbus.message_new_method_call("org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Get");
    if (!call) continue;
    LxIter it;
    dbus.iter_init_append(call, &it);
    ap_str(&it, "org.a11y.Status");
    ap_str(&it, names[i]);
    DBusMessage *reply = lx_call(lx_session, call, 500);
    dbus.message_unref(call);
    if (!reply) continue;
    LxIter out, v;
    if (dbus.iter_init(reply, &out) && rd_type(&out) == 'v') {
      dbus.iter_recurse(&out, &v);
      if (rd_type(&v) == 'b') { lx_bool b = 0; dbus.iter_get_basic(&v, &b); if (b) enabled = 1; }
    }
    dbus.message_unref(reply);
  }
  SDL_SetAtomicInt(&lx_a11y_enabled, enabled);
}

static void lx_handle_session(DBusMessage *m) {
  int type = dbus.message_get_type(m);
  const char *path = dbus.message_get_path(m);
  if (type == LX_METHOD_CALL) {
    if (path && !strcmp(path, LX_ICON_PATH)) lx_serve_item(m);
    else if (path && !strcmp(path, LX_MENU_PATH)) {
      const char *iface = lx_iface(m);
      if (!strcmp(iface, "org.freedesktop.DBus.Properties")) {
        SDL_LockMutex(lx_lock);
        static const char *const menu_props[] = { "Version", "TextDirection", "Status", "IconThemePath", NULL };
        lx_serve_properties(lx_session, m, "com.canonical.dbusmenu", menu_props, lx_dbusmenu_prop);
        SDL_UnlockMutex(lx_lock);
      } else {
        lx_serve_menu(m);
      }
    } else {
      lx_reply_unknown(lx_session, m);
    }
    return;
  }
  if (type == LX_METHOD_RETURN) {
    // Notify 的应答：记下通知服务给的编号，点击时靠它找回通知
    uint32_t serial = dbus.message_get_reply_serial(m);
    LxIter it;
    if (dbus.iter_init(m, &it) && rd_type(&it) == 'u') {
      uint32_t id = 0;
      dbus.iter_get_basic(&it, &id);
      SDL_LockMutex(lx_lock);
      for (LxNote *e = lx_notes; e; e = e->next) {
        if (e->serial == serial) { e->server_id = id; e->serial = 0; break; }
      }
      SDL_UnlockMutex(lx_lock);
    }
    return;
  }
  if (type != LX_SIGNAL) return;
  const char *iface = lx_iface(m), *member = lx_member(m);
  LxIter it;
  if (!strcmp(iface, "org.freedesktop.Notifications")) {
    if (!dbus.iter_init(m, &it)) return;
    uint32_t id = (uint32_t)rd_int(&it, 0);
    if (!strcmp(member, "ActionInvoked")) {
      char *moon = NULL;
      SDL_LockMutex(lx_lock);
      for (LxNote *e = lx_notes; e; e = e->next) {
        if (e->server_id == id) { moon = SDL_strdup(e->moon_id); break; }
      }
      SDL_UnlockMutex(lx_lock);
      if (moon) host_post("notification", moon);
      SDL_free(moon);
    } else if (!strcmp(member, "NotificationClosed")) {
      SDL_LockMutex(lx_lock);
      LxNote **link = &lx_notes;
      while (*link) {
        if ((*link)->server_id == id) {
          LxNote *gone = *link;
          *link = gone->next;
          SDL_free(gone->moon_id);
          SDL_free(gone);
          break;
        }
        link = &(*link)->next;
      }
      SDL_UnlockMutex(lx_lock);
    }
  } else if (!strcmp(iface, "org.freedesktop.portal.Settings") && !strcmp(member, "SettingChanged")) {
    if (!dbus.iter_init(m, &it)) return;
    const char *ns = rd_str(&it), *key = rd_str(&it);
    (void)ns;
    if (key && !strcmp(key, "enable-animations")) host_post("reduce_motion", "");
    else if (key && !strcmp(key, "overlay-scrolling")) host_post("scrollers", "");
    else if (key && !strcmp(key, "text-scaling-factor")) host_post("text_scale", "");
  } else if (!strcmp(iface, "org.freedesktop.DBus.Properties") && !strcmp(member, "PropertiesChanged") && path &&
      !strcmp(path, "/org/a11y/bus")) {
    if (!dbus.iter_init(m, &it)) return;
    const char *changed_iface = rd_str(&it);
    if (changed_iface && !strcmp(changed_iface, "org.a11y.Status")) lx_status_changed(&it);
  } else if (!strcmp(iface, "org.freedesktop.DBus") && !strcmp(member, "NameOwnerChanged")) {
    if (!dbus.iter_init(m, &it)) return;
    const char *name = rd_str(&it), *old_owner = rd_str(&it), *new_owner = rd_str(&it);
    (void)old_owner;
    if (!name || !new_owner || !*new_owner) return;
    if (!strcmp(name, "org.kde.StatusNotifierWatcher")) { lx_sni_registered = 0; lx_sni_register(); }
    else if (!strcmp(name, "org.a11y.Bus")) lx_read_a11y_status();
  }
}

static void lx_session_ready(void) {
  const char *name = dbus.bus_get_unique_name(lx_session);
  (void)name;
  lx_add_match(lx_session, "type='signal',interface='org.freedesktop.Notifications'");
  lx_add_match(lx_session, "type='signal',interface='org.freedesktop.portal.Settings',member='SettingChanged'");
  lx_add_match(lx_session, "type='signal',sender='org.a11y.Bus',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'");
  lx_add_match(lx_session, "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus',member='NameOwnerChanged'");
  lx_read_a11y_status();
}
