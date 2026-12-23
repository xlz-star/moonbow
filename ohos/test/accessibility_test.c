// 在宿主机上用假的 ArkUI 接口驱动 ohos/accessibility.c，检查节点表、查询回调、动作队列和事件。
// 运行 `sh ohos/test/run.sh`。

#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <stdbool.h>
#include <stdint.h>
#include <arkui/native_interface_accessibility.h>
#include "accessibility.h"

struct ArkUI_AccessibilityElementInfo {
  int id, parent;
  char type[32], contents[128], text[128], desc[128], hint[128], level[16];
  int actions;
  ArkUI_AccessibleRect rect;
  bool visible, enabled, checkable, checked, selected, clickable, editable, password, scrollable, focusable, focused, a11y_focused;
  int child_count;
  int64_t children[256];
  bool has_range;
  ArkUI_AccessibleRangeInfo range;
  int sel_start, sel_end, item_index, item_count;
};
struct ArkUI_AccessibilityElementInfoList { ArkUI_AccessibilityElementInfo items[256]; int count; };
struct ArkUI_AccessibilityEventInfo { int type; int request_focus; ArkUI_AccessibilityElementInfo info; char announce[128]; };
struct ArkUI_AccessibilityProvider { int dummy; };

static ArkUI_AccessibilityProviderCallbacks *registered;
static struct { int type; int id; int left; int request_focus; char announce[128]; } events[64];
static int event_count;
static ArkUI_AccessibilityProvider fake_provider;

