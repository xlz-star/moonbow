// Windows：读屏（UI Automation）。窗口收到 `WM_GETOBJECT`（`UiaRootObjectId`）时返回窗口的根提供者，
// 辅助技术再通过 `IRawElementProviderFragment::Navigate` 等接口逐个向下找节点。
//
// 每个节点一个轻量的 COM 对象 `UiaNode`：只记着窗口编号和节点编号，每次调用都在 `ax_lock` 下
// 到节点表里查（`sdl_host.h.inc`），所以节点被删掉之后旧的提供者返回 `UIA_E_ELEMENTNOTAVAILABLE`。
// UIA 的调用不在 UI 线程，动作都投递成宿主事件，由主线程在 `App::update` 里执行。
// 事件（焦点、属性、结构变化、公告）在树更新到达时由主线程发出，且只在有客户端监听
// （`UiaClientsAreListening`）时发。

#include <uiautomation.h>
#include <oleauto.h>

// 模式、属性编号：真 SDK 的头文件在 C 里把它们声明成 `const int`，不能当 `case` 标签，这里按公开的数值再定义一份
#define WU_InvokePatternId 10000
#define WU_ValuePatternId 10002
#define WU_RangeValuePatternId 10003
#define WU_ExpandCollapsePatternId 10005
#define WU_SelectionItemPatternId 10010
#define WU_TogglePatternId 10015
#define WU_ScrollItemPatternId 10017
#define WU_ControlTypePropertyId 30003
#define WU_NamePropertyId 30005
#define WU_HasKeyboardFocusPropertyId 30008
#define WU_IsKeyboardFocusablePropertyId 30009
#define WU_IsEnabledPropertyId 30010
#define WU_AutomationIdPropertyId 30011
#define WU_ClassNamePropertyId 30012
#define WU_HelpTextPropertyId 30013
#define WU_IsControlElementPropertyId 30016
#define WU_IsContentElementPropertyId 30017
#define WU_IsPasswordPropertyId 30019
#define WU_IsOffscreenPropertyId 30022
#define WU_OrientationPropertyId 30023
#define WU_FrameworkIdPropertyId 30024
#define WU_IsRequiredForFormPropertyId 30025
#define WU_FullDescriptionPropertyId 30159
#define WU_SelectionPatternId 10001
#define WU_GridPatternId 10006
#define WU_GridItemPatternId 10007
#define WU_TablePatternId 10012
#define WU_TableItemPatternId 10013
#define WU_ItemStatusPropertyId 30026
#define WU_AriaPropertiesPropertyId 30102
#define WU_IsDataValidForFormPropertyId 30103
#define WU_DescribedByPropertyId 30105
#define WU_PositionInSetPropertyId 30152
#define WU_SizeOfSetPropertyId 30153
#define WU_LevelPropertyId 30154
#define WU_HeadingLevelPropertyId 30173
#define WU_WindowPatternId 10009
#define WU_LabeledByPropertyId 30018
#define WU_ControllerForPropertyId 30104
#define WU_IsDialogPropertyId 30174

// 接口的 IID：定义在这里，不依赖 uuid.lib（值取自 Windows SDK 的 UIAutomationCore.h）
#define W_GUID(name, a, b, c, d0, d1, d2, d3, d4, d5, d6, d7) \
  static const GUID name = { a, b, c, { d0, d1, d2, d3, d4, d5, d6, d7 } }
W_GUID(W_IID_IUnknown, 0x00000000, 0x0000, 0x0000, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46);
W_GUID(W_IID_Simple, 0xd6dd68d1, 0x86fd, 0x4332, 0x86, 0x66, 0x9a, 0xbe, 0xde, 0xa2, 0xd2, 0x4c);
W_GUID(W_IID_Fragment, 0xf7063da8, 0x8359, 0x439c, 0x92, 0x97, 0xbb, 0xc5, 0x29, 0x9a, 0x7d, 0x87);
W_GUID(W_IID_FragmentRoot, 0x620ce2a5, 0xab8f, 0x40a9, 0x86, 0xcb, 0xde, 0x3c, 0x75, 0x59, 0x9b, 0x58);
W_GUID(W_IID_Invoke, 0x54fcb24b, 0xe18e, 0x47a2, 0xb4, 0xd3, 0xec, 0xcb, 0xe7, 0x75, 0x99, 0xa2);
W_GUID(W_IID_Toggle, 0x56d00bd0, 0xc4f4, 0x433c, 0xa8, 0x36, 0x1a, 0x52, 0xa5, 0x7e, 0x08, 0x92);
W_GUID(W_IID_Value, 0xc7935180, 0x6fb3, 0x4201, 0xb1, 0x74, 0x7d, 0xf7, 0x3a, 0xdb, 0xf6, 0x4a);
W_GUID(W_IID_RangeValue, 0x36dc7aef, 0x33e6, 0x4691, 0xaf, 0xe1, 0x2b, 0xe7, 0x27, 0x4b, 0x3d, 0x33);
W_GUID(W_IID_ExpandCollapse, 0xd847d3a5, 0xcab0, 0x4a98, 0x8c, 0x32, 0xec, 0xb4, 0x5c, 0x59, 0xad, 0x24);
W_GUID(W_IID_SelectionItem, 0x2acad808, 0xb2d4, 0x452d, 0xa4, 0x07, 0x91, 0xff, 0x1a, 0xd1, 0x67, 0xb2);
W_GUID(W_IID_ScrollItem, 0x2360c714, 0x4bf1, 0x4b26, 0xba, 0x65, 0x9b, 0x21, 0x31, 0x61, 0x27, 0xeb);
W_GUID(W_IID_Selection, 0xfb8b03af, 0x3bdf, 0x48d4, 0xbd, 0x36, 0x1a, 0x65, 0x79, 0x3b, 0xe1, 0x68);
W_GUID(W_IID_Grid, 0xb17d6187, 0x0907, 0x464b, 0xa1, 0x68, 0x0e, 0xf1, 0x7a, 0x15, 0x72, 0xb1);
W_GUID(W_IID_GridItem, 0xd02541f1, 0xfb81, 0x4d64, 0xae, 0x32, 0xf5, 0x20, 0xf8, 0xa6, 0xdb, 0xd1);
W_GUID(W_IID_Table, 0x9c860395, 0x97b3, 0x490a, 0xb5, 0x2a, 0x85, 0x8c, 0xc2, 0x2a, 0xf1, 0x66);
W_GUID(W_IID_TableItem, 0xb9734fa6, 0x771f, 0x4d78, 0x9c, 0x90, 0x25, 0x17, 0x99, 0x93, 0x49, 0xcd);
W_GUID(W_IID_Window, 0x987df77b, 0xdb06, 0x4d77, 0x8f, 0x8a, 0x86, 0xa9, 0xc3, 0xbb, 0x90, 0xb9);

static HWND win_hwnd_for(int window_id);   // windows_host.h.inc；调用者持有 ax_lock

typedef struct UiaNode {
  IRawElementProviderSimple simple;
  IRawElementProviderFragment fragment;
  IRawElementProviderFragmentRoot root;
  IInvokeProvider invoke;
  IToggleProvider toggle;
  IValueProvider value;
  IRangeValueProvider range;
  IExpandCollapseProvider expand;
  ISelectionItemProvider selection;
  IScrollItemProvider scroll_item;
  ISelectionProvider selection_box;
  IGridProvider grid;
  IGridItemProvider grid_item;
  ITableProvider table;
  ITableItemProvider table_item;
  IWindowProvider window_box;
  LONG refs;
  int window_id;
  uint64_t node_id;
} UiaNode;

#define UIA_OF(This, member) ((UiaNode *)((char *)(This) - offsetof(UiaNode, member)))

static UiaNode *uia_new(int window_id, uint64_t node_id);
static IRawElementProviderSimple *uia_provider(int window_id, uint64_t node_id);

