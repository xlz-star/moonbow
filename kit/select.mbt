// 下拉选择框，移植自 gpui-kit 的 `select.rs`（Apache-2.0）：触发框画得像输入框
// （四档尺寸、禁用、占位文字、清除按钮、自定义图标），点击或按键盘打开下拉列表，
// 列表用 `Positioner` 贴在触发框下面（和触发框一样宽，放不下时翻到上面），可以
// 搜索、分组。
//
// 状态在 `SelectState` 实体里，`Select` 元素把它画出来。选中的值用
// `SelectState::selected_value` 读，选中后发出 `SelectEvent::Confirm`。
//
// 与 gpui-kit 的不同：
//
// - 值的类型 `V` 直接是类型参数（没有关联类型），见 `SearchableItem`；
// - 读屏名字用 `Select::a11y_label`，代替 gpui-kit 的 `accessibility_label`。回弹
//   （`scroll_bounce`）交给列表的 `ScrollBounce`，和 gpui-kit 的不同见
//   `scroll_bounce.mbt` 开头。
// - 打开着的下拉框不向 `GlobalState` 登记。

///|
/// 下拉框右边的箭头：随触发框的尺寸取三档图标大小。
pub struct Caret {
  priv size : Size
  priv mut color : @scene.Rgba?
}

///|
pub fn Caret::new(size : Size) -> Caret {
  { size, color: None, }
}

///|
pub fn Caret::text_color(self : Caret, color : @scene.Rgba) -> Caret {
  self.color = Some(color)
  self
}

///|
pub impl @ui.IntoElement for Caret with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Caret with fn render(self, _window, _app) {
  let size = match self.size {
    XSmall => Size::XSmall
    Small => Size::Small
    _ => Size::Medium
  }
  let icon = @icons.icon(ChevronDown)
    .size(size.icon_size())
    .flex_none()
    .decorative()
  if self.color is Some(color) {
    icon.text_color(color) |> ignore
  }
  icon.into_any()
}

///|
/// 下拉框发出的事件。
pub(all) enum SelectEvent[V] {
  /// 确认了一个值；清除时是 `None`
  Confirm(V?)
}

///|
/// 下拉框的状态。关闭一个打开着的菜单时（包括确认选中之后）发出 `dismiss_events`。
pub struct SelectState[V] {
  priv state : SearchableListState[V]
  priv window : @ui.Window
  priv mut searchable : Bool
  priv mut icon : @icons.IconName?
  priv mut title_prefix : String?
  priv mut focus_ring_enabled : Bool
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  priv events : @ui.EventEmitter[SelectEvent[V]]
  priv dismiss : @ui.EventEmitter[Unit]
  /// 读屏读出的名字；没设时取占位文字
  priv mut a11y_label : String?
}

