// 列表，移植自 gpui-kit 的 `list/list.rs`、`list/delegate.rs`（Apache-2.0）：
// 委托（`ListDelegate`）给出分区数、各分区的行数和每一行，`ListState` 持有选中
// 项、搜索框、滚动位置，键盘上下移动、回车确认、Esc 取消，只构建看得见的行
// （见 `list_virtual.mbt`）。`List` 是把状态画出来的元素。
//
// 与 gpui-kit 的不同：
//
// - 搜索在 `perform_search` 里同步完成（没有异步任务）；搜索框右边的转圈在搜索
//   开始后保持 100 毫秒，避免闪烁。
// - 没有 `scrollbar_visible`：滚动条由容器画。回弹（`scroll_bounce`）由
//   `ScrollBounce` 提供，和 gpui-kit 的不同见 `scroll_bounce.mbt` 开头：关掉回弹的
//   列表到头把滚轮交给外层，嵌套时不会拦住它。

///|
/// 列表的按键：Esc 取消，回车确认，Cmd 或 Ctrl 加回车次要确认，上下方向键移动光标。
pub fn list_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("escape", cancel, context="List"),
    @ui.KeyBinding::new("enter", confirm, context="List"),
    @ui.KeyBinding::new(secondary_key(), confirm_secondary, context="List"),
    @ui.KeyBinding::new("up", select_up, context="List"),
    @ui.KeyBinding::new("down", select_down, context="List"),
  ]
}

///|
/// 列表发出的事件。
pub(all) enum ListEvent {
  /// 光标移到某一行
  Select(IndexPath)
  /// 点击某一行，或按回车
  Confirm(IndexPath)
  /// 按 Esc 取消选中
  Cancel
}

///|
/// 列表的一行给读屏的补充信息，见 `ListDelegate::row_semantics`。
pub(all) struct ListRowSemantics {
  /// 这一行是不是“已选中的值”（下拉框里确认过、画了对勾的那一项）；`None` 时读屏
  /// 报的选中状态取键盘光标所在的行
  checked : Bool?
  /// 禁用的行：读屏读得到，点不动
  disabled : Bool
}

///|
/// 列表的委托：提供数据，并响应选中、确认、取消。所有方法的 `cx` 是列表自己的
/// 上下文，可以通过它读写 `ListState`（比如 `cx.entity()`）。
///
/// 每一行应当一样高（分区头、尾各自一样高）。
pub(open) trait ListDelegate {
  /// 搜索框的文字变了。在这里按 `query` 筛选数据。
  fn perform_search(Self, String, @ui.Window, @ui.Context[ListState[Self]]) -> Unit = _
  /// 分区数，至少为 1，默认 1。
  fn sections_count(Self, @ui.App) -> Int32 = _
  /// 某个分区里的行数。行数为 0 的分区整个跳过，包括分区头、尾。
  fn items_count(Self, Int32, @ui.App) -> Int32
  /// 第 `ix` 行。返回 `None` 时这一行是空的。
  fn render_item(Self, IndexPath, @ui.Window, @ui.Context[ListState[Self]]) -> ListRow?
  /// 分区头，默认没有。
  fn render_section_header(
    Self,
    Int32,
    @ui.Window,
    @ui.Context[ListState[Self]],
  ) -> @ui.AnyElement? = _
  /// 分区尾，默认没有。
  fn render_section_footer(
    Self,
    Int32,
    @ui.Window,
    @ui.Context[ListState[Self]],
  ) -> @ui.AnyElement? = _
  /// 列表为空时显示的元素，默认是一个收件箱图标。
  fn render_empty(Self, @ui.Window, @ui.Context[ListState[Self]]) -> @ui.AnyElement = _
  /// 搜索框还没有文字时显示的初始内容（比如上次的搜索结果），默认没有。
  fn render_initial(Self, @ui.Window, @ui.Context[ListState[Self]]) -> @ui.AnyElement? = _
  /// 正在加载。
  fn loading(Self, @ui.App) -> Bool = _
  /// 加载时显示的元素，默认是骨架屏。
  fn render_loading(Self, @ui.Window, @ui.Context[ListState[Self]]) -> @ui.AnyElement = _
  /// 记下选中的行，只记，不确认。
  fn set_selected_index(
    Self,
    IndexPath?,
    @ui.Window,
    @ui.Context[ListState[Self]],
  ) -> Unit
  /// 记下被右键点中的行。
  fn set_right_clicked_index(
    Self,
    IndexPath?,
    @ui.Window,
    @ui.Context[ListState[Self]],
  ) -> Unit = _
  /// 确认选中的行：用户点了某一行或按了回车。确认前一定先调用过
  /// `set_selected_index`。第二个参数是“次要”确认（按住 Cmd 或 Ctrl 点击）。
  fn confirm(Self, Bool, @ui.Window, @ui.Context[ListState[Self]]) -> Unit = _
  /// 取消，比如按了 Esc。
  fn cancel(Self, @ui.Window, @ui.Context[ListState[Self]]) -> Unit = _
  /// 滚到底部时是否还有更多数据可以加载。
  fn has_more(Self, @ui.App) -> Bool = _
  /// 剩下多少项（含分区头、尾）时开始加载更多，默认 20，应当比第一次加载的
  /// 项数小。
  fn load_more_threshold(Self) -> Int32 = _
  /// 加载更多数据。滚到接近底部时会一直调用，所以要自己检查是否还有、是否
  /// 正在加载。
  fn load_more(Self, @ui.Window, @ui.Context[ListState[Self]]) -> Unit = _
  /// 读屏用：第 `ix` 行的补充信息（是不是已选中的值、是不是禁用），默认没有额外
  /// 信息：行的“选中”取键盘光标所在的行。只在读屏订阅时调用。
  fn row_semantics(Self, IndexPath, @ui.App) -> ListRowSemantics = _
}