static long uia_addref(UiaNode *u) { return InterlockedIncrement(&u->refs); }

static long uia_release(UiaNode *u) {
  long n = InterlockedDecrement(&u->refs);
  if (n == 0) SDL_free(u);
  return n;
}

static HRESULT uia_qi(UiaNode *u, REFIID riid, void **out) {
  void *found = NULL;
  if (IsEqualGUID(riid, &W_IID_IUnknown) || IsEqualGUID(riid, &W_IID_Simple)) found = &u->simple;
  else if (IsEqualGUID(riid, &W_IID_Fragment)) found = &u->fragment;
  else if (IsEqualGUID(riid, &W_IID_FragmentRoot) && u->node_id == 0) found = &u->root;
  else if (IsEqualGUID(riid, &W_IID_Invoke)) found = &u->invoke;
  else if (IsEqualGUID(riid, &W_IID_Toggle)) found = &u->toggle;
  else if (IsEqualGUID(riid, &W_IID_Value)) found = &u->value;
  else if (IsEqualGUID(riid, &W_IID_RangeValue)) found = &u->range;
  else if (IsEqualGUID(riid, &W_IID_ExpandCollapse)) found = &u->expand;
  else if (IsEqualGUID(riid, &W_IID_SelectionItem)) found = &u->selection;
  else if (IsEqualGUID(riid, &W_IID_ScrollItem)) found = &u->scroll_item;
  else if (IsEqualGUID(riid, &W_IID_Selection)) found = &u->selection_box;
  else if (IsEqualGUID(riid, &W_IID_Grid)) found = &u->grid;
  else if (IsEqualGUID(riid, &W_IID_GridItem)) found = &u->grid_item;
  else if (IsEqualGUID(riid, &W_IID_Table)) found = &u->table;
  else if (IsEqualGUID(riid, &W_IID_TableItem)) found = &u->table_item;
  else if (IsEqualGUID(riid, &W_IID_Window)) found = &u->window_box;
  if (!found) { *out = NULL; return E_NOINTERFACE; }
  *out = found;
  uia_addref(u);
  return S_OK;
}

// 辅助技术最近一次查询（`WM_GETOBJECT` 或任何一次找节点的 provider 调用）之后一分钟内都算“在用”，客户端开着事件
// 监听时一直算。只认 `WM_GETOBJECT` 不够：拿着元素引用反复查询的客户端不会再发它。provider 调用在读屏线程上，
// 时间戳用原子操作。
static volatile LONG64 win_last_query;

static int win_query_fresh(LONG64 last) { return last != 0 && (LONG64)GetTickCount64() - last < 60000; }

static void win_note_query(void) {
  LONG64 previous = InterlockedExchange64(&win_last_query, (LONG64)GetTickCount64());
  if (!win_query_fresh(previous)) host_post("ax_wanted", "1");
}

// 找节点并加锁；成功时调用者要 `SDL_UnlockMutex(ax_lock)`。
static int uia_acquire(UiaNode *u, AxWindow **w, AxNode **n) {
  win_note_query();
  SDL_LockMutex(ax_lock);
  // 树还没到（第一次订阅，或空闲释放之后）：上面记下的查询已经让主线程重新订阅，等它画完一帧把树交过来再回答。
  // 落在 UI 线程上的调用不能等（树要靠这个线程画）；界面线程被模态循环占住时最多等两秒
  Uint64 deadline = SDL_GetTicks() + 2000;
  while ((*w = ax_find_window(u->window_id)) != NULL && !(*w)->have_tree) {
    HWND hwnd = win_hwnd_for(u->window_id);
    Uint64 now = SDL_GetTicks();
    if (!hwnd || GetWindowThreadProcessId(hwnd, NULL) == GetCurrentThreadId() || now >= deadline) break;
    SDL_WaitConditionTimeout(ax_tree_ready, ax_lock, (Sint32)(deadline - now));
  }
  *n = *w ? ax_get(*w, u->node_id) : NULL;
  if (!*n) { SDL_UnlockMutex(ax_lock); return 0; }
  return 1;
}

#define UIA_UNKNOWN(Type, member) \
  static HRESULT STDMETHODCALLTYPE Type##_qi(Type *This, REFIID riid, void **out) { return uia_qi(UIA_OF(This, member), riid, out); } \
  static ULONG STDMETHODCALLTYPE Type##_ar(Type *This) { return (ULONG)uia_addref(UIA_OF(This, member)); } \
  static ULONG STDMETHODCALLTYPE Type##_rl(Type *This) { return (ULONG)uia_release(UIA_OF(This, member)); }

static WCHAR *win_widen(const char *s) {
  int n = MultiByteToWideChar(CP_UTF8, 0, s ? s : "", -1, NULL, 0);
  WCHAR *w = SDL_malloc((size_t)(n > 0 ? n : 1) * sizeof(WCHAR));
  if (!w) return NULL;
  if (n > 0) MultiByteToWideChar(CP_UTF8, 0, s ? s : "", -1, w, n); else w[0] = 0;
  return w;
}

static char *win_narrow(const WCHAR *w) {
  int n = WideCharToMultiByte(CP_UTF8, 0, w ? w : L"", -1, NULL, 0, NULL, NULL);
  char *s = SDL_malloc((size_t)(n > 0 ? n : 1));
  if (!s) return NULL;
  if (n > 0) WideCharToMultiByte(CP_UTF8, 0, w ? w : L"", -1, s, n, NULL, NULL); else s[0] = 0;
  return s;
}

static BSTR win_bstr(const char *s) {
  WCHAR *w = win_widen(s);
  BSTR b = w ? SysAllocString(w) : NULL;
  SDL_free(w);
  return b;
}

static void v_bool(VARIANT *v, int b) { v->vt = VT_BOOL; v->boolVal = b ? VARIANT_TRUE : VARIANT_FALSE; }
static void v_i4(VARIANT *v, int n) { v->vt = VT_I4; v->lVal = n; }
static void v_str(VARIANT *v, const char *s) { v->vt = VT_BSTR; v->bstrVal = win_bstr(s); }
static void v_dbl(VARIANT *v, double d) { v->vt = VT_R8; v->dblVal = d; }

// ---- 角色 -> 控件类型 ----

static int uia_control_type(AxRole role) {
  switch (role) {
    case AXR_BUTTON: case AXR_SWITCH: return UIA_ButtonControlTypeId;
    case AXR_CHECKBOX: return UIA_CheckBoxControlTypeId;
    case AXR_RADIO: return UIA_RadioButtonControlTypeId;
    case AXR_SLIDER: return UIA_SliderControlTypeId;
    case AXR_PROGRESS: return UIA_ProgressBarControlTypeId;
    case AXR_SPIN: return UIA_SpinnerControlTypeId;
    case AXR_ENTRY: case AXR_SEARCH: case AXR_PASSWORD: case AXR_TEXTAREA: return UIA_EditControlTypeId;
    case AXR_LINK: return UIA_HyperlinkControlTypeId;
    case AXR_HEADING: case AXR_LABEL: case AXR_PARAGRAPH: case AXR_ALERT: return UIA_TextControlTypeId;
    case AXR_IMAGE: return UIA_ImageControlTypeId;
    case AXR_LIST: case AXR_LISTBOX: return UIA_ListControlTypeId;
    case AXR_LISTITEM: return UIA_ListItemControlTypeId;
    case AXR_COMBOBOX: return UIA_ComboBoxControlTypeId;
    case AXR_MENU: return UIA_MenuControlTypeId;
    case AXR_MENUBAR: return UIA_MenuBarControlTypeId;
    case AXR_MENUITEM: case AXR_MENUCHECK: case AXR_MENURADIO: return UIA_MenuItemControlTypeId;
    case AXR_TABLE: return UIA_DataGridControlTypeId;
    case AXR_ROW: case AXR_CELL: return UIA_DataItemControlTypeId;
    case AXR_COLUMNHEADER: case AXR_ROWHEADER: return UIA_HeaderItemControlTypeId;
    case AXR_TREE: return UIA_TreeControlTypeId;
    case AXR_TREEITEM: return UIA_TreeItemControlTypeId;
    case AXR_TABLIST: return UIA_TabControlTypeId;
    case AXR_TAB: return UIA_TabItemControlTypeId;
    case AXR_SCROLLBAR: return UIA_ScrollBarControlTypeId;
    case AXR_TOOLBAR: return UIA_ToolBarControlTypeId;
    case AXR_TOOLTIP: return UIA_ToolTipControlTypeId;
    case AXR_DIALOG: case AXR_ALERTDIALOG: case AXR_WINDOW: return UIA_WindowControlTypeId;
    case AXR_STATUS: return UIA_StatusBarControlTypeId;
    case AXR_TABPANEL: case AXR_SCROLLPANE: case AXR_SPLITTER: return UIA_PaneControlTypeId;
    default: return UIA_GroupControlTypeId;
  }
}