///|
/// 创建下拉框状态。`selected_index` 是初始选中项在 `delegate` 里的位置。
pub fn[V] SelectState::new(
  delegate : SearchableListDelegate[V],
  selected_index : IndexPath?,
  window : @ui.Window,
  cx : @ui.Context[SelectState[V]],
) -> SelectState[V] {
  let weak = cx.weak_entity()
  let selected_indices : Array[IndexPath] = match selected_index {
    Some(ix) => [ix]
    None => []
  }
  let state = SearchableListState::new(
    delegate,
    selected_indices,
    // 确认：提交选中
    (selected_index, _secondary, window, list_cx) => {
      let app = list_cx.app()
      guard weak.upgrade() is Some(select) else { return }
      let list = list_cx.entity().read(app)
      let adapter = list.delegate()
      let selection = select.read(app).state.selection.copy()
      let changes : Array[SearchableListChange] = selection.map(entry => {
        SearchableListChange::Deselect(index=entry.0)
      })
      if selected_index is Some(ix) {
        changes.push(Select(index=ix))
      }
      // 先让委托改选中（单选：取消全部再选这一项）
      (adapter.delegate.on_will_change)(selection, changes)
      let committed = select.update(app, (this, select_cx) => {
        this.state.selection = selection
        let final_value = match this.state.selection.get(0) {
          Some(entry) => Some(entry.1.value)
          None => None
        }
        select_cx.emit(this.events, Confirm(final_value))
        select_cx.notify()
        this.set_open(false, select_cx)
        this.focus(window)
        (this.state.selection.copy(), final_value)
      })
      let (new_selection, final_value) = committed
      // 提交的位置是筛选后的视图里的：清掉搜索词后在完整列表里重新找这个值，
      // 免得下次打开时光标和对勾对不上
      if !list.query(app).is_empty() {
        list.set_query("", list_cx)
      }
      if final_value is Some(value) &&
        (adapter.delegate.position)(value) is Some(ix) {
        list.set_selected_index(Some(ix), list_cx)
        if !new_selection.is_empty() {
          new_selection[0] = (ix, new_selection[0].1)
        }
        select.update(app, (this, select_cx) => {
          if !this.state.selection.is_empty() {
            this.state.selection[0] = (ix, this.state.selection[0].1)
          }
          select_cx.notify()
        })
      }
      adapter.update_selection_snapshot(new_selection.copy())
      (adapter.delegate.on_confirm)(new_selection)
    },
    // 取消：清掉搜索词，光标回到已提交的选中项，关闭
    (_, window, list_cx) => {
      let app = list_cx.app()
      guard weak.upgrade() is Some(select) else { return }
      let committed_ix = match select.read(app).state.selection.get(0) {
        Some(entry) => Some(entry.0)
        None => None
      }
      let list = list_cx.entity().read(app)
      if !list.query(app).is_empty() {
        list.set_query("", list_cx)
      }
      list.set_selected_index(committed_ix, list_cx)
      select.update(app, (this, select_cx) => {
        this.set_open(false, select_cx)
        this.focus(window)
      })
    },
    // 空状态
    (window, app) => {
      if weak.upgrade() is Some(select) &&
        select.read(app).state.empty is Some(empty) {
        return empty(window, app)
      }
      h_flex()
      .flex_row_dir(app)
      .justify_center()
      .py(rem(1.5))
      .text_color(Theme::global().colors.muted_foreground.opacity(0.6))
      .child(
        v_flex()
        .items_center()
        .gap(rem(0.5))
        .child(@icons.icon(Inbox).size(28.0).decorative())
        .child(KitStrings::of(window).no_results),
      )
      .into_any()
    },
    SelectState::on_blur,
    window,
    cx,
  )
  {
    state,
    window,
    searchable: false,
    icon: None,
    title_prefix: None,
    focus_ring_enabled: true,
    refine: None,
    events: @ui.EventEmitter::new(),
    dismiss: @ui.EventEmitter::new(),
    a11y_label: None,
  }
}

///|
/// 下拉列表顶部是否有搜索框，默认没有。
pub fn[V] SelectState::searchable(
  self : SelectState[V],
  searchable : Bool,
) -> SelectState[V] {
  self.searchable = searchable
  // 列表的焦点句柄跟着变（可搜索时是搜索框的），第一帧里的根元素就要拿到对的
  self.state.list.read(self.window.app()).searchable = searchable
  self
}

///|
/// 确认选中时发出的事件。
pub fn[V] SelectState::events(
  self : SelectState[V],
) -> @ui.EventEmitter[SelectEvent[V]] {
  self.events
}

///|
/// 打开着的菜单关闭时发出的事件（包括确认选中之后）。
pub fn[V] SelectState::dismiss_events(
  self : SelectState[V],
) -> @ui.EventEmitter[Unit] {
  self.dismiss
}

///|
/// 共用的可搜索列表状态（列表实体、选中、菜单位置等）。
pub fn[V] SelectState::list_state(
  self : SelectState[V],
) -> SearchableListState[V] {
  self.state
}

///|
/// 下拉列表所在的实体。
pub fn[V] SelectState::list(
  self : SelectState[V],
) -> @ui.Entity[ListState[SearchableListAdapter[V]]] {
  self.state.list
}

///|
pub fn[V] SelectState::is_open(self : SelectState[V]) -> Bool {
  self.state.open
}

///|
/// 设置选中项的位置；`None` 是清空。同时把光标放到那一项并滚过去。
pub fn[V] SelectState::set_selected_index(
  self : SelectState[V],
  selected_index : IndexPath?,
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  let app = cx.app()
  self.state.list.update(app, (list, list_cx) => {
    list.set_selected_index_and_scroll(selected_index, list_cx)
  })
  let item = match selected_index {
    Some(ix) => (self.state.list.read(app).delegate().delegate.item)(ix)
    None => None
  }
  self.state.selection = match (selected_index, item) {
    (Some(ix), Some(item)) => [(ix, item)]
    _ => []
  }
  self.state.sync_snapshot(app)
}