///|
impl ListDelegate with fn perform_search(_, _, _, _) {
  ()
}

///|
impl ListDelegate with fn sections_count(_, _) {
  1
}

///|
impl ListDelegate with fn render_section_header(_, _, _, _) {
  None
}

///|
impl ListDelegate with fn render_section_footer(_, _, _, _) {
  None
}

///|
impl ListDelegate with fn render_empty(_, window, _) {
  let theme = Theme::global()
  h_flex()
  .size_full()
  .justify_center()
  .text_color(theme.colors.muted_foreground.opacity(0.6))
  .child(
    v_flex()
    .items_center()
    .gap(rem(0.5))
    .child(@icons.icon(Inbox).size(rem(3.0)).decorative())
    .child(KitStrings::of(window).empty),
  )
  .into_any()
}

///|
impl ListDelegate with fn render_initial(_, _, _) {
  None
}

///|
impl ListDelegate with fn loading(_, _) {
  false
}

///|
impl ListDelegate with fn render_loading(_, _, _) {
  list_loading()
}

///|
impl ListDelegate with fn set_right_clicked_index(_, _, _, _) {
  ()
}

///|
impl ListDelegate with fn confirm(_, _, _, _) {
  ()
}

///|
impl ListDelegate with fn cancel(_, _, _) {
  ()
}

///|
impl ListDelegate with fn has_more(_, _) {
  false
}

///|
impl ListDelegate with fn load_more_threshold(_) {
  20
}

///|
impl ListDelegate with fn load_more(_, _, _) {
  ()
}

///|
impl ListDelegate with fn row_semantics(_, _, _) {
  { checked: None, disabled: false, }
}

///|
priv struct ListOptions {
  mut size : Size
  mut search_placeholder : String?
  mut max_height : Float?
  mut record_items_height : Bool
  mut hold_items_height : Bool
  /// 行区域四周的内边距
  mut padding : Float
  /// 纵向到头时是否回弹；没设置时按平台默认，见 `ScrollBounce::enabled_by_default`
  mut scroll_bounce : Bool?
  mut key : ((IndexPath) -> String)?
  mut transition : @ui.Transition
  mut effect : (@ui.Div, Float) -> @ui.Div
  mut moving : ((@ui.Div, Float) -> @ui.Div)?
  /// 读屏读出的列表名字
  mut a11y_label : String?
}

///|
fn ListOptions::new() -> ListOptions {
  {
    size: Medium,
    search_placeholder: None,
    max_height: None,
    record_items_height: false,
    hold_items_height: false,
    padding: 0.0,
    scroll_bounce: None,
    key: None,
    transition: list_item_transition,
    effect: list_item_fade,
    moving: None,
    a11y_label: None,
  }
}

///|
/// 列表的状态，对应 gpui-kit 的 `ListState`：用 `ListState::new` 在实体里创建，
/// 用 `List::new` 画出来。
pub struct ListState[D] {
  priv focus : @ui.FocusHandle
  priv window : @ui.Window
  priv query_input : @ui.Entity[@ui.TextInput]
  priv mut options : ListOptions
  priv mut delegate : D
  priv mut last_query : String?
  priv scroll : VirtualListHandle
  priv rows_cache : RowsCache
  /// 构建时量样本行、第 0 个分区头、第 0 个分区尾用的布局树
  priv measure_roots : (@ui.LayoutRoot, @ui.LayoutRoot, @ui.LayoutRoot)
  priv mut selected_index : IndexPath?
  priv mut item_to_measure_index : IndexPath
  priv mut deferred_scroll_to_index : (IndexPath, ListScrollStrategy)?
  priv mut mouse_right_clicked_index : IndexPath?
  priv mut reset_on_cancel : Bool
  /// `held_items_height` 是在多大的文字倍数下记的
  priv mut held_text_scale : Float
  /// 开了 `hold_items_height` 时，第一次画出来的行区域高度
  priv held_items_height : Ref[Float?]
  priv mut searchable : Bool
  priv mut selectable : Bool
  priv mut searching : Bool
  priv mut search_timer : @ui.Timer?
  priv mut load_more_timer : @ui.Timer?
  priv events : @ui.EventEmitter[ListEvent]
  /// 弹出的选项列表（下拉框、组合框）：读屏里是列表框和选项，不是普通列表
  priv mut listbox : Bool
}

