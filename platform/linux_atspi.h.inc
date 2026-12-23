// Linux：读屏（AT-SPI2）。辅助技术要求时（org.a11y.Status 的 IsEnabled 或 ScreenReaderEnabled）才连无障碍
// 总线，把应用注册给 AT-SPI 注册表（org.a11y.atspi.Socket.Embed），之后辅助技术按对象路径向我们查询：
//
//   /org/a11y/atspi/accessible/root       应用（Application）
//   /org/a11y/atspi/accessible/n<窗口>_<节点>   窗口里的节点（节点 0 是窗口本身，角色 Frame）
//
// 对象在 `ax_lock` 保护的节点表（`sdl_host.h.inc`）里；查询在 D-Bus 线程回答，动作投递成宿主事件，
// 由主线程在 `App::update` 里执行。事件（焦点、状态、名字、值、子节点、窗口激活、公告）在树更新到达时
// 由主线程发出。

#define LX_AT_ROOT "/org/a11y/atspi/accessible/root"
#define LX_AT_NULL "/org/a11y/atspi/null"

static char lx_atspi_name[64];      // 无障碍总线上的唯一名
static char lx_desktop_name[128] = ":1.0";
static char lx_desktop_path[128] = "/org/a11y/atspi/accessible/root";

static void lx_at_path(char *buf, size_t n, int window, uint64_t node) {
  SDL_snprintf(buf, n, "/org/a11y/atspi/accessible/n%d_%llu", window, (unsigned long long)node);
}

// 1 应用根，2 窗口里的节点，0 不认识
static int lx_at_parse(const char *path, int *window, uint64_t *node) {
  if (!path) return 0;
  if (!strcmp(path, LX_AT_ROOT)) return 1;
  const char *prefix = "/org/a11y/atspi/accessible/n";
  if (strncmp(path, prefix, strlen(prefix))) return 0;
  const char *p = path + strlen(prefix);
  int win = 0;
  if (*p < '0' || *p > '9') return 0;
  while (*p >= '0' && *p <= '9') win = win * 10 + (*p++ - '0');
  if (*p++ != '_') return 0;
  if (*p < '0' || *p > '9') return 0;
  *window = win;
  *node = parse_u64(p);
  return 2;
}

static void lx_ref(LxIter *out, const char *path) {
  LxIter s;
  ap_open(out, 'r', NULL, &s);
  ap_str(&s, path && strcmp(path, LX_AT_NULL) ? lx_atspi_name : "");
  ap_path(&s, path ? path : LX_AT_NULL);
  ap_close(out, &s);
}

typedef struct { int atspi_role; const char *name; } LxRoleInfo;

static LxRoleInfo lx_role_info(AxRole role) {
  switch (role) {
    case AXR_WINDOW: return (LxRoleInfo){23, "frame"};
    case AXR_BUTTON: return (LxRoleInfo){43, "push button"};
    case AXR_CHECKBOX: return (LxRoleInfo){7, "check box"};
    case AXR_SWITCH: return (LxRoleInfo){62, "toggle button"};
    case AXR_RADIO: return (LxRoleInfo){44, "radio button"};
    case AXR_SLIDER: return (LxRoleInfo){51, "slider"};
    case AXR_PROGRESS: return (LxRoleInfo){42, "progress bar"};
    case AXR_SPIN: return (LxRoleInfo){52, "spin button"};
    case AXR_ENTRY: case AXR_SEARCH: return (LxRoleInfo){79, "entry"};
    case AXR_PASSWORD: return (LxRoleInfo){40, "password text"};
    case AXR_TEXTAREA: return (LxRoleInfo){61, "text"};
    case AXR_LINK: return (LxRoleInfo){88, "link"};
    case AXR_HEADING: return (LxRoleInfo){83, "heading"};
    case AXR_IMAGE: return (LxRoleInfo){27, "image"};
    case AXR_LABEL: return (LxRoleInfo){29, "label"};
    case AXR_PARAGRAPH: return (LxRoleInfo){73, "paragraph"};
    case AXR_LIST: case AXR_LISTBOX: return (LxRoleInfo){31, "list"};
    case AXR_LISTITEM: return (LxRoleInfo){32, "list item"};
    case AXR_COMBOBOX: return (LxRoleInfo){11, "combo box"};
    case AXR_MENU: return (LxRoleInfo){33, "menu"};
    case AXR_MENUBAR: return (LxRoleInfo){34, "menu bar"};
    case AXR_MENUITEM: return (LxRoleInfo){35, "menu item"};
    case AXR_MENUCHECK: return (LxRoleInfo){8, "check menu item"};
    case AXR_MENURADIO: return (LxRoleInfo){45, "radio menu item"};
    case AXR_TABLE: return (LxRoleInfo){55, "table"};
    case AXR_ROW: return (LxRoleInfo){90, "table row"};
    case AXR_CELL: return (LxRoleInfo){56, "table cell"};
    case AXR_COLUMNHEADER: return (LxRoleInfo){10, "column header"};
    case AXR_ROWHEADER: return (LxRoleInfo){47, "row header"};
    case AXR_TREE: return (LxRoleInfo){65, "tree"};
    case AXR_TREEITEM: return (LxRoleInfo){91, "tree item"};
    case AXR_TABLIST: return (LxRoleInfo){38, "page tab list"};
    case AXR_TAB: return (LxRoleInfo){37, "page tab"};
    case AXR_SCROLLPANE: return (LxRoleInfo){49, "scroll pane"};
    case AXR_SCROLLBAR: return (LxRoleInfo){48, "scroll bar"};
    case AXR_SPLITTER: return (LxRoleInfo){53, "split pane"};
    case AXR_TOOLBAR: return (LxRoleInfo){63, "tool bar"};
    case AXR_TOOLTIP: return (LxRoleInfo){64, "tool tip"};
    case AXR_DIALOG: case AXR_ALERTDIALOG: return (LxRoleInfo){16, "dialog"};
    case AXR_ALERT: return (LxRoleInfo){2, "alert"};
    case AXR_STATUS: return (LxRoleInfo){54, "status bar"};
    default: return (LxRoleInfo){39, "panel"};
  }
}

// 窗口的节点或应用根的上下文（D-Bus 线程里设置，回答属性查询时用）
static AxWindow *lx_cw;
static AxNode *lx_cn;

typedef struct { const char *name; const char *desc; int code; } LxAction;

static int lx_actions(const AxNode *n, LxAction *out) {
  int k = 0;
  if (n->actions & AX_PRESS) out[k++] = (LxAction){"click", "Activate the control", 0};
  if (n->actions & AX_EXPAND) out[k++] = (LxAction){"expand", "Expand", 9};
  if (n->actions & AX_COLLAPSE) out[k++] = (LxAction){"collapse", "Collapse", 10};
  if (n->actions & AX_SHOW_MENU) out[k++] = (LxAction){"menu", "Show the context menu", 6};
  if (n->actions & AX_DISMISS) out[k++] = (LxAction){"dismiss", "Dismiss", 7};
  if (n->actions & AX_INCREMENT) out[k++] = (LxAction){"increment", "Increase the value", 2};
  if (n->actions & AX_DECREMENT) out[k++] = (LxAction){"decrement", "Decrease the value", 3};
  return k;
}

static int lx_window_count(void) {
  int n = 0;
  for (AxWindow *w = ax_windows; w; w = w->next) if (w->have_tree) ++n;
  return n;
}

static AxWindow *lx_nth_window(int index) {
  int i = 0;
  for (AxWindow *w = ax_windows; w; w = w->next) {
    if (!w->have_tree) continue;
    if (i++ == index) return w;
  }
  return NULL;
}

static void lx_extents(AxWindow *w, const AxNode *n, int coord, int *x, int *y, int *width, int *height) {
  ax_screen_rect(w, n, x, y, width, height);
  if (coord == 1 || coord == 2) {    // 窗口坐标、父坐标：这里都按窗口原点算
    *x -= w->ox;
    *y -= w->oy;
  }
}

static void lx_ref_node(LxIter *out, AxWindow *w, const AxNode *n) {
  char path[96];
  lx_at_path(path, sizeof(path), w->id, n->id);
  lx_ref(out, path);
}

