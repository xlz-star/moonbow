// 组合框，移植自 gpui-kit 的 `combobox.rs`（Apache-2.0）：触发框画得像输入框，点击
// 或按键盘打开下拉列表，列表建在 `SearchableList` 上——可以搜索、分组，单选或多选。
//
// - 单选（默认）：点一项替换选中并关闭；
// - 多选（`multiple(true)`）：点一项切换它，菜单保持打开，直到按 Esc、点外面或再点触发框。
//
// 每次切换（选中变了）发出 `Change`，菜单关闭时发出 `Confirm`，都带着当前选中的值。
// gpui-kit 的组合框不支持自由输入的值（输入框只用来筛选），这里也一样。
//
// 与 gpui-kit 的不同：
//
// - 值的类型 `V` 直接是类型参数（没有关联类型），见 `SearchableItem`；
// - Esc 由列表先处理，再往外传给根元素（和 gpui-kit 一样）：列表自己关闭组合框并
//   发出 `Confirm`，根元素的 `on_dismiss` 看到已经关了就不再发（同一次 Esc 只发一次）；
// - 读屏名字用 `Combobox::a11y_label`，代替 gpui-kit 的 `accessibility_label`。

///|
/// 传给 `render_trigger` 的上下文：当前选中、占位文字、是否打开、是否禁用、尺寸。
/// 字段是私有的，通过方法读取，以后加字段不会弄坏调用方的触发框渲染。
pub struct ComboboxTriggerContext[V] {
  priv selection : Array[(IndexPath, SearchableItem[V])]
  priv placeholder : String?
  priv open : Bool
  priv disabled : Bool
  priv size : Size
}

///|
/// 当前选中的项，没有值时为空。
pub fn[V] ComboboxTriggerContext::selection(
  self : ComboboxTriggerContext[V],
) -> Array[(IndexPath, SearchableItem[V])] {
  self.selection
}

///|
pub fn[V] ComboboxTriggerContext::placeholder(
  self : ComboboxTriggerContext[V],
) -> String? {
  self.placeholder
}

///|
/// 下拉列表是否显示着。
pub fn[V] ComboboxTriggerContext::is_open(
  self : ComboboxTriggerContext[V],
) -> Bool {
  self.open
}

///|
pub fn[V] ComboboxTriggerContext::is_disabled(
  self : ComboboxTriggerContext[V],
) -> Bool {
  self.disabled
}

///|
pub fn[V] ComboboxTriggerContext::size(
  self : ComboboxTriggerContext[V],
) -> Size {
  self.size
}

///|
/// 组合框发出的事件。
pub(all) enum ComboboxEvent[V] {
  /// 每次切换（加了或去掉了一项）
  Change(Array[V])
  /// 菜单关闭
  Confirm(Array[V])
}