///|
/// 创建列表状态。`window` 是列表所在的窗口，搜索时传给委托。
pub fn[D : ListDelegate] ListState::new(
  delegate : D,
  window : @ui.Window,
  cx : @ui.Context[ListState[D]],
) -> ListState[D] {
  let query_input = ListState::make_query_input(cx)
  {
    focus: cx.focus_handle(),
    window,
    query_input,
    options: ListOptions::new(),
    delegate,
    // 搜索框一开始是空的：文字没变的通知（光标移动、获得焦点）不触发搜索
    last_query: Some(""),
    scroll: VirtualListHandle::new(),
    rows_cache: RowsCache::new(),
    measure_roots: (
      @ui.LayoutRoot::new(),
      @ui.LayoutRoot::new(),
      @ui.LayoutRoot::new(),
    ),
    selected_index: None,
    item_to_measure_index: IndexPath::default(),
    deferred_scroll_to_index: None,
    mouse_right_clicked_index: None,
    reset_on_cancel: true,
    held_items_height: Ref(None),
    held_text_scale: 1.0,
    searchable: false,
    selectable: true,
    searching: false,
    search_timer: None,
    load_more_timer: None,
    events: @ui.EventEmitter::new(),
    listbox: false,
  }
}

///|
/// 搜索框：一个单行输入框，文字一变就搜索。提示文字由 `render_query_row` 按
/// `List::search_placeholder` 随时换（`TextInput::set_placeholder`）。
fn[D : ListDelegate] ListState::make_query_input(
  cx : @ui.Context[ListState[D]],
) -> @ui.Entity[@ui.TextInput] {
  let input = cx.new_entity(cx => {
    @ui.TextInput::new(
      cx,
      style=list_input_style(Medium),
      placeholder=KitStrings::for_locale(cx.app().locale()).search_placeholder,
    )
  })
  // 通过上下文建立的订阅随列表实体一起释放
  cx.observe(input, (this, input, cx) => {
    let text = input.read(cx.app()).text().trim().to_owned()
    if this.last_query is Some(last) && last == text {
      return
    }
    this.start_search(text, cx)
  })
  |> ignore
  input
}

///|
/// 搜索框的外观：没有边框和底色，跟着列表的字号。
fn list_input_style(size : Size) -> @ui.TextInputStyle {
  {
    ..input_style(size~),
    padding_x: 0.0,
    padding_y: 0.0,
    corner_radius: 0.0,
    border_width: 0.0,
    background: @scene.transparent,
  }
}

///|
/// 列表是否可搜索（顶部有搜索框），默认不可以。
pub fn[D] ListState::set_searchable(
  self : ListState[D],
  searchable : Bool,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if self.searchable != searchable {
    self.searchable = searchable
    cx.notify()
  }
}

///|
pub fn[D] ListState::searchable(self : ListState[D]) -> Bool {
  self.searchable
}

///|
/// 是否可以选中行，默认可以。不可选中时点击、键盘都不会改变选中项。
pub fn[D] ListState::set_selectable(
  self : ListState[D],
  selectable : Bool,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  self.selectable = selectable
  cx.notify()
}

///|
pub fn[D] ListState::selectable(self : ListState[D]) -> Bool {
  self.selectable
}

///|
/// 按 Esc 取消时是否清掉选中项，默认清。
pub fn[D] ListState::set_reset_on_cancel(
  self : ListState[D],
  reset : Bool,
) -> Unit {
  self.reset_on_cancel = reset
}

///|
pub fn[D] ListState::delegate(self : ListState[D]) -> D {
  self.delegate
}

///|
/// 换掉委托（整份数据换了）。
pub fn[D] ListState::set_delegate(self : ListState[D], delegate : D) -> Unit {
  self.delegate = delegate
}

///|
/// 列表发出的事件。
pub fn[D] ListState::events(self : ListState[D]) -> @ui.EventEmitter[ListEvent] {
  self.events
}

///|
/// 搜索框，可搜索时用它接收键盘输入。
pub fn[D] ListState::query_input(
  self : ListState[D],
) -> @ui.Entity[@ui.TextInput] {
  self.query_input
}

///|
/// 搜索框当前的文字（没有去掉首尾空白）。
pub fn[D] ListState::query(self : ListState[D], app : @ui.App) -> String {
  self.query_input.read(app).text()
}

///|
/// 键盘焦点句柄：可搜索时是搜索框的，否则是列表自己的。
pub fn[D] ListState::focus_handle(
  self : ListState[D],
  app : @ui.App,
) -> @ui.FocusHandle {
  if self.searchable {
    self.query_input.read(app).focus_handle()
  } else {
    self.focus
  }
}

///|
/// 把焦点交给列表；可搜索时交给搜索框。
pub fn[D] ListState::focus(
  self : ListState[D],
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  self.focus_handle(app).focus(window)
}

///|
/// 列表或搜索框有焦点。
pub fn[D] ListState::is_focused(
  self : ListState[D],
  window : @ui.Window,
  app : @ui.App,
) -> Bool {
  self.focus.is_focused(window) ||
  self.query_input.read(app).focus_handle().is_focused(window)
}

///|
/// 选中 `ix` 并滚过去（键盘移动、搜索用）。不可选中时什么也不做。
fn[D : ListDelegate] ListState::set_selected_index_and_scroll(
  self : ListState[D],
  ix : IndexPath?,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  guard self.selectable else { return }
  self.selected_index = ix
  self.delegate.set_selected_index(ix, self.window, cx)
  self.scroll_to_selected_item(cx)
}

///|
/// 设置选中的行，不滚动。
pub fn[D : ListDelegate] ListState::set_selected_index(
  self : ListState[D],
  ix : IndexPath?,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  self.selected_index = ix
  self.delegate.set_selected_index(ix, self.window, cx)
}

///|
pub fn[D] ListState::selected_index(self : ListState[D]) -> IndexPath? {
  self.selected_index
}