static void lx_ref_parent(LxIter *out, AxWindow *w, const AxNode *n) {
  if (n->parent == n->id) { lx_ref(out, LX_AT_ROOT); return; }
  AxNode *p = ax_get(w, n->parent);
  if (p) lx_ref_node(out, w, p); else lx_ref(out, LX_AT_NULL);
}

static int lx_index_in_parent(AxWindow *w, const AxNode *n) {
  if (n->parent == n->id) {
    int i = 0;
    for (AxWindow *o = ax_windows; o; o = o->next) {
      if (!o->have_tree) continue;
      if (o == w) return i;
      ++i;
    }
    return -1;
  }
  AxNode *p = ax_get(w, n->parent);
  if (!p) return -1;
  int idx = 0;
  for (int i = 0; i < p->nchildren; ++i) {
    AxNode *c = ax_get(w, p->children[i]);
    if (!c || c->hidden) continue;
    if (c->id == n->id) return idx;
    ++idx;
  }
  return -1;
}

// 状态位：两个 uint32
static void lx_state_bits(AxWindow *w, const AxNode *n, uint32_t bits[2]) {
  bits[0] = bits[1] = 0;
  #define LX_SET(b) bits[(b) / 32] |= 1u << ((b) % 32)
  if (n->role == AXR_WINDOW) {
    LX_SET(1);   // ACTIVE（简化：窗口存在即活动，焦点变化另发事件）
    LX_SET(21);  // RESIZABLE
  }
  if (!n->disabled) { LX_SET(8); LX_SET(24); }   // ENABLED SENSITIVE
  if (!n->hidden) { LX_SET(25); LX_SET(30); }    // SHOWING VISIBLE
  LX_SET(19);                                     // OPAQUE
  if (n->actions & AX_FOCUS) LX_SET(11);          // FOCUSABLE
  if (w->focus == n->id && n->role != AXR_WINDOW) LX_SET(12);   // FOCUSED
  if (n->toggled >= 0) { LX_SET(41); if (n->toggled == 1) LX_SET(4); if (n->toggled == 2) LX_SET(32); }
  if (n->selected >= 0) LX_SET(22);                 // SELECTABLE
  if (n->selected == 1) LX_SET(23);                 // SELECTED
  if (n->multi) LX_SET(18);                         // MULTISELECTABLE
  if (n->invalid) LX_SET(36);                       // INVALID_ENTRY
  if (n->popup) LX_SET(42);                         // HAS_POPUP
  if (n->expanded >= 0) { LX_SET(9); LX_SET(n->expanded ? 10 : 5); }
  if (n->required) LX_SET(33);
  if (n->readonly) LX_SET(43);
  if (ax_is_editable_role(n->role) && !n->readonly) LX_SET(7);
  if (n->role == AXR_TEXTAREA) LX_SET(17); else if (ax_is_editable_role(n->role)) LX_SET(26);
  if (n->busy) LX_SET(3);
  if (n->modal) LX_SET(16);
  if (n->role == AXR_SLIDER || n->role == AXR_SCROLLBAR || n->role == AXR_PROGRESS || n->role == AXR_SPLITTER ||
      n->role == AXR_TABLIST || n->role == AXR_TOOLBAR) LX_SET(n->vertical ? 29 : 14);
  if (n->help) LX_SET(13);
  #undef LX_SET
}

// ---- 属性 ----

static const char *const lx_acc_props[] = { "Name", "Description", "Parent", "ChildCount", "Locale", "AccessibleId", "HelpText", NULL };
static const char *const lx_app_props[] = { "ToolkitName", "Version", "AtspiVersion", "Id", NULL };
static const char *const lx_action_props[] = { "NActions", NULL };
static const char *const lx_value_props[] = { "MinimumValue", "MaximumValue", "MinimumIncrement", "CurrentValue", "Text", NULL };
static const char *const lx_text_props[] = { "CharacterCount", "CaretOffset", NULL };

static int lx_acc_get(LxIter *out, const char *name) {
  LxIter v;
  if (!strcmp(name, "Name")) {
    ap_var_str(out, lx_cn ? (lx_cn->role == AXR_WINDOW && lx_cw->title ? lx_cw->title : ax_node_name(lx_cn)) : lx_app_name);
    return 1;
  }
  if (!strcmp(name, "Description")) {
    char *text = lx_cn ? ax_description(lx_cw, lx_cn) : NULL;
    // 应用给的状态描述按对照表放对象属性 `valuetext`；不带数值的控件再接到说明后面，读屏才会念到
    if (lx_cn && !ax_is_value_role(lx_cn->role, lx_cn)) ax_append(&text, lx_cn->state_desc);
    ap_var_str(out, text);
    SDL_free(text);
    return 1;
  }
  if (!strcmp(name, "HelpText")) { ap_var_str(out, lx_cn && lx_cn->help ? lx_cn->help : ""); return 1; }
  if (!strcmp(name, "Locale")) { ap_var_str(out, ""); return 1; }
  if (!strcmp(name, "AccessibleId")) {
    char id[64];
    if (lx_cn) SDL_snprintf(id, sizeof(id), "moonbow-%llu", (unsigned long long)lx_cn->id); else id[0] = 0;
    ap_var_str(out, id);
    return 1;
  }
  if (!strcmp(name, "ChildCount")) {
    ap_var_i32(out, lx_cn ? ax_visible_children(lx_cw, lx_cn, NULL, 0) : lx_window_count());
    return 1;
  }
  if (!strcmp(name, "Parent")) {
    ap_variant(out, "(so)", &v);
    if (!lx_cn) { LxIter s; ap_open(&v, 'r', NULL, &s); ap_str(&s, lx_desktop_name); ap_path(&s, lx_desktop_path); ap_close(&v, &s); }
    else lx_ref_parent(&v, lx_cw, lx_cn);
    ap_close(out, &v);
    return 1;
  }
  return 0;
}

static int lx_app_get(LxIter *out, const char *name) {
  if (!strcmp(name, "ToolkitName")) { ap_var_str(out, "Moonbow"); return 1; }
  if (!strcmp(name, "Version")) { ap_var_str(out, "0.9"); return 1; }
  if (!strcmp(name, "AtspiVersion")) { ap_var_str(out, "2.1"); return 1; }
  if (!strcmp(name, "Id")) { ap_var_i32(out, -1); return 1; }
  return 0;
}

static int lx_action_get(LxIter *out, const char *name) {
  if (!strcmp(name, "NActions")) { LxAction list[8]; ap_var_i32(out, lx_cn ? lx_actions(lx_cn, list) : 0); return 1; }
  return 0;
}

static int lx_value_get(LxIter *out, const char *name) {
  if (!lx_cn) return 0;
  if (!strcmp(name, "MinimumValue")) { ap_var_dbl(out, lx_cn->has_min ? lx_cn->nmin : 0); return 1; }
  if (!strcmp(name, "MaximumValue")) { ap_var_dbl(out, lx_cn->has_max ? lx_cn->nmax : 100); return 1; }
  if (!strcmp(name, "MinimumIncrement")) { ap_var_dbl(out, lx_cn->has_step ? lx_cn->nstep : 0); return 1; }
  if (!strcmp(name, "CurrentValue")) { ap_var_dbl(out, lx_cn->nv); return 1; }
  if (!strcmp(name, "Text")) { char text[64]; SDL_snprintf(text, sizeof(text), "%g", lx_cn->nv); ap_var_str(out, lx_cn->value ? lx_cn->value : text); return 1; }
  return 0;
}

static int lx_text_get(LxIter *out, const char *name) {
  if (!lx_cn) return 0;
  if (!strcmp(name, "CharacterCount")) { ap_var_i32(out, ax_utf8_length(ax_node_text(lx_cn))); return 1; }
  if (!strcmp(name, "CaretOffset")) { ap_var_i32(out, ax_utf8_length(ax_node_text(lx_cn))); return 1; }
  return 0;
}

// ---- 方法 ----