static int uia_has_invoke(const AxNode *n) {
  // 勾选、展开的控件用各自的模式，不再同时给调用模式
  return (n->actions & AX_PRESS) && n->toggled < 0 && n->expanded < 0 && n->role != AXR_RADIO && n->role != AXR_TAB &&
      n->role != AXR_LISTITEM && n->role != AXR_TREEITEM;
}
static int uia_has_value(const AxNode *n) {
  return ax_is_editable_role(n->role) || (n->role == AXR_COMBOBOX && n->value);
}
static int uia_has_range(const AxNode *n) { return ax_is_value_role(n->role, n); }
static int uia_has_selection_item(const AxNode *n) {
  return n->role == AXR_RADIO || n->role == AXR_TAB || n->role == AXR_LISTITEM || n->role == AXR_TREEITEM || n->selected >= 0;
}

// ---- IRawElementProviderSimple ----

UIA_UNKNOWN(IRawElementProviderSimple, simple)

static HRESULT STDMETHODCALLTYPE Simple_get_ProviderOptions(IRawElementProviderSimple *This, enum ProviderOptions *out) {
  (void)This;
  *out = ProviderOptions_ServerSideProvider;
  return S_OK;
}

// 节点编号列表 -> 提供者数组（`VT_UNKNOWN`）
static SAFEARRAY *uia_provider_array(int window_id, const uint64_t *ids, int count) {
  SAFEARRAY *array = SafeArrayCreateVector(VT_UNKNOWN, 0, (ULONG)count);
  for (LONG i = 0; array && i < count; ++i) {
    IRawElementProviderSimple *p = uia_provider(window_id, ids[i]);
    if (!p) continue;
    SafeArrayPutElement(array, &i, (IUnknown *)p);   // 数组自己持有一份引用
    IRawElementProviderSimple_Release(p);
  }
  return array;
}

// `AriaProperties` 里的一项
static void uia_aria(char **text, const char *key, const char *value) {
  if (!value) return;
  char *joined = NULL;
  if (SDL_asprintf(&joined, "%s%s%s=%s", *text ? *text : "", *text ? ";" : "", key, value) < 0) return;
  SDL_free(*text);
  *text = joined;
}

static int uia_is_form_role(AxRole r) {
  return ax_is_editable_role(r) || r == AXR_CHECKBOX || r == AXR_RADIO || r == AXR_SWITCH || r == AXR_COMBOBOX ||
      r == AXR_SLIDER || r == AXR_SPIN;
}

// 节点的一项属性；节点没有时留 `VT_EMPTY`（UIA 用默认值）。调用者持有 ax_lock
static void uia_property(AxWindow *w, const AxNode *n, PROPERTYID id, VARIANT *out) {
  switch (id) {
    case WU_ControlTypePropertyId: v_i4(out, uia_control_type(n->role)); break;
    case WU_NamePropertyId: {
      const char *name = n->role == AXR_WINDOW && w->title ? w->title : ax_node_name(n);
      if (*name) v_str(out, name);
      break;
    }
    case WU_AutomationIdPropertyId: {
      char text[64];
      SDL_snprintf(text, sizeof(text), "moonbow-%llu", (unsigned long long)n->id);
      v_str(out, text);
      break;
    }
    case WU_ClassNamePropertyId: v_str(out, "Moonbow"); break;
    case WU_FrameworkIdPropertyId: v_str(out, "Moonbow"); break;
    case WU_HelpTextPropertyId: if (n->help) v_str(out, n->help); break;
    case WU_FullDescriptionPropertyId: {
      char *description = ax_description(w, n);
      if (description) v_str(out, description);
      SDL_free(description);
      break;
    }
    case WU_DescribedByPropertyId:
      if (n->ndescribed) {
        SAFEARRAY *array = uia_provider_array(w->id, n->described, n->ndescribed);
        if (array) { out->vt = VT_ARRAY | VT_UNKNOWN; out->parray = array; }
      }
      break;
    // 没有原生属性的状态（当前项、排序、忙碌、弹出类型）的文字，和应用给的状态描述
    case WU_ItemStatusPropertyId: {
      char *text = NULL;
      ax_append(&text, n->state_desc);
      ax_append(&text, n->status);
      if (text) v_str(out, text);
      SDL_free(text);
      break;
    }
    case WU_AriaPropertiesPropertyId: {
      char *text = NULL;
      uia_aria(&text, "current", n->current);
      uia_aria(&text, "haspopup", n->popup);
      uia_aria(&text, "invalid", n->invalid);
      uia_aria(&text, "sort", n->sort);
      uia_aria(&text, "busy", n->busy ? "true" : NULL);
      uia_aria(&text, "multiselectable", n->multi ? "true" : NULL);
      if (text) v_str(out, text);
      SDL_free(text);
      break;
    }
    case WU_IsDataValidForFormPropertyId:
      if (n->invalid || uia_is_form_role(n->role)) v_bool(out, !n->invalid);
      break;
    case WU_PositionInSetPropertyId: if (n->position > 0) v_i4(out, n->position); break;
    case WU_SizeOfSetPropertyId: if (n->size > 0) v_i4(out, n->size); break;
    case WU_LevelPropertyId: if (n->level > 0 && n->role != AXR_HEADING) v_i4(out, n->level); break;
    // HeadingLevel1..9 = 80051..80059
    case WU_HeadingLevelPropertyId:
      if (n->role == AXR_HEADING && n->level > 0) v_i4(out, 80050 + (n->level > 9 ? 9 : n->level));
      break;
    case WU_IsEnabledPropertyId: v_bool(out, !n->disabled); break;
    case WU_IsKeyboardFocusablePropertyId: v_bool(out, (n->actions & AX_FOCUS) != 0); break;
    case WU_HasKeyboardFocusPropertyId: v_bool(out, w->focus == n->id && n->role != AXR_WINDOW); break;
    case WU_IsControlElementPropertyId: case WU_IsContentElementPropertyId: v_bool(out, 1); break;
    case WU_IsPasswordPropertyId: v_bool(out, n->role == AXR_PASSWORD); break;
    case WU_IsOffscreenPropertyId: v_bool(out, n->hidden); break;
    case WU_IsRequiredForFormPropertyId: v_bool(out, n->required); break;
    case WU_OrientationPropertyId:
      if (n->role == AXR_SLIDER || n->role == AXR_SCROLLBAR || n->role == AXR_PROGRESS || n->role == AXR_TABLIST || n->role == AXR_TOOLBAR)
        v_i4(out, n->vertical ? OrientationType_Vertical : OrientationType_Horizontal);
      break;
    case WU_LabeledByPropertyId:
      for (int i = 0; i < n->nlabels; ++i) {
        if (!ax_get(w, n->labels[i])) continue;
        IRawElementProviderSimple *label = uia_provider(w->id, n->labels[i]);
        if (label) { out->vt = VT_UNKNOWN; out->punkVal = (IUnknown *)label; }
        break;
      }
      break;
    case WU_ControllerForPropertyId: {
      uint64_t *ids = n->ncontrols ? SDL_malloc((size_t)n->ncontrols * sizeof(uint64_t)) : NULL;
      int count = 0;
      for (int i = 0; ids && i < n->ncontrols; ++i) {
        if (ax_get(w, n->controls[i])) ids[count++] = n->controls[i];
      }
      SAFEARRAY *array = count ? uia_provider_array(w->id, ids, count) : NULL;
      if (array) { out->vt = VT_ARRAY | VT_UNKNOWN; out->parray = array; }
      SDL_free(ids);
      break;
    }
    case WU_IsDialogPropertyId:
      if (n->role == AXR_DIALOG || n->role == AXR_ALERTDIALOG) v_bool(out, 1);
      break;
    default: break;
  }
}