///|
/// 按值设置选中项：向委托查位置，查不到就是清空。
///
/// 委托在它当前筛选的视图里找值，所以先清掉搜索词，拿到完整列表里的位置。
pub fn[V] SelectState::set_selected_value(
  self : SelectState[V],
  value : V,
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  let app = cx.app()
  self.state.clear_query(app)
  let position = (self.state.list.read(app).delegate().delegate.position)(value)
  self.set_selected_index(position, cx)
}

///|
/// 换掉数据（委托）。光标和选中项按值在新数据里重新找位置；新数据里没有的值
/// 丢掉，不留在现在指向别的项的旧位置上。
pub fn[V] SelectState::set_items(
  self : SelectState[V],
  items : SearchableListDelegate[V],
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  let app = cx.app()
  let selection : Array[(IndexPath, SearchableItem[V])] = []
  let list = self.state.list.read(app)
  let adapter = list.delegate()
  let cursor = match list.selected_index() {
    Some(ix) =>
      match (adapter.delegate.item)(ix) {
        Some(item) => (items.position)(item.value)
        None => None
      }
    None => None
  }
  for entry in self.state.selection {
    if (items.position)(entry.1.value) is Some(position) &&
      (items.item)(position) is Some(replacement) {
      selection.push((position, replacement))
    }
  }
  adapter.delegate = items
  self.state.list.update(app, (list, list_cx) => {
    list.set_selected_index(cursor, list_cx)
    list_cx.notify()
  })
  adapter.update_selection_snapshot(selection.copy())
  self.state.selection = selection
  cx.notify()
}

///|
/// 当前光标所在项的位置（触发框显示的就是它）。
pub fn[V] SelectState::selected_index(
  self : SelectState[V],
  app : @ui.App,
) -> IndexPath? {
  self.state.list.read(app).selected_index()
}

///|
/// 已确认的选中值。
pub fn[V] SelectState::selected_value(self : SelectState[V]) -> V? {
  match self.state.selection.get(0) {
    Some(entry) => Some(entry.1.value)
    None => None
  }
}

///|
/// 把焦点交给触发框。
pub fn[V] SelectState::focus(
  self : SelectState[V],
  window : @ui.Window,
) -> Unit {
  self.state.focus_handle.focus(window)
}

///|
/// 焦点：打开着就是列表（或搜索框），否则是触发框。
pub fn[V] SelectState::focus_handle(
  self : SelectState[V],
  app : @ui.App,
) -> @ui.FocusHandle {
  if self.state.open {
    self.state.list.read(app).focus_handle(app)
  } else {
    self.state.focus_handle
  }
}

///|
/// 已确认的值的文字：没选时是占位文字，选了是（带前缀的）标题。搜索只改变显示的
/// 行，不改变它。读屏里触发框的值就是它。
pub fn[V] SelectState::accessibility_value(self : SelectState[V]) -> String {
  match self.state.selection.get(0) {
    None =>
      self.state.placeholder.unwrap_or(
        KitStrings::of(self.window).select_placeholder,
      )
    Some(entry) =>
      match self.title_prefix {
        Some(prefix) => prefix + entry.1.title
        None => entry.1.title
      }
  }
}

///|
/// 读屏读出的名字：`a11y_label`，没设就取占位文字。
fn[V] SelectState::a11y_name(self : SelectState[V]) -> String? {
  match self.a11y_label {
    Some(_) as label => label
    None => self.state.placeholder
  }
}

///|
/// 丢掉搜索词，光标回到已确认的选中项，下次打开显示全部。所有不经过确认、取消
/// 回调的关闭都要调用。
fn[V] SelectState::clear_query_and_restore_cursor(
  self : SelectState[V],
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  let app = cx.app()
  self.state.clear_query(app)
  let committed_ix = match self.state.selection.get(0) {
    Some(entry) => Some(entry.0)
    None => None
  }
  self.state.list.update(app, (list, list_cx) => {
    if list.selected_index() != committed_ix {
      list.set_selected_index(committed_ix, list_cx)
    }
  })
}