// 第 `index` 个可见子节点，没有时 NULL
static AxNode *lx_child_at(int index) {
  int n = ax_visible_children(lx_cw, lx_cn, NULL, 0);
  if (index < 0 || index >= n) return NULL;
  uint64_t *ids = SDL_malloc((size_t)n * sizeof(uint64_t));
  if (!ids) return NULL;
  ax_visible_children(lx_cw, lx_cn, ids, n);
  AxNode *c = ax_get(lx_cw, ids[index]);
  SDL_free(ids);
  return c;
}

static void lx_attribute(LxIter *arr, const char *key, const char *value) {
  if (!value) return;
  LxIter e;
  ap_open(arr, 'e', NULL, &e);
  ap_str(&e, key);
  ap_str(&e, value);
  ap_close(arr, &e);
}

static void lx_attribute_int(LxIter *arr, const char *key, int value) {
  char text[16];
  SDL_snprintf(text, sizeof(text), "%d", value);
  lx_attribute(arr, key, text);
}

// 对象属性用 ARIA 在 AT-SPI 上的约定（Orca 读这些名字）。`posinset`、行列号从 1 数起
static void lx_attributes(LxIter *arr) {
  lx_attribute(arr, "toolkit", "Moonbow");
  if (!lx_cn) return;
  const AxNode *n = lx_cn;
  lx_attribute(arr, "current", n->current);
  lx_attribute(arr, "haspopup", n->popup);
  lx_attribute(arr, "invalid", n->invalid);
  lx_attribute(arr, "sort", n->sort);
  lx_attribute(arr, "valuetext", n->state_desc);
  if (n->level > 0) lx_attribute_int(arr, "level", n->level);
  if (n->position > 0) lx_attribute_int(arr, "posinset", n->position);
  if (n->size > 0) lx_attribute_int(arr, "setsize", n->size);
  if (n->role == AXR_TABLE) {
    int rows, cols;
    ax_table_size(lx_cw, n, &rows, &cols);
    lx_attribute_int(arr, "rowcount", rows);
    lx_attribute_int(arr, "colcount", cols);
  }
  if (n->role == AXR_ROW && n->row >= 0) lx_attribute_int(arr, "rowindex", n->row + 1);
  if (ax_cell_table(lx_cw, n)) {
    lx_attribute_int(arr, "rowindex", ax_cell_row(lx_cw, n) + 1);
    lx_attribute_int(arr, "colindex", n->col + 1);
    if (n->rspan > 1) lx_attribute_int(arr, "rowspan", n->rspan);
    if (n->cspan > 1) lx_attribute_int(arr, "colspan", n->cspan);
  }
}

// 一条关系：指向 `ids` 里还在的节点，一个都没有就不列
static void lx_relation(LxIter *arr, uint32_t type, const uint64_t *ids, int count) {
  int present = 0;
  for (int i = 0; i < count; ++i) if (ax_get(lx_cw, ids[i])) ++present;
  if (!present) return;
  LxIter entry, targets;
  ap_open(arr, 'r', NULL, &entry);
  ap_u32(&entry, type);
  ap_open(&entry, 'a', "(so)", &targets);
  for (int i = 0; i < count; ++i) {
    AxNode *target = ax_get(lx_cw, ids[i]);
    if (target) lx_ref_node(&targets, lx_cw, target);
  }
  ap_close(&entry, &targets);
  ap_close(arr, &entry);
}

// 反向关系 `LABEL_FOR`：名字取自本节点的那些节点
static void lx_relation_label_for(LxIter *arr) {
  uint64_t *ids = NULL;
  int count = 0, cap = 0;
  for (int b = 0; b < AX_BUCKETS; ++b) {
    for (AxNode *n = lx_cw->buckets[b]; n; n = n->next) {
      for (int i = 0; i < n->nlabels; ++i) {
        if (n->labels[i] != lx_cn->id) continue;
        if (count == cap) {
          cap = cap ? cap * 2 : 4;
          uint64_t *grown = SDL_realloc(ids, (size_t)cap * sizeof(uint64_t));
          if (!grown) { SDL_free(ids); return; }
          ids = grown;
        }
        ids[count++] = n->id;
        break;
      }
    }
  }
  lx_relation(arr, 1, ids, count);
  SDL_free(ids);
}

static void lx_serve_accessible(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter in, out, arr;
  dbus.iter_init(m, &in);
  DBusMessage *ret = NULL;
  if (!strcmp(member, "GetRole")) {
    ret = lx_begin_reply(m, &out);
    ap_u32(&out, lx_cn ? (uint32_t)lx_role_info(lx_cn->role).atspi_role : 75);
  } else if (!strcmp(member, "GetRoleName") || !strcmp(member, "GetLocalizedRoleName")) {
    ret = lx_begin_reply(m, &out);
    ap_str(&out, lx_cn ? lx_role_info(lx_cn->role).name : "application");
  } else if (!strcmp(member, "GetState")) {
    uint32_t bits[2] = {0, 0};
    if (lx_cn) lx_state_bits(lx_cw, lx_cn, bits); else { bits[0] = (1u << 8) | (1u << 24) | (1u << 25) | (1u << 30); }
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "u", &arr);
    ap_u32(&arr, bits[0]);
    ap_u32(&arr, bits[1]);
    ap_close(&out, &arr);
  } else if (!strcmp(member, "GetAttributes")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "{ss}", &arr);
    lx_attributes(&arr);
    ap_close(&out, &arr);
  } else if (!strcmp(member, "GetApplication")) {
    ret = lx_begin_reply(m, &out);
    lx_ref(&out, LX_AT_ROOT);
  } else if (!strcmp(member, "GetInterfaces")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "s", &arr);
    ap_str(&arr, "org.a11y.atspi.Accessible");
    if (!lx_cn) ap_str(&arr, "org.a11y.atspi.Application");
    if (lx_cn) {
      LxAction list[8];
      ap_str(&arr, "org.a11y.atspi.Component");
      if (lx_actions(lx_cn, list)) ap_str(&arr, "org.a11y.atspi.Action");
      if (ax_is_value_role(lx_cn->role, lx_cn)) ap_str(&arr, "org.a11y.atspi.Value");
      if (ax_is_text_role(lx_cn->role)) ap_str(&arr, "org.a11y.atspi.Text");
      if (ax_is_editable_role(lx_cn->role) && !lx_cn->readonly) ap_str(&arr, "org.a11y.atspi.EditableText");
      if (ax_is_selection_container(lx_cw, lx_cn)) ap_str(&arr, "org.a11y.atspi.Selection");
      if (lx_cn->role == AXR_TABLE) ap_str(&arr, "org.a11y.atspi.Table");
      if (ax_cell_table(lx_cw, lx_cn)) ap_str(&arr, "org.a11y.atspi.TableCell");
    }
    ap_close(&out, &arr);
  } else if (!strcmp(member, "GetChildren")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "(so)", &arr);
    if (lx_cn) {
      int n = ax_visible_children(lx_cw, lx_cn, NULL, 0);
      uint64_t *ids = SDL_malloc((size_t)(n ? n : 1) * sizeof(uint64_t));
      if (ids) {
        ax_visible_children(lx_cw, lx_cn, ids, n);
        for (int i = 0; i < n; ++i) { AxNode *c = ax_get(lx_cw, ids[i]); if (c) lx_ref_node(&arr, lx_cw, c); }
        SDL_free(ids);
      }
    } else {
      for (AxWindow *w = ax_windows; w; w = w->next) {
        AxNode *r = w->have_tree ? ax_get(w, 0) : NULL;
        if (r) lx_ref_node(&arr, w, r);
      }
    }
    ap_close(&out, &arr);
  } else if (!strcmp(member, "GetChildAtIndex")) {
    int index = rd_int(&in, -1);
    ret = lx_begin_reply(m, &out);
    if (lx_cn) {
      AxNode *c = lx_child_at(index);
      if (c) lx_ref_node(&out, lx_cw, c); else lx_ref(&out, LX_AT_NULL);
    } else {
      AxWindow *w = lx_nth_window(index);
      AxNode *r = w ? ax_get(w, 0) : NULL;
      if (r) lx_ref_node(&out, w, r); else lx_ref(&out, LX_AT_NULL);
    }
  } else if (!strcmp(member, "GetIndexInParent")) {
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, lx_cn ? lx_index_in_parent(lx_cw, lx_cn) : 0);
  } else if (!strcmp(member, "GetRelationSet")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "(ua(so))", &arr);
    if (lx_cn) {
      lx_relation_label_for(&arr);                                  // LABEL_FOR
      lx_relation(&arr, 2, lx_cn->labels, lx_cn->nlabels);          // LABELLED_BY
      lx_relation(&arr, 3, lx_cn->controls, lx_cn->ncontrols);      // CONTROLLER_FOR
      lx_relation(&arr, 18, lx_cn->described, lx_cn->ndescribed);   // DESCRIBED_BY
      if (lx_cn->invalid) lx_relation(&arr, 21, lx_cn->described, lx_cn->ndescribed);   // ERROR_MESSAGE
    }
    ap_close(&out, &arr);
  } else {
    lx_reply_unknown(conn, m);
    return;
  }
  lx_finish(conn, ret);
}