///|
/// 设置被右键点中的行。
pub fn[D : ListDelegate] ListState::set_right_clicked_index(
  self : ListState[D],
  ix : IndexPath?,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  self.mouse_right_clicked_index = ix
  self.delegate.set_right_clicked_index(ix, self.window, cx)
}

///|
pub fn[D] ListState::right_clicked_index(self : ListState[D]) -> IndexPath? {
  self.mouse_right_clicked_index
}

///|
/// 设置搜索框的文字并开始搜索。
pub fn[D : ListDelegate] ListState::set_query(
  self : ListState[D],
  query : String,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  // 改文字会触发观察者，那边按文字是否变了决定要不要搜；这里先记下，改完
  // 再直接搜一次，保证不论文字变没变，委托都收到这次查询
  self.last_query = None
  self.query_input.update(cx.app(), (input, input_cx) => {
    input.set_text(query, input_cx)
  })
  self.start_search(query.trim().to_owned(), cx)
}

///|
/// 量行高时用哪一行做样本：那一行不存在时取第一个有行的分区的第一行。
pub fn[D] ListState::set_item_to_measure_index(
  self : ListState[D],
  ix : IndexPath,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  self.item_to_measure_index = ix
  cx.notify()
}

///|
pub fn[D] ListState::item_to_measure_index(self : ListState[D]) -> IndexPath {
  self.item_to_measure_index
}

///|
/// 滚到第 `ix` 行。第一行直接回到顶部（顶上的分区头也露出来）。
pub fn[D] ListState::scroll_to_item(
  self : ListState[D],
  ix : IndexPath,
  strategy : ListScrollStrategy,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if ix.section == 0 && ix.row == 0 {
    self.scroll.scroll_to(0.0)
    cx.notify()
    return
  }
  self.deferred_scroll_to_index = Some((ix, strategy))
  cx.notify()
}

///|
/// 滚动状态：偏移、上一帧构建了哪些项。
pub fn[D] ListState::scroll_handle(self : ListState[D]) -> VirtualListHandle {
  self.scroll
}

///|
/// 滚到选中的行（滚进可视区域）。
pub fn[D] ListState::scroll_to_selected_item(
  self : ListState[D],
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if self.selected_index is Some(ix) {
    self.deferred_scroll_to_index = Some((ix, Top))
    cx.notify()
  }
}

///|
/// 以输入框的文字搜索：给列表挂在输入框下面的组件用。行只是帮着输入文字，
/// 所以不高亮第一行。
pub fn[D : ListDelegate] ListState::search_from_input(
  self : ListState[D],
  query : String,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  self.search(query, false, cx)
}

///|
/// 放弃正在进行的搜索（搜索框右边的转圈）。
pub fn[D] ListState::cancel_search(self : ListState[D]) -> Unit {
  if self.search_timer is Some(timer) {
    timer.cancel()
  }
  self.search_timer = None
  self.searching = false
}

///|
/// 是否至少有一行。
pub fn[D : ListDelegate] ListState::has_items(
  self : ListState[D],
  app : @ui.App,
) -> Bool {
  for section in 0..<self.delegate.sections_count(app).max(1) {
    if self.delegate.items_count(section, app) > 0 {
      return true
    }
  }
  false
}

///|
/// 选中的行是否还在：搜索结果可能比选中时少。
pub fn[D : ListDelegate] ListState::selected_item_exists(
  self : ListState[D],
  app : @ui.App,
) -> Bool {
  match self.selected_index {
    Some(ix) => ix.row < self.delegate.items_count(ix.section, app)
    None => false
  }
}

///|
/// 选中第一行，行还没有布局出来也行。
pub fn[D : ListDelegate] ListState::select_first_item(
  self : ListState[D],
  cx : @ui.Context[ListState[D]],
) -> Unit {
  let app = cx.app()
  for section in 0..<self.delegate.sections_count(app).max(1) {
    if self.delegate.items_count(section, app) > 0 {
      self.select_item(IndexPath::default().with_section(section), cx)
      return
    }
  }
}

///|
/// 同上移，但在第一行再往上是没有选中，而不是回到最后一行。
pub fn[D : ListDelegate] ListState::select_prev_or_none(
  self : ListState[D],
  cx : @ui.Context[ListState[D]],
) -> Unit {
  guard self.selected_index is Some(selected) else { return }
  let prev = self.rows_cache.prev(Some(selected))
  let wrapped = match
    (self.rows_cache.position_of(prev), self.rows_cache.position_of(selected)) {
    (Some(a), Some(b)) => a >= b
    (None, _) => true
    (Some(_), None) => false
  }
  if wrapped {
    self.set_selected_index_and_scroll(None, cx)
    cx.notify()
  } else {
    self.select_item(prev, cx)
  }
}

///|
fn[D : ListDelegate] ListState::start_search(
  self : ListState[D],
  query : String,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  self.search(query, true, cx)
}

///|
/// 按 `query` 搜索：`highlight_first` 且有结果时高亮第一行，否则不高亮。
fn[D : ListDelegate] ListState::search(
  self : ListState[D],
  query : String,
  highlight_first : Bool,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  self.set_searching(true, cx)
  self.delegate.perform_search(query, self.window, cx)
  if highlight_first && self.has_items(cx.app()) {
    let app = cx.app()
    let mut first = IndexPath::default()
    for section in 0..<self.delegate.sections_count(app).max(1) {
      if self.delegate.items_count(section, app) > 0 {
        first = IndexPath::default().with_section(section)
        break
      }
    }
    self.set_selected_index_and_scroll(Some(first), cx)
  } else {
    self.set_selected_index_and_scroll(None, cx)
  }
  self.scroll.scroll_to(0.0)
  self.last_query = Some(query)
  // 转圈至少保持 100 毫秒，避免闪烁
  if self.search_timer is Some(timer) {
    timer.cancel()
  }
  self.search_timer = Some(
    cx.after(100.0, (this, cx) => {
      this.search_timer = None
      this.set_searching(false, cx)
    }),
  )
  cx.notify()
}

