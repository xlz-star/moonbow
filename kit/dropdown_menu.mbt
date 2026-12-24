// 下拉菜单，移植自 gpui-kit 的 `menu/dropdown_menu.rs`（Apache-2.0）：点触发元素
// （一般是按钮）打开一个弹出菜单；触发元素获得焦点时按回车或空格也能打开。
// 选了某项、点外面、按 Esc 都会关闭，关闭后焦点回到触发元素。每次打开都重新
// 构造菜单，菜单项可以随状态变化。
//
// 根是块级元素（和 gpui-kit 相同）：放在纵向容器里时占满一行，按钮也跟着占满；
// 要按钮按内容定宽，把它放进 `flex_row()` 的容器里。
//
// 和 gpui-kit 的差异：触发元素不是任意元素，而是 `Button`（`Button::dropdown_menu`），
// 或者用 `DropdownMenu::new` 自己画（拿到“是否打开”）。

///|
priv struct DropdownState {
  mut open : Bool
  mut menu : @ui.Entity[PopupMenu]?
  /// 已经关闭、等着释放的菜单
  stale : Array[@ui.Entity[PopupMenu]]
}

///|
let dropdown_states : @ui.KeyedState[DropdownState] = @ui.KeyedState::new()

///|
/// 菜单和触发元素之间的距离（0.25rem）。
let dropdown_offset : Float = 4.0

///|
/// 下拉菜单：触发元素加上它打开的菜单。
pub struct DropdownMenu {
  priv id : String
  priv mut anchor : @ui.Anchor
  priv trigger : (Bool) -> @ui.AnyElement
  priv builder : MenuBuilder
  priv mut on_open_change : ((Bool, @ui.Window, @ui.App) -> Unit)?
  priv mut disabled : Bool
  /// 当成单选下拉框用时，读屏里给它命名的元素和当前值，见 `DropdownMenu::choice`
  priv mut choice : (String, String)?
}

///|
/// 新建下拉菜单。`trigger` 收到菜单当前是否打开，画出触发元素（不要给它设点击
/// 回调：点击和键盘按下都由下拉菜单处理）。`id` 在同一个父元素下要唯一，打开状态
/// 按它保存。
pub fn DropdownMenu::new(
  id : String,
  trigger : (Bool) -> @ui.AnyElement,
  builder : MenuBuilder,
) -> DropdownMenu {
  {
    id,
    anchor: TopLeft,
    trigger,
    builder,
    on_open_change: None,
    disabled: false,
    choice: None,
  }
}

///|
/// 给按钮加下拉菜单：菜单在按钮下方左对齐；打开时按钮画成选中的样子。
pub fn Button::dropdown_menu(
  self : Button,
  builder : MenuBuilder,
) -> DropdownMenu {
  self.dropdown_menu_with_anchor(TopLeft, builder)
}

///|
/// 同 `dropdown_menu`，指定菜单的哪个角贴在按钮上：`TopLeft` 在下方左对齐，
/// `TopRight` 在下方右对齐，`BottomLeft`、`BottomRight` 在上方。
pub fn Button::dropdown_menu_with_anchor(
  self : Button,
  anchor : @ui.Anchor,
  builder : MenuBuilder,
) -> DropdownMenu {
  let selected = self.selected
  // 禁用、加载中的按钮不能打开菜单
  let disabled = self.disabled || self.loading
  self.has_popup = Some(Menu)
  DropdownMenu::new(
    self.id,
    open => @ui.IntoElement::into_any(self.selected(selected || open)),
    builder,
  )
  .anchor(anchor)
  .disabled(disabled)
}

///|
/// 菜单的哪个角贴在触发元素上，默认左上角（菜单在下方左对齐）。
pub fn DropdownMenu::anchor(
  self : DropdownMenu,
  anchor : @ui.Anchor,
) -> DropdownMenu {
  self.anchor = anchor
  self
}

///|
/// 禁用：点击、回车、空格都打不开菜单。
pub fn DropdownMenu::disabled(
  self : DropdownMenu,
  disabled : Bool,
) -> DropdownMenu {
  self.disabled = disabled
  self
}

///|
/// 菜单打开、关闭时调用，参数是新的状态。
pub fn DropdownMenu::on_open_change(
  self : DropdownMenu,
  callback : (Bool, @ui.Window, @ui.App) -> Unit,
) -> DropdownMenu {
  self.on_open_change = Some(callback)
  self
}