///|
/// 打开或关闭菜单。关闭一个打开着的菜单时忘掉菜单的位置、行区域记下的高度，
/// 并发出 `dismiss_events`。
fn[V] SelectState::set_open(
  self : SelectState[V],
  open : Bool,
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  let dismissed = self.state.open && !open
  if dismissed {
    self.state.menu_side.reset()
    self.state.list.read(cx.app()).reset_held_items_height()
  }
  self.state.open = open
  if dismissed {
    cx.emit(self.dismiss, ())
  }
  cx.notify()
}

///|
/// 点触发框：打开或关闭。打开时把焦点交给列表（可搜索时是搜索框）。
fn[V] SelectState::toggle_menu(
  self : SelectState[V],
  window : @ui.Window,
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  let app = cx.app()
  // 触发框里的清除按钮、外层的点击处理不再收到这次点击
  window.stop_propagation()
  self.set_open(!self.state.open, cx)
  if self.state.open {
    self.state.list.read(app).focus_handle(app).focus(window)
  } else {
    self.clear_query_and_restore_cursor(cx)
  }
  cx.notify()
}

///|
/// 焦点离开了触发框、列表和搜索框：丢掉搜索词、光标回到已确认的项，关闭。焦点只是
/// 在它们之间移动时什么也不做。
fn[V] SelectState::on_blur(
  self : SelectState[V],
  window : @ui.Window,
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  if self.state.has_focus(window, cx.app()) {
    return
  }
  self.clear_query_and_restore_cursor(cx)
  self.set_open(false, cx)
  cx.notify()
}

///|
/// Esc 或点菜单外面：打开着就关闭，清掉搜索词，焦点回到触发框。
fn[V] SelectState::escape(
  self : SelectState[V],
  window : @ui.Window,
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  guard self.state.open else { return }
  self.clear_query_and_restore_cursor(cx)
  self.set_open(false, cx)
  self.focus(window)
  cx.notify()
}

///|
/// 点清除按钮：清空选中，发出 `Confirm(None)`。
fn[V] SelectState::clean(
  self : SelectState[V],
  window : @ui.Window,
  cx : @ui.Context[SelectState[V]],
) -> Unit {
  window.stop_propagation()
  self.set_selected_index(None, cx)
  cx.emit(self.events, Confirm(None))
  cx.notify()
}

///|
/// 触发框里显示的内容：没有选中项时是占位文字，否则是（自定义的或带前缀的）标题。
/// 显示的是列表光标所在的项：键盘移动光标时触发框跟着变，取消时回到已提交的。
fn[V] SelectState::display_title(
  self : SelectState[V],
  app : @ui.App,
) -> @ui.Div {
  let theme = Theme::global()
  let default_title = @ui.div()
    .text_color(theme.colors.muted_foreground)
    .child(
      self.state.placeholder.unwrap_or(
        KitStrings::of(self.window).select_placeholder,
      ),
    )
  guard self.selected_index(app) is Some(selected_index) else {
    return default_title
  }
  guard (self.state.list.read(app).delegate().delegate.item)(selected_index)
    is Some(item) else {
    return default_title
  }
  let content : @ui.AnyElement = match item.display() {
    Some(el) => el
    None =>
      match self.title_prefix {
        Some(prefix) => @ui.text(prefix + item.title).into_any()
        None => @ui.text(item.title).into_any()
      }
  }
  let title = @ui.div()
  if self.state.disabled {
    title.text_color(theme.colors.muted_foreground) |> ignore
  }
  title.child(content)
}

///|
/// 输入框类控件的底色和文字色：禁用时底色更淡、文字变灰。
fn select_colors(disabled : Bool) -> (@scene.Rgba, @scene.Rgba) {
  let theme = Theme::global()
  if disabled {
    (
      mix_oklab(theme.colors.input, @scene.transparent, 0.8),
      theme.colors.muted_foreground,
    )
  } else {
    (theme.input_background(), theme.colors.foreground)
  }
}