///|
fn[D] ListState::set_searching(
  self : ListState[D],
  searching : Bool,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if self.searching != searching {
    self.searching = searching
    cx.notify()
  }
}

///|
pub fn[D] ListState::is_searching(self : ListState[D]) -> Bool {
  self.searching
}

///|
/// 构建出的最后一项离列表末尾不到 `load_more_threshold` 项时，请委托加载更多。
fn[D : ListDelegate] ListState::load_more_if_need(
  self : ListState[D],
  entities_count : Int32,
  visible_end : Int32,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  let threshold = self.delegate.load_more_threshold()
  if visible_end >= (entities_count - threshold).max(0) {
    if !self.delegate.has_more(cx.app()) {
      return
    }
    // 构建行时不能改状态：排到本帧之后
    if self.load_more_timer is Some(timer) {
      timer.cancel()
    }
    self.load_more_timer = Some(
      cx.after(0.0, (this, cx) => {
        this.load_more_timer = None
        this.delegate.load_more(this.window, cx)
      }),
    )
  }
}

///|
/// Esc：清掉选中项（`reset_on_cancel`），通知委托，发出 `Cancel`。
pub fn[D : ListDelegate] ListState::on_action_cancel(
  self : ListState[D],
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if self.reset_on_cancel {
    self.set_selected_index_and_scroll(None, cx)
  }
  self.delegate.cancel(self.window, cx)
  cx.emit(self.events, Cancel)
  cx.notify()
}

///|
/// 回车：确认选中的行。没有行或没有选中项时什么也不做。
pub fn[D : ListDelegate] ListState::on_action_confirm(
  self : ListState[D],
  secondary : Bool,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if self.rows_cache.len() == 0 {
    return
  }
  guard self.selected_index is Some(ix) else { return }
  self.delegate.set_selected_index(self.selected_index, self.window, cx)
  self.delegate.confirm(secondary, self.window, cx)
  cx.emit(self.events, Confirm(ix))
  cx.notify()
}

///|
fn[D : ListDelegate] ListState::select_item(
  self : ListState[D],
  ix : IndexPath,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  guard self.selectable else { return }
  self.selected_index = Some(ix)
  self.delegate.set_selected_index(Some(ix), self.window, cx)
  self.scroll_to_selected_item(cx)
  cx.emit(self.events, Select(ix))
  cx.notify()
}

///|
/// 上一行，第一行再往上回到最后一行。
pub fn[D : ListDelegate] ListState::on_action_select_prev(
  self : ListState[D],
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if self.rows_cache.len() == 0 {
    return
  }
  self.select_item(self.rows_cache.prev(self.selected_index), cx)
}

///|
/// 下一行，最后一行再往下回到第一行。
pub fn[D : ListDelegate] ListState::on_action_select_next(
  self : ListState[D],
  cx : @ui.Context[ListState[D]],
) -> Unit {
  if self.rows_cache.len() == 0 {
    return
  }
  self.select_item(self.rows_cache.next(self.selected_index), cx)
}

///|
/// 忘掉 `hold_items_height` 记下的行区域高度，下一帧重新记。弹出菜单关闭时调用。
pub fn[D] ListState::reset_held_items_height(self : ListState[D]) -> Unit {
  self.held_items_height.val = None
}

///|
/// 量出行、分区头、分区尾的高度（单独布局样本行、第 0 个分区头和分区尾），再
/// 拍平行缓存：分区数、各分区行数或量到的高度变了才重新拍平。
fn[D : ListDelegate] ListState::prepare_items_if_needed(
  self : ListState[D],
  window : @ui.Window,
  cx : @ui.Context[ListState[D]],
) -> Unit {
  let app = cx.app()
  let sections_count = self.delegate.sections_count(app).max(1)
  let (item_root, header_root, footer_root) = self.measure_roots
  let mut measured : MeasuredEntrySize = Default::default()
  // 样本行：请求的那一行不存在时取第一个有行的分区的第一行，请求的下标保留
  let requested = self.item_to_measure_index
  let item_to_measure = if requested.section < sections_count &&
    requested.row < self.delegate.items_count(requested.section, app) {
    Some(requested)
  } else {
    let mut found : IndexPath? = None
    for section in 0..<sections_count {
      if self.delegate.items_count(section, app) > 0 {
        found = Some(IndexPath::default().with_section(section))
        break
      }
    }
    found
  }
  // 和 gpui-kit 相同，按 min-content 量：文字不折行，量出的是一行的高度
  if item_to_measure is Some(index) {
    let (_, height) = self
      .render_list_item(index, window, cx)
      .layout_as_root(item_root, MinContent, MinContent, window)
    measured = { ..measured, item: height, }
  }
  // 分区头、尾不是每个分区都有（命令面板里顶层命令的分区没有标题）：没有的不占高度，
  // 有的按第一个有的那个量
  let headers : Array[Bool] = []
  let footers : Array[Bool] = []
  for section in 0..<sections_count {
    match self.delegate.render_section_header(section, window, cx) {
      Some(el) => {
        if !headers.contains(true) {
          let (_, height) = el.layout_as_root(
            header_root,
            MinContent,
            MinContent,
            window,
          )
          measured = { ..measured, section_header: height, }
        }
        headers.push(true)
      }
      None => headers.push(false)
    }
    match self.delegate.render_section_footer(section, window, cx) {
      Some(el) => {
        if !footers.contains(true) {
          let (_, height) = el.layout_as_root(
            footer_root,
            MinContent,
            MinContent,
            window,
          )
          measured = { ..measured, section_footer: height, }
        }
        footers.push(true)
      }
      None => footers.push(false)
    }
  }
  self.rows_cache.prepare_if_needed(
    sections_count,
    measured,
    section => self.delegate.items_count(section, app),
    headers~,
    footers~,
  )
}

