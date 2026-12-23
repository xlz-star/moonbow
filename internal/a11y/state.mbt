// 语义节点到状态词：各宿主按平台能力挑出要用文字表达的状态（其余走原生属性）。

///|
/// 节点上可以用文字表达的一项状态。
#derive(Eq)
pub(all) enum State {
  /// 勾选、开关状态（`True`、`False`）
  Checked
  /// 勾选的混合态
  Mixed
  /// `aria_current`
  Current
  Expanded
  /// 标题级别、树节点深度
  Level
  /// 一组同类元素里的位置
  Position
  Sort
  /// `has_popup`
  Popup
  Multiselectable
  ReadOnly
  Required
  Invalid
  Busy
}

///|
/// 节点上 `wants` 选中的状态的文字，顺序固定。名字、值、状态描述里已经写了的词不再重复。
pub fn state_words(
  node : @ui.Node,
  words : Words,
  wants : (State) -> Bool,
) -> Array[String] {
  let out : Array[String] = []
  fn add(word : String) -> Unit {
    if !says(node.label(), word) &&
      !says(node.value(), word) &&
      !says(node.state_description(), word) {
      out.push(word)
    }
  }

  match node.toggled() {
    Some(Mixed) => if wants(Mixed) { add(words.mixed) }
    Some(toggled) =>
      if wants(Checked) {
        add(toggle_word(node.role(), toggled is True, words))
      }
    None => ()
  }
  if wants(Current) {
    match node.aria_current() {
      Some(True) => add(words.current)
      Some(Page) => add(words.current_page)
      Some(Step) => add(words.current_step)
      Some(Location) => add(words.current_location)
      Some(Date) => add(words.current_date)
      Some(Time) => add(words.current_time)
      Some(False) | None => ()
    }
  }
  if node.is_expanded() is Some(expanded) && wants(Expanded) {
    add(if expanded { words.expanded } else { words.collapsed })
  }
  if node.level() is Some(level) && wants(Level) {
    add(words.level.replace(old="{0}", new=level.to_string()))
  }
  if node.position_in_set() is Some(position) &&
    node.size_of_set() is Some(size) &&
    wants(Position) {
    add(
      words.position
      .replace(old="{0}", new=position.to_string())
      .replace(old="{1}", new=size.to_string()),
    )
  }
  if node.sort_direction() is Some(direction) && wants(Sort) {
    add(sort_word(direction, words))
  }
  if node.has_popup() is Some(popup) && wants(Popup) {
    add(
      match popup {
        Menu => words.popup_menu
        Listbox => words.popup_listbox
        Tree => words.popup_tree
        Grid => words.popup_grid
        Dialog => words.popup_dialog
      },
    )
  }
  if node.is_multiselectable() && wants(Multiselectable) {
    add(words.multiselectable)
  }
  if node.is_read_only() && wants(ReadOnly) {
    add(words.read_only)
  }
  if node.is_required() && wants(Required) {
    add(words.required)
  }
  if node.invalid() is Some(_) && wants(Invalid) {
    add(words.invalid)
  }
  if node.is_busy() && wants(Busy) {
    add(words.busy)
  }
  out
}

///|
/// 勾选状态的词：开关和可切换按钮说“开 / 关”，其余说“已选中 / 未选中”。
pub fn toggle_word(role : @ui.Role, on : Bool, words : Words) -> String {
  match role {
    Switch | Button | DefaultButton => if on { words.on } else { words.off }
    _ => if on { words.checked } else { words.unchecked }
  }
}

///|
pub fn sort_word(direction : @ui.SortDirection, words : Words) -> String {
  match direction {
    Ascending => words.sorted_ascending
    Descending => words.sorted_descending
    Other => words.sorted
  }
}

///|
/// `text` 按逗号、顿号、句号分段后有没有一段就是 `word`（忽略大小写和首尾空白）。
fn says(text : String?, word : String) -> Bool {
  guard text is Some(text) else { return false }
  let word = word.to_lower()
  let segment = StringBuilder()
  for c in text {
    match c {
      ',' | '，' | '、' | '.' | '。' | ';' | '；' => {
        if segment.to_string().trim().to_lower() == word {
          return true
        }
        segment.reset()
      }
      _ => segment.write_char(c)
    }
  }
  segment.to_string().trim().to_lower() == word
}

///|
/// 节点的说明文字；和要读出来的某个状态词相同时（kit 给排序表头写的“升序”）不再读一遍。
pub fn description_without(node : @ui.Node, spoken : Array[String]) -> String? {
  guard node.description() is Some(description) && !description.is_empty() else {
    return None
  }
  if spoken.any(word => says(Some(description), word)) {
    None
  } else {
    Some(description)
  }
}

///|
/// 有增减动作的节点：不论角色，宿主都要让读屏能触发。
pub fn adjustable(node : @ui.Node) -> Bool {
  node.supports_action(Increment) || node.supports_action(Decrement)
}

///|
pub fn is_text_input(role : @ui.Role) -> Bool {
  match role {
    TextInput
    | MultilineTextInput
    | SearchInput
    | DateInput
    | DateTimeInput
    | WeekInput
    | MonthInput
    | TimeInput
    | EmailInput
    | NumberInput
    | PasswordInput
    | PhoneNumberInput
    | UrlInput => true
    _ => false
  }
}

///|
/// 分组性质的角色：里面的内容各自成元素，读屏进入时读分组的名字和状态。分组的说明、错误
/// 文字通常就是里面的子元素，不再挂到分组上读第二遍。
pub fn is_container(role : @ui.Role) -> Bool {
  match role {
    GenericContainer
    | Pane
    | Window
    | Application
    | Group
    | Section
    | Region
    | Main
    | Navigation
    | Banner
    | Complementary
    | ContentInfo
    | Footer
    | Header
    | Form
    | Document
    | Article
    | Row
    | RowGroup
    | List
    | ListBox
    | Table
    | Grid
    | TreeGrid
    | ListGrid
    | LayoutTable
    | LayoutTableRow
    | Menu
    | MenuBar
    | MenuListPopup
    | TabList
    | TabPanel
    | Toolbar
    | ScrollView
    | Tree
    | Feed
    | DescriptionList
    | RadioGroup
    | Search
    | SectionHeader
    | SectionFooter
    | TitleBar
    | Unknown => true
    _ => false
  }
}