///|
impl[V] @ui.Render for SelectState[V] with fn render(self, window, cx) {
  let app = cx.app()
  let theme = Theme::global()
  let c = theme.colors
  let size = self.state.size
  let focused = self.state.focus_handle.is_focused(window)
  let show_clean = self.state.cleanable && self.selected_index(app) is Some(_)
  let allow_open = !(self.state.open || self.state.disabled)
  let outline_visible = self.state.open || (focused && !self.state.disabled)
  let (bg, fg) = select_colors(self.state.disabled)
  let searchable = self.searchable
  let highlight = self.state.highlight_matches
  self.state.list.update(app, (list, list_cx) => {
    list.set_searchable(searchable, list_cx)
    list.delegate().size = size
    list.delegate().highlight_matches = highlight
  })
  let trigger = @ui.div()
    .id("input")
    .flex()
    .items_center()
    .justify_between()
    .border(1.0)
    .border_color(@scene.transparent)
    .h(size.fit_input_height(window))
    .px(size.input_px())
    .py(size.input_py())
    .text_size(size.input_text_size())
  if self.state.appearance {
    trigger.bg(bg).text_color(fg).border_color(c.input).rounded(theme.radius)
    |> ignore
    if self.state.disabled {
      trigger.opacity(0.5) |> ignore
    }
  }
  if self.refine is Some(f) {
    f(trigger) |> ignore
  }
  if outline_visible && self.state.appearance {
    trigger.border_color(c.ring) |> ignore
    if self.focus_ring_enabled {
      focus_ring(trigger, radius=theme.radius, border=1.0) |> ignore
    }
  }
  if allow_open {
    trigger.on_click(
      cx.listener((this, _ : @ui.ClickEvent, window, cx) => {
        this.toggle_menu(window, cx)
      }),
    )
    |> ignore
  }
  let recording = window.accessibility_recording()
  if recording {
    trigger
    .a11y_role(ComboBox)
    .a11y_value(self.accessibility_value())
    .a11y_has_popup(Listbox)
    .a11y_expanded(self.state.open)
    |> ignore
    if self.a11y_name() is Some(name) {
      trigger.a11y_label(name) |> ignore
    }
    if self.state.disabled {
      trigger.a11y_disabled() |> ignore
    } else {
      // 展开、收起和点触发框、按 Esc 走同一份逻辑
      trigger
      .a11y_on_expand(
        cx.handler((this, window, cx) => {
          if !this.state.open {
            this.toggle_menu(window, cx)
          }
        }),
      )
      .a11y_on_collapse(
        cx.handler((this, window, cx) => this.escape(window, cx)),
      )
      |> ignore
    }
  }
  // 触发框里显示的文字就是上面的值，读屏不再重复读一遍
  let title = @ui.div()
    .id("title")
    .flex_1()
    .min_w(0.0)
    .overflow_hidden()
    .truncate()
    .child(self.display_title(app))
  if recording {
    title.a11y_exclude() |> ignore
  }
  let inner = h_flex()
    .flex_row_dir(app)
    .id("inner")
    .w_full()
    .min_w(0.0)
    .overflow_hidden()
    .whitespace_nowrap()
    .justify_between()
    .gap(4.0)
    .child(title)
  if show_clean {
    let clear = Button::new("clean").icon(X).text().xsmall().tab_stop(false)
    if recording {
      clear.a11y_label(KitStrings::of(window).clear) |> ignore
    }
    if self.state.disabled {
      clear.disabled(true) |> ignore
    } else {
      clear.on_click(cx.handler((this, window, cx) => this.clean(window, cx)))
      |> ignore
    }
    inner.child(clear) |> ignore
  } else {
    let icon : @ui.AnyElement = match self.icon {
      Some(name) =>
        @icons.icon(name)
        .size(Size::XSmall.icon_size())
        .flex_none()
        .decorative()
        .text_color(c.muted_foreground)
        .into_any()
      None => @ui.component(Caret::new(size).text_color(c.muted_foreground))
    }
    inner.child(icon) |> ignore
  }
  trigger.child(inner) |> ignore
  if self.state.open {
    let surface = dropdown_surface(v_flex().occlude())
    match self.state.menu_width {
      Some(width) => surface.w(width) |> ignore
      None => ()
    }
    let list = List::new(self.state.list)
      .with_size(size)
      .max_h(self.state.menu_max_h)
      .hold_items_height(self.state.menu_side.is_above())
      .padding(dropdown_list_padding)
    if self.state.search_placeholder is Some(placeholder) {
      list.search_placeholder(placeholder) |> ignore
    }
    if recording && self.a11y_name() is Some(name) {
      list.a11y_label(name) |> ignore
    }
    if self.state.scroll_bounce is Some(enabled) {
      list.scroll_bounce(enabled) |> ignore
    }
    surface
    .child(list)
    .on_mouse_down_out(
      cx.listener((this, _ : @ui.MouseDownEvent, window, cx) => {
        this.escape(window, cx)
        consume_touch_dismiss(window)
      }),
    )
    |> ignore
    trigger.child(
      @ui.deferred(
        menu_popup(
          self.state.menu_side,
          "select-popup",
          surface,
          match_width=self.state.menu_width is None,
        ).popup_window(
          on_dismiss=cx.handler((this, window, cx) => this.escape(window, cx)),
        ),
      ).with_priority(200),
    )
    |> ignore
  }
  trigger.into_any()
}