///|
/// 构建第 `ix` 行：交给委托画，按选中状态设置，再挂上点击（确认）和右键。
fn[D : ListDelegate] ListState::render_list_item(
  self : ListState[D],
  ix : IndexPath,
  window : @ui.Window,
  cx : @ui.Context[ListState[D]],
) -> @ui.AnyElement {
  let selected = match self.selected_index {
    Some(s) => s.eq_row(ix)
    None => false
  }
  let right_clicked = match self.mouse_right_clicked_index {
    Some(s) => s.eq_row(ix)
    None => false
  }
  let wrapper = @ui.div()
    .id("list-item-\{ix.to_string()}")
    .w_full()
    .overflow_hidden()
  match self.delegate.render_item(ix, window, cx) {
    Some(row) => wrapper.child(row.build(selected, right_clicked)) |> ignore
    None => ()
  }
  if window.accessibility_recording() {
    let semantics = self.delegate.row_semantics(ix, cx.app())
    // 弹出的选项列表报“已选中的值”（对勾那一项），普通列表报键盘光标所在的行
    wrapper
    .a11y_role(if self.listbox { ListBoxOption } else { ListItem })
    .a11y_position(self.rows_cache.ordinal(ix), self.rows_cache.items_count)
    .a11y_selected(semantics.checked.unwrap_or(selected))
    |> ignore
    if semantics.disabled {
      wrapper.a11y_disabled() |> ignore
    }
  }
  if self.selectable {
    wrapper
    .on_click(
      cx.listener((this, e : @ui.ClickEvent, _, cx) => {
        this.set_right_clicked_index(None, cx)
        this.selected_index = Some(ix)
        this.on_action_confirm(command_pressed(e.modifiers), cx)
      }),
    )
    .on_mouse_down(
      Right,
      cx.listener((this, _ : @ui.MouseDownEvent, _, cx) => {
        this.set_right_clicked_index(Some(ix), cx)
        cx.notify()
      }),
    )
    |> ignore
  }
  wrapper.into_any()
}

///|
/// 一屏的行：空列表显示 `render_empty`，否则是虚拟列表。
fn[D : ListDelegate] ListState::render_items(
  self : ListState[D],
  items_count : Int32,
  entities_count : Int32,
  window : @ui.Window,
  cx : @ui.Context[ListState[D]],
) -> @ui.AnyElement {
  let rows_cache = self.rows_cache
  let held = self.held_items_height
  // 文字倍数变了，记下的高度不再合适，重新记
  if self.held_text_scale != window.text_scale() {
    self.held_text_scale = window.text_scale()
    held.val = None
  }
  let held_min = if self.options.hold_items_height { held.val } else { None }
  // 限了最大高度：高度由内容定，不是占满父元素（父元素的高度不确定时百分比
  // 高度会按内容的最小尺寸算，列表就缩成一行）
  let area = v_flex().flex_grow().overflow_hidden()
  if self.options.max_height is Some(max) {
    area.w_full().max_h(max) |> ignore
  } else {
    area.size_full() |> ignore
  }
  if held_min is Some(min) {
    area.min_h(min) |> ignore
  }
  if self.options.record_items_height {
    // 记下行区域第一次画出来的高度：画布叠在上面，没有命中区域，不挡点击
    area.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .size_full()
      .flex()
      .child(
        @ui.canvas((bounds, _) => {
          if held.val is None && bounds.height > 0.0 {
            held.val = Some(bounds.height)
          }
        }).flex_1(),
      ),
    )
    |> ignore
  }
  if items_count == 0 {
    let animated = self.options.key is Some(_) &&
      list_motion_enabled(self.options.transition, window)
    if !animated {
      self.scroll.motion = None
    }
    if !animated || self.scroll.show_empty() {
      area.child(self.delegate.render_empty(window, cx)) |> ignore
      return area.into_any()
    }
  }
  // 限了最大高度时按内容定高（`Infer`），否则占满行区域（`Auto`）
  let container = @ui.div().w_full()
  let pad = self.options.padding
  if pad > 0.0 {
    container.p(pad) |> ignore
  }
  let sizing : ListSizingBehavior = match self.options.max_height {
    Some(max) => {
      container.max_h(max) |> ignore
      Infer
    }
    None => {
      container.h_full() |> ignore
      Auto
    }
  }
  if window.accessibility_recording() {
    container.a11y_role(if self.listbox { ListBox } else { List }) |> ignore
    if self.options.a11y_label is Some(label) {
      container.a11y_label(label) |> ignore
    }
  }
  let item_to_measure_index = match
    rows_cache.position_of(self.item_to_measure_index) {
    Some(position) => position
    None => rows_cache.first_entry_position().unwrap_or(0)
  }
  // 分区头尾也会移动，但不能把它们当成业务行传给 key。
  let key = self.options.key.map(row_key => {
    (i : Int32) => {
      match rows_cache.entities[i] {
        Entry(path) => "row-\{row_key(path)}"
        SectionHeader(section) => "header-\{section}"
        SectionFooter(section) => "footer-\{section}"
      }
    }
  })
  let bounce = ScrollBounce::new(
    "list-scroll-bounce",
    self.scroll.base_handle(),
    v_virtual_list(
      container,
      self.scroll,
      rows_cache.entries_sizes,
      (start, end) => {
        self.load_more_if_need(entities_count, end, cx)
        // 分区头、尾即使委托没有给，也占一个空的位置：下标要和拍平的项对上
        Array::makei(end - start, k => {
          match rows_cache.get(start + k) {
            Some(Entry(index)) => self.render_list_item(index, window, cx)
            Some(SectionHeader(section)) =>
              match self.delegate.render_section_header(section, window, cx) {
                Some(el) => el
                None => @ui.div().into_any()
              }
            Some(SectionFooter(section)) =>
              match self.delegate.render_section_footer(section, window, cx) {
                Some(el) => el
                None => @ui.div().into_any()
              }
            None => @ui.div().into_any()
          }
        })
      },
      sizing~,
      item_to_measure_index~,
      key?,
      transition=self.options.transition,
      effect=self.options.effect,
      moving?=self.options.moving,
    ),
  )
  let bounce = match self.options.scroll_bounce {
    Some(enabled) => bounce.enabled(enabled)
    None => bounce
  }
  area.child(bounce) |> ignore
  area.into_any()
}