///|
/// 菜单用来从几个值里选一个：读屏里是当前值为 `value` 的下拉框，不是按钮。名字取编号为
/// `labelled_by` 的元素的文字。
fn DropdownMenu::choice(
  self : DropdownMenu,
  labelled_by : String,
  value : String,
) -> DropdownMenu {
  self.choice = Some((labelled_by, value))
  self
}

///|
pub impl @ui.IntoElement for DropdownMenu with fn into_any(self) {
  @ui.component(self)
}

///|
/// 打开菜单：构造菜单，焦点交给它，关闭时把状态改回来。
fn DropdownMenu::open_menu(
  self : DropdownMenu,
  state : DropdownState,
  trigger_focus : @ui.FocusHandle,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  let menu = PopupMenu::build(window, app, self.builder)
  let previous = window.focused_id()
  let on_open_change = self.on_open_change
  menu.update(app, (view, cx) => {
    view.set_trigger_focus(Some(trigger_focus), cx)
    view.set_previous_focus(previous, cx)
    view.dismiss_listeners.push((window, app) => {
      // 菜单关闭时重新构造：下次打开才能反映最新的状态
      if state.menu is Some(open) && open.id() == menu.id() {
        state.open = false
        state.menu = None
        state.stale.push(menu)
        if on_open_change is Some(callback) {
          callback(false, window, app)
        }
      }
      window.refresh()
    })
  })
  if state.menu is Some(old) {
    state.stale.push(old)
  }
  state.open = true
  state.menu = Some(menu)
  menu.read(app).focus_handle.focus(window)
  if on_open_change is Some(callback) {
    callback(true, window, app)
  }
  window.refresh()
}

///|
pub impl @ui.RenderOnce for DropdownMenu with fn render(self, window, app) {
  let state = window.use_keyed_state(dropdown_states, self.id + "#dropdown", () => {
    open: false,
    menu: None,
    stale: [],
  })
  for menu in state.stale {
    release_menu(menu, app)
  }
  state.stale.clear()
  // 注册在触发元素分发节点上、从不获得焦点的句柄，快捷键提示按它解析
  let trigger_focus = window.use_focus_handle(self.id + "#trigger")
  let open = state.open
  // 按下时切换，而且只在状态还是画这一帧时的样子才切：点触发元素关闭菜单时，
  // 菜单自己的“点外面”处理先（捕获阶段）把它关了，这里就不会又把它打开
  let toggle = (window : @ui.Window, app : @ui.App) => {
    if state.open != open {
      return
    }
    if !open {
      self.open_menu(state, trigger_focus, window, app)
    } else if state.menu is Some(menu) {
      menu.update(app, (view, cx) => view.dismiss(window, cx))
    }
  }
  let root = @ui.div().id("dropdown-menu:" + self.id)
  if !self.disabled {
    root
    .on_mouse_down(Left, (_, window, app) => {
      window.stop_propagation()
      toggle(window, app)
    })
    // 触发元素获得焦点时按回车、空格
    .on_action(press, toggle)
    |> ignore
  }
  if window.accessibility_recording() {
    // 触发元素合成一个“有弹出菜单的按钮”：名字取里面的文字，点击、展开、收起都切换菜单
    root
    .a11y_role(Button)
    .a11y_merge_descendants()
    .a11y_has_popup(Menu)
    .a11y_expanded(open)
    |> ignore
    if self.choice is Some((label, value)) {
      root.a11y_role(ComboBox).a11y_labelled_by([label]).a11y_value(value)
      |> ignore
    }
    if self.disabled {
      root.a11y_disabled() |> ignore
    } else {
      root
      .a11y_on_action(Click, (_, window, app) => toggle(window, app))
      .a11y_on_expand((window, app) => if !open { toggle(window, app) })
      .a11y_on_collapse((window, app) => if open { toggle(window, app) })
      |> ignore
    }
  }
  root.child((self.trigger)(open)) |> ignore
  root.child(@ui.div().absolute().w(0.0).h(0.0).track_focus(trigger_focus))
  |> ignore
  if open && state.menu is Some(menu) {
    root.child(
      @ui.deferred(
        @ui.Positioner::anchored(
          @ui.logical_anchor(self.anchor, @ui.LayoutDirection::global(app)),
        )
        .offset(dropdown_offset)
        .margin(8.0)
        .popup_window(on_dismiss=dismiss_menu(menu))
        .child(menu),
      ).with_priority(menu_layer_priority),
    )
    |> ignore
  }
  root.into_any()
}