///|
priv struct SelectOptions {
  mut size : Size
  mut icon : @icons.IconName?
  mut cleanable : Bool
  mut placeholder : String?
  mut title_prefix : String?
  mut search_placeholder : String?
  mut highlight_matches : Bool
  mut menu_width : Float?
  mut menu_max_h : Float?
  mut disabled : Bool
  mut appearance : Bool
  mut focus_ring : Bool
  mut refine : ((@ui.Div) -> @ui.Div)?
  mut empty : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  /// 下拉列表纵向到头时是否回弹，没设置时按平台默认
  mut scroll_bounce : Bool?
  /// 读屏读出的名字
  mut a11y_label : String?
}

///|
/// 下拉选择框元素：把 `SelectState` 画出来。
pub struct Select[V] {
  priv state : @ui.Entity[SelectState[V]]
  priv id : String
  priv options : SelectOptions
}

///|
pub fn[V] Select::new(state : @ui.Entity[SelectState[V]]) -> Select[V] {
  {
    state,
    id: "select-\{state.id()}",
    options: {
      size: Medium,
      icon: None,
      cleanable: false,
      placeholder: None,
      title_prefix: None,
      search_placeholder: None,
      highlight_matches: false,
      menu_width: None,
      menu_max_h: None,
      disabled: false,
      appearance: true,
      focus_ring: true,
      refine: None,
      empty: None,
      scroll_bounce: None,
      a11y_label: None,
    },
  }
}

///|
/// 给根元素起一个明确的编号。
pub fn[V] Select::id(self : Select[V], id : String) -> Select[V] {
  { ..self, id, }
}

///|
/// 下拉菜单的宽度，默认和触发框一样宽。
pub fn[V] Select::menu_width(self : Select[V], width : Float) -> Select[V] {
  self.options.menu_width = Some(width)
  self
}

///|
/// 下拉菜单的最大高度，默认 20 rem。
pub fn[V] Select::menu_max_h(self : Select[V], height : Float) -> Select[V] {
  self.options.menu_max_h = Some(height)
  self
}

///|
/// 没有选中值时显示的占位文字。
pub fn[V] Select::placeholder(
  self : Select[V],
  placeholder : String,
) -> Select[V] {
  self.options.placeholder = Some(placeholder)
  self
}

///|
/// 换掉右边默认的箭头图标。
pub fn[V] Select::icon(self : Select[V], icon : @icons.IconName) -> Select[V] {
  self.options.icon = Some(icon)
  self
}

///|
/// 触发框里标题前面的文字，比如 `title_prefix("国家：")` 显示成“国家：中国”。
pub fn[V] Select::title_prefix(self : Select[V], prefix : String) -> Select[V] {
  self.options.title_prefix = Some(prefix)
  self
}

///|
/// 选中了值时显示清除按钮。
pub fn[V] Select::cleanable(self : Select[V], cleanable : Bool) -> Select[V] {
  self.options.cleanable = cleanable
  self
}

///|
/// 把每一行里匹配搜索词的部分高亮，默认不高亮。行用 `SearchableItem` 的
/// `render_highlighted` 画；默认把标题里匹配的部分用主题的
/// `list_highlight_foreground` 色画出来。
pub fn[V] Select::highlight_matches(
  self : Select[V],
  highlight : Bool,
) -> Select[V] {
  self.options.highlight_matches = highlight
  self
}