static void lx_serve_component(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter in, out, s;
  dbus.iter_init(m, &in);
  DBusMessage *ret = NULL;
  int x = 0, y = 0, wd = 0, ht = 0;
  if (!strcmp(member, "GetExtents")) {
    int coord = rd_int(&in, 0);
    if (lx_cn) lx_extents(lx_cw, lx_cn, coord, &x, &y, &wd, &ht);
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'r', NULL, &s);
    ap_i32(&s, x); ap_i32(&s, y); ap_i32(&s, wd); ap_i32(&s, ht);
    ap_close(&out, &s);
  } else if (!strcmp(member, "GetPosition")) {
    int coord = rd_int(&in, 0);
    if (lx_cn) lx_extents(lx_cw, lx_cn, coord, &x, &y, &wd, &ht);
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, x);
    ap_i32(&out, y);
  } else if (!strcmp(member, "GetSize")) {
    if (lx_cn) lx_extents(lx_cw, lx_cn, 0, &x, &y, &wd, &ht);
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, wd);
    ap_i32(&out, ht);
  } else if (!strcmp(member, "Contains")) {
    int px = rd_int(&in, 0), py = rd_int(&in, 0), coord = rd_int(&in, 0);
    if (lx_cn) lx_extents(lx_cw, lx_cn, coord, &x, &y, &wd, &ht);
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, lx_cn && px >= x && py >= y && px < x + wd && py < y + ht);
  } else if (!strcmp(member, "GetAccessibleAtPoint")) {
    int px = rd_int(&in, 0), py = rd_int(&in, 0), coord = rd_int(&in, 0);
    if (coord != 0 && lx_cw) { px += lx_cw->ox; py += lx_cw->oy; }
    AxNode *hit = lx_cn ? ax_hit(lx_cw, lx_cn, px, py) : NULL;
    ret = lx_begin_reply(m, &out);
    if (hit) lx_ref_node(&out, lx_cw, hit); else lx_ref(&out, LX_AT_NULL);
  } else if (!strcmp(member, "GrabFocus")) {
    int ok = lx_cn && (lx_cn->actions & AX_FOCUS);
    if (ok) ax_post_action(lx_cw->id, lx_cn->id, 1, 0, NULL);
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, ok);
  } else if (!strcmp(member, "GetLayer")) {
    ret = lx_begin_reply(m, &out);
    ap_u32(&out, lx_cn && lx_cn->role == AXR_WINDOW ? 7 : 3);
  } else if (!strcmp(member, "GetMDIZOrder")) {
    ret = lx_begin_reply(m, &out);
    ap_i16(&out, 0);
  } else if (!strcmp(member, "GetAlpha")) {
    ret = lx_begin_reply(m, &out);
    ap_dbl(&out, 1.0);
  } else if (!strcmp(member, "ScrollTo") || !strcmp(member, "ScrollToPoint")) {
    int ok = lx_cn && (lx_cn->actions & AX_SCROLL_INTO_VIEW);
    if (ok) ax_post_action(lx_cw->id, lx_cn->id, 8, 0, NULL);
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, ok);
  } else if (!strcmp(member, "SetExtents") || !strcmp(member, "SetPosition") || !strcmp(member, "SetSize")) {
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, 0);
  } else {
    lx_reply_unknown(conn, m);
    return;
  }
  lx_finish(conn, ret);
}

static void lx_serve_action(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter in, out, arr, s;
  dbus.iter_init(m, &in);
  LxAction list[8];
  int n = lx_cn ? lx_actions(lx_cn, list) : 0;
  DBusMessage *ret = NULL;
  if (!strcmp(member, "GetActions")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "(sss)", &arr);
    for (int i = 0; i < n; ++i) {
      ap_open(&arr, 'r', NULL, &s);
      ap_str(&s, list[i].name); ap_str(&s, list[i].desc); ap_str(&s, "");
      ap_close(&arr, &s);
    }
    ap_close(&out, &arr);
  } else if (!strcmp(member, "DoAction")) {
    int i = rd_int(&in, -1);
    int ok = i >= 0 && i < n;
    if (ok) ax_post_action(lx_cw->id, lx_cn->id, list[i].code, 0, NULL);
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, ok);
  } else if (!strcmp(member, "GetName") || !strcmp(member, "GetLocalizedName")) {
    int i = rd_int(&in, -1);
    ret = lx_begin_reply(m, &out);
    ap_str(&out, i >= 0 && i < n ? list[i].name : "");
  } else if (!strcmp(member, "GetDescription")) {
    int i = rd_int(&in, -1);
    ret = lx_begin_reply(m, &out);
    ap_str(&out, i >= 0 && i < n ? list[i].desc : "");
  } else if (!strcmp(member, "GetKeyBinding")) {
    ret = lx_begin_reply(m, &out);
    ap_str(&out, "");
  } else {
    lx_reply_unknown(conn, m);
    return;
  }
  lx_finish(conn, ret);
}

static void lx_serve_text(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter in, out, arr;
  dbus.iter_init(m, &in);
  const char *text = lx_cn ? ax_node_text(lx_cn) : "";
  int count = ax_utf8_length(text);
  DBusMessage *ret = NULL;
  if (!strcmp(member, "GetText")) {
    int start = rd_int(&in, 0), end = rd_int(&in, -1);
    char *sub = ax_substring(text, start, end);
    ret = lx_begin_reply(m, &out);
    ap_str(&out, sub ? sub : "");
    SDL_free(sub);
  } else if (!strcmp(member, "GetCharacterAtOffset")) {
    int offset = rd_int(&in, 0);
    char *sub = offset >= 0 && offset < count ? ax_substring(text, offset, offset + 1) : NULL;
    int cp = 0;
    if (sub && *sub) {
      const unsigned char *p = (const unsigned char *)sub;
      cp = p[0] < 0x80 ? p[0] : p[0] < 0xE0 ? ((p[0] & 0x1F) << 6) | (p[1] & 0x3F)
          : p[0] < 0xF0 ? ((p[0] & 0x0F) << 12) | ((p[1] & 0x3F) << 6) | (p[2] & 0x3F)
          : ((p[0] & 0x07) << 18) | ((p[1] & 0x3F) << 12) | ((p[2] & 0x3F) << 6) | (p[3] & 0x3F);
    }
    SDL_free(sub);
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, cp);
  } else if (!strcmp(member, "GetNSelections")) {
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, 0);
  } else if (!strcmp(member, "GetSelection")) {
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, 0);
    ap_i32(&out, 0);
  } else if (!strcmp(member, "GetAttributes") || !strcmp(member, "GetAttributeRun")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "{ss}", &arr);
    ap_close(&out, &arr);
    ap_i32(&out, 0);
    ap_i32(&out, count);
  } else if (!strcmp(member, "GetDefaultAttributes")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "{ss}", &arr);
    ap_close(&out, &arr);
  } else if (!strcmp(member, "GetTextAtOffset") || !strcmp(member, "GetStringAtOffset") ||
      !strcmp(member, "GetTextBeforeOffset") || !strcmp(member, "GetTextAfterOffset")) {
    // 整段文字当成一个词、一行
    ret = lx_begin_reply(m, &out);
    ap_str(&out, text);
    ap_i32(&out, 0);
    ap_i32(&out, count);
  } else if (!strcmp(member, "GetOffsetAtPoint")) {
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, -1);
  } else if (!strcmp(member, "GetCharacterExtents") || !strcmp(member, "GetRangeExtents")) {
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, 0); ap_i32(&out, 0); ap_i32(&out, 0); ap_i32(&out, 0);
  } else if (!strcmp(member, "SetCaretOffset") || !strcmp(member, "AddSelection") || !strcmp(member, "RemoveSelection") ||
      !strcmp(member, "SetSelection") || !strcmp(member, "ScrollSubstringTo") || !strcmp(member, "ScrollSubstringToPoint")) {
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, 0);
  } else {
    lx_reply_unknown(conn, m);
    return;
  }
  lx_finish(conn, ret);
}