///|
/// 搜索框一行：放大镜、输入框、清除按钮、搜索中的转圈。
fn[D : ListDelegate] ListState::render_query_row(
  self : ListState[D],
  window : @ui.Window,
  cx : @ui.Context[ListState[D]],
) -> @ui.AnyElement {
  let theme = Theme::global()
  let size = self.options.size
  // 主题或字号变了：重设输入框的外观；没变不碰，免得每帧都通知
  let style = list_input_style(size)
  let input = self.query_input
  if input.read(cx.app()).style() != style {
    input.update(cx.app(), (t, input_cx) => t.set_style(style, input_cx))
  }
  // 提示文字变了：换到输入框上；没变不碰
  let placeholder = self.options.search_placeholder.unwrap_or(
    KitStrings::of(self.window).search_placeholder,
  )
  if input.read(cx.app()).placeholder() != placeholder {
    input.update(cx.app(), (t, input_cx) => {
      t.set_placeholder(placeholder, input_cx)
    })
  }
  let text = input.read(cx.app()).text()
  let row = h_flex()
    .h(size.fit_input_height(window))
    .px(if size is Small { rem(0.375) } else { rem(0.5) })
    .gap(rem(0.5))
    .border_b(1.0)
    .border_color(theme.colors.border)
    .text_size(size.input_text_size())
    .child(
      @icons.icon(Search)
      .size(size.icon_size())
      .flex_none()
      .decorative()
      .text_color(theme.colors.muted_foreground),
    )
  let field = @ui.div().flex_1().min_w(0.0).child(input)
  row.child(field) |> ignore
  if self.searching {
    row.child(Spinner::new().xsmall().color(theme.colors.muted_foreground))
    |> ignore
  }
  if !text.is_empty() {
    let clear = Button::new("list-clear")
      .icon(X)
      .text()
      .xsmall()
      .tab_stop(false)
      .on_click(
        cx.handler((this, _, cx) => {
          this.set_query("", cx)
          this.focus(window, cx.app())
        }),
      )
    if window.accessibility_recording() {
      clear.a11y_label(KitStrings::of(window).clear) |> ignore
    }
    row.child(clear) |> ignore
  }
  row.into_any()
}

