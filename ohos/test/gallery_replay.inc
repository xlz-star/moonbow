// 用画廊第一页的整棵语义树重放读屏的顺序浏览。模拟器上见过一次焦点从“保存”跳回“已选中”，这里
// 断言节点表一侧给出的顺序和父子关系：向后走每个节点恰好一次，向前走是它的逆序，预取列表里父节点
// 总在子节点前面。

#define WALK_MAX 256

// 从头（或从尾）按顺序焦点走完整棵树，同一个节点不能出现两次；返回节点数
static int walk(int direction, int *ids, ArkUI_AccessibilityElementInfo *one) {
  int count = 0, id = -1;
  for (;;) {
    memset(one, 0, sizeof *one);
    if (registered->findNextFocusAccessibilityNode(id, direction, 1, one) != 0) return count;
    id = one->id;
    assert(count < WALK_MAX);
    for (int i = 0; i < count; i++) assert(ids[i] != id);
    ids[count++] = id;
  }
}

static void test_gallery_replay(void) {
  gallery_page1();
  gpui_ohos_a11y_end();
  ArkUI_AccessibilityElementInfo *one = calloc(1, sizeof *one);
  ArkUI_AccessibilityElementInfoList *list = calloc(1, sizeof *list);
  int forward[WALK_MAX], backward[WALK_MAX];
  int count = walk(ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_FORWARD, forward, one);
  assert(walk(ARKUI_ACCESSIBILITY_NATIVE_DIRECTION_BACKWARD, backward, one) == count);
  for (int i = 0; i < count; i++) assert(backward[i] == forward[count - 1 - i]);

  assert(registered->findAccessibilityNodeInfosById(-1, ARKUI_ACCESSIBILITY_NATIVE_SEARCH_MODE_PREFETCH_RECURSIVE_CHILDREN, 1, list) == 0);
  for (int i = 1; i < list->count; i++) {
    int at = 0;
    while (at < i && list->items[at].id != list->items[i].parent) at++;
    assert(at < i);
  }

  // “保存”前面是这一行的标题“分体”，后面是同一按钮组的下拉钮
  int saved = -1;
  for (int i = 0; i < count; i++) {
    ArkUI_AccessibilityElementInfo *e = find(list, forward[i]);
    assert(e);
    if (!strcmp(e->text, "保存")) {
      assert(saved < 0);
      saved = i;
    }
  }
  assert(saved > 0 && saved + 1 < count);
  assert(!strcmp(find(list, forward[saved - 1])->contents, "分体"));
  assert(!strcmp(find(list, forward[saved + 1])->text, "More"));

  free(list);
  free(one);
}