static void lx_serve_editable(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter in, out;
  dbus.iter_init(m, &in);
  if (!strcmp(member, "SetTextContents")) {
    const char *text = rd_str(&in);
    int ok = lx_cn && text && (lx_cn->actions & AX_SET_VALUE);
    if (ok) ax_post_action(lx_cw->id, lx_cn->id, 5, 0, text);
    DBusMessage *ret = lx_begin_reply(m, &out);
    ap_bool(&out, ok);
    lx_finish(conn, ret);
  } else if (!strcmp(member, "CopyText")) {
    lx_reply_empty(conn, m);
  } else if (!strcmp(member, "InsertText") || !strcmp(member, "CutText") || !strcmp(member, "DeleteText") ||
      !strcmp(member, "PasteText")) {
    DBusMessage *ret = lx_begin_reply(m, &out);
    ap_bool(&out, 0);
    lx_finish(conn, ret);
  } else {
    lx_reply_unknown(conn, m);
  }
}

// 数值的写入：`org.freedesktop.DBus.Properties.Set(Value, CurrentValue, d)`
static void lx_value_set(DBusConnection *conn, DBusMessage *m, LxIter *in) {
  const char *name = rd_str(in);
  int ok = 0;
  if (name && !strcmp(name, "CurrentValue") && rd_type(in) == 'v' && lx_cn) {
    LxIter v;
    dbus.iter_recurse(in, &v);
    double number = rd_dbl(&v, lx_cn->nv);
    if (lx_cn->actions & AX_SET_VALUE) {
      ax_post_action(lx_cw->id, lx_cn->id, 4, number, NULL);
      ok = 1;
    } else if (number > lx_cn->nv && (lx_cn->actions & AX_INCREMENT)) {
      ax_post_action(lx_cw->id, lx_cn->id, 2, 0, NULL);
      ok = 1;
    } else if (number < lx_cn->nv && (lx_cn->actions & AX_DECREMENT)) {
      ax_post_action(lx_cw->id, lx_cn->id, 3, 0, NULL);
      ok = 1;
    }
  }
  if (ok) lx_reply_empty(conn, m);
  else lx_reply_error(conn, m, "org.freedesktop.DBus.Error.PropertyReadOnly", "cannot set");
}

// ---- 表格、单元格、选择 ----

static void lx_ref_or_null(LxIter *out, const AxNode *n) {
  if (n) lx_ref_node(out, lx_cw, n); else lx_ref(out, LX_AT_NULL);
}

// 选中或取消选中一项（框架里选中靠点击）
static int lx_set_selected(const AxNode *item, int selected) {
  if (!item || item->selected < 0) return 0;
  if (item->selected == selected) return 1;
  if (!(item->actions & AX_PRESS)) return 0;
  ax_post_action(lx_cw->id, item->id, 0, 0, NULL);
  return 1;
}

static int lx_visit_row(AxWindow *w, const AxNode *n, void *data) {
  const AxCellQuery *q = data;
  return n->role == AXR_ROW && n->row == q->row && ax_ancestor(w, n, AXR_TABLE) == q->table;
}
static AxNode *lx_row_at(int row) {
  AxCellQuery q = { lx_cn, row, -1, AXR_ROW };
  return ax_search(lx_cw, lx_cn, lx_visit_row, &q);
}

typedef struct { const AxNode *table; int *rows; int cap, count; } LxRows;
static int lx_visit_selected_row(AxWindow *w, const AxNode *n, void *data) {
  LxRows *s = data;
  if (n->role == AXR_ROW && n->selected == 1 && n->row >= 0 && ax_ancestor(w, n, AXR_TABLE) == s->table) {
    if (s->count < s->cap) s->rows[s->count] = n->row;
    ++s->count;
  }
  return 0;
}
static int lx_selected_rows(int *rows, int cap) {
  LxRows s = { lx_cn, rows, cap, 0 };
  ax_search(lx_cw, lx_cn, lx_visit_selected_row, &s);
  return s.count;
}

static const char *const lx_table_props[] = { "NRows", "NColumns", "Caption", "Summary", "NSelectedRows", "NSelectedColumns", NULL };
static int lx_table_get(LxIter *out, const char *name) {
  int rows, cols;
  ax_table_size(lx_cw, lx_cn, &rows, &cols);
  if (!strcmp(name, "NRows")) { ap_var_i32(out, rows); return 1; }
  if (!strcmp(name, "NColumns")) { ap_var_i32(out, cols); return 1; }
  if (!strcmp(name, "NSelectedRows")) { ap_var_i32(out, lx_selected_rows(NULL, 0)); return 1; }
  if (!strcmp(name, "NSelectedColumns")) { ap_var_i32(out, 0); return 1; }
  if (!strcmp(name, "Caption") || !strcmp(name, "Summary")) {
    LxIter v;
    ap_variant(out, "(so)", &v);
    lx_ref(&v, LX_AT_NULL);
    ap_close(out, &v);
    return 1;
  }
  return 0;
}

