// 命令面板，移植自 gpui-kit 的 `command/`（Apache-2.0）：一个搜索框加下面按组排列的命令，
// 输入时筛选，上下方向键移动高亮（跳过禁用的、到头绕回），回车确认，Esc 先清空搜索词、
// 再按一次才离开。每个命令有名字、图标、关键词、对勾、快捷键提示（显示动作现在绑定的
// 按键，也可以手写），确认时派发动作或调用回调。
//
// 它建在 `searchable_list` 上：搜索框、虚拟列表、分组标题、空状态、高亮行都来自 `ListState`
// 加 `SearchableListAdapter`，这里只管命令的数据、筛选和行的外观。命令面板通常放在对话框
// 里（`open_dialog`），`Command::bordered(false)` 去掉自带的外框。
//
// 与 gpui-kit 的不同：
//
// - 默认是模糊搜索：搜索词的字符按顺序出现在名字（或关键词）里就算匹配，空白忽略，
//   连续出现的子串优先标出；`Command::fuzzy(false)` 退回 gpui-kit 的“名字或关键词含搜索词”
//   （不分大小写）。匹配的命令保持原来的顺序，不按匹配度重排；
// - 命令面板的状态 `CommandState` 持有命令表，用 `set_entries` 整体换（gpui-kit 每帧由
//   `Command` 元素装进状态）；确认的回调是 `CommandItem::on_select`，不只是动作；
// - 没有 `on_query`、`on_select`（高亮变化）回调，要看搜索词读 `CommandState::query`；
//   `filterable(false)`（外部数据源已经筛过）用 `CommandState::set_entries` 配合
//   `Command::filterable(false)`；
// - 分隔线（`CommandEntry::Separator`）画成下一组上面的一条线，筛选后开头、末尾和连续的分隔线
//   自动去掉；没有组标题、也没有分隔线的相邻命令属于同一段；
// - 读屏里：面板是分组，命令列表是列表框、命令是选项（画了对勾的报选中），读屏的
//   点击和鼠标点命令走同一份确认。

///|
/// 命令面板里的一个命令。
pub struct CommandItem {
  priv label : String
  priv mut icon : @icons.IconName?
  priv mut action : (@ui.Action, String?)?
  priv mut shortcut : String?
  priv mut checked : Bool
  priv mut disabled : Bool
  priv keywords : Array[String]
  priv mut on_select : ((@ui.Window, @ui.App) -> Unit)?
  priv mut content : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
}

///|
/// 新建命令，`label` 是显示和搜索的名字。
pub fn CommandItem::new(label : String) -> CommandItem {
  {
    label,
    icon: None,
    action: None,
    shortcut: None,
    checked: false,
    disabled: false,
    keywords: [],
    on_select: None,
    content: None,
  }
}

///|
pub fn CommandItem::icon(
  self : CommandItem,
  icon : @icons.IconName,
) -> CommandItem {
  self.icon = Some(icon)
  self
}

///|
/// 确认时派发的动作（`Window::dispatch_action`，从焦点处向外找处理它的元素），右边显示它现在
/// 绑定的快捷键，没有绑定时不显示。`context` 是按键上下文，不给时先找不带上下文的全局绑定、
/// 再按焦点现在的位置找，见 `Kbd::binding_for_action`。
pub fn CommandItem::action(
  self : CommandItem,
  action : @ui.Action,
  context? : String,
) -> CommandItem {
  self.action = Some((action, context))
  self
}

///|
/// 手写的快捷键提示（`"cmd-shift-p"` 这样的写法），优先于动作绑定的按键。
pub fn CommandItem::shortcut(
  self : CommandItem,
  shortcut : String,
) -> CommandItem {
  self.shortcut = Some(shortcut)
  self
}

///|
/// 确认时调用（在派发动作之后）。
pub fn CommandItem::on_select(
  self : CommandItem,
  handler : (@ui.Window, @ui.App) -> Unit,
) -> CommandItem {
  self.on_select = Some(handler)
  self
}

///|
/// 右边显示对勾（比如已经打开的选项）。
pub fn CommandItem::checked(self : CommandItem, checked : Bool) -> CommandItem {
  self.checked = checked
  self
}

///|
/// 禁用：灰显，高亮会跳过它，回车、点击都不确认。
pub fn CommandItem::disabled(
  self : CommandItem,
  disabled : Bool,
) -> CommandItem {
  self.disabled = disabled
  self
}