int32_t OH_ArkUI_AccessibilityProviderRegisterCallback(ArkUI_AccessibilityProvider *p, ArkUI_AccessibilityProviderCallbacks *c) { (void)p; registered = c; return 0; }
ArkUI_AccessibilityElementInfo *OH_ArkUI_AddAndGetAccessibilityElementInfo(ArkUI_AccessibilityElementInfoList *l) { ArkUI_AccessibilityElementInfo *e = &l->items[l->count++]; memset(e, 0, sizeof *e); return e; }
ArkUI_AccessibilityElementInfo *OH_ArkUI_CreateAccessibilityElementInfo(void) { return calloc(1, sizeof(ArkUI_AccessibilityElementInfo)); }
void OH_ArkUI_DestoryAccessibilityElementInfo(ArkUI_AccessibilityElementInfo *e) { free(e); }
ArkUI_AccessibilityEventInfo *OH_ArkUI_CreateAccessibilityEventInfo(void) { return calloc(1, sizeof(ArkUI_AccessibilityEventInfo)); }
void OH_ArkUI_DestoryAccessibilityEventInfo(ArkUI_AccessibilityEventInfo *e) { free(e); }
int32_t OH_ArkUI_AccessibilityEventSetEventType(ArkUI_AccessibilityEventInfo *e, ArkUI_AccessibilityEventType t) { e->type = t; return 0; }
int32_t OH_ArkUI_AccessibilityEventSetElementInfo(ArkUI_AccessibilityEventInfo *e, ArkUI_AccessibilityElementInfo *i) { e->info = *i; return 0; }
int32_t OH_ArkUI_AccessibilityEventSetTextAnnouncedForAccessibility(ArkUI_AccessibilityEventInfo *e, const char *t) { strncpy(e->announce, t, 127); return 0; }
int32_t OH_ArkUI_AccessibilityEventSetRequestFocusId(ArkUI_AccessibilityEventInfo *e, int32_t id) { e->request_focus = id; return 0; }
void OH_ArkUI_SendAccessibilityAsyncEvent(ArkUI_AccessibilityProvider *p, ArkUI_AccessibilityEventInfo *e, void (*cb)(int32_t)) {
  (void)p; (void)cb;
  events[event_count].type = e->type; events[event_count].id = e->info.id; events[event_count].left = e->info.rect.leftTopX;
  events[event_count].request_focus = e->request_focus;
  strcpy(events[event_count].announce, e->announce); event_count++;
}
static char *g_setText, *g_begin, *g_end, *g_offset;
int32_t OH_ArkUI_FindAccessibilityActionArgumentByKey(ArkUI_AccessibilityActionArguments *a, const char *key, char **value) {
  (void)a; char *v = !strcmp(key, "setText") ? g_setText : !strcmp(key, "selectTextBegin") ? g_begin : !strcmp(key, "selectTextEnd") ? g_end : !strcmp(key, "offset") ? g_offset : NULL;
  if (!v) return -1; *value = v; return 0;
}
#define SETTER(name, type, field) int32_t OH_ArkUI_AccessibilityElementInfoSet##name(ArkUI_AccessibilityElementInfo *e, type v) { e->field = v; return 0; }
SETTER(ElementId, int32_t, id) SETTER(ParentId, int32_t, parent) SETTER(Visible, bool, visible) SETTER(Enabled, bool, enabled)
SETTER(Checkable, bool, checkable) SETTER(Checked, bool, checked) SETTER(Selected, bool, selected) SETTER(Editable, bool, editable)
SETTER(IsPassword, bool, password) SETTER(Scrollable, bool, scrollable) SETTER(Focusable, bool, focusable) SETTER(Focused, bool, focused)
SETTER(AccessibilityFocused, bool, a11y_focused) SETTER(Clickable, bool, clickable) SETTER(CurrentItemIndex, int32_t, item_index)
SETTER(ItemCount, int32_t, item_count) SETTER(SelectedTextStart, int32_t, sel_start) SETTER(SelectedTextEnd, int32_t, sel_end)
int32_t OH_ArkUI_AccessibilityElementInfoSetLongClickable(ArkUI_AccessibilityElementInfo *e, bool v) { (void)e; (void)v; return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetComponentType(ArkUI_AccessibilityElementInfo *e, const char *s) { strncpy(e->type, s, 31); return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetContents(ArkUI_AccessibilityElementInfo *e, const char *s) { strncpy(e->contents, s, 127); return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetAccessibilityText(ArkUI_AccessibilityElementInfo *e, const char *s) { strncpy(e->text, s, 127); return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetAccessibilityDescription(ArkUI_AccessibilityElementInfo *e, const char *s) { strncpy(e->desc, s, 127); return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetHintText(ArkUI_AccessibilityElementInfo *e, const char *s) { strncpy(e->hint, s, 127); return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetAccessibilityLevel(ArkUI_AccessibilityElementInfo *e, const char *s) { strncpy(e->level, s, 15); return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetOperationActions(ArkUI_AccessibilityElementInfo *e, int32_t n, ArkUI_AccessibleAction *a) { e->actions = 0; for (int i = 0; i < n; i++) e->actions |= a[i].actionType; return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetScreenRect(ArkUI_AccessibilityElementInfo *e, ArkUI_AccessibleRect *r) { e->rect = *r; return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetChildNodeIds(ArkUI_AccessibilityElementInfo *e, int32_t n, int64_t *ids) { e->child_count = n; memcpy(e->children, ids, (size_t)n * 8); return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetRangeInfo(ArkUI_AccessibilityElementInfo *e, ArkUI_AccessibleRangeInfo *r) { e->has_range = true; e->range = *r; return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetGridInfo(ArkUI_AccessibilityElementInfo *e, ArkUI_AccessibleGridInfo *g) { (void)e; (void)g; return 0; }
int32_t OH_ArkUI_AccessibilityElementInfoSetGridItemInfo(ArkUI_AccessibilityElementInfo *e, ArkUI_AccessibleGridItemInfo *g) { (void)e; (void)g; return 0; }

// ---- MoonBit 一侧 ----
void gpui_ohos_a11y_begin(int32_t, int64_t);
void gpui_ohos_a11y_node(int64_t, moonbit_string_t, int32_t, int32_t, double, double, double, double, moonbit_string_t, moonbit_string_t, moonbit_string_t, moonbit_string_t);
void gpui_ohos_a11y_child(int64_t);
void gpui_ohos_a11y_range(double, double, double);
void gpui_ohos_a11y_selection(int32_t, int32_t);
void gpui_ohos_a11y_end(void);
void gpui_ohos_a11y_announce(moonbit_string_t, int32_t);
void gpui_ohos_a11y_scroll(double, double, double, double);
void gpui_ohos_a11y_relation(int32_t, int64_t);
void gpui_ohos_a11y_collection(int32_t, int32_t, int32_t, int32_t, int32_t, int32_t, int32_t, int32_t);

static moonbit_string_t ms(const char *s) {
  uint16_t units[256];
  int k = 0;
  for (const unsigned char *p = (const unsigned char *)s; *p && k < 254;) {
    uint32_t c; int len;
    if (*p < 0x80) { c = *p; len = 1; }
    else if (*p < 0xE0) { c = ((*p & 0x1F) << 6) | (p[1] & 0x3F); len = 2; }
    else if (*p < 0xF0) { c = ((*p & 0x0F) << 12) | ((p[1] & 0x3F) << 6) | (p[2] & 0x3F); len = 3; }
    else { c = ((*p & 0x07) << 18) | ((p[1] & 0x3F) << 12) | ((p[2] & 0x3F) << 6) | (p[3] & 0x3F); len = 4; }
    if (c >= 0x10000) { units[k++] = (uint16_t)(0xD800 + ((c - 0x10000) >> 10)); units[k++] = (uint16_t)(0xDC00 + (c & 0x3FF)); }
    else units[k++] = (uint16_t)c;
    p += len;
  }
  moonbit_string_t out = moonbit_make_string_raw(k);
  for (int i = 0; i < k; i++) out[i] = units[i];
  return out;
}
#define BUTTON_FLAGS (1 | 512)
#define CLICK 0x10
#define FOCUSES (0x40 | 0x80)
static void node(int64_t id, const char *type, int flags, int actions, double x0, double y0, double x1, double y1,
                 const char *label, const char *value) {
  moonbit_string_t t = ms(type), l = ms(label), v = ms(value), d = ms(""), h = ms("");
  gpui_ohos_a11y_node(id, t, flags, actions, x0, y0, x1, y1, l, v, d, h);
}

static int actions_seen[16], action_count;
static uint16_t action_units[16][8]; static int action_len[16];
static int64_t action_nid[16]; static int action_a[16], action_b[16];
static int32_t on_action(int64_t nid, int32_t action, moonbit_string_t text, int32_t a, int32_t b) {
  action_nid[action_count] = nid; actions_seen[action_count] = action; action_a[action_count] = a; action_b[action_count] = b;
  int n = Moonbit_array_length(text); action_len[action_count] = n; for (int i = 0; i < n && i < 8; i++) action_units[action_count][i] = text[i];
  action_count++; return 1;
}
static int woke, touched;
static void wake(void) { woke++; }
static void before(void) { touched++; }

static ArkUI_AccessibilityElementInfo *find(ArkUI_AccessibilityElementInfoList *l, int id) {
  for (int i = 0; i < l->count; i++) if (l->items[i].id == id) return &l->items[i];
  return NULL;
}
static int has_event(int type) { for (int i = 0; i < event_count; i++) if (events[i].type == type) return 1; return 0; }

static void test_basics(void) {
  assert(gpui_ohos_a11y_available() == 0);
  gpui_ohos_a11y_geometry(10, 20, 2);
  assert(gpui_ohos_a11y_provide(&fake_provider) == 0 && registered && gpui_ohos_a11y_available());

  // 整棵树：根 0 → 按钮 100、文字 101、滚动视图 102、隐藏节点 103、文本框 104（子节点 TextRun 105）
  //        滚动视图 → 列表项 110（在裁剪之外）、111（可见）
  gpui_ohos_a11y_begin(1, 104);
  node(0, "Stack", 1, 0, 0, 0, 400, 800, "", "");
  gpui_ohos_a11y_child(100); gpui_ohos_a11y_child(101); gpui_ohos_a11y_child(102); gpui_ohos_a11y_child(103); gpui_ohos_a11y_child(104);
  node(100, "Button", BUTTON_FLAGS, CLICK | FOCUSES, 10, 10, 110, 50, "加一 +", "");
  node(101, "Text", 1 | 512, 0x40 | 0x80, 10, 60, 110, 90, "", "0");
  node(102, "Scroll", 1 | 64 | 256, 0x100 | 0x40 | 0x80, 0, 100, 400, 300, "", "");
  gpui_ohos_a11y_child(110); gpui_ohos_a11y_child(111);
  node(110, "ListItem", 1 | 512, FOCUSES, 0, 20, 400, 80, "上面看不到", "");
  node(111, "ListItem", 1 | 512, CLICK | FOCUSES, 0, 150, 400, 200, "第二行", "");
  node(103, "Button", 1 | 128 | 512, CLICK, 0, 0, 5, 5, "隐藏的", "");
  node(104, "TextInput", 1 | 16 | 512 | 2048, 0x40 | 0x80 | 0x4000 | 0x2000 | 0x100000 | CLICK, 10, 310, 390, 350, "姓名", "张三");
  gpui_ohos_a11y_child(105); gpui_ohos_a11y_selection(1, 2);
  node(105, "Text", 128, 0, 10, 310, 390, 350, "", "张三");
  gpui_ohos_a11y_end();
  assert(has_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_PAGE_STATE_UPDATE));

  ArkUI_AccessibilityElementInfoList *list = calloc(1, sizeof *list);
  assert(registered->findAccessibilityNodeInfosById(-1, ARKUI_ACCESSIBILITY_NATIVE_SEARCH_MODE_PREFETCH_RECURSIVE_CHILDREN, 1, list) == 0);
  ArkUI_AccessibilityElementInfo *root = find(list, 0);
  assert(root && root->parent == -2100000 && root->visible && root->enabled && !strcmp(root->level, "no"));
  assert(root->child_count == 4);   // 隐藏的 103 不算
  int text_aid = (int)root->children[1], input_aid = (int)root->children[3];
  int button_aid = (int)root->children[0];
  ArkUI_AccessibilityElementInfo *button = find(list, button_aid);
  assert(button && button->parent == 0 && !strcmp(button->type, "Button") && !strcmp(button->text, "加一 +"));
  assert(button->clickable && !strcmp(button->level, "yes"));
  // 矩形 = 画布坐标 × 缩放 2，相对 XComponent（画布原点由 ArkUI 加）
  assert(button->rect.leftTopX == 20 && button->rect.leftTopY == 20 && button->rect.rightBottomX == 220 && button->rect.rightBottomY == 100);
  // 层序：根的 4 个子节点排在任何孙节点前面
  for (int i = 1; i <= 4; i++) assert(list->items[i].parent == 0);
  assert(list->items[5].parent != 0 && list->items[6].parent != 0);
  ArkUI_AccessibilityElementInfo *text = find(list, text_aid);
  assert(!strcmp(text->contents, "0") && text->text[0] == 0);
  ArkUI_AccessibilityElementInfo *scroll = find(list, (int)root->children[2]);
  assert(scroll->scrollable && scroll->child_count == 2);
  ArkUI_AccessibilityElementInfo *top = find(list, (int)scroll->children[0]);
  ArkUI_AccessibilityElementInfo *second = find(list, (int)scroll->children[1]);
  assert(!top->visible);            // 110 在滚动视图（y 100–300）之外
  assert(second->visible && second->rect.leftTopY == 300);
  ArkUI_AccessibilityElementInfo *input = find(list, input_aid);
  assert(input->editable && input->focusable && input->focused && input->sel_start == 1 && input->sel_end == 2);
  assert(!strcmp(input->contents, "张三") && !strcmp(input->text, "姓名") && input->child_count == 0);
  assert(list->count == 1 + 4 + 2);  // 根、4 个子节点、2 个列表项
  int second_id = second->id;

  // 增量：只改边界不发内容事件；改名字发内容事件
  event_count = 0;
  gpui_ohos_a11y_begin(0, 104);
  node(100, "Button", BUTTON_FLAGS, CLICK | FOCUSES, 10, 12, 110, 52, "加一 +", "");
  gpui_ohos_a11y_end();
  assert(event_count == 0);
  gpui_ohos_a11y_begin(0, 104);
  node(100, "Button", BUTTON_FLAGS, CLICK | FOCUSES, 10, 12, 110, 52, "加二 +", "");
  gpui_ohos_a11y_end();
  assert(has_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_PAGE_CONTENT_UPDATE));
  // 只有按钮变了：事件发在按钮上，不是根节点
  for (int i = 0; i < event_count; i++)
    if (events[i].type == ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_PAGE_CONTENT_UPDATE) assert(events[i].id == button_aid);
  // 两个节点在不同分支里变化：事件发在它们的共同祖先上
  event_count = 0;
  gpui_ohos_a11y_begin(0, 104);
  node(100, "Button", BUTTON_FLAGS, CLICK | FOCUSES, 10, 12, 110, 52, "加三 +", "");
  node(111, "ListItem", 1 | 512, CLICK | FOCUSES, 0, 150, 400, 200, "第二行改", "");
  gpui_ohos_a11y_end();
  assert(event_count == 1 && events[0].id == 0);
  gpui_ohos_a11y_begin(0, 104);
  node(111, "ListItem", 1 | 512, CLICK | FOCUSES, 0, 150, 400, 200, "第二行", "");
  gpui_ohos_a11y_end();
  // 文本框的值变化：TEXT_UPDATE
  event_count = 0;
  gpui_ohos_a11y_begin(0, 104);
  node(104, "TextInput", 1 | 16 | 512 | 2048, 0x40 | 0x80 | 0x4000 | 0x2000 | 0x100000 | CLICK, 10, 310, 390, 350, "姓名", "张三丰");
  gpui_ohos_a11y_child(105); gpui_ohos_a11y_selection(1, 2);
  gpui_ohos_a11y_end();
  assert(has_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_TEXT_UPDATE));
  // 焦点变化：FOCUS_NODE_UPDATE
  event_count = 0;
  gpui_ohos_a11y_begin(0, 100);
  gpui_ohos_a11y_end();
  assert(has_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_FOCUS_NODE_UPDATE));
  // 键盘焦点事件带屏幕坐标：ArkUI 不给它加宿主偏移
  for (int i = 0; i < event_count; i++)
    if (events[i].type == ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_FOCUS_NODE_UPDATE) assert(events[i].left == 20 + 10);

  // 查询当前聚焦、下一个可聚焦
  ArkUI_AccessibilityElementInfo *one = calloc(1, sizeof *one);
  assert(registered->findFocusedAccessibilityNode(-1, ARKUI_ACCESSIBILITY_NATIVE_FOCUS_TYPE_INPUT, 2, one) == 0 && one->id == button_aid);
  assert(registered->findFocusedAccessibilityNode(-1, ARKUI_ACCESSIBILITY_NATIVE_FOCUS_TYPE_ACCESSIBILITY, 2, one) != 0);
  memset(one, 0, sizeof *one);
  assert(registered->findNextFocusAccessibilityNode(-1, ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_FORWARD, 3, one) == 0 && one->id == button_aid);
  memset(one, 0, sizeof *one);
  assert(registered->findNextFocusAccessibilityNode(button_aid, ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_FORWARD, 3, one) == 0 && one->id == text_aid);
  memset(one, 0, sizeof *one);
  assert(registered->findNextFocusAccessibilityNode(-1, ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_BACKWARD, 3, one) == 0 && one->id == input_aid);
  memset(one, 0, sizeof *one);
  // 最后一个再往后：没有
  assert(registered->findNextFocusAccessibilityNode(input_aid, ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_FORWARD, 3, one) != 0);

  // 按文字查找
  memset(list, 0, sizeof *list);
  assert(registered->findAccessibilityNodeInfosByText(-1, "第二", 4, list) == 0 && list->count == 1 && list->items[0].id == second_id);

  // 动作：点击排队，唤醒 UI 线程；drain 把它交给 MoonBit
  woke = touched = action_count = 0; event_count = 0;
  assert(registered->executeAccessibilityAction(button_aid, ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_CLICK, NULL, 5) == 0);
  assert(woke == 1 && action_count == 0);
  assert(registered->executeAccessibilityAction(button_aid, ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_TEXT, NULL, 5) != 0);  // 节点不支持
  gpui_ohos_a11y_drain();
  assert(touched == 1 && action_count == 1 && action_nid[0] == 100 && actions_seen[0] == CLICK);
  assert(has_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_CLICKED));
  // 设值与选区的参数
  action_count = 0; g_setText = "新值😀"; g_begin = "1"; g_end = "3"; g_offset = "2";
  assert(registered->executeAccessibilityAction(input_aid, ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_TEXT, (void *)1, 6) == 0);
  assert(registered->executeAccessibilityAction(input_aid, ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SELECT_TEXT, (void *)1, 6) == 0);
  assert(registered->executeAccessibilityAction(input_aid, ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_SET_CURSOR_POSITION, (void *)1, 6) == 0);
  gpui_ohos_a11y_drain();
  assert(action_count == 3 && action_nid[0] == 104 && action_len[0] == 4 && action_units[0][0] == 0x65B0 && action_units[0][1] == 0x503C && action_units[0][2] == 0xD83D && action_units[0][3] == 0xDE00 && action_len[1] == 0);
  assert(action_a[1] == 1 && action_b[1] == 3 && action_a[2] == 2);
  // 读屏焦点
  event_count = 0;
  assert(registered->executeAccessibilityAction(button_aid, ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_GAIN_ACCESSIBILITY_FOCUS, NULL, 7) == 0);
  gpui_ohos_a11y_drain();
  assert(has_event(ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_ACCESSIBILITY_FOCUSED));
  memset(one, 0, sizeof *one);
  assert(registered->findFocusedAccessibilityNode(-1, ARKUI_ACCESSIBILITY_NATIVE_FOCUS_TYPE_ACCESSIBILITY, 8, one) == 0 && one->id == button_aid && one->a11y_focused);
  assert(registered->clearFocusedFocusAccessibilityNode() == 0);
  assert(registered->findFocusedAccessibilityNode(-1, ARKUI_ACCESSIBILITY_NATIVE_FOCUS_TYPE_ACCESSIBILITY, 8, one) != 0);

  // 光标位置
  int32_t cursor = -1;
  assert(registered->getAccessibilityNodeCursorPosition(input_aid, 9, &cursor) == 0 && cursor == 2);

  // 公告
  event_count = 0;
  gpui_ohos_a11y_announce(ms("已保存"), 0);
  assert(event_count == 1 && events[0].type == ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_ANNOUNCE_FOR_ACCESSIBILITY && !strcmp(events[0].announce, "已保存"));

  // 子节点消失：从根的 children 里去掉 101 后，该节点被释放，查询失败
  gpui_ohos_a11y_begin(0, 100);
  node(0, "Stack", 1, 0, 0, 0, 400, 800, "", "");
  gpui_ohos_a11y_child(100); gpui_ohos_a11y_child(102); gpui_ohos_a11y_child(104);
  gpui_ohos_a11y_end();
  memset(list, 0, sizeof *list);
  assert(registered->findAccessibilityNodeInfosById(text_aid, 0, 10, list) != 0);
  assert(registered->findAccessibilityNodeInfosById(-1, 0, 10, list) == 0 && list->items[0].child_count == 3);

  // 全量更新替换整棵树；释放 provider 后事件不再发送
  gpui_ohos_a11y_begin(1, 0);
  node(0, "Stack", 1, 0, 0, 0, 10, 10, "", "");
  gpui_ohos_a11y_end();
  assert(registered->findAccessibilityNodeInfosById(button_aid, 0, 11, list) != 0);
  gpui_ohos_a11y_release();
  event_count = 0;
  gpui_ohos_a11y_announce(ms("x"), 1);
  assert(event_count == 0 && !gpui_ohos_a11y_available());
}

#include "virtual_list.inc"
#include "gallery_page1.inc"
#include "gallery_replay.inc"

int main(void) {
  gpui_ohos_a11y_setup(wake, before, on_action);
  // 重放放在最前面：节点编号从 1 开始分配，和设备上记录的编号一致
  assert(gpui_ohos_a11y_provide(&fake_provider) == 0);
  test_gallery_replay();
  gpui_ohos_a11y_release();
  test_basics();
  gpui_ohos_a11y_geometry(0, 0, 1);
  assert(gpui_ohos_a11y_provide(&fake_provider) == 0);
  test_virtual_list();
  printf("accessibility test ok\n");
  return 0;
}
void moonbit_panic(void) { abort(); }
