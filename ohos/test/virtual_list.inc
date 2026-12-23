// 虚拟列表滚动时行节点进进出出：这种进出不能发内容事件（读屏会丢掉焦点、回到开头），数据真的
// 变了才发；读屏焦点所在的行被回收时，请求把焦点换到它滚出去那一侧边上的行。

// 一帧：根 0 → 列表 200（画布上 y 100–200，可滚动、裁剪子节点），行高 25。
// `rows` 是这一帧构建出来的行号，行的节点编号是 1000 + 行号；`renamed` 那一行的名字带“改”。
static void list_frame(int full, double offset, double max, const int *rows, int count, int renamed) {
  gpui_ohos_a11y_begin(full, 0);
  if (full) {
    node(0, "Stack", 1, 0, 0, 0, 400, 800, "", "");
    gpui_ohos_a11y_child(200);
  }
  node(200, "Scroll", 1 | 64 | 256, 0, 0, 100, 400, 200, "", "");
  gpui_ohos_a11y_scroll(0, offset, 0, max);
  for (int i = 0; i < count; i++) gpui_ohos_a11y_child(1000 + rows[i]);
  for (int i = 0; i < count; i++) {
    char label[32];
    snprintf(label, sizeof label, "行%02d%s", rows[i], rows[i] == renamed ? "改" : "");
    double y = 100 + rows[i] * 25 - offset;
    node(1000 + rows[i], "Button", BUTTON_FLAGS, CLICK | FOCUSES, 0, y, 400, y + 25, label, "");
  }
  event_count = 0;
  gpui_ohos_a11y_end();
}

// 名字里含 `text` 的节点的元素编号
static int aid_of(const char *text) {
  ArkUI_AccessibilityElementInfoList *list = calloc(1, sizeof *list);
  assert(registered->findAccessibilityNodeInfosByText(-1, text, 1, list) == 0 && list->count == 1);
  int aid = list->items[0].id;
  free(list);
  return aid;
}

// 这一帧恰好发了一个内容事件，落在 `aid` 上
static void assert_content(int aid) {
  int found = 0;
  for (int i = 0; i < event_count; i++)
    if (events[i].type == ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_PAGE_CONTENT_UPDATE) {
      assert(events[i].id == aid);
      found++;
    }
  assert(found == 1);
}

static void test_virtual_list(void) {
  list_frame(1, 0, 1000, (int[]){0, 1, 2, 3}, 4, -1);
  ArkUI_AccessibilityElementInfo *one = calloc(1, sizeof *one);
  ArkUI_AccessibilityElementInfoList *found = calloc(1, sizeof *found);
  assert(registered->findAccessibilityNodeInfosById(aid_of("行00"), 0, 1, found) == 0);
  int list_aid = found->items[0].parent;

  // 滚一行、滚过一屏以上：首尾进出的行不打扰读屏
  list_frame(0, 25, 1000, (int[]){1, 2, 3, 4}, 4, -1);
  assert(event_count == 0);
  list_frame(0, 300, 1000, (int[]){12, 13, 14, 15}, 4, -1);
  assert(event_count == 0);

  // 读屏焦点所在的行从上面滚出去：焦点换到现在的第一行
  int focused = aid_of("行12");
  action_count = 0;
  assert(registered->executeAccessibilityAction(focused, ARKUI_ACCESSIBILITY_NATIVE_ACTION_TYPE_GAIN_ACCESSIBILITY_FOCUS, NULL, 2) == 0);
  gpui_ohos_a11y_drain();
  list_frame(0, 325, 1000, (int[]){13, 14, 15, 16}, 4, -1);
  int next = aid_of("行13");
  assert(event_count == 1 && events[0].type == ARKUI_ACCESSIBILITY_NATIVE_EVENT_TYPE_REQUEST_ACCESSIBILITY_FOCUS);
  assert(events[0].request_focus == next);
  memset(one, 0, sizeof *one);
  assert(registered->findFocusedAccessibilityNode(-1, ARKUI_ACCESSIBILITY_NATIVE_FOCUS_TYPE_ACCESSIBILITY, 3, one) == 0 && one->id == next);
  assert(registered->clearFocusedFocusAccessibilityNode() == 0);

  // 滚动的同时某一行的内容变了：事件只落在那一行上
  list_frame(0, 350, 1000, (int[]){14, 15, 16, 17}, 4, 15);
  assert_content(aid_of("行15"));
  // 数据总量变了（内容总高跟着变）：列表发内容事件
  list_frame(0, 375, 1100, (int[]){15, 16, 17, 18}, 4, 15);
  assert_content(list_aid);
  // 滚动的同时中间插进一行：不是首尾进出
  list_frame(0, 400, 1100, (int[]){16, 40, 17, 18}, 4, 15);
  assert_content(list_aid);
  // 没有滚动，行被删掉
  list_frame(0, 400, 1100, (int[]){16, 17, 18}, 3, 15);
  assert_content(list_aid);
  // 只有位置变了
  list_frame(0, 405, 1100, (int[]){16, 17, 18}, 3, 15);
  assert(event_count == 0);

  free(one);
  free(found);
  gpui_ohos_a11y_release();
}