static HRESULT STDMETHODCALLTYPE Simple_GetPatternProvider(IRawElementProviderSimple *This, PATTERNID id, IUnknown **out) {
  UiaNode *u = UIA_OF(This, simple);
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  void *found = NULL;
  switch (id) {
    case WU_InvokePatternId: if (uia_has_invoke(n)) found = &u->invoke; break;
    case WU_TogglePatternId: if (n->toggled >= 0) found = &u->toggle; break;
    case WU_ValuePatternId: if (uia_has_value(n)) found = &u->value; break;
    case WU_RangeValuePatternId: if (uia_has_range(n)) found = &u->range; break;
    case WU_ExpandCollapsePatternId: if (n->expanded >= 0 || (n->actions & (AX_EXPAND | AX_COLLAPSE))) found = &u->expand; break;
    case WU_SelectionItemPatternId: if (uia_has_selection_item(n)) found = &u->selection; break;
    case WU_ScrollItemPatternId: if (n->actions & AX_SCROLL_INTO_VIEW) found = &u->scroll_item; break;
    case WU_SelectionPatternId: if (ax_is_selection_container(w, n)) found = &u->selection_box; break;
    case WU_GridPatternId: if (n->role == AXR_TABLE) found = &u->grid; break;
    case WU_TablePatternId: if (n->role == AXR_TABLE) found = &u->table; break;
    case WU_GridItemPatternId: if (ax_cell_table(w, n)) found = &u->grid_item; break;
    case WU_TableItemPatternId: if (ax_cell_table(w, n)) found = &u->table_item; break;
    case WU_WindowPatternId: if (n->role == AXR_DIALOG || n->role == AXR_ALERTDIALOG) found = &u->window_box; break;
    default: break;
  }
  SDL_UnlockMutex(ax_lock);
  if (found) { *out = (IUnknown *)found; uia_addref(u); }
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE Simple_GetPropertyValue(IRawElementProviderSimple *This, PROPERTYID id, VARIANT *out) {
  UiaNode *u = UIA_OF(This, simple);
  VariantInit(out);
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  uia_property(w, n, id, out);
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE Simple_get_HostRawElementProvider(IRawElementProviderSimple *This, IRawElementProviderSimple **out) {
  UiaNode *u = UIA_OF(This, simple);
  *out = NULL;
  if (u->node_id != 0) return S_OK;
  SDL_LockMutex(ax_lock);
  HWND hwnd = win_hwnd_for(u->window_id);
  SDL_UnlockMutex(ax_lock);
  return hwnd ? UiaHostProviderFromHwnd(hwnd, out) : S_OK;
}

static IRawElementProviderSimpleVtbl simple_vtbl = {
  IRawElementProviderSimple_qi, IRawElementProviderSimple_ar, IRawElementProviderSimple_rl,
  Simple_get_ProviderOptions, Simple_GetPatternProvider, Simple_GetPropertyValue, Simple_get_HostRawElementProvider
};

// ---- IRawElementProviderFragment ----

UIA_UNKNOWN(IRawElementProviderFragment, fragment)

static IRawElementProviderFragment *uia_fragment(int window_id, uint64_t node_id) {
  UiaNode *u = uia_new(window_id, node_id);
  return u ? &u->fragment : NULL;
}

static HRESULT STDMETHODCALLTYPE Fragment_Navigate(IRawElementProviderFragment *This, enum NavigateDirection dir,
    IRawElementProviderFragment **out) {
  UiaNode *u = UIA_OF(This, fragment);
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  uint64_t target = 0;
  int found = 0;
  AxNode *parent = n->parent == n->id ? NULL : ax_get(w, n->parent);
  switch (dir) {
    case NavigateDirection_Parent:
      if (parent) { target = parent->id; found = 1; }
      break;
    case NavigateDirection_FirstChild: case NavigateDirection_LastChild: {
      int count = ax_visible_children(w, n, NULL, 0);
      uint64_t *ids = count ? SDL_malloc((size_t)count * sizeof(uint64_t)) : NULL;
      if (ids) {
        ax_visible_children(w, n, ids, count);
        target = dir == NavigateDirection_FirstChild ? ids[0] : ids[count - 1];
        found = 1;
      }
      SDL_free(ids);
      break;
    }
    case NavigateDirection_NextSibling: case NavigateDirection_PreviousSibling:
      if (parent) {
        int count = ax_visible_children(w, parent, NULL, 0);
        uint64_t *ids = count ? SDL_malloc((size_t)count * sizeof(uint64_t)) : NULL;
        if (ids) {
          ax_visible_children(w, parent, ids, count);
          for (int i = 0; i < count; ++i) {
            if (ids[i] != n->id) continue;
            int j = dir == NavigateDirection_NextSibling ? i + 1 : i - 1;
            if (j >= 0 && j < count) { target = ids[j]; found = 1; }
            break;
          }
        }
        SDL_free(ids);
      }
      break;
    default: break;
  }
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  if (found) *out = uia_fragment(window_id, target);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE Fragment_GetRuntimeId(IRawElementProviderFragment *This, SAFEARRAY **out) {
  UiaNode *u = UIA_OF(This, fragment);
  *out = NULL;
  if (u->node_id == 0) return S_OK;   // 窗口根的运行时编号由 HWND 提供
  SAFEARRAY *sa = SafeArrayCreateVector(VT_I4, 0, 4);
  if (!sa) return E_OUTOFMEMORY;
  int *p = NULL;
  SafeArrayAccessData(sa, (void **)&p);
  p[0] = UiaAppendRuntimeId;
  p[1] = u->window_id;
  p[2] = (int)(u->node_id & 0xFFFFFFFFu);
  p[3] = (int)(u->node_id >> 32);
  SafeArrayUnaccessData(sa);
  *out = sa;
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE Fragment_get_BoundingRectangle(IRawElementProviderFragment *This, struct UiaRect *out) {
  UiaNode *u = UIA_OF(This, fragment);
  memset(out, 0, sizeof(*out));
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  int x, y, width, height;
  ax_screen_rect(w, n, &x, &y, &width, &height);
  if (n->role == AXR_WINDOW && !n->has_frame) {
    HWND hwnd = win_hwnd_for(w->id);
    RECT client;
    POINT origin = {0, 0};
    if (hwnd && GetClientRect(hwnd, &client)) {
      ClientToScreen(hwnd, &origin);
      x = origin.x; y = origin.y; width = client.right; height = client.bottom;
    }
  }
  out->left = x;
  out->top = y;
  out->width = width;
  out->height = height;
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE Fragment_GetEmbeddedFragmentRoots(IRawElementProviderFragment *This, SAFEARRAY **out) {
  (void)This;
  *out = NULL;
  return S_OK;
}

// 让主窗口收回键盘焦点的自定义消息（`windows_host.h.inc` 的 `host_proc` 处理）
static UINT win_reclaim_focus_message(void) {
  static UINT msg;
  if (!msg) msg = RegisterWindowMessageW(L"MoonbowReclaimFocus");
  return msg;
}

static HRESULT STDMETHODCALLTYPE Fragment_SetFocus(IRawElementProviderFragment *This) {
  UiaNode *u = UIA_OF(This, fragment);
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  int ok = (n->actions & AX_FOCUS) != 0;
  int window_id = w->id;
  HWND hwnd = win_hwnd_for(window_id);
  SDL_UnlockMutex(ax_lock);
  if (ok) {
    // 键盘焦点可能还在原生子控件上：`SetFocus` 要在窗口自己的线程做，投递给主窗口
    if (hwnd) PostMessageW(hwnd, win_reclaim_focus_message(), 0, 0);
    ax_post_action(window_id, u->node_id, 1, 0, NULL);
  }
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE Fragment_get_FragmentRoot(IRawElementProviderFragment *This, IRawElementProviderFragmentRoot **out) {
  UiaNode *u = UIA_OF(This, fragment);
  UiaNode *root = uia_new(u->window_id, 0);
  *out = root ? &root->root : NULL;
  return root ? S_OK : E_OUTOFMEMORY;
}

static IRawElementProviderFragmentVtbl fragment_vtbl = {
  IRawElementProviderFragment_qi, IRawElementProviderFragment_ar, IRawElementProviderFragment_rl,
  Fragment_Navigate, Fragment_GetRuntimeId, Fragment_get_BoundingRectangle, Fragment_GetEmbeddedFragmentRoots,
  Fragment_SetFocus, Fragment_get_FragmentRoot
};

// ---- IRawElementProviderFragmentRoot ----

UIA_UNKNOWN(IRawElementProviderFragmentRoot, root)

static HRESULT STDMETHODCALLTYPE Root_ElementProviderFromPoint(IRawElementProviderFragmentRoot *This, double x, double y,
    IRawElementProviderFragment **out) {
  UiaNode *u = UIA_OF(This, root);
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  AxNode *hit = ax_hit(w, n, (int)SDL_roundf((float)x), (int)SDL_roundf((float)y));
  uint64_t id = hit ? hit->id : 0;
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  *out = uia_fragment(window_id, id);
  return S_OK;
}

static HRESULT STDMETHODCALLTYPE Root_GetFocus(IRawElementProviderFragmentRoot *This, IRawElementProviderFragment **out) {
  UiaNode *u = UIA_OF(This, root);
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  AxNode *focus = w->focus ? ax_get(w, w->focus) : NULL;
  uint64_t id = focus ? focus->id : 0;
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  if (id) *out = uia_fragment(window_id, id);
  return S_OK;
}

static IRawElementProviderFragmentRootVtbl root_vtbl = {
  IRawElementProviderFragmentRoot_qi, IRawElementProviderFragmentRoot_ar, IRawElementProviderFragmentRoot_rl, Root_ElementProviderFromPoint, Root_GetFocus
};

// ---- 模式 ----

// 动作排回主线程。节点没了或没有这个动作返回 UIA_E_ELEMENTNOTAVAILABLE、UIA_E_NOTSUPPORTED。
static HRESULT uia_act(UiaNode *u, unsigned need, int code, double number, const char *text) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  int ok = !need || (n->actions & need);
  int disabled = n->disabled;
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  if (disabled) return UIA_E_ELEMENTNOTENABLED;
  if (!ok) return UIA_E_NOTSUPPORTED;
  ax_post_action(window_id, u->node_id, code, number, text);
  return S_OK;
}

UIA_UNKNOWN(IInvokeProvider, invoke)
static HRESULT STDMETHODCALLTYPE Invoke_Invoke(IInvokeProvider *This) { return uia_act(UIA_OF(This, invoke), AX_PRESS, 0, 0, NULL); }
static IInvokeProviderVtbl invoke_vtbl = {
  IInvokeProvider_qi, IInvokeProvider_ar, IInvokeProvider_rl, Invoke_Invoke
};

UIA_UNKNOWN(IToggleProvider, toggle)
static HRESULT STDMETHODCALLTYPE Toggle_Toggle(IToggleProvider *This) { return uia_act(UIA_OF(This, toggle), AX_PRESS, 0, 0, NULL); }
static HRESULT STDMETHODCALLTYPE Toggle_get_ToggleState(IToggleProvider *This, enum ToggleState *out) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, toggle), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = n->toggled == 1 ? ToggleState_On : n->toggled == 2 ? ToggleState_Indeterminate : ToggleState_Off;
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static IToggleProviderVtbl toggle_vtbl = {
  IToggleProvider_qi, IToggleProvider_ar, IToggleProvider_rl, Toggle_Toggle, Toggle_get_ToggleState
};

UIA_UNKNOWN(IValueProvider, value)
static HRESULT STDMETHODCALLTYPE Value_SetValue(IValueProvider *This, LPCWSTR text) {
  char *utf8 = win_narrow(text);
  HRESULT hr = uia_act(UIA_OF(This, value), AX_SET_VALUE, 5, 0, utf8);
  SDL_free(utf8);
  return hr;
}
static HRESULT STDMETHODCALLTYPE Value_get_Value(IValueProvider *This, BSTR *out) {
  AxWindow *w; AxNode *n;
  *out = NULL;
  if (!uia_acquire(UIA_OF(This, value), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = win_bstr(ax_node_text(n));
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Value_get_IsReadOnly(IValueProvider *This, BOOL *out) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, value), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = n->readonly || !(n->actions & AX_SET_VALUE);
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static IValueProviderVtbl value_vtbl = {
  IValueProvider_qi, IValueProvider_ar, IValueProvider_rl, Value_SetValue, Value_get_Value,
  Value_get_IsReadOnly
};

UIA_UNKNOWN(IRangeValueProvider, range)
static HRESULT STDMETHODCALLTYPE Range_SetValue(IRangeValueProvider *This, double v) {
  UiaNode *u = UIA_OF(This, range);
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  unsigned actions = n->actions;
  double current = n->nv;
  SDL_UnlockMutex(ax_lock);
  if (actions & AX_SET_VALUE) return uia_act(u, AX_SET_VALUE, 4, v, NULL);
  if (v > current && (actions & AX_INCREMENT)) return uia_act(u, AX_INCREMENT, 2, 0, NULL);
  if (v < current && (actions & AX_DECREMENT)) return uia_act(u, AX_DECREMENT, 3, 0, NULL);
  return UIA_E_NOTSUPPORTED;
}
static HRESULT range_get(IRangeValueProvider *This, double *out, int which) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, range), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  switch (which) {
    case 0: *out = n->nv; break;
    case 1: *out = n->has_max ? n->nmax : 100; break;
    case 2: *out = n->has_min ? n->nmin : 0; break;
    default: *out = n->has_step ? n->nstep : 1; break;
  }
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Range_get_Value(IRangeValueProvider *This, double *out) { return range_get(This, out, 0); }
static HRESULT STDMETHODCALLTYPE Range_get_IsReadOnly(IRangeValueProvider *This, BOOL *out) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, range), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = !(n->actions & (AX_SET_VALUE | AX_INCREMENT | AX_DECREMENT));
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Range_get_Maximum(IRangeValueProvider *This, double *out) { return range_get(This, out, 1); }
static HRESULT STDMETHODCALLTYPE Range_get_Minimum(IRangeValueProvider *This, double *out) { return range_get(This, out, 2); }
static HRESULT STDMETHODCALLTYPE Range_get_LargeChange(IRangeValueProvider *This, double *out) { return range_get(This, out, 3); }
static HRESULT STDMETHODCALLTYPE Range_get_SmallChange(IRangeValueProvider *This, double *out) { return range_get(This, out, 3); }
static IRangeValueProviderVtbl range_vtbl = {
  IRangeValueProvider_qi, IRangeValueProvider_ar, IRangeValueProvider_rl, Range_SetValue,
  Range_get_Value, Range_get_IsReadOnly, Range_get_Maximum, Range_get_Minimum, Range_get_LargeChange, Range_get_SmallChange
};

UIA_UNKNOWN(IExpandCollapseProvider, expand)
static HRESULT STDMETHODCALLTYPE Expand_Expand(IExpandCollapseProvider *This) { return uia_act(UIA_OF(This, expand), AX_EXPAND, 9, 0, NULL); }
static HRESULT STDMETHODCALLTYPE Expand_Collapse(IExpandCollapseProvider *This) { return uia_act(UIA_OF(This, expand), AX_COLLAPSE, 10, 0, NULL); }
static HRESULT STDMETHODCALLTYPE Expand_get_State(IExpandCollapseProvider *This, enum ExpandCollapseState *out) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, expand), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = n->expanded < 0 ? ExpandCollapseState_LeafNode : n->expanded ? ExpandCollapseState_Expanded : ExpandCollapseState_Collapsed;
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static IExpandCollapseProviderVtbl expand_vtbl = {
  IExpandCollapseProvider_qi, IExpandCollapseProvider_ar, IExpandCollapseProvider_rl,
  Expand_Expand, Expand_Collapse, Expand_get_State
};

UIA_UNKNOWN(ISelectionItemProvider, selection)
static int uia_selected(UiaNode *u) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return -1;
  int s = n->selected == 1 || n->toggled == 1;
  SDL_UnlockMutex(ax_lock);
  return s;
}
static HRESULT STDMETHODCALLTYPE Selection_Select(ISelectionItemProvider *This) {
  UiaNode *u = UIA_OF(This, selection);
  int s = uia_selected(u);
  if (s < 0) return UIA_E_ELEMENTNOTAVAILABLE;
  return s ? S_OK : uia_act(u, AX_PRESS, 0, 0, NULL);
}
static HRESULT STDMETHODCALLTYPE Selection_AddToSelection(ISelectionItemProvider *This) { return Selection_Select(This); }
static HRESULT STDMETHODCALLTYPE Selection_RemoveFromSelection(ISelectionItemProvider *This) {
  UiaNode *u = UIA_OF(This, selection);
  int s = uia_selected(u);
  if (s < 0) return UIA_E_ELEMENTNOTAVAILABLE;
  return s ? uia_act(u, AX_PRESS, 0, 0, NULL) : S_OK;
}
static HRESULT STDMETHODCALLTYPE Selection_get_IsSelected(ISelectionItemProvider *This, BOOL *out) {
  int s = uia_selected(UIA_OF(This, selection));
  if (s < 0) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = s;
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Selection_get_SelectionContainer(ISelectionItemProvider *This, IRawElementProviderSimple **out) {
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, selection), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  AxNode *container = ax_selection_container(w, n);
  uint64_t id = container ? container->id : 0;
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  if (container) *out = uia_provider(window_id, id);
  return S_OK;
}
static ISelectionItemProviderVtbl selection_vtbl = {
  ISelectionItemProvider_qi, ISelectionItemProvider_ar, ISelectionItemProvider_rl, Selection_Select,
  Selection_AddToSelection, Selection_RemoveFromSelection, Selection_get_IsSelected, Selection_get_SelectionContainer
};

UIA_UNKNOWN(IScrollItemProvider, scroll_item)
static HRESULT STDMETHODCALLTYPE ScrollItem_ScrollIntoView(IScrollItemProvider *This) {
  return uia_act(UIA_OF(This, scroll_item), AX_SCROLL_INTO_VIEW, 8, 0, NULL);
}
static IScrollItemProviderVtbl scroll_item_vtbl = {
  IScrollItemProvider_qi, IScrollItemProvider_ar, IScrollItemProvider_rl, ScrollItem_ScrollIntoView
};

// ---- 选择容器、表格 ----

UIA_UNKNOWN(ISelectionProvider, selection_box)
static HRESULT STDMETHODCALLTYPE SelectionBox_GetSelection(ISelectionProvider *This, SAFEARRAY **out) {
  UiaNode *u = UIA_OF(This, selection_box);
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  int count = ax_selected_items(w, n, NULL, 0);
  uint64_t *ids = count ? SDL_malloc((size_t)count * sizeof(uint64_t)) : NULL;
  if (ids) ax_selected_items(w, n, ids, count); else count = 0;
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  *out = uia_provider_array(window_id, ids, count);
  SDL_free(ids);
  return *out ? S_OK : E_OUTOFMEMORY;
}
static HRESULT STDMETHODCALLTYPE SelectionBox_get_CanSelectMultiple(ISelectionProvider *This, BOOL *out) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, selection_box), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = n->multi;
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE SelectionBox_get_IsSelectionRequired(ISelectionProvider *This, BOOL *out) {
  (void)This;
  *out = FALSE;
  return S_OK;
}
static ISelectionProviderVtbl selection_box_vtbl = {
  ISelectionProvider_qi, ISelectionProvider_ar, ISelectionProvider_rl, SelectionBox_GetSelection,
  SelectionBox_get_CanSelectMultiple, SelectionBox_get_IsSelectionRequired
};

UIA_UNKNOWN(IGridProvider, grid)
static HRESULT STDMETHODCALLTYPE Grid_GetItem(IGridProvider *This, int row, int column, IRawElementProviderSimple **out) {
  UiaNode *u = UIA_OF(This, grid);
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  int rows, cols;
  ax_table_size(w, n, &rows, &cols);
  int inside = row >= 0 && column >= 0 && row < rows && column < cols;
  AxNode *cell = inside ? ax_cell_at(w, n, row, column, AXR_GROUP) : NULL;
  uint64_t id = cell ? cell->id : 0;
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  if (!inside) return E_INVALIDARG;
  if (cell) *out = uia_provider(window_id, id);   // 虚拟化的表没画出来的行没有元素
  return S_OK;
}
static HRESULT grid_count(IGridProvider *This, int *out, int columns) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, grid), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  int rows, cols;
  ax_table_size(w, n, &rows, &cols);
  *out = columns ? cols : rows;
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Grid_get_RowCount(IGridProvider *This, int *out) { return grid_count(This, out, 0); }
static HRESULT STDMETHODCALLTYPE Grid_get_ColumnCount(IGridProvider *This, int *out) { return grid_count(This, out, 1); }
static IGridProviderVtbl grid_vtbl = {
  IGridProvider_qi, IGridProvider_ar, IGridProvider_rl, Grid_GetItem, Grid_get_RowCount, Grid_get_ColumnCount
};