static void lx_serve_table(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter in, out, arr;
  dbus.iter_init(m, &in);
  int rows, cols;
  ax_table_size(lx_cw, lx_cn, &rows, &cols);
  DBusMessage *ret = NULL;
  if (!strcmp(member, "GetAccessibleAt")) {
    int row = rd_int(&in, -1), column = rd_int(&in, -1);
    ret = lx_begin_reply(m, &out);
    lx_ref_or_null(&out, row >= 0 && column >= 0 ? ax_cell_at(lx_cw, lx_cn, row, column, AXR_GROUP) : NULL);
  } else if (!strcmp(member, "GetIndexAt")) {
    int row = rd_int(&in, -1), column = rd_int(&in, -1);
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, row >= 0 && column >= 0 && row < rows && column < cols ? row * cols + column : -1);
  } else if (!strcmp(member, "GetRowAtIndex") || !strcmp(member, "GetColumnAtIndex")) {
    int index = rd_int(&in, -1);
    int valid = index >= 0 && cols > 0 && index < rows * cols;
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, !valid ? -1 : member[3] == 'R' ? index / cols : index % cols);
  } else if (!strcmp(member, "GetRowDescription") || !strcmp(member, "GetColumnDescription")) {
    int i = rd_int(&in, -1);
    AxNode *h = i < 0 ? NULL : member[3] == 'R' ? ax_cell_at(lx_cw, lx_cn, i, -1, AXR_ROWHEADER)
        : ax_cell_at(lx_cw, lx_cn, -1, i, AXR_COLUMNHEADER);
    ret = lx_begin_reply(m, &out);
    ap_str(&out, h ? ax_node_name(h) : "");
  } else if (!strcmp(member, "GetRowHeader") || !strcmp(member, "GetColumnHeader")) {
    int i = rd_int(&in, -1);
    AxNode *h = i < 0 ? NULL : member[3] == 'R' ? ax_cell_at(lx_cw, lx_cn, i, -1, AXR_ROWHEADER)
        : ax_cell_at(lx_cw, lx_cn, -1, i, AXR_COLUMNHEADER);
    ret = lx_begin_reply(m, &out);
    lx_ref_or_null(&out, h);
  } else if (!strcmp(member, "GetRowExtentAt") || !strcmp(member, "GetColumnExtentAt")) {
    int row = rd_int(&in, -1), column = rd_int(&in, -1);
    AxNode *cell = row >= 0 && column >= 0 ? ax_cell_at(lx_cw, lx_cn, row, column, AXR_GROUP) : NULL;
    ret = lx_begin_reply(m, &out);
    ap_i32(&out, !cell ? 0 : member[3] == 'R' ? cell->rspan : cell->cspan);
  } else if (!strcmp(member, "GetSelectedRows") || !strcmp(member, "GetSelectedColumns")) {
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "i", &arr);
    if (member[11] == 'R') {
      int count = lx_selected_rows(NULL, 0);
      int *selected = count ? SDL_malloc((size_t)count * sizeof(int)) : NULL;
      if (selected) {
        lx_selected_rows(selected, count);
        for (int i = 0; i < count; ++i) ap_i32(&arr, selected[i]);
        SDL_free(selected);
      }
    }
    ap_close(&out, &arr);
  } else if (!strcmp(member, "IsRowSelected")) {
    int row = rd_int(&in, -1);
    AxNode *r = row >= 0 ? lx_row_at(row) : NULL;
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, r && r->selected == 1);
  } else if (!strcmp(member, "IsSelected")) {
    int row = rd_int(&in, -1), column = rd_int(&in, -1);
    AxNode *r = row >= 0 ? lx_row_at(row) : NULL;
    AxNode *cell = row >= 0 && column >= 0 ? ax_cell_at(lx_cw, lx_cn, row, column, AXR_GROUP) : NULL;
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, (r && r->selected == 1) || (cell && cell->selected == 1));
  } else if (!strcmp(member, "AddRowSelection") || !strcmp(member, "RemoveRowSelection")) {
    int row = rd_int(&in, -1);
    int ok = row >= 0 && lx_set_selected(lx_row_at(row), member[0] == 'A');
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, ok);
  } else if (!strcmp(member, "IsColumnSelected") || !strcmp(member, "AddColumnSelection") ||
      !strcmp(member, "RemoveColumnSelection")) {
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, 0);
  } else if (!strcmp(member, "GetRowColumnExtentsAtIndex")) {
    int index = rd_int(&in, -1);
    AxNode *cell = index >= 0 && cols > 0 ? ax_cell_at(lx_cw, lx_cn, index / cols, index % cols, AXR_GROUP) : NULL;
    AxNode *r = cell ? lx_row_at(ax_cell_row(lx_cw, cell)) : NULL;
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, cell != NULL);
    ap_i32(&out, cell ? ax_cell_row(lx_cw, cell) : -1);
    ap_i32(&out, cell ? cell->col : -1);
    ap_i32(&out, cell ? cell->rspan : 0);
    ap_i32(&out, cell ? cell->cspan : 0);
    ap_bool(&out, cell && (cell->selected == 1 || (r && r->selected == 1)));
  } else {
    lx_reply_unknown(conn, m);
    return;
  }
  lx_finish(conn, ret);
}

static const char *const lx_cell_props[] = { "ColumnSpan", "Position", "RowSpan", "Table", NULL };
static int lx_cell_get(LxIter *out, const char *name) {
  if (!strcmp(name, "ColumnSpan")) { ap_var_i32(out, lx_cn->cspan); return 1; }
  if (!strcmp(name, "RowSpan")) { ap_var_i32(out, lx_cn->rspan); return 1; }
  LxIter v, s;
  if (!strcmp(name, "Position")) {
    ap_variant(out, "(ii)", &v);
    ap_open(&v, 'r', NULL, &s);
    ap_i32(&s, ax_cell_row(lx_cw, lx_cn));
    ap_i32(&s, lx_cn->col);
    ap_close(&v, &s);
    ap_close(out, &v);
    return 1;
  }
  if (!strcmp(name, "Table")) {
    ap_variant(out, "(so)", &v);
    lx_ref_or_null(&v, ax_cell_table(lx_cw, lx_cn));
    ap_close(out, &v);
    return 1;
  }
  return 0;
}

static void lx_serve_cell(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter out, arr;
  AxNode *table = ax_cell_table(lx_cw, lx_cn);
  DBusMessage *ret = NULL;
  if (!strcmp(member, "GetRowColumnSpan")) {
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, 1);
    ap_i32(&out, ax_cell_row(lx_cw, lx_cn));
    ap_i32(&out, lx_cn->col);
    ap_i32(&out, lx_cn->rspan);
    ap_i32(&out, lx_cn->cspan);
  } else if (!strcmp(member, "GetColumnHeaderCells") || !strcmp(member, "GetRowHeaderCells")) {
    int column = member[3] == 'C';
    int first = column ? lx_cn->col : ax_cell_row(lx_cw, lx_cn), span = column ? lx_cn->cspan : lx_cn->rspan;
    ret = lx_begin_reply(m, &out);
    ap_open(&out, 'a', "(so)", &arr);
    for (int i = first; i < first + span; ++i) {
      AxNode *h = column ? ax_cell_at(lx_cw, table, -1, i, AXR_COLUMNHEADER) : ax_cell_at(lx_cw, table, i, -1, AXR_ROWHEADER);
      if (h && h != lx_cn) lx_ref_node(&arr, lx_cw, h);
    }
    ap_close(&out, &arr);
  } else {
    lx_reply_unknown(conn, m);
    return;
  }
  lx_finish(conn, ret);
}

static const char *const lx_selection_props[] = { "NSelectedChildren", NULL };
static int lx_selection_get(LxIter *out, const char *name) {
  if (!strcmp(name, "NSelectedChildren")) { ap_var_i32(out, ax_selected_items(lx_cw, lx_cn, NULL, 0)); return 1; }
  return 0;
}

// 第 `index` 个选中项，没有时 NULL
static AxNode *lx_selected_at(int index) {
  int count = ax_selected_items(lx_cw, lx_cn, NULL, 0);
  if (index < 0 || index >= count) return NULL;
  uint64_t *ids = SDL_malloc((size_t)count * sizeof(uint64_t));
  if (!ids) return NULL;
  ax_selected_items(lx_cw, lx_cn, ids, count);
  AxNode *n = ax_get(lx_cw, ids[index]);
  SDL_free(ids);
  return n;
}

static void lx_serve_selection(DBusConnection *conn, DBusMessage *m, const char *member) {
  LxIter in, out;
  dbus.iter_init(m, &in);
  DBusMessage *ret = NULL;
  if (!strcmp(member, "GetSelectedChild")) {
    AxNode *item = lx_selected_at(rd_int(&in, -1));
    ret = lx_begin_reply(m, &out);
    lx_ref_or_null(&out, item);
  } else if (!strcmp(member, "SelectChild")) {
    int ok = lx_set_selected(lx_child_at(rd_int(&in, -1)), 1);
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, ok);
  } else if (!strcmp(member, "DeselectChild") || !strcmp(member, "DeselectSelectedChild")) {
    int index = rd_int(&in, -1);
    AxNode *item = member[8] == 'C' ? lx_child_at(index) : lx_selected_at(index);
    int ok = lx_cn->multi && lx_set_selected(item, 0);
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, ok);
  } else if (!strcmp(member, "IsChildSelected")) {
    AxNode *child = lx_child_at(rd_int(&in, -1));
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, child && child->selected == 1);
  } else if (!strcmp(member, "SelectAll") || !strcmp(member, "ClearSelection")) {
    ret = lx_begin_reply(m, &out);
    ap_bool(&out, 0);
  } else {
    lx_reply_unknown(conn, m);
    return;
  }
  lx_finish(conn, ret);
}