///|
impl[D : ListDelegate] @ui.Render for ListState[D] with fn render(
  self,
  window,
  cx,
) {
  let app = cx.app()
  self.prepare_items_if_needed(window, cx)
  // 滚到选中的行
  if self.deferred_scroll_to_index is Some((ix, strategy)) {
    self.deferred_scroll_to_index = None
    if self.rows_cache.position_of(ix) is Some(item_ix) {
      // 滚到第一行时回到顶部，让它上面的分区头一起露出来
      if Some(item_ix) == self.rows_cache.first_entry_position() {
        self.scroll.scroll_to(0.0)
      } else {
        self.scroll.scroll_to_item(item_ix, strategy)
      }
    }
  }
  let loading = self.delegate.loading(app)
  let initial_view = if self.searchable &&
    self.query_input.read(app).text().is_empty() {
    self.delegate.render_initial(window, cx)
  } else {
    None
  }
  if loading || initial_view is Some(_) {
    self.scroll.motion = None
  }
  let items_count = self.rows_cache.items_count
  let entities_count = self.rows_cache.len()
  let right_clicked = self.mouse_right_clicked_index is Some(_)
  let root = v_flex()
    .key_context("List")
    .id("list-state")
    .track_focus(self.focus)
    .overflow_hidden()
  if self.options.max_height is Some(_) {
    root.w_full() |> ignore
  } else {
    root.size_full() |> ignore
  }
  if self.searchable {
    root.child(self.render_query_row(window, cx)) |> ignore
  }
  if !loading {
    root
    .on_action(
      cancel,
      cx.handler((this, window, cx) => {
        this.on_action_cancel(cx)
        // 取消同时交给外层的下拉框、组合框，它们按自己的状态关闭
        window.propagate()
      }),
    )
    .on_action(
      confirm,
      cx.handler((this, _, cx) => this.on_action_confirm(false, cx)),
    )
    .on_action(
      confirm_secondary,
      cx.handler((this, _, cx) => this.on_action_confirm(true, cx)),
    )
    .on_action(
      select_down,
      cx.handler((this, _, cx) => this.on_action_select_next(cx)),
    )
    .on_action(
      select_up,
      cx.handler((this, _, cx) => this.on_action_select_prev(cx)),
    )
    |> ignore
    match initial_view {
      Some(view) => root.child(view) |> ignore
      None =>
        root.child(self.render_items(items_count, entities_count, window, cx))
        |> ignore
    }
    // 点列表外面取消右键选中的那一行
    if right_clicked {
      root.on_mouse_down_out(
        cx.listener((this, _ : @ui.MouseDownEvent, _, cx) => {
          this.set_right_clicked_index(None, cx)
          cx.notify()
        }),
      )
      |> ignore
    }
  }
  if loading {
    root.child(self.delegate.render_loading(window, cx)) |> ignore
  }
  root.into_any()
}

///|
/// 列表元素：把 `ListState` 画出来。
pub struct List[D] {
  priv state : @ui.Entity[ListState[D]]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  priv options : ListOptions
}

///|
/// 新建列表元素。默认占满父元素；用 `max_h` 限制高度时按内容定高。
pub fn[D] List::new(state : @ui.Entity[ListState[D]]) -> List[D] {
  { state, refine: None, options: ListOptions::new(), }
}

///|
/// 搜索框的提示文字。
pub fn[D] List::search_placeholder(
  self : List[D],
  placeholder : String,
) -> List[D] {
  self.options.search_placeholder = Some(placeholder)
  self
}

///|
pub fn[D] List::with_size(self : List[D], size : Size) -> List[D] {
  self.options.size = size
  self
}

///|
pub fn[D] List::small(self : List[D]) -> List[D] {
  self.with_size(Small)
}

///|
pub fn[D] List::large(self : List[D]) -> List[D] {
  self.with_size(Large)
}

///|
/// 行区域的最大高度：内容不够高时列表按内容定高，超出后滚动。
pub fn[D] List::max_h(self : List[D], height : Float) -> List[D] {
  self.options.max_height = Some(height)
  self
}

///|
/// 行区域四周的内边距。
pub fn[D] List::padding(self : List[D], padding : Float) -> List[D] {
  self.options.padding = padding
  self
}

///|
/// 纵向到头时回弹，macOS 上默认开（`ScrollBounce::enabled_by_default`）；系统的
/// “减少动态效果”关掉位移。关掉以后列表自己滚，到头把滚轮交给外层。
pub fn[D] List::scroll_bounce(self : List[D], enabled : Bool) -> List[D] {
  self.options.scroll_bounce = Some(enabled)
  self
}

///|
/// 按稳定业务编号给可见行播放增删和换位动画。`key` 只接收实际行，返回值在
/// 各分区之间也要唯一。过渡和效果与 `v_virtual_list` 相同。
pub fn[D] List::animate_items(
  self : List[D],
  key : (IndexPath) -> String,
  transition~ : @ui.Transition = list_item_transition,
  effect~ : (@ui.Div, Float) -> @ui.Div = list_item_fade,
  moving? : (@ui.Div, Float) -> @ui.Div,
) -> List[D] {
  self.options.key = Some(key)
  self.options.transition = transition
  self.options.effect = effect
  self.options.moving = moving
  self
}

///|
/// 读屏读出的列表名字。没设时读屏只能念“列表”。
pub fn[D] List::a11y_label(self : List[D], label : String) -> List[D] {
  self.options.a11y_label = Some(label)
  self
}

///|
/// 记下行区域第一次画出来的高度，`hold` 为真时行区域不会比它矮：搜索筛掉了
/// 一些行，向上弹出的菜单也不会缩小、跟着挪位置。用 `reset_held_items_height`
/// 忘掉记下的高度。
pub fn[D] List::hold_items_height(self : List[D], hold : Bool) -> List[D] {
  self.options.record_items_height = true
  self.options.hold_items_height = hold
  self
}

///|
/// 在列表自己的样式之后再追加样式。
pub fn[D] List::refine(self : List[D], f : (@ui.Div) -> @ui.Div) -> List[D] {
  self.refine = Some(f)
  self
}

///|
pub impl[D : ListDelegate] @ui.IntoElement for List[D] with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl[D : ListDelegate] @ui.RenderOnce for List[D] with fn render(
  self,
  _window,
  app,
) {
  let options = self.options
  self.state.update(app, (state, _) => state.options = options)
  let root = @ui.div().id("list")
  if options.max_height is Some(_) {
    root.w_full() |> ignore
  } else {
    root.size_full() |> ignore
  }
  match self.refine {
    Some(f) => f(root) |> ignore
    None => ()
  }
  root.child(self.state).into_any()
}