UIA_UNKNOWN(IGridItemProvider, grid_item)
static HRESULT grid_item_get(IGridItemProvider *This, int *out, int which) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, grid_item), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  switch (which) {
    case 0: *out = ax_cell_row(w, n); break;
    case 1: *out = n->col; break;
    case 2: *out = n->rspan; break;
    default: *out = n->cspan; break;
  }
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE GridItem_get_Row(IGridItemProvider *This, int *out) { return grid_item_get(This, out, 0); }
static HRESULT STDMETHODCALLTYPE GridItem_get_Column(IGridItemProvider *This, int *out) { return grid_item_get(This, out, 1); }
static HRESULT STDMETHODCALLTYPE GridItem_get_RowSpan(IGridItemProvider *This, int *out) { return grid_item_get(This, out, 2); }
static HRESULT STDMETHODCALLTYPE GridItem_get_ColumnSpan(IGridItemProvider *This, int *out) { return grid_item_get(This, out, 3); }
static HRESULT STDMETHODCALLTYPE GridItem_get_ContainingGrid(IGridItemProvider *This, IRawElementProviderSimple **out) {
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, grid_item), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  AxNode *table = ax_cell_table(w, n);
  uint64_t id = table ? table->id : 0;
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  if (table) *out = uia_provider(window_id, id);
  return S_OK;
}
static IGridItemProviderVtbl grid_item_vtbl = {
  IGridItemProvider_qi, IGridItemProvider_ar, IGridItemProvider_rl, GridItem_get_Row, GridItem_get_Column,
  GridItem_get_RowSpan, GridItem_get_ColumnSpan, GridItem_get_ContainingGrid
};