static void lx_serve_properties_for(DBusConnection *conn, DBusMessage *m) {
  LxIter in;
  if (!dbus.iter_init(m, &in)) { lx_reply_unknown(conn, m); return; }
  const char *iface = rd_str(&in);
  if (!iface) { lx_reply_unknown(conn, m); return; }
  if (!strcmp(lx_member(m), "Set")) {
    if (!strcmp(iface, "org.a11y.atspi.Value")) lx_value_set(conn, m, &in);
    else lx_reply_error(conn, m, "org.freedesktop.DBus.Error.PropertyReadOnly", "read only");
    return;
  }
  const char *const *names = NULL;
  int (*get)(LxIter *, const char *) = NULL;
  if (!strcmp(iface, "org.a11y.atspi.Accessible")) { names = lx_acc_props; get = lx_acc_get; }
  else if (!strcmp(iface, "org.a11y.atspi.Application") && !lx_cn) { names = lx_app_props; get = lx_app_get; }
  else if (!strcmp(iface, "org.a11y.atspi.Action")) { names = lx_action_props; get = lx_action_get; }
  else if (!strcmp(iface, "org.a11y.atspi.Value")) { names = lx_value_props; get = lx_value_get; }
  else if (!strcmp(iface, "org.a11y.atspi.Text")) { names = lx_text_props; get = lx_text_get; }
  else if (!strcmp(iface, "org.a11y.atspi.Selection") && lx_cn) { names = lx_selection_props; get = lx_selection_get; }
  else if (!strcmp(iface, "org.a11y.atspi.Table") && lx_cn && lx_cn->role == AXR_TABLE) { names = lx_table_props; get = lx_table_get; }
  else if (!strcmp(iface, "org.a11y.atspi.TableCell") && lx_cn && ax_cell_table(lx_cw, lx_cn)) { names = lx_cell_props; get = lx_cell_get; }
  if (!names) {
    lx_reply_error(conn, m, "org.freedesktop.DBus.Error.UnknownInterface", "unknown interface");
    return;
  }
  lx_serve_properties(conn, m, iface, names, get);
}

static void lx_handle_atspi(DBusMessage *m) {
  DBusConnection *conn = lx_atspi;
  if (!conn || dbus.message_get_type(m) != LX_METHOD_CALL) return;
  // 客户端发现应用后先批量取对象缓存；本应用不做缓存，回空表，客户端逐个查询（回错误的话 libatspi 打警告）
  if (!strcmp(dbus.message_get_path(m), "/org/a11y/atspi/cache") && !strcmp(lx_member(m), "GetItems")) {
    LxIter out, items;
    DBusMessage *ret = lx_begin_reply(m, &out);
    if (ret) {
      ap_open(&out, 'a', "((so)(so)(so)iiassusau)", &items);
      ap_close(&out, &items);
    }
    lx_finish(conn, ret);
    return;
  }
  int window = 0;
  uint64_t node = 0;
  int kind = lx_at_parse(dbus.message_get_path(m), &window, &node);
  if (!kind) { lx_reply_error(conn, m, "org.freedesktop.DBus.Error.UnknownObject", "unknown object"); return; }
  const char *iface = lx_iface(m), *member = lx_member(m);
  // org.freedesktop.DBus.Peer、Introspectable 不处理（空应答够用）
  if (!strcmp(iface, "org.freedesktop.DBus.Peer")) { lx_reply_empty(conn, m); return; }
  SDL_LockMutex(ax_lock);
  lx_cw = NULL;
  lx_cn = NULL;
  if (kind == 2) {
    lx_cw = ax_find_window(window);
    lx_cn = lx_cw ? ax_get(lx_cw, node) : NULL;
    if (!lx_cn) {
      SDL_UnlockMutex(ax_lock);
      lx_reply_error(conn, m, "org.freedesktop.DBus.Error.UnknownObject", "node is gone");
      return;
    }
  }
  if (!strcmp(iface, "org.freedesktop.DBus.Properties")) lx_serve_properties_for(conn, m);
  else if (!strcmp(iface, "org.a11y.atspi.Accessible")) lx_serve_accessible(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.Component") && lx_cn) lx_serve_component(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.Action") && lx_cn) lx_serve_action(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.Text") && lx_cn) lx_serve_text(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.EditableText") && lx_cn) lx_serve_editable(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.Selection") && lx_cn) lx_serve_selection(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.Table") && lx_cn && lx_cn->role == AXR_TABLE) lx_serve_table(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.TableCell") && lx_cn && ax_cell_table(lx_cw, lx_cn)) lx_serve_cell(conn, m, member);
  else if (!strcmp(iface, "org.a11y.atspi.Application") && !lx_cn) {
    if (!strcmp(member, "GetLocale") || !strcmp(member, "GetApplicationBusAddress")) {
      LxIter out;
      DBusMessage *ret = lx_begin_reply(m, &out);
      if (ret) ap_str(&out, "");
      lx_finish(conn, ret);
    } else {
      lx_reply_unknown(conn, m);
    }
  } else {
    lx_reply_unknown(conn, m);
  }
  SDL_UnlockMutex(ax_lock);
}

// ---- 连接和事件 ----

static int lx_atspi_connect(void) {
  DBusMessage *call = dbus.message_new_method_call("org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus", "GetAddress");
  DBusMessage *reply = lx_call(lx_session, call, 1000);
  if (call) dbus.message_unref(call);
  if (!reply) return 0;
  LxIter it;
  char address[512] = "";
  if (dbus.iter_init(reply, &it) && rd_type(&it) == 's') {
    const char *a = rd_str(&it);
    if (a) SDL_strlcpy(address, a, sizeof(address));
  }
  dbus.message_unref(reply);
  if (!address[0]) return 0;
  LxError err;
  dbus.error_init(&err);
  DBusConnection *conn = dbus.connection_open_private(address, &err);
  if (!conn) { dbus.error_free(&err); return 0; }
  if (!dbus.bus_register(conn, &err)) {
    dbus.error_free(&err);
    dbus.connection_close(conn);
    dbus.connection_unref(conn);
    return 0;
  }
  dbus.error_free(&err);
  dbus.connection_set_exit_on_disconnect(conn, 0);
  const char *unique = dbus.bus_get_unique_name(conn);
  SDL_strlcpy(lx_atspi_name, unique ? unique : "", sizeof(lx_atspi_name));
  // 注册给 AT-SPI 注册表：Embed((so)) -> (so)
  DBusMessage *embed = dbus.message_new_method_call("org.a11y.atspi.Registry", "/org/a11y/atspi/accessible/root",
      "org.a11y.atspi.Socket", "Embed");
  if (embed) {
    LxIter args;
    dbus.iter_init_append(embed, &args);
    lx_ref(&args, LX_AT_ROOT);
    DBusMessage *answer = lx_call(conn, embed, 1000);
    dbus.message_unref(embed);
    if (answer) {
      LxIter ar, st;
      if (dbus.iter_init(answer, &ar) && rd_type(&ar) == 'r') {
        dbus.iter_recurse(&ar, &st);
        const char *name = rd_str(&st), *path = rd_str(&st);
        if (name) SDL_strlcpy(lx_desktop_name, name, sizeof(lx_desktop_name));
        if (path) SDL_strlcpy(lx_desktop_path, path, sizeof(lx_desktop_path));
      }
      dbus.message_unref(answer);
    }
  }
  SDL_LockMutex(lx_lock);
  lx_atspi = conn;
  SDL_UnlockMutex(lx_lock);
  return 1;
}

static void lx_atspi_disconnect(void) {
  SDL_LockMutex(lx_lock);
  DBusConnection *conn = lx_atspi;
  lx_atspi = NULL;
  SDL_UnlockMutex(lx_lock);
  if (!conn) return;
  dbus.connection_close(conn);
  dbus.connection_unref(conn);
}

static void lx_atspi_poll(void) {
  int enabled = SDL_GetAtomicInt(&lx_a11y_enabled);
  if (enabled && !lx_atspi) {
    if (lx_atspi_connect()) ax_set_wanted(1);
    else SDL_Delay(1000);      // 无障碍总线暂时连不上：稍后再试
  } else if (!enabled && lx_atspi) {
    lx_atspi_disconnect();
    ax_set_wanted(0);
  }
}