///|
/// 额外的搜索词：名字不匹配时用它们匹配（比如“退出”的关键词有 quit、exit）。
pub fn CommandItem::keywords(
  self : CommandItem,
  keywords : Array[String],
) -> CommandItem {
  self.keywords.append(keywords)
  self
}

///|
/// 自定义这一行的内容（代替图标、名字和快捷键），每帧调用。
pub fn CommandItem::child(
  self : CommandItem,
  builder : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> CommandItem {
  self.content = Some(builder)
  self
}

///|
/// 一组命令：可以有小标题。
pub struct CommandGroup {
  priv mut label : String?
  priv items : Array[CommandItem]
}

///|
pub fn CommandGroup::new() -> CommandGroup {
  { label: None, items: [], }
}

///|
/// 组的小标题。
pub fn CommandGroup::label(self : CommandGroup, label : String) -> CommandGroup {
  self.label = Some(label)
  self
}

///|
pub fn CommandGroup::item(
  self : CommandGroup,
  item : CommandItem,
) -> CommandGroup {
  self.items.push(item)
  self
}

///|
pub fn CommandGroup::items(
  self : CommandGroup,
  items : Array[CommandItem],
) -> CommandGroup {
  self.items.append(items)
  self
}

///|
/// 命令表里的一项：单个命令、一组命令或一条分隔线。
pub(all) enum CommandEntry {
  Item(CommandItem)
  Group(CommandGroup)
  Separator
}

///|
/// 命令面板发出的事件。
#derive(Eq, Debug)
pub(all) enum CommandEvent {
  /// 确认了一个命令，参数是它在命令表里的序号：按 `CommandEntry` 的顺序，把单个命令和各组里的
  /// 命令依次数下来（从 0 起），不受筛选影响
  Confirmed(Int32)
  /// 按了 Esc 且搜索词已经是空的：宿主（比如对话框）该关掉面板了
  Cancelled
}

///|
/// 筛选后的一行。
priv struct CommandRow {
  /// 在命令表里的序号
  index : Int32
  item : CommandItem
}

///|
/// 筛选后的一段：一个组，或者没有组的零散命令。
priv struct CommandSection {
  heading : String?
  /// 上面要画一条分隔线
  separator : Bool
  rows : Array[CommandRow]
}

///|
/// 命令表和筛选的结果，委托、面板状态共享。
priv struct CommandModel {
  mut entries : Array[CommandEntry]
  mut sections : Array[CommandSection]
  mut fuzzy : Bool
  mut filterable : Bool
  mut query : String
  mut empty : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
}

///|
fn CommandItem::matches(
  self : CommandItem,
  query : String,
  fuzzy : Bool,
) -> Bool {
  if query.is_empty() {
    return true
  }
  if command_match_ranges(query, self.label, fuzzy) is Some(_) {
    return true
  }
  self.keywords.any(keyword => {
    command_match_ranges(query, keyword, fuzzy) is Some(_)
  })
}

///|
/// 一个字符的小写形式的第一个字符。
fn command_lower(c : Char) -> Char {
  match lowercase_chars(c).get(0) {
    Some(lower) => lower
    None => c
  }
}

///|
/// `query` 在 `text` 里匹配的位置（UTF-16 偏移的区间，互不重叠），不分大小写；不匹配为
/// `None`。`fuzzy` 为假时 `query` 必须作为连续子串出现；为真时先找连续子串，找不到再
/// 按顺序在 `text` 里找 `query` 的每个字符（空白不算）。
fn command_match_ranges(
  query : String,
  text : String,
  fuzzy : Bool,
) -> Array[(Int32, Int32)]? {
  let contiguous = match_ranges(text, query)
  if !contiguous.is_empty() {
    return Some(contiguous)
  }
  if !fuzzy {
    return None
  }
  let wanted : Array[Char] = []
  for c in query {
    if !c.is_whitespace() {
      wanted.push(command_lower(c))
    }
  }
  if wanted.is_empty() {
    return Some([])
  }
  let ranges : Array[(Int32, Int32)] = []
  let mut next = 0
  let mut offset = 0
  for c in text {
    let len : Int32 = if c.to_int() >= 0x10000 { 2 } else { 1 }
    if next < wanted.length() && command_lower(c) == wanted[next] {
      // 相邻的命中并成一段
      match ranges.last() {
        Some((start, end)) if end == offset =>
          ranges[ranges.length() - 1] = (start, offset + len)
        _ => ranges.push((offset, offset + len))
      }
      next += 1
    }
    offset += len
  }
  if next == wanted.length() {
    Some(ranges)
  } else {
    None
  }
}

///|
/// 按搜索词重新筛选。没有匹配的命令的组整个不显示；分隔线只在前后都有内容时才画。
fn CommandModel::filter(self : CommandModel, query : String) -> Unit {
  let query = query.trim().to_owned()
  self.query = query
  let active = if self.filterable { query } else { "" }
  let sections : Array[CommandSection] = []
  let mut index = 0
  // 零散命令：连续的算同一段，遇到分隔线、组就断开
  let mut loose : Array[CommandRow] = []
  let mut pending_separator = false
  let flush_loose = () => {
    if !loose.is_empty() {
      sections.push({
        heading: None,
        separator: pending_separator && !sections.is_empty(),
        rows: loose,
      })
      pending_separator = false
      loose = []
    }
  }
  for entry in self.entries {
    match entry {
      Separator => {
        flush_loose()
        pending_separator = !sections.is_empty()
      }
      Item(item) => {
        if item.matches(active, self.fuzzy) {
          loose.push({ index, item, })
        }
        index += 1
      }
      Group(group) => {
        flush_loose()
        let rows : Array[CommandRow] = []
        for item in group.items {
          if item.matches(active, self.fuzzy) {
            rows.push({ index, item, })
          }
          index += 1
        }
        if !rows.is_empty() {
          sections.push({
            heading: group.label,
            separator: pending_separator && !sections.is_empty(),
            rows,
          })
          pending_separator = false
        }
      }
    }
  }
  flush_loose()
  self.sections = sections
}

///|
fn CommandModel::row_at(self : CommandModel, ix : IndexPath) -> CommandRow? {
  if ix.section >= 0 && ix.section < self.sections.length() {
    let rows = self.sections[ix.section].rows
    if ix.row >= 0 && ix.row < rows.length() {
      return Some(rows[ix.row])
    }
  }
  None
}

///|
/// 一行的内容：图标、名字（匹配的部分高亮）、快捷键提示。
fn CommandItem::row_content(
  self : CommandItem,
  query : String,
  fuzzy : Bool,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  if self.content is Some(build) {
    return build(window, app)
  }
  let theme = Theme::global()
  let row = h_flex().flex_row_dir(app).w_full().min_w(0.0).gap(8.0)
  if self.icon is Some(icon) {
    row.child(
      @icons.icon(icon)
      .size(rem(1.0))
      .decorative()
      .text_color(theme.colors.muted_foreground),
    )
    |> ignore
  }
  let label = if query.is_empty() {
    @ui.styled_text(self.label)
  } else {
    let styled = @ui.styled_text(self.label)
    let style = @ui.HighlightStyle::new(
      color=theme.colors.list_highlight_foreground,
    )
    if command_match_ranges(query, self.label, fuzzy) is Some(ranges) {
      for range in ranges {
        styled.highlight(range.0, range.1, style) |> ignore
      }
    }
    styled
  }
  row.child(
    @ui.div().flex_1().min_w(0.0).truncate().text_start(app).child(label),
  )
  |> ignore
  let kbd = if self.shortcut is Some(source) {
    Some(Kbd::parse(source))
  } else if self.action is Some((action, context)) {
    match context {
      Some(_) => Kbd::binding_for_action(action, window, context?)
      None =>
        match Kbd::global_binding_for_action(action, window) {
          Some(kbd) => Some(kbd)
          None => Kbd::binding_for_action(action, window)
        }
    }
  } else {
    None
  }
  if kbd is Some(kbd) {
    row.child(kbd.refine(d => d.flex_none())) |> ignore
  }
  row.into_any()
}

///|
/// 命令面板的委托：命令表筛选后的结果，接到 `searchable_list` 的数据来源上。
fn CommandModel::delegate(
  self : CommandModel,
  render_header : (Int32, @ui.Window, @ui.App) -> @ui.AnyElement?,
) -> SearchableListDelegate[Int32] {
  SearchableListDelegate::new(
    sections_count=_ => self.sections.length().max(1),
    items_count=section => {
      if section >= 0 && section < self.sections.length() {
        self.sections[section].rows.length()
      } else {
        0
      }
    },
    item=ix => {
      match self.row_at(ix) {
        Some(row) => {
          let found = SearchableItem::new(row.index, row.item.label)
            .disabled(row.item.disabled)
            .with_render((window, app) => {
              row.item.row_content(self.query, self.fuzzy, window, app)
            })
            .with_render_highlighted((query, window, app) => {
              row.item.row_content(query, self.fuzzy, window, app)
            })
          Some(found)
        }
        None => None
      }
    },
    position=value => {
      for section, s in self.sections {
        for row, r in s.rows {
          if r.index == value {
            return Some(
              IndexPath::default().with_section(section).with_row(row),
            )
          }
        }
      }
      None
    },
    section=_ => None,
    render_section_header=render_header,
    perform_search=(query, _, _) => self.filter(query),
    is_item_checked=(ix, _, _, _) => {
      match self.row_at(ix) {
        Some(row) => row.item.checked
        None => false
      }
    },
  )
}

///|
/// 命令面板的状态：命令表、搜索框、高亮的命令。用
/// `cx.new_entity(cx => CommandState::new(entries, window, cx))` 在实体里创建，用 `Command::new`
/// 画出来。
pub struct CommandState {
  priv list : @ui.Entity[ListState[SearchableListAdapter[Int32]]]
  priv model : CommandModel
  priv events : @ui.EventEmitter[CommandEvent]
}

///|
/// 新建命令面板的状态。`entries` 是命令表。
pub fn CommandState::new(
  entries : Array[CommandEntry],
  window : @ui.Window,
  cx : @ui.Context[CommandState],
) -> CommandState {
  let model : CommandModel = {
    entries,
    sections: [],
    fuzzy: true,
    filterable: true,
    query: "",
    empty: None,
  }
  model.filter("")
  let events = @ui.EventEmitter::new()
  let weak = cx.weak_entity()
  fn header(
    section : Int32,
    _window : @ui.Window,
    app : @ui.App,
  ) -> @ui.AnyElement? {
    guard section >= 0 && section < model.sections.length() else {
      return Option::None
    }
    let s = model.sections[section]
    if s.heading is None && !s.separator {
      return Option::None
    }
    let theme = Theme::global()
    let element = v_flex().w_full()
    if s.separator {
      element.child(@ui.div().h(1.0).my(4.0).bg(theme.colors.border)) |> ignore
    }
    if s.heading is Some(heading) {
      element.child(
        @ui.div()
        .px(searchable_row_px(Size::Medium))
        .py(Size::Medium.list_py())
        .text_size(rem(0.75))
        .text_color(theme.colors.muted_foreground)
        .child(heading),
      )
      |> ignore
    }
    ignore(app)
    Option::Some(element.into_any())
  }
  let adapter = SearchableListAdapter::new(
    model.delegate((section, window, app) => header(section, window, app)),
    // 确认：禁用的不确认；先派发动作，再调回调，再发事件
    (selected, _secondary, window, list_cx) => {
      guard selected is Some(ix) else { return }
      guard model.row_at(ix) is Some(row) else { return }
      guard !row.item.disabled else { return }
      let app = list_cx.app()
      if row.item.action is Some((action, _)) {
        window.dispatch_action(action) |> ignore
      }
      if row.item.on_select is Some(handler) {
        handler(window, app)
      }
      if weak.upgrade() is Some(command) {
        command.update(app, (this, command_cx) => {
          command_cx.emit(this.events, Confirmed(row.index))
        })
      }
    },
    // 取消：搜索词已经是空的（Esc 先清搜索词，见 `Command`），通知宿主
    (_, _, list_cx) => {
      let app = list_cx.app()
      if weak.upgrade() is Some(command) {
        command.update(app, (this, command_cx) => {
          command_cx.emit(this.events, Cancelled)
        })
      }
    },
    (window, app) => {
      match model.empty {
        Some(build) => build(window, app)
        None =>
          h_flex()
          .flex_row_dir(app)
          .justify_center()
          .py(rem(1.5))
          .text_size(rem(0.875))
          .text_color(Theme::global().colors.muted_foreground)
          .child(KitStrings::of(window).no_results)
          .into_any()
      }
    },
  )
  adapter.highlight_matches = true
  let list = cx.new_entity(list_cx => {
    let state = ListState::new(adapter, window, list_cx)
    state.set_searchable(true, list_cx)
    state.set_reset_on_cancel(false)
    // 命令列表是列表框，命令是选项
    state.listbox = true
    state
  })
  { list, model, events, }
}

///|
pub fn CommandState::events(
  self : CommandState,
) -> @ui.EventEmitter[CommandEvent] {
  self.events
}

///|
/// 换整个命令表，按当前搜索词重新筛选。
pub fn CommandState::set_entries(
  self : CommandState,
  entries : Array[CommandEntry],
  cx : @ui.Context[CommandState],
) -> Unit {
  self.model.entries = entries
  self.model.filter(self.model.query)
  cx.notify()
}

///|
/// 搜索框现在的文字。
pub fn CommandState::query(self : CommandState, app : @ui.App) -> String {
  self.list.read(app).query(app)
}

///|
/// 设搜索词（同时筛选）。
pub fn CommandState::set_query(
  self : CommandState,
  query : String,
  app : @ui.App,
) -> Unit {
  self.list.update(app, (state, lcx) => state.set_query(query, lcx))
}

///|
/// 现在高亮的命令在命令表里的序号；没有高亮时为 `None`。
pub fn CommandState::selected(self : CommandState, app : @ui.App) -> Int32? {
  match self.list.read(app).selected_index() {
    Some(ix) =>
      match self.model.row_at(ix) {
        Some(row) => Some(row.index)
        None => None
      }
    None => None
  }
}

///|
/// 筛选后还剩几个命令。
pub fn CommandState::matched_count(self : CommandState) -> Int32 {
  let mut count = 0
  for section in self.model.sections {
    count += section.rows.length()
  }
  count
}

///|
/// 把焦点交给搜索框。
pub fn CommandState::focus(
  self : CommandState,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  self.list.read(app).focus(window, app)
}

///|
/// 筛选后所有没禁用的命令的位置，按显示顺序。
fn CommandState::enabled_paths(self : CommandState) -> Array[IndexPath] {
  let paths = []
  for section, s in self.model.sections {
    for row, r in s.rows {
      if !r.item.disabled {
        paths.push(IndexPath::default().with_section(section).with_row(row))
      }
    }
  }
  paths
}

///|
/// 高亮移到下一个（上一个）没禁用的命令，到头绕回。
fn CommandState::move_highlight(
  self : CommandState,
  forward : Bool,
  app : @ui.App,
) -> Unit {
  let paths = self.enabled_paths()
  if paths.is_empty() {
    return
  }
  let current = self.list.read(app).selected_index()
  let mut position : Int32? = None
  if current is Some(ix) {
    for i, path in paths {
      if path.section == ix.section && path.row == ix.row {
        position = Some(i)
        break
      }
    }
  }
  let step = if forward { 1 } else { paths.length() - 1 }
  let next = match position {
    Some(i) => (i + step) % paths.length()
    None => if forward { 0 } else { paths.length() - 1 }
  }
  self.list.update(app, (state, lcx) => {
    state.set_selected_index(Some(paths[next]), lcx)
    state.scroll_to_selected_item(lcx)
    lcx.notify()
  })
}

///|
/// 高亮落在禁用的命令上（或还没有高亮）时，移到第一个没禁用的命令；搜索刚筛过的第一行就是
/// 这种情况。
fn CommandState::fix_highlight(self : CommandState, app : @ui.App) -> Unit {
  let current = self.list.read(app).selected_index()
  let paths = self.enabled_paths()
  let ok = match current {
    Some(ix) =>
      match self.model.row_at(ix) {
        Some(row) => !row.item.disabled
        None => false
      }
    None => false
  }
  if ok {
    return
  }
  if paths.is_empty() {
    // 只剩禁用的命令（或一个也没有）：没有高亮
    if current is Some(_) {
      self.list.update(app, (state, lcx) => state.set_selected_index(None, lcx))
    }
    return
  }
  self.list.update(app, (state, lcx) => {
    state.set_selected_index(Some(paths[0]), lcx)
    state.scroll_to_selected_item(lcx)
  })
}

///|
/// 命令面板元素。
///
/// ```mbt nocheck
/// Command::new(state).placeholder("输入命令或搜索…").max_h(300.0)
/// ```
pub struct Command {
  priv state : @ui.Entity[CommandState]
  priv mut placeholder : String?
  priv mut max_h : Float
  priv mut bordered : Bool
  priv mut highlight_matches : Bool
  priv mut fuzzy : Bool
  priv mut filterable : Bool
  priv mut empty : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn Command::new(state : @ui.Entity[CommandState]) -> Command {
  {
    state,
    placeholder: None,
    max_h: 300.0,
    bordered: true,
    highlight_matches: true,
    fuzzy: true,
    filterable: true,
    empty: None,
    refine: None,
  }
}

///|
/// 搜索框的提示文字。
pub fn Command::placeholder(self : Command, placeholder : String) -> Command {
  self.placeholder = Some(placeholder)
  self
}

///|
/// 列表的最大高度，默认 300。
pub fn Command::max_h(self : Command, height : Float) -> Command {
  self.max_h = height
  self
}

///|
/// 画不画外框和圆角、底色，默认画。面板已经在对话框这样的框里时关掉。
pub fn Command::bordered(self : Command, bordered : Bool) -> Command {
  self.bordered = bordered
  self
}

///|
/// 命令名里匹配搜索词的部分用高亮色，默认开。
pub fn Command::highlight_matches(self : Command, highlight : Bool) -> Command {
  self.highlight_matches = highlight
  self
}

///|
/// 模糊搜索（默认）还是“含有搜索词”，见文件开头。
pub fn Command::fuzzy(self : Command, fuzzy : Bool) -> Command {
  self.fuzzy = fuzzy
  self
}

///|
/// 是否由面板筛选，默认是。外部数据源已经筛过时关掉：所有命令都显示。
pub fn Command::filterable(self : Command, filterable : Bool) -> Command {
  self.filterable = filterable
  self
}

///|
/// 没有命令匹配时显示的内容，代替默认的“没有结果”。
pub fn[E : @ui.IntoElement] Command::empty(
  self : Command,
  build : (@ui.Window, @ui.App) -> E,
) -> Command {
  self.empty = Some((window, app) => build(window, app).into_any())
  self
}

///|
/// 在面板自己的样式之后再追加样式。
pub fn Command::refine(self : Command, f : (@ui.Div) -> @ui.Div) -> Command {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Command with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Command with fn render(self, window, app) {
  let theme = Theme::global()
  let state = self.state.read(app)
  let refilter = state.model.fuzzy != self.fuzzy ||
    state.model.filterable != self.filterable
  state.model.fuzzy = self.fuzzy
  state.model.filterable = self.filterable
  state.model.empty = self.empty
  let list = state.list
  let placeholder = self.placeholder.unwrap_or(
    KitStrings::of(window).command_placeholder,
  )
  let highlight = self.highlight_matches
  list.update(app, (list_state, _) => {
    list_state.delegate().highlight_matches = highlight
  })
  if refilter {
    // 筛选方式变了：按现在的搜索词重新筛
    state.model.filter(state.model.query)
  }
  state.fix_highlight(app)
  let root = v_flex().id("command").w_full().overflow_hidden()
  if self.bordered {
    root
    .border(1.0)
    .border_color(theme.colors.border)
    .rounded(theme.radius_lg)
    .bg(theme.colors.popover)
    .text_color(theme.colors.popover_foreground)
    |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if window.accessibility_recording() {
    root.a11y_role(Group).a11y_label(KitStrings::of(window).command_palette)
    |> ignore
  }
  let entity = self.state
  // 移动高亮：自己跑一遍，跳过禁用的命令（`ListState` 的上下键不管禁用）
  root
  .capture_action(select_down, (window, app) => {
    entity.read(app).move_highlight(true, app)
    window.stop_propagation()
  })
  .capture_action(select_up, (window, app) => {
    entity.read(app).move_highlight(false, app)
    window.stop_propagation()
  })
  // Esc：搜索词不空时先清掉，空了才交给列表、再交给外层
  .capture_action(cancel, (window, app) => {
    if !entity.read(app).query(app).is_empty() {
      entity.read(app).set_query("", app)
      window.stop_propagation()
    }
  })
  |> ignore
  let items = List::new(list)
    .search_placeholder(placeholder)
    .max_h(self.max_h)
    .padding(4.0)
  if window.accessibility_recording() {
    items.a11y_label(KitStrings::of(window).command_results) |> ignore
  }
  root.child(items).into_any()
}