// 表的全部行头或列头（`column` 为真时取列头），按行、列号排
static HRESULT uia_table_headers(UiaNode *u, int column, SAFEARRAY **out) {
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  int rows, cols, count = 0;
  ax_table_size(w, n, &rows, &cols);
  int total = column ? cols : rows;
  uint64_t *ids = total > 0 ? SDL_malloc((size_t)total * sizeof(uint64_t)) : NULL;
  for (int i = 0; ids && i < total; ++i) {
    AxNode *h = column ? ax_cell_at(w, n, -1, i, AXR_COLUMNHEADER) : ax_cell_at(w, n, i, -1, AXR_ROWHEADER);
    if (h && (!count || ids[count - 1] != h->id)) ids[count++] = h->id;
  }
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  *out = uia_provider_array(window_id, ids, count);
  SDL_free(ids);
  return *out ? S_OK : E_OUTOFMEMORY;
}

UIA_UNKNOWN(ITableProvider, table)
static HRESULT STDMETHODCALLTYPE Table_GetRowHeaders(ITableProvider *This, SAFEARRAY **out) {
  return uia_table_headers(UIA_OF(This, table), 0, out);
}
static HRESULT STDMETHODCALLTYPE Table_GetColumnHeaders(ITableProvider *This, SAFEARRAY **out) {
  return uia_table_headers(UIA_OF(This, table), 1, out);
}
static HRESULT STDMETHODCALLTYPE Table_get_RowOrColumnMajor(ITableProvider *This, enum RowOrColumnMajor *out) {
  (void)This;
  *out = RowOrColumnMajor_RowMajor;
  return S_OK;
}
static ITableProviderVtbl table_vtbl = {
  ITableProvider_qi, ITableProvider_ar, ITableProvider_rl, Table_GetRowHeaders, Table_GetColumnHeaders,
  Table_get_RowOrColumnMajor
};