///|
/// 搜索框的提示文字。
pub fn[V] Select::search_placeholder(
  self : Select[V],
  placeholder : String,
) -> Select[V] {
  self.options.search_placeholder = Some(placeholder)
  self
}

///|
/// 下拉列表纵向到头时回弹，macOS 上默认开（`ScrollBounce::enabled_by_default`）；
/// 系统的“减少动态效果”关掉位移。关掉以后列表自己滚，到头把滚轮交给外层。
pub fn[V] Select::scroll_bounce(self : Select[V], enabled : Bool) -> Select[V] {
  self.options.scroll_bounce = Some(enabled)
  self
}

///|
pub fn[V] Select::disabled(self : Select[V], disabled : Bool) -> Select[V] {
  self.options.disabled = disabled
  self
}

///|
/// 读屏读出的名字。触发框里的文字是当前值，不是名字：没设时取占位文字，都没有
/// 读屏只能念“组合框”。
pub fn[V] Select::a11y_label(self : Select[V], label : String) -> Select[V] {
  self.options.a11y_label = Some(label)
  self
}

///|
/// 没有行时显示的元素，代替默认的收件箱图标。
pub fn[V] Select::empty(
  self : Select[V],
  builder : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> Select[V] {
  self.options.empty = Some(builder)
  self
}

///|
/// 触发框是否有边框和底色，默认有。
pub fn[V] Select::appearance(self : Select[V], appearance : Bool) -> Select[V] {
  self.options.appearance = appearance
  self
}

///|
/// 键盘聚焦时是否画焦点环，默认画。
pub fn[V] Select::focus_ring(self : Select[V], enabled : Bool) -> Select[V] {
  self.options.focus_ring = enabled
  self
}

///|
pub fn[V] Select::with_size(self : Select[V], size : Size) -> Select[V] {
  self.options.size = size
  self
}

///|
pub fn[V] Select::xsmall(self : Select[V]) -> Select[V] {
  self.with_size(XSmall)
}

///|
pub fn[V] Select::small(self : Select[V]) -> Select[V] {
  self.with_size(Small)
}

///|
pub fn[V] Select::large(self : Select[V]) -> Select[V] {
  self.with_size(Large)
}

///|
/// 触发框的宽度。
pub fn[V] Select::w(self : Select[V], width : Float) -> Select[V] {
  self.refine(div => div.w(width))
}

///|
/// 在触发框自己的样式之后再追加样式。
pub fn[V] Select::refine(
  self : Select[V],
  f : (@ui.Div) -> @ui.Div,
) -> Select[V] {
  self.options.refine = Some(f)
  self
}

///|
pub impl[V] @ui.IntoElement for Select[V] with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl[V] @ui.RenderOnce for Select[V] with fn render(self, _window, app) {
  let options = self.options
  let disabled = options.disabled
  self.state.update(app, (this, _) => {
    this.state.size = options.size
    this.state.cleanable = options.cleanable
    this.state.placeholder = options.placeholder
    this.state.search_placeholder = options.search_placeholder
    this.state.highlight_matches = options.highlight_matches
    this.state.menu_width = options.menu_width
    this.state.menu_max_h = options.menu_max_h.unwrap_or(rem(20.0))
    this.state.scroll_bounce = options.scroll_bounce
    this.state.disabled = disabled
    this.a11y_label = options.a11y_label
    this.state.appearance = options.appearance
    this.focus_ring_enabled = options.focus_ring
    this.icon = options.icon
    this.title_prefix = options.title_prefix
    this.refine = options.refine
    if options.empty is Some(empty) {
      this.state.empty = Some(empty)
    }
  })
  let select = self.state.read(app)
  let open = select.state.open
  let open_state = self.state
  SelectRoot::new(self.id)
  .open(open)
  .disabled(disabled)
  .focus_handle(select.state.focus_handle)
  .content_focus_handle(select.state.list.read(app).focus_handle(app))
  .on_open_change((open, window, app) => {
    open_state.update(app, (state, cx) => {
      if !open {
        state.clear_query_and_restore_cursor(cx)
      }
      state.set_open(open, cx)
    })
    ignore(window)
  })
  // 只占满宽度：高度由触发框定。百分比高度在父元素高度不定时不可靠
  .refine(div => div.w_full())
  .child(self.state)
  |> @ui.component
}