///|
/// 组合框的状态。
pub struct ComboboxState[V] {
  priv state : SearchableListState[V]
  priv window : @ui.Window
  priv mut multiple : Bool
  priv mut searchable : Bool
  priv mut trigger_icon : @icons.IconName?
  priv mut check_icon : @icons.IconName?
  priv mut render_trigger : ((ComboboxTriggerContext[V], @ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut footer : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut focus_ring_enabled : Bool
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  /// 上一帧画出的触发框的范围：点在它上面不算点外面
  priv mut trigger_bounds : @scene.Bounds?
  priv events : @ui.EventEmitter[ComboboxEvent[V]]
  /// 读屏读出的名字；没设时取占位文字
  priv mut a11y_label : String?
}

///|
/// 一次点击建议的选中变化：多选是切换点中的项，单选是先取消全部再选这一项。
fn[V : Eq] selection_changes(
  multiple : Bool,
  selection : Array[(IndexPath, SearchableItem[V])],
  ix : IndexPath,
  item : SearchableItem[V],
) -> Array[SearchableListChange] {
  let is_selected = selection.any(entry => entry.1.value == item.value)
  if multiple {
    if is_selected {
      [Deselect(index=ix)]
    } else {
      [Select(index=ix)]
    }
  } else {
    let changes : Array[SearchableListChange] = selection.map(entry => {
      SearchableListChange::Deselect(index=entry.0)
    })
    changes.push(Select(index=ix))
    changes
  }
}

///|
/// 创建组合框状态。`selected_indices` 是初始选中项在 `delegate` 里的位置，第一个也是
/// 列表光标的初始位置。
pub fn[V : Eq] ComboboxState::new(
  delegate : SearchableListDelegate[V],
  selected_indices : Array[IndexPath],
  window : @ui.Window,
  cx : @ui.Context[ComboboxState[V]],
) -> ComboboxState[V] {
  let weak = cx.weak_entity()
  let state = SearchableListState::new(
    delegate,
    selected_indices,
    // 确认：按模式提交选中
    (selected_index, _secondary, window, list_cx) => {
      let app = list_cx.app()
      guard selected_index is Some(ix) else { return }
      let adapter = list_cx.entity().read(app).delegate()
      guard (adapter.delegate.item)(ix) is Some(item) else { return }
      guard weak.upgrade() is Some(combo) else { return }
      let multiple = combo.read(app).multiple
      let selection = combo.read(app).state.selection.copy()
      let changes = selection_changes(multiple, selection, ix, item)
      let before = selection.map(entry => entry.1.value)
      // 先让委托改选中
      (adapter.delegate.on_will_change)(selection, changes)
      let after = selection.map(entry => entry.1.value)
      let changed = before != after
      let should_close = !multiple &&
        (changed || selection.any(entry => entry.1.value == item.value))
      let new_selection = combo.update(app, (this, combo_cx) => {
        this.state.selection = selection
        if changed {
          combo_cx.emit(this.events, Change(this.selected_values()))
          combo_cx.notify()
        }
        if should_close {
          combo_cx.emit(this.events, Confirm(this.selected_values()))
          this.set_open(false, combo_cx)
          this.focus(window)
        }
        this.state.selection.copy()
      })
      adapter.update_selection_snapshot(new_selection.copy())
      if should_close {
        (adapter.delegate.on_confirm)(new_selection)
      }
    },
    // 取消：关闭并发出 Confirm
    (_, window, list_cx) => {
      let app = list_cx.app()
      guard weak.upgrade() is Some(combo) else { return }
      combo.update(app, (this, combo_cx) => {
        // 已经关了（比如已经确认过）就不再发
        guard this.state.open else { return }
        combo_cx.emit(this.events, Confirm(this.selected_values()))
        this.set_open(false, combo_cx)
        this.focus(window)
      })
    },
    // 空状态
    (window, app) => {
      if weak.upgrade() is Some(combo) &&
        combo.read(app).state.empty is Some(empty) {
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
    ComboboxState::on_blur,
    window,
    cx,
  )
  {
    state,
    window,
    multiple: false,
    searchable: false,
    trigger_icon: None,
    check_icon: None,
    render_trigger: None,
    footer: None,
    focus_ring_enabled: true,
    a11y_label: None,
    refine: None,
    trigger_bounds: None,
    events: @ui.EventEmitter::new(),
  }
}

///|
/// 多选模式：点一项切换它，菜单保持打开。默认单选：点一项替换选中并关闭。
pub fn[V] ComboboxState::multiple(
  self : ComboboxState[V],
  multiple : Bool,
) -> ComboboxState[V] {
  self.multiple = multiple
  self
}

///|
/// 下拉列表顶部是否有搜索框，默认没有。
pub fn[V] ComboboxState::searchable(
  self : ComboboxState[V],
  searchable : Bool,
) -> ComboboxState[V] {
  self.searchable = searchable
  // 列表的焦点句柄跟着变（可搜索时是搜索框的），第一帧里的根元素就要拿到对的
  self.state.list.read(self.window.app()).searchable = searchable
  self
}

///|
/// 组合框发出的事件：`Change` 和 `Confirm`。
pub fn[V] ComboboxState::events(
  self : ComboboxState[V],
) -> @ui.EventEmitter[ComboboxEvent[V]] {
  self.events
}

///|
/// 共用的可搜索列表状态（列表实体、选中、菜单位置等）。
pub fn[V] ComboboxState::list_state(
  self : ComboboxState[V],
) -> SearchableListState[V] {
  self.state
}

///|
/// 下拉列表所在的实体。
pub fn[V] ComboboxState::list(
  self : ComboboxState[V],
) -> @ui.Entity[ListState[SearchableListAdapter[V]]] {
  self.state.list
}

///|
pub fn[V] ComboboxState::is_open(self : ComboboxState[V]) -> Bool {
  self.state.open
}

///|
pub fn[V] ComboboxState::is_multiple(self : ComboboxState[V]) -> Bool {
  self.multiple
}

///|
/// 当前选中的值。
pub fn[V] ComboboxState::selected_values(self : ComboboxState[V]) -> Array[V] {
  self.state.selected_values()
}

///|
/// 第一个选中的值，没有选中时为 `None`。单选模式下用。
pub fn[V] ComboboxState::selected_value(self : ComboboxState[V]) -> V? {
  self.state.selected_values().get(0)
}

///|
/// 当前选中的（位置，项）。
pub fn[V] ComboboxState::selection(
  self : ComboboxState[V],
) -> Array[(IndexPath, SearchableItem[V])] {
  self.state.selection
}

///|
/// 按值整个换掉选中集合。值通过当前的委托找位置，找不到的忽略。只改已提交的选中和
/// 快照，不发事件。
///
/// 值是从外面给的，不是“当前筛选视图里的位置”，所以先清掉搜索词：搜索词不能决定
/// 哪些值能被选中。
pub fn[V] ComboboxState::set_selected_values(
  self : ComboboxState[V],
  values : Array[V],
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  let app = cx.app()
  self.state.clear_query(app)
  let delegate = self.state.list.read(app).delegate().delegate
  let indices : Array[IndexPath] = []
  for value in values {
    if (delegate.position)(value) is Some(ix) {
      indices.push(ix)
    }
  }
  self.set_selected_indices(indices, cx)
}

///|
/// 按位置整个换掉选中集合。
pub fn[V] ComboboxState::set_selected_indices(
  self : ComboboxState[V],
  indices : Array[IndexPath],
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  let app = cx.app()
  self.state.set_selected_indices(indices, app)
  self.state.sync_snapshot(app)
  cx.notify()
}

///|
/// 加一个位置到选中里，返回是否加了（已经在里面就不加）。
pub fn[V] ComboboxState::add_selected_index(
  self : ComboboxState[V],
  index : IndexPath,
  cx : @ui.Context[ComboboxState[V]],
) -> Bool {
  let added = self.state.add_selected_index(index, cx.app())
  if added {
    self.state.sync_snapshot(cx.app())
    cx.notify()
  }
  added
}

///|
/// 从选中里去掉一个位置，返回是否去掉了。
pub fn[V] ComboboxState::remove_selected_index(
  self : ComboboxState[V],
  index : IndexPath,
  cx : @ui.Context[ComboboxState[V]],
) -> Bool {
  let removed = self.state.remove_selected_index(index)
  if removed {
    self.state.sync_snapshot(cx.app())
  }
  removed
}

///|
/// 清空选中，发出 `Change`。
pub fn[V] ComboboxState::clear_selection(
  self : ComboboxState[V],
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  self.state.selection.clear()
  self.state.sync_snapshot(cx.app())
  cx.emit(self.events, Change(self.selected_values()))
  cx.notify()
}

///|
/// 换掉数据（委托）。
pub fn[V] ComboboxState::set_items(
  self : ComboboxState[V],
  items : SearchableListDelegate[V],
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  let app = cx.app()
  self.state.list.read(app).delegate().delegate = items
  self.state.list.notify(app)
}

///|
/// 把焦点交给触发框。
pub fn[V] ComboboxState::focus(
  self : ComboboxState[V],
  window : @ui.Window,
) -> Unit {
  self.state.focus_handle.focus(window)
}

///|
/// 焦点：打开着就是列表（或搜索框），否则是触发框。
pub fn[V] ComboboxState::focus_handle(
  self : ComboboxState[V],
  app : @ui.App,
) -> @ui.FocusHandle {
  if self.state.open {
    self.state.list.read(app).focus_handle(app)
  } else {
    self.state.focus_handle
  }
}

///|
/// 搜索框当前的文字。
pub fn[V] ComboboxState::query(
  self : ComboboxState[V],
  app : @ui.App,
) -> String {
  self.state.list.read(app).query(app)
}

///|
/// 设置搜索框的文字并筛选。
pub fn[V] ComboboxState::set_query(
  self : ComboboxState[V],
  query : String,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  self.state.list.update(cx.app(), (list, list_cx) => {
    list.set_query(query, list_cx)
  })
}

///|
/// 处理一次点选：单选替换选中并关闭，多选切换。提交前调用委托的 `on_will_change`，
/// 关闭时调用它的 `on_confirm`。位置是当前（可能筛选过的）列表里的位置。
pub fn[V : Eq] ComboboxState::handle_item_select(
  self : ComboboxState[V],
  ix : IndexPath,
  window : @ui.Window,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  let app = cx.app()
  let adapter = self.state.list.read(app).delegate()
  guard (adapter.delegate.item)(ix) is Some(item) else { return }
  let changes = selection_changes(self.multiple, self.state.selection, ix, item)
  let selection = self.state.selection.copy()
  let before = selection.map(entry => entry.1.value)
  (adapter.delegate.on_will_change)(selection, changes)
  let after = selection.map(entry => entry.1.value)
  let changed = before != after
  let should_close = !self.multiple &&
    (changed || selection.any(entry => entry.1.value == item.value))
  self.state.selection = selection
  self.state.sync_snapshot(app)
  if changed {
    cx.emit(self.events, Change(self.selected_values()))
    cx.notify()
  }
  if should_close {
    (adapter.delegate.on_confirm)(self.state.selection.copy())
    cx.emit(self.events, Confirm(self.selected_values()))
    self.set_open(false, cx)
    self.focus(window)
  }
}

///|
/// 点触发框：打开或关闭。打开时把焦点交给列表（可搜索时是搜索框）；关闭时发出
/// `Confirm`，焦点回到触发框。
fn[V] ComboboxState::toggle_menu(
  self : ComboboxState[V],
  window : @ui.Window,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  let app = cx.app()
  // 触发框里的清除按钮、外层的点击处理不再收到这次点击
  window.stop_propagation()
  self.set_open(!self.state.open, cx)
  if self.state.open {
    self.state.list.read(app).focus_handle(app).focus(window)
  } else {
    cx.emit(self.events, Confirm(self.selected_values()))
    self.focus(window)
  }
  cx.notify()
}

///|
/// 点在弹出面板外面时关闭菜单。
///
/// 按在触发框上的不处理，让它传下去：吞掉的话触发框里的控件（清除按钮、标签的
/// 删除按钮）就收不到这次按下了；松开时 `toggle_menu` 会关闭菜单。
fn[V] ComboboxState::dismiss(
  self : ComboboxState[V],
  event : @ui.MouseDownEvent,
  window : @ui.Window,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  guard self.state.open else { return }
  if self.trigger_bounds is Some(bounds) &&
    bounds.contains(event.position.x, event.position.y) {
    return
  }
  window.stop_propagation()
  self.close_menu(window, cx)
}

///|
/// 焦点离开了触发框、列表和搜索框：关闭，不发 `Confirm`。焦点只是在它们之间移动
/// 时什么也不做。
fn[V] ComboboxState::on_blur(
  self : ComboboxState[V],
  window : @ui.Window,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  if self.state.has_focus(window, cx.app()) {
    return
  }
  self.set_open(false, cx)
  cx.notify()
}

///|
/// 打开或关闭菜单。关闭一个打开着的菜单时忘掉菜单的位置和行区域记下的高度。
fn[V] ComboboxState::set_open(
  self : ComboboxState[V],
  open : Bool,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  if self.state.open && !open {
    self.state.menu_side.reset()
    self.state.list.read(cx.app()).reset_held_items_height()
  }
  self.state.open = open
  cx.notify()
}

///|
/// 点清除按钮：清空选中，发出 `Change`。
fn[V] ComboboxState::clean(
  self : ComboboxState[V],
  window : @ui.Window,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  window.stop_propagation()
  self.clear_selection(cx)
}

///|
/// 触发框里默认显示的内容：没选时是占位文字，多选是标题用逗号连起来，单选是标题。
fn[V] ComboboxState::default_trigger_body(
  self : ComboboxState[V],
) -> @ui.AnyElement {
  if self.state.selection.is_empty() {
    return @ui.div()
      .text_color(Theme::global().colors.muted_foreground)
      .child(
        self.state.placeholder.unwrap_or(
          KitStrings::of(self.window).select_placeholder,
        ),
      )
      .into_any()
  }
  let text = if self.multiple {
    self.state.selection.map(entry => entry.1.title).join(", ")
  } else {
    match self.state.selection.get(0) {
      Some(entry) => entry.1.title
      None => ""
    }
  }
  @ui.div().w_full().overflow_hidden().truncate().child(text).into_any()
}

///|
/// 已选中项的文字：多选是标题用逗号连起来，单选是标题；没选时是 `None`。
fn[V] ComboboxState::value_text(self : ComboboxState[V]) -> String? {
  if self.state.selection.is_empty() {
    return None
  }
  if self.multiple {
    Some(self.state.selection.map(entry => entry.1.title).join(", "))
  } else {
    self.state.selection.get(0).map(entry => entry.1.title)
  }
}

///|
/// 读屏读出的名字：`a11y_label`，没设就取占位文字。
fn[V] ComboboxState::a11y_name(self : ComboboxState[V]) -> String? {
  match self.a11y_label {
    Some(_) as label => label
    None => self.state.placeholder
  }
}

///|
/// 关闭打开着的菜单：提交（发出 `Confirm`），焦点回到触发框。读屏的收起和点外面共用。
fn[V] ComboboxState::close_menu(
  self : ComboboxState[V],
  window : @ui.Window,
  cx : @ui.Context[ComboboxState[V]],
) -> Unit {
  guard self.state.open else { return }
  cx.emit(self.events, Confirm(self.selected_values()))
  self.set_open(false, cx)
  self.focus(window)
  cx.notify()
}

///|
impl[V] @ui.Render for ComboboxState[V] with fn render(self, window, cx) {
  let app = cx.app()
  let theme = Theme::global()
  let c = theme.colors
  let size = self.state.size
  let disabled = self.state.disabled
  let focused = self.state.focus_handle.is_focused(window)
  let show_clean = self.state.cleanable && !self.state.selection.is_empty()
  let allow_open = !disabled
  let outline_visible = self.state.open || (focused && !disabled)
  let (bg, fg) = select_colors(disabled)
  let searchable = self.searchable
  let highlight = self.state.highlight_matches
  let check_icon = self.check_icon
  let recording = window.accessibility_recording()
  self.state.list.update(app, (list, list_cx) => {
    list.set_searchable(searchable, list_cx)
    let adapter = list.delegate()
    adapter.size = size
    adapter.highlight_matches = highlight
    adapter.check_icon = check_icon
  })
  let has_custom_trigger = self.render_trigger is Some(_)
  let body : @ui.AnyElement = match self.render_trigger {
    Some(render_trigger) =>
      render_trigger(
        {
          selection: self.state.selection,
          placeholder: self.state.placeholder,
          open: self.state.open,
          disabled,
          size,
        },
        window,
        app,
      )
    None => self.default_trigger_body()
  }
  let trailing : @ui.AnyElement = if has_custom_trigger {
    @ui.div().into_any()
  } else if show_clean {
    let clear = Button::new("clean").icon(X).text().xsmall().tab_stop(false)
    if recording {
      clear.a11y_label(KitStrings::of(window).clear) |> ignore
    }
    if disabled {
      clear.disabled(true) |> ignore
    } else {
      clear.on_click(cx.handler((this, window, cx) => this.clean(window, cx)))
      |> ignore
    }
    @ui.component(clear)
  } else {
    match self.trigger_icon {
      Some(name) =>
        @icons.icon(name)
        .size(Size::XSmall.icon_size())
        .flex_none()
        .decorative()
        .text_color(c.muted_foreground)
        .into_any()
      None => @ui.component(Caret::new(size).text_color(c.muted_foreground))
    }
  }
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
    if disabled {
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
  if recording {
    trigger
    .a11y_role(ComboBox)
    .a11y_has_popup(Listbox)
    .a11y_expanded(self.state.open)
    |> ignore
    // 没选时没有值，占位文字当名字（没设名字的话）
    if self.value_text() is Some(text) {
      trigger.a11y_value(text) |> ignore
    }
    if self.a11y_name() is Some(name) {
      trigger.a11y_label(name) |> ignore
    }
    if disabled {
      trigger.a11y_disabled() |> ignore
    } else {
      trigger
      .a11y_on_expand(
        cx.handler((this, window, cx) => {
          if !this.state.open {
            this.toggle_menu(window, cx)
          }
        }),
      )
      .a11y_on_collapse(
        cx.handler((this, window, cx) => this.close_menu(window, cx)),
      )
      |> ignore
    }
  }
  let body_box = @ui.div()
    .flex_1()
    .min_w(0.0)
    .overflow_hidden()
    .whitespace_nowrap()
    .child(body)
  if recording && !has_custom_trigger {
    // 默认的触发框内容就是上面的值，读屏不再重复读；自定义内容（标签、删除按钮）要读
    body_box.a11y_exclude() |> ignore
  }
  trigger.child(
    h_flex()
    .flex_row_dir(app)
    .id("inner")
    .w_full()
    .min_w(0.0)
    .overflow_hidden()
    .whitespace_nowrap()
    .justify_between()
    .gap(4.0)
    .child(body_box)
    .child(trailing),
  )
  |> ignore
  // 记下触发框的范围：画布叠在上面，没有命中区域，不挡点击
  trigger.child(
    @ui.div()
    .absolute()
    .top(0.0)
    .left(0.0)
    .size_full()
    .flex()
    .child(
      @ui.canvas((bounds, _) => self.trigger_bounds = Some(bounds)).flex_1(),
    ),
  )
  |> ignore
  if self.state.open {
    let surface = dropdown_surface(v_flex().occlude())
    if self.state.menu_width is Some(width) {
      surface.w(width) |> ignore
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
    surface.child(list) |> ignore
    if self.footer is Some(footer) {
      surface.child(
        @ui.div()
        .border_t(1.0)
        .border_color(c.border)
        .p(4.0)
        .child(footer(window, app)),
      )
      |> ignore
    }
    surface.on_mouse_down_out(
      cx.listener((this, event : @ui.MouseDownEvent, window, cx) => {
        this.dismiss(event, window, cx)
      }),
    )
    |> ignore
    trigger.child(
      @ui.deferred(
        menu_popup(
          self.state.menu_side,
          "combobox-popup",
          surface,
          match_width=self.state.menu_width is None,
        ).popup_window(
          on_dismiss=cx.handler((this, window, cx) => {
            if this.state.open {
              this.close_menu(window, cx)
            }
          }),
        ),
      ).with_priority(200),
    )
    |> ignore
  }
  trigger.into_any()
}

///|
priv struct ComboboxOptions {
  mut size : Size
  mut cleanable : Bool
  mut placeholder : String?
  mut search_placeholder : String?
  mut highlight_matches : Bool
  mut menu_width : Float?
  mut menu_max_h : Float?
  mut disabled : Bool
  mut appearance : Bool
  mut focus_ring : Bool
  mut trigger_icon : @icons.IconName?
  mut check_icon : @icons.IconName?
  mut refine : ((@ui.Div) -> @ui.Div)?
  mut a11y_label : String?
}

///|
/// 组合框元素：把 `ComboboxState` 画出来。
pub struct Combobox[V] {
  priv state : @ui.Entity[ComboboxState[V]]
  priv id : String
  priv options : ComboboxOptions
  priv mut render_trigger : ((ComboboxTriggerContext[V], @ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut footer : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv mut empty : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
}

///|
pub fn[V] Combobox::new(state : @ui.Entity[ComboboxState[V]]) -> Combobox[V] {
  {
    state,
    id: "multi-combo-box-\{state.id()}",
    options: {
      size: Medium,
      cleanable: false,
      placeholder: None,
      search_placeholder: None,
      highlight_matches: false,
      menu_width: None,
      menu_max_h: None,
      disabled: false,
      appearance: true,
      focus_ring: true,
      trigger_icon: None,
      check_icon: None,
      refine: None,
      a11y_label: None,
    },
    render_trigger: None,
    footer: None,
    empty: None,
  }
}

///|
/// 下拉菜单的宽度，默认和触发框一样宽。
pub fn[V] Combobox::menu_width(
  self : Combobox[V],
  width : Float,
) -> Combobox[V] {
  self.options.menu_width = Some(width)
  self
}

///|
/// 下拉菜单的最大高度，默认 20 rem。
pub fn[V] Combobox::menu_max_h(
  self : Combobox[V],
  height : Float,
) -> Combobox[V] {
  self.options.menu_max_h = Some(height)
  self
}

///|
/// 没有选中项时显示的占位文字。
pub fn[V] Combobox::placeholder(
  self : Combobox[V],
  placeholder : String,
) -> Combobox[V] {
  self.options.placeholder = Some(placeholder)
  self
}

///|
/// 换掉触发框右边默认的箭头图标。
pub fn[V] Combobox::icon(
  self : Combobox[V],
  icon : @icons.IconName,
) -> Combobox[V] {
  self.options.trigger_icon = Some(icon)
  self
}

///|
/// 换掉选中项右边默认的对勾图标。
pub fn[V] Combobox::check_icon(
  self : Combobox[V],
  icon : @icons.IconName,
) -> Combobox[V] {
  self.options.check_icon = Some(icon)
  self
}

///|
/// 把每一行里匹配搜索词的部分高亮，默认不高亮。
pub fn[V] Combobox::highlight_matches(
  self : Combobox[V],
  highlight : Bool,
) -> Combobox[V] {
  self.options.highlight_matches = highlight
  self
}

///|
/// 搜索框的提示文字。
pub fn[V] Combobox::search_placeholder(
  self : Combobox[V],
  placeholder : String,
) -> Combobox[V] {
  self.options.search_placeholder = Some(placeholder)
  self
}

///|
/// 至少选中一项时显示清除按钮。
pub fn[V] Combobox::cleanable(
  self : Combobox[V],
  cleanable : Bool,
) -> Combobox[V] {
  self.options.cleanable = cleanable
  self
}

///|
pub fn[V] Combobox::disabled(
  self : Combobox[V],
  disabled : Bool,
) -> Combobox[V] {
  self.options.disabled = disabled
  self
}

///|
/// 读屏读出的名字。触发框里的文字是当前值，不是名字：没设时取占位文字，都没有
/// 读屏只能念“组合框”。
pub fn[V] Combobox::a11y_label(
  self : Combobox[V],
  label : String,
) -> Combobox[V] {
  self.options.a11y_label = Some(label)
  self
}

///|
/// 没有行时显示的元素，代替默认的收件箱图标。
pub fn[V] Combobox::empty(
  self : Combobox[V],
  builder : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> Combobox[V] {
  self.empty = Some(builder)
  self
}

///|
/// 触发框是否有边框和底色，默认有。
pub fn[V] Combobox::appearance(
  self : Combobox[V],
  appearance : Bool,
) -> Combobox[V] {
  self.options.appearance = appearance
  self
}

///|
/// 整个换掉触发框里的内容（右边的箭头、清除按钮也一起去掉）。
pub fn[V] Combobox::render_trigger(
  self : Combobox[V],
  f : (ComboboxTriggerContext[V], @ui.Window, @ui.App) -> @ui.AnyElement,
) -> Combobox[V] {
  self.render_trigger = Some(f)
  self
}

///|
/// 在下拉菜单底部的分隔线下面画一个元素。
pub fn[V] Combobox::footer(
  self : Combobox[V],
  f : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> Combobox[V] {
  self.footer = Some(f)
  self
}

///|
/// 键盘聚焦时是否画焦点环，默认画。
pub fn[V] Combobox::focus_ring(
  self : Combobox[V],
  enabled : Bool,
) -> Combobox[V] {
  self.options.focus_ring = enabled
  self
}

///|
pub fn[V] Combobox::with_size(self : Combobox[V], size : Size) -> Combobox[V] {
  self.options.size = size
  self
}

///|
pub fn[V] Combobox::xsmall(self : Combobox[V]) -> Combobox[V] {
  self.with_size(XSmall)
}

///|
pub fn[V] Combobox::small(self : Combobox[V]) -> Combobox[V] {
  self.with_size(Small)
}

///|
pub fn[V] Combobox::large(self : Combobox[V]) -> Combobox[V] {
  self.with_size(Large)
}

///|
/// 触发框的宽度。
pub fn[V] Combobox::w(self : Combobox[V], width : Float) -> Combobox[V] {
  self.refine(div => div.w(width))
}

///|
/// 在触发框自己的样式之后再追加样式。
pub fn[V] Combobox::refine(
  self : Combobox[V],
  f : (@ui.Div) -> @ui.Div,
) -> Combobox[V] {
  self.options.refine = Some(f)
  self
}

///|
pub impl[V] @ui.IntoElement for Combobox[V] with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl[V] @ui.RenderOnce for Combobox[V] with fn render(self, _window, app) {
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
    this.state.disabled = disabled
    this.a11y_label = options.a11y_label
    this.state.appearance = options.appearance
    this.focus_ring_enabled = options.focus_ring
    this.trigger_icon = options.trigger_icon
    this.check_icon = options.check_icon
    this.refine = options.refine
    this.render_trigger = self.render_trigger
    this.footer = self.footer
    if self.empty is Some(empty) {
      this.state.empty = Some(empty)
    }
  })
  let combo = self.state.read(app)
  let open = combo.state.open
  let open_state = self.state
  ComboboxRoot::new(self.id)
  .open(open)
  .disabled(disabled)
  .focus_handle(combo.state.focus_handle)
  .content_focus_handle(combo.state.list.read(app).focus_handle(app))
  .on_open_change((open, _, app) => {
    open_state.update(app, (state, cx) => state.set_open(open, cx))
  })
  // 这个组合框在菜单关闭时提交待定的选中，所以监听的是“关闭”，不是确认。列表的
  // 取消回调（Esc 先交给列表）可能已经确认并关了，那样就不再发
  .on_dismiss((_, app) => {
    open_state.update(app, (state, cx) => {
      if state.state.open {
        cx.emit(state.events, Confirm(state.selected_values()))
      }
    })
  })
  // 只占满宽度：高度由触发框定。百分比高度在父元素高度不定时不可靠
  .refine(div => div.w_full())
  .child(self.state)
  |> @ui.IntoElement::into_any
}