// 单元格所在列的列头（或所在行的行头）
static HRESULT uia_cell_headers(UiaNode *u, int column, SAFEARRAY **out) {
  *out = NULL;
  AxWindow *w; AxNode *n;
  if (!uia_acquire(u, &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  AxNode *table = ax_cell_table(w, n);
  int first = column ? n->col : ax_cell_row(w, n), span = column ? n->cspan : n->rspan, count = 0;
  uint64_t *ids = table && span > 0 ? SDL_malloc((size_t)span * sizeof(uint64_t)) : NULL;
  for (int i = first; ids && i < first + span; ++i) {
    AxNode *h = column ? ax_cell_at(w, table, -1, i, AXR_COLUMNHEADER) : ax_cell_at(w, table, i, -1, AXR_ROWHEADER);
    if (h && h != n) ids[count++] = h->id;
  }
  int window_id = w->id;
  SDL_UnlockMutex(ax_lock);
  *out = uia_provider_array(window_id, ids, count);
  SDL_free(ids);
  return *out ? S_OK : E_OUTOFMEMORY;
}

UIA_UNKNOWN(ITableItemProvider, table_item)
static HRESULT STDMETHODCALLTYPE TableItem_GetRowHeaderItems(ITableItemProvider *This, SAFEARRAY **out) {
  return uia_cell_headers(UIA_OF(This, table_item), 0, out);
}
static HRESULT STDMETHODCALLTYPE TableItem_GetColumnHeaderItems(ITableItemProvider *This, SAFEARRAY **out) {
  return uia_cell_headers(UIA_OF(This, table_item), 1, out);
}
static ITableItemProviderVtbl table_item_vtbl = {
  ITableItemProvider_qi, ITableItemProvider_ar, ITableItemProvider_rl, TableItem_GetRowHeaderItems,
  TableItem_GetColumnHeaderItems
};

// ---- 对话框的 `Window` 模式（读屏靠 `IsModal` 知道要停在里面） ----

UIA_UNKNOWN(IWindowProvider, window_box)
static HRESULT STDMETHODCALLTYPE Dialog_SetVisualState(IWindowProvider *This, enum WindowVisualState state) {
  (void)This; (void)state;
  return UIA_E_NOTSUPPORTED;
}
static HRESULT STDMETHODCALLTYPE Dialog_Close(IWindowProvider *This) {
  return uia_act(UIA_OF(This, window_box), AX_DISMISS, 7, 0, NULL);
}
static HRESULT STDMETHODCALLTYPE Dialog_WaitForInputIdle(IWindowProvider *This, int milliseconds, BOOL *out) {
  (void)This; (void)milliseconds;
  *out = TRUE;
  return S_OK;
}
// 对话框不能最大化、最小化，也不是置顶窗口
static HRESULT STDMETHODCALLTYPE Dialog_get_False(IWindowProvider *This, BOOL *out) {
  (void)This;
  *out = FALSE;
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Dialog_get_IsModal(IWindowProvider *This, BOOL *out) {
  AxWindow *w; AxNode *n;
  if (!uia_acquire(UIA_OF(This, window_box), &w, &n)) return UIA_E_ELEMENTNOTAVAILABLE;
  *out = n->modal;
  SDL_UnlockMutex(ax_lock);
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Dialog_get_VisualState(IWindowProvider *This, enum WindowVisualState *out) {
  (void)This;
  *out = WindowVisualState_Normal;
  return S_OK;
}
static HRESULT STDMETHODCALLTYPE Dialog_get_InteractionState(IWindowProvider *This, enum WindowInteractionState *out) {
  (void)This;
  *out = WindowInteractionState_ReadyForUserInteraction;
  return S_OK;
}
static IWindowProviderVtbl window_box_vtbl = {
  IWindowProvider_qi, IWindowProvider_ar, IWindowProvider_rl, Dialog_SetVisualState, Dialog_Close,
  Dialog_WaitForInputIdle, Dialog_get_False, Dialog_get_False, Dialog_get_IsModal, Dialog_get_VisualState,
  Dialog_get_InteractionState, Dialog_get_False
};

static UiaNode *uia_new(int window_id, uint64_t node_id) {
  UiaNode *u = SDL_calloc(1, sizeof(UiaNode));
  if (!u) return NULL;
  u->simple.lpVtbl = &simple_vtbl;
  u->fragment.lpVtbl = &fragment_vtbl;
  u->root.lpVtbl = &root_vtbl;
  u->invoke.lpVtbl = &invoke_vtbl;
  u->toggle.lpVtbl = &toggle_vtbl;
  u->value.lpVtbl = &value_vtbl;
  u->range.lpVtbl = &range_vtbl;
  u->expand.lpVtbl = &expand_vtbl;
  u->selection.lpVtbl = &selection_vtbl;
  u->scroll_item.lpVtbl = &scroll_item_vtbl;
  u->selection_box.lpVtbl = &selection_box_vtbl;
  u->grid.lpVtbl = &grid_vtbl;
  u->grid_item.lpVtbl = &grid_item_vtbl;
  u->table.lpVtbl = &table_vtbl;
  u->table_item.lpVtbl = &table_item_vtbl;
  u->window_box.lpVtbl = &window_box_vtbl;
  u->refs = 1;
  u->window_id = window_id;
  u->node_id = node_id;
  return u;
}

// 窗口根的提供者（WM_GETOBJECT 用）；调用者负责 Release
static IRawElementProviderSimple *uia_provider(int window_id, uint64_t node_id) {
  UiaNode *u = uia_new(window_id, node_id);
  return u ? &u->simple : NULL;
}

// ---- 事件 ----

typedef HRESULT (WINAPI *UiaRaiseNotificationEventFn)(IRawElementProviderSimple *, enum NotificationKind,
    enum NotificationProcessing, BSTR, BSTR);

static void uia_property_changed(int window_id, uint64_t node_id, PROPERTYID property, VARIANT value) {
  IRawElementProviderSimple *p = uia_provider(window_id, node_id);
  if (!p) return;
  VARIANT old;
  VariantInit(&old);
  UiaRaiseAutomationPropertyChangedEvent(p, property, old, value);
  IRawElementProviderSimple_Release(p);
}

static void uia_structure_changed(int window_id, uint64_t node_id) {
  IRawElementProviderSimple *p = uia_provider(window_id, node_id);
  if (!p) return;
  UiaRaiseStructureChangedEvent(p, StructureChangeType_ChildrenInvalidated, NULL, 0);
  IRawElementProviderSimple_Release(p);
}

// 当前项、排序、错误状态、位置这类属性变了：按现值重发。没有了的发 VT_EMPTY
static void uia_attributes_changed(int window_id, uint64_t node_id) {
  static const PROPERTYID properties[] = {
    WU_ItemStatusPropertyId, WU_AriaPropertiesPropertyId, WU_IsDataValidForFormPropertyId, WU_PositionInSetPropertyId,
    WU_SizeOfSetPropertyId, WU_LevelPropertyId, WU_FullDescriptionPropertyId,
  };
  enum { COUNT = sizeof(properties) / sizeof(properties[0]) };
  VARIANT values[COUNT];
  SDL_LockMutex(ax_lock);
  AxWindow *w = ax_find_window(window_id);
  AxNode *n = w ? ax_get(w, node_id) : NULL;
  for (int i = 0; i < COUNT; ++i) {
    VariantInit(&values[i]);
    if (n) uia_property(w, n, properties[i], &values[i]);
  }
  SDL_UnlockMutex(ax_lock);
  if (!n) return;
  for (int i = 0; i < COUNT; ++i) {
    uia_property_changed(window_id, node_id, properties[i], values[i]);
    VariantClear(&values[i]);
  }
}

typedef struct { uint64_t id; unsigned flags; } UiaPending;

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
  int n = w->nchanges, count = 0;
  UiaPending *pending = n ? SDL_malloc((size_t)n * sizeof(UiaPending)) : NULL;
  for (int i = 0; i < n && pending; ++i) {
    if (w->changes[i].flags & AXC_REMOVED) continue;
    pending[count].id = w->changes[i].id;
    pending[count].flags = w->changes[i].flags;
    ++count;
  }
  uint64_t focus = w->focus, prev_focus = w->prev_focus;
  w->nchanges = 0;
  SDL_UnlockMutex(ax_lock);
  if (UiaClientsAreListening()) {
    if (first) uia_structure_changed(id, 0);
    for (int i = 0; i < count; ++i) {
      UiaPending *p = &pending[i];
      if (p->flags & AXC_ADDED) continue;   // 新节点：父节点的 AXC_CHILDREN 已经让 UIA 重读
      SDL_LockMutex(ax_lock);
      AxWindow *wn = ax_find_window(id);
      AxNode *node = wn ? ax_get(wn, p->id) : NULL;
      if (!node) { SDL_UnlockMutex(ax_lock); continue; }
      char *name = (p->flags & AXC_NAME) ? SDL_strdup(ax_node_name(node)) : NULL;
      char *text = (p->flags & AXC_VALUE) ? SDL_strdup(ax_node_text(node)) : NULL;
      double number = node->nv;
      int value_role = ax_is_value_role(node->role, node), editable = ax_is_editable_role(node->role);
      int toggled = node->toggled, expanded = node->expanded, selected = node->selected, disabled = node->disabled;
      SDL_UnlockMutex(ax_lock);
      VARIANT v;
      if (p->flags & AXC_CHILDREN) uia_structure_changed(id, p->id);
      if (name) { VariantInit(&v); v_str(&v, name); uia_property_changed(id, p->id, UIA_NamePropertyId, v); VariantClear(&v); }
      if (p->flags & AXC_VALUE) {
        if (value_role) { VariantInit(&v); v_dbl(&v, number); uia_property_changed(id, p->id, UIA_RangeValueValuePropertyId, v); }
        else if (editable && text) { VariantInit(&v); v_str(&v, text); uia_property_changed(id, p->id, UIA_ValueValuePropertyId, v); VariantClear(&v); }
      }
      if (p->flags & AXC_STATE) {
        if (toggled >= 0) { VariantInit(&v); v_i4(&v, toggled); uia_property_changed(id, p->id, UIA_ToggleToggleStatePropertyId, v); }
        if (expanded >= 0) { VariantInit(&v); v_i4(&v, expanded ? ExpandCollapseState_Expanded : ExpandCollapseState_Collapsed); uia_property_changed(id, p->id, UIA_ExpandCollapseExpandCollapseStatePropertyId, v); }
        if (selected >= 0) { VariantInit(&v); v_bool(&v, selected); uia_property_changed(id, p->id, UIA_SelectionItemIsSelectedPropertyId, v); }
        VariantInit(&v); v_bool(&v, !disabled); uia_property_changed(id, p->id, UIA_IsEnabledPropertyId, v);
      }
      if (p->flags & AXC_ATTR) uia_attributes_changed(id, p->id);
      SDL_free(name);
      SDL_free(text);
    }
    if (focus != prev_focus && focus) {
      IRawElementProviderSimple *p = uia_provider(id, focus);
      if (p) { UiaRaiseAutomationEvent(p, UIA_AutomationFocusChangedEventId); IRawElementProviderSimple_Release(p); }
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

// 公告：UiaRaiseNotificationEvent（Windows 10 1709 起），旧系统上没有这个函数，什么也不做
void gpui_host_ax_announce(int32_t id, moonbit_bytes_t text, int32_t assertive) {
  static UiaRaiseNotificationEventFn raise;
  static int resolved;
  if (!resolved) {
    HMODULE lib = LoadLibraryW(L"UIAutomationCore.dll");
    raise = lib ? (UiaRaiseNotificationEventFn)GetProcAddress(lib, "UiaRaiseNotificationEvent") : NULL;
    resolved = 1;
  }
  if (!raise || !UiaClientsAreListening()) return;
  IRawElementProviderSimple *p = uia_provider(id, 0);
  if (!p) return;
  BSTR display = win_bstr((const char *)text), activity = SysAllocString(L"moonbow-announcement");
  raise(p, NotificationKind_Other, assertive ? NotificationProcessing_ImportantMostRecent : NotificationProcessing_MostRecent,
      display, activity);
  SysFreeString(display);
  SysFreeString(activity);
  IRawElementProviderSimple_Release(p);
}

int32_t gpui_host_ax_wanted(int32_t id) {
  (void)id;
  if (UiaClientsAreListening()) return 1;
  return win_query_fresh(InterlockedCompareExchange64(&win_last_query, 0, 0));
}

// 窗口激活、失去激活：焦点事件交给 UIA
static void win_ax_window_focus(int id, int gained) {
  if (!gained || !UiaClientsAreListening()) return;
  SDL_LockMutex(ax_lock);
  AxWindow *w = ax_find_window(id);
  // 树还没到时不发：客户端回调进来会等树，而画树的正是这个线程
  int ready = w && w->have_tree;
  uint64_t focus = ready ? w->focus : 0;
  SDL_UnlockMutex(ax_lock);
  if (!ready) return;
  IRawElementProviderSimple *p = uia_provider(id, focus);
  if (p) { UiaRaiseAutomationEvent(p, UIA_AutomationFocusChangedEventId); IRawElementProviderSimple_Release(p); }
}