// 发一个 AT-SPI 事件信号（主线程或 D-Bus 线程）。`kind`：0 整数，1 字符串，2 小数，3 对象引用
static void lx_emit(const char *iface, const char *member, const char *path, const char *detail, int d1, int d2,
    int kind, int vi, const char *vs, double vd) {
  SDL_LockMutex(lx_lock);
  DBusConnection *conn = lx_atspi;
  if (conn) {
    DBusMessage *s = dbus.message_new_signal(path, iface, member);
    if (s) {
      LxIter it, v, props;
      dbus.iter_init_append(s, &it);
      ap_str(&it, detail);
      ap_i32(&it, d1);
      ap_i32(&it, d2);
      switch (kind) {
        case 1: ap_var_str(&it, vs); break;
        case 2: ap_var_dbl(&it, vd); break;
        case 3: ap_variant(&it, "(so)", &v); lx_ref(&v, vs); ap_close(&it, &v); break;
        default: ap_var_i32(&it, vi); break;
      }
      ap_open(&it, 'a', "{sv}", &props);
      ap_close(&it, &props);
      lx_send(conn, s);
      dbus.message_unref(s);
    }
  }
  SDL_UnlockMutex(lx_lock);
}

#define LX_EV_OBJECT "org.a11y.atspi.Event.Object"
#define LX_EV_WINDOW "org.a11y.atspi.Event.Window"

static void lx_state_event(int window, uint64_t node, const char *state, int on) {
  char path[96];
  lx_at_path(path, sizeof(path), window, node);
  lx_emit(LX_EV_OBJECT, "StateChanged", path, state, on, 0, 0, 0, NULL, 0);
}

// 一次树更新之后发事件。`changes` 是更新里变化的节点（已从节点表复制出来），`focus`、`prev_focus` 是焦点节点。
typedef struct { uint64_t id, parent; unsigned flags; int index; } LxPending;

void gpui_host_ax_update(int32_t id, moonbit_bytes_t json) {
  if (!ax_lock) return;
  JDoc doc;
  JNode *root = json_parse(&doc, (const char *)json);
  if (!root) { json_free(&doc); return; }
  SDL_LockMutex(ax_lock);
  AxWindow *w = ax_find_window(id);
  if (!w) { SDL_UnlockMutex(ax_lock); json_free(&doc); return; }
  int first = !w->have_tree;
  ax_apply_update(w, root);
  json_free(&doc);
  int n = w->nchanges;
  LxPending *pending = n ? SDL_malloc((size_t)n * sizeof(LxPending)) : NULL;
  int count = 0;
  for (int i = 0; i < n && pending; ++i) {
    AxChange c = w->changes[i];
    if (c.flags & AXC_REMOVED) {
      // 父节点也没了的不用发（它整棵子树一起消失）
      if (ax_get(w, c.parent)) pending[count++] = (LxPending){ c.id, c.parent, c.flags, 0 };
      continue;
    }
    AxNode *node = ax_get(w, c.id);
    if (!node) continue;
    pending[count++] = (LxPending){ c.id, node->parent, c.flags, lx_index_in_parent(w, node) };
  }
  uint64_t focus = w->focus, prev_focus = w->prev_focus;
  w->nchanges = 0;
  SDL_UnlockMutex(ax_lock);
  if (SDL_GetAtomicInt(&lx_a11y_enabled) && lx_atspi) {
    char path[96], parent_path[96];
    if (first) {
      lx_at_path(path, sizeof(path), id, 0);
      lx_emit(LX_EV_OBJECT, "ChildrenChanged", LX_AT_ROOT, "add", 0, 0, 3, 0, path, 0);
      lx_emit(LX_EV_WINDOW, "Create", path, "", 0, 0, 0, 0, NULL, 0);
    }
    for (int i = 0; i < count; ++i) {
      LxPending *p = &pending[i];
      lx_at_path(path, sizeof(path), id, p->id);
      if (p->flags & AXC_REMOVED) {
        lx_at_path(parent_path, sizeof(parent_path), id, p->parent);
        lx_emit(LX_EV_OBJECT, "ChildrenChanged", parent_path, "remove", 0, 0, 3, 0, path, 0);
        continue;
      }
      if (p->flags & AXC_ADDED && !first && p->parent != p->id) {
        lx_at_path(parent_path, sizeof(parent_path), id, p->parent);
        lx_emit(LX_EV_OBJECT, "ChildrenChanged", parent_path, "add", p->index, 0, 3, 0, path, 0);
      }
      if (p->flags & AXC_NAME && !(p->flags & AXC_ADDED)) {
        SDL_LockMutex(ax_lock);
        AxWindow *wn = ax_find_window(id);
        AxNode *node = wn ? ax_get(wn, p->id) : NULL;
        char *name = node ? SDL_strdup(ax_node_name(node)) : NULL;
        SDL_UnlockMutex(ax_lock);
        lx_emit(LX_EV_OBJECT, "PropertyChange", path, "accessible-name", 0, 0, 1, 0, name ? name : "", 0);
        SDL_free(name);
      }
      if (p->flags & AXC_VALUE && !(p->flags & AXC_ADDED)) {
        SDL_LockMutex(ax_lock);
        AxWindow *wn = ax_find_window(id);
        AxNode *node = wn ? ax_get(wn, p->id) : NULL;
        int is_value = node && ax_is_value_role(node->role, node);
        double number = node ? node->nv : 0;
        SDL_UnlockMutex(ax_lock);
        if (is_value) lx_emit(LX_EV_OBJECT, "PropertyChange", path, "accessible-value", 0, 0, 2, 0, NULL, number);
      }
      if (p->flags & AXC_ATTR && !(p->flags & AXC_ADDED)) lx_emit(LX_EV_OBJECT, "AttributesChanged", path, "", 0, 0, 0, 0, NULL, 0);
      if (p->flags & (AXC_STATE | AXC_BUSY | AXC_INVALID) && !(p->flags & AXC_ADDED)) {
        SDL_LockMutex(ax_lock);
        AxWindow *wn = ax_find_window(id);
        AxNode *node = wn ? ax_get(wn, p->id) : NULL;
        int toggled = node ? node->toggled : -1, expanded = node ? node->expanded : -1, selected = node ? node->selected : -1;
        int disabled = node ? node->disabled : 0, busy = node ? node->busy : 0, invalid = node && node->invalid;
        SDL_UnlockMutex(ax_lock);
        if (toggled >= 0) {
          lx_state_event(id, p->id, "checked", toggled == 1);
          lx_state_event(id, p->id, "indeterminate", toggled == 2);
        }
        if (expanded >= 0) lx_state_event(id, p->id, "expanded", expanded == 1);
        if (selected >= 0) lx_state_event(id, p->id, "selected", selected);
        if (p->flags & AXC_STATE) lx_state_event(id, p->id, "enabled", !disabled);
        if (p->flags & AXC_BUSY) lx_state_event(id, p->id, "busy", busy);
        if (p->flags & AXC_INVALID) lx_state_event(id, p->id, "invalid-entry", invalid);
      }
    }
    if (focus != prev_focus) {
      if (prev_focus) lx_state_event(id, prev_focus, "focused", 0);
      if (focus) lx_state_event(id, focus, "focused", 1);
    }
  }
  SDL_free(pending);
}

void gpui_host_ax_reset(int32_t id) {
  if (!ax_lock) return;
  SDL_LockMutex(ax_lock);
  AxWindow *w = ax_find_window(id);
  if (w) { ax_clear_nodes(w); w->nchanges = 0; }
  SDL_UnlockMutex(ax_lock);
}

void gpui_host_ax_announce(int32_t id, moonbit_bytes_t text, int32_t assertive) {
  char path[96];
  lx_at_path(path, sizeof(path), id, 0);
  lx_emit(LX_EV_OBJECT, "Announcement", path, (const char *)text, assertive ? 2 : 1, 0, 0, 0, NULL, 0);
}

int32_t gpui_host_ax_wanted(int32_t id) {
  (void)id;
  return SDL_GetAtomicInt(&ax_wanted_flag);
}

// 窗口得到、失去焦点（主线程）：发窗口的激活事件
static void lx_window_focus(int window, int gained) {
  if (!lx_atspi) return;
  char path[96];
  lx_at_path(path, sizeof(path), window, 0);
  lx_emit(LX_EV_WINDOW, gained ? "Activate" : "Deactivate", path, "", 0, 0, 0, 0, NULL, 0);
  lx_state_event(window, 0, "active", gained);
}
