///|
test "字形簇序号和 UTF-16 偏移互相换算，代理对和组合字符算一个簇" {
  // 😀 是代理对（2 个码元），é 是 e + 组合重音（2 个码元），都是一个簇
  let text = "a😀e\u{301}b"
  assert_eq(utf16_offset(text, 0), 0)
  assert_eq(utf16_offset(text, 1), 1)
  assert_eq(utf16_offset(text, 2), 3)
  assert_eq(utf16_offset(text, 3), 5)
  assert_eq(utf16_offset(text, 99), 6)
  assert_eq(cluster_index(text, 0), 0)
  assert_eq(cluster_index(text, 1), 1)
  // 落在代理对中间时取这个簇的前边界
  assert_eq(cluster_index(text, 2), 1)
  assert_eq(cluster_index(text, 3), 2)
  assert_eq(cluster_index(text, 6), 4)
}

///|
test "增减借用滚动，展开和文本框聚焦借用点击" {
  let slider = @ui.Node(Slider)
  slider.add_action(Increment)
  slider.add_action(Decrement)
  let mask = arkui_actions(slider, Slider)
  assert_true((mask & ACT_SCROLL_FORWARD) != 0)
  assert_true((mask & ACT_SCROLL_BACKWARD) != 0)
  assert_true((mask & ACT_CLICK) == 0)
  let input = @ui.Node(TextInput)
  input.add_action(Focus)
  input.add_action(SetValue)
  input.add_action(SetTextSelection)
  let mask = arkui_actions(input, TextInput)
  assert_true((mask & ACT_CLICK) != 0)
  assert_true((mask & ACT_SET_TEXT) != 0)
  assert_true((mask & ACT_SELECT_TEXT) != 0)
  assert_true((mask & ACT_SET_CURSOR) != 0)
  // 不是文本框的聚焦节点没有点击
  let focusable = @ui.Node(GenericContainer)
  focusable.add_action(Focus)
  assert_true((arkui_actions(focusable, GenericContainer) & ACT_CLICK) == 0)
  let combo = @ui.Node(ComboBox)
  combo.add_action(Expand)
  assert_true((arkui_actions(combo, ComboBox) & ACT_CLICK) != 0)
}

///|
test "隐藏的节点和 TextRun 连同子树跳过，没有名字的容器读屏不停留" {
  let hidden = @ui.Node(Button)
  hidden.set_hidden()
  assert_true((node_flags(hidden, Button, "") & FLAG_SKIP) != 0)
  let run = @ui.Node(TextRun)
  assert_true((node_flags(run, TextRun, "") & FLAG_SKIP) != 0)
  let container = @ui.Node(GenericContainer)
  assert_true(
    (node_flags(container, GenericContainer, "") & FLAG_IMPORTANT) == 0,
  )
  let named = @ui.Node(GenericContainer)
  named.set_label("设置")
  assert_true((node_flags(named, GenericContainer, "") & FLAG_IMPORTANT) != 0)
  let button = @ui.Node(Button)
  assert_true((node_flags(button, Button, "") & FLAG_IMPORTANT) != 0)
  let disabled = @ui.Node(Button)
  disabled.set_disabled()
  assert_true((node_flags(disabled, Button, "") & FLAG_ENABLED) == 0)
}

///|
fn zh_words() -> @a11y.Words {
  @a11y.Words::of(@i18n.Locale::of("zh-CN"))
}

///|
/// 节点的 `accessibilityDescription`。
fn described(node : @ui.Node) -> String {
  let words = zh_words()
  description_text(node, words, state_parts(node, words, node_type(node)))
}

///|
test "当前项、展开、混合态、标题级别、忙碌念在说明里" {
  let page = @ui.Node(Button)
  page.set_aria_current(Page)
  assert_eq(described(page), "当前页")
  let step = @ui.Node(ListItem)
  step.set_aria_current(Step)
  step.set_position_in_set(2)
  step.set_size_of_set(3)
  // 位置走 currentItemIndex / itemCount，不念两遍
  assert_eq(described(step), "当前步骤")
  let folder = @ui.Node(TreeItem)
  folder.set_expanded(false)
  folder.set_level(3)
  assert_eq(described(folder), "已收起, 3 级")
  let mixed = @ui.Node(CheckBox)
  mixed.set_toggled(Mixed)
  assert_eq(described(mixed), "部分选中")
  assert_true((node_flags(mixed, CheckBox, "") & FLAG_CHECKABLE) == 0)
  let spinner = @ui.Node(ProgressIndicator)
  spinner.set_busy()
  assert_eq(described(spinner), "忙碌")
}

///|
test "弹出、必填、无效、只读、排序、状态描述；下拉选择本来就读弹出" {
  let menu = @ui.Node(Button)
  menu.set_has_popup(Menu)
  assert_eq(described(menu), "弹出菜单")
  let combo = @ui.Node(ComboBox)
  combo.set_has_popup(Listbox)
  assert_eq(described(combo), "")
  let input = @ui.Node(TextInput)
  input.set_required()
  input.set_invalid(True)
  input.set_read_only()
  input.set_state_description("草稿")
  input.set_description("请输入邮箱")
  assert_eq(
    described(input),
    "草稿, 只读, 必填, 输入无效, 请输入邮箱",
  )
  let header = @ui.Node(ColumnHeader)
  header.set_sort_direction(Descending)
  header.set_description("降序")
  assert_eq(described(header), "降序")
  assert_true((node_flags(header, ColumnHeader, "") & FLAG_HEADING) != 0)
}

///|
test "多选表格走 GridInfo，多选树念出来；带状态的分组读屏能停留" {
  let grid = @ui.Node(Grid)
  grid.set_multiselectable()
  assert_true((node_flags(grid, Grid, "") & FLAG_MULTISELECTABLE) != 0)
  assert_eq(described(grid), "")
  let tree = @ui.Node(Tree)
  tree.set_multiselectable()
  assert_eq(described(tree), "可多选")
}

///|
test "有增减动作的节点当作滑块并可停留，步进器仍是计数器" {
  let rating = @ui.Node(RadioGroup)
  rating.add_action(Increment)
  assert_eq(node_type(rating), "Slider")
  assert_true((node_flags(rating, RadioGroup, "") & FLAG_IMPORTANT) != 0)
  assert_true((arkui_actions(rating, RadioGroup) & ACT_SCROLL_FORWARD) != 0)
  let spin = @ui.Node(SpinButton)
  spin.add_action(Increment)
  assert_eq(node_type(spin), "Counter")
  let region = @ui.Node(Region)
  region.add_action(Increment)
  region.add_action(ScrollDown)
  assert_eq(node_type(region), "Column")
}
