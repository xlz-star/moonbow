// 右键菜单，移植自 gpui-kit 的 `menu/context_menu.rs`（Apache-2.0）：在元素上点
// 鼠标右键，菜单就在鼠标位置打开；焦点在元素里面时按 Shift+F10，菜单在元素的
// 左下角打开。关闭菜单时焦点回到打开前的位置。
//
// 和 gpui-kit 的差异：
//
// - 菜单靠近窗口边缘时，gpui-kit 把菜单平移进窗口（压在鼠标上），这里默认换到
//   鼠标的另一边（和 macOS 的右键菜单一样），要平移用 `ContextMenu::fit(Snap)`；
// - 鸿蒙宿主将触屏长按映射为右键，其他平台由各自的宿主决定；
// - 构造菜单的函数返回空菜单时，这次点击交给外层的右键菜单（gpui-kit 在构造的
//   那一帧才发现菜单是空的，同样交给外层）；
// - 打开时收起提示气泡（`hide_tooltip`），和 gpui-kit 一样。

///|
/// 打开右键菜单：焦点在元素里面时按 Shift+F10（Windows、Linux 打开右键菜单的
/// 键盘方式，macOS 的辅助功能键盘导航里也是它）。
pub let show_context_menu : @ui.Action = @ui.action("menu::ShowContextMenu")

///|
priv struct ContextMenuState {
  mut open : Bool
  mut position : @ui.Point
  mut menu : @ui.Entity[PopupMenu]?
  /// 触发元素上一次预绘制时的范围，键盘打开时菜单放在它的左下角
  mut bounds : @scene.Bounds?
  /// 已经关闭、等着释放的菜单
  stale : Array[@ui.Entity[PopupMenu]]
}

///|
let context_menu_states : @ui.KeyedState[ContextMenuState] = @ui.KeyedState::new()

///|
/// 给元素加一个右键菜单。`id` 在同一个父元素下要唯一，打开状态按它保存。
pub struct ContextMenu {
  priv id : String
  priv element : @ui.Div
  priv mut builder : MenuBuilder?
  priv mut anchor : @ui.Anchor
  priv mut occlude : Bool
  priv mut fit : @ui.FitMode
  priv mut handle : ContextMenuHandle?
}

///|
/// 右键菜单的外部句柄：让右键菜单所在的元素之外的代码也能打开它，比如列表里选中
/// 某一行后，按键盘的菜单键打开这一行的右键菜单。用 `ContextMenu::handle` 交给
/// 右键菜单，它每次画的时候更新。
pub struct ContextMenuHandle {
  priv mut opener : ((@ui.Window, @ui.App) -> Bool)?
}

///|
pub fn ContextMenuHandle::new() -> ContextMenuHandle {
  { opener: None, }
}

///|
/// 在触发元素的左下角往上一像素的地方（和 Shift+F10 一样）打开菜单。右键菜单
/// 还没画出来，或者构造出来的菜单是空的时返回假。
pub fn ContextMenuHandle::open(
  self : ContextMenuHandle,
  window : @ui.Window,
  app : @ui.App,
) -> Bool {
  match self.opener {
    Some(opener) => opener(window, app)
    None => false
  }
}

///|
pub fn ContextMenu::new(id : String, element : @ui.Div) -> ContextMenu {
  {
    id,
    element,
    builder: None,
    anchor: TopLeft,
    occlude: false,
    fit: SwitchAnchor,
    handle: None,
  }
}

///|
/// 交出外部句柄，见 `ContextMenuHandle`。
pub fn ContextMenu::handle(
  self : ContextMenu,
  handle : ContextMenuHandle,
) -> ContextMenu {
  self.handle = Some(handle)
  self
}

///|
/// 给 `element` 加右键菜单，菜单的内容由 `f` 构造（每次打开都重新构造）。
pub fn context_menu(
  element : @ui.Div,
  id : String,
  f : MenuBuilder,
) -> ContextMenu {
  ContextMenu::new(id, element).menu(f)
}

///|
/// 菜单的构造函数。
pub fn ContextMenu::menu(
  self : ContextMenu,
  builder : MenuBuilder,
) -> ContextMenu {
  self.builder = Some(builder)
  self
}

///|
/// 菜单的哪个角贴在鼠标位置，默认左上角（菜单在鼠标右下方）。
pub fn ContextMenu::anchor(
  self : ContextMenu,
  anchor : @ui.Anchor,
) -> ContextMenu {
  self.anchor = anchor
  self
}

///|
/// 点菜单外面时，这次点击是否只用来关闭菜单、不再传给下面的界面，默认不挡。
pub fn ContextMenu::occlude(self : ContextMenu, occlude : Bool) -> ContextMenu {
  self.occlude = occlude
  self
}

///|
/// 菜单放不进窗口时怎么办：`SwitchAnchor`（默认）换到鼠标的另一边，`Snap` 平移
/// 进窗口。
pub fn ContextMenu::fit(self : ContextMenu, fit : @ui.FitMode) -> ContextMenu {
  self.fit = fit
  self
}

///|
/// 菜单放在弹层窗口里、窗口失去激活时关掉它。
fn dismiss_menu(menu : @ui.Entity[PopupMenu]) -> (@ui.Window, @ui.App) -> Unit {
  (window, app) => menu.update(app, (view, cx) => view.dismiss(window, cx))
}

///|
/// 释放菜单实体和它的子菜单。
fn release_menu(menu : @ui.Entity[PopupMenu], app : @ui.App) -> Unit {
  let submenus = []
  for item in menu.read(app).menu_items {
    if item.kind is Submenu(_, submenu) {
      submenus.push(submenu)
    }
  }
  for submenu in submenus {
    release_menu(submenu, app)
  }
  app.release(menu)
}

///|
/// 在 `position` 打开菜单。构造出来的菜单是空的就什么也不做，返回假。
fn context_menu_open(
  state : ContextMenuState,
  builder : MenuBuilder,
  trigger_focus : @ui.FocusHandle,
  position : @ui.Point,
  window : @ui.Window,
  app : @ui.App,
) -> Bool {
  // 触发元素上的提示只在按下左键时才收起，右键打开菜单时要自己收掉
  hide_tooltip(window)
  let menu = PopupMenu::build(window, app, builder)
  // 空菜单不会画出来，也就没有东西来关闭它、把焦点还回去：不要，也不要拿走焦点
  if menu.read(app).is_empty() {
    release_menu(menu, app)
    return false
  }
  let previous = window.focused_id()
  menu.update(app, (view, cx) => {
    view.set_trigger_focus(Some(trigger_focus), cx)
    view.set_previous_focus(previous, cx)
    view.dismiss_listeners.push((window, _) => {
      if state.menu is Some(open) && open.id() == menu.id() {
        state.open = false
        state.menu = None
        state.stale.push(menu)
      }
      window.refresh()
    })
  })
  if state.menu is Some(old) {
    state.stale.push(old)
  }
  state.position = position
  state.open = true
  state.menu = Some(menu)
  // 在菜单画出第一帧之前就把焦点交给它
  menu.read(app).focus_handle.focus(window)
  window.refresh()
  true
}

///|
/// 从键盘打开：菜单放在触发元素的左下角往上一像素的地方（在元素里面）。触发
/// 元素还没画过、或者菜单是空的时返回假。
fn context_menu_open_from_keyboard(
  state : ContextMenuState,
  builder : MenuBuilder,
  trigger_focus : @ui.FocusHandle,
  window : @ui.Window,
  app : @ui.App,
) -> Bool {
  guard state.bounds is Some(bounds) else { return false }
  let at : @ui.Point = {
    x: bounds.x,
    y: (bounds.bottom() - 1.0).max(bounds.y),
  }
  context_menu_open(state, builder, trigger_focus, at, window, app)
}

///|
pub impl @ui.IntoElement for ContextMenu with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for ContextMenu with fn render(self, window, app) {
  let state = window.use_keyed_state(
    context_menu_states,
    self.id + "#context-menu",
    () => {
      open: false,
      position: { x: 0.0, y: 0.0, },
      menu: None,
      bounds: None,
      stale: [],
    },
  )
  for menu in state.stale {
    release_menu(menu, app)
  }
  state.stale.clear()
  // 注册在触发元素分发节点上、从不获得焦点的句柄：菜单按它所在的按键上下文
  // 解析快捷键提示（菜单第一次画出来时自己还不在上一次画出来的元素树里）
  let trigger_focus = window.use_focus_handle(self.id + "#trigger")
  let element = self.element
  if self.builder is Some(builder) {
    element
    .on_mouse_down(Right, (event, window, app) => {
      // 最内层的触发元素先收到；它的菜单是空的就让给外层的
      if context_menu_open(
          state,
          builder,
          trigger_focus,
          event.position,
          window,
          app,
        ) {
        window.stop_propagation()
      }
    })
    .on_action(show_context_menu, (window, app) => {
      context_menu_open_from_keyboard(
        state, builder, trigger_focus, window, app,
      )
      |> ignore
    })
    |> ignore
    if self.handle is Some(handle) {
      handle.opener = Some((window, app) => {
        context_menu_open_from_keyboard(
          state, builder, trigger_focus, window, app,
        )
      })
    }
  }
  if window.accessibility_recording() && self.builder is Some(builder) {
    // 读屏的“显示菜单”动作（macOS 的 AXShowMenu、长按）和 Shift+F10 一样从元素左下角打开
    element
    .a11y_has_popup(Menu)
    .a11y_on_action(ShowContextMenu, (_, window, app) => {
      context_menu_open_from_keyboard(
        state, builder, trigger_focus, window, app,
      )
      |> ignore
    })
    |> ignore
  }
  element.child(MenuProbe::new(bounds => state.bounds = Some(bounds))) |> ignore
  element.child(@ui.div().absolute().w(0.0).h(0.0).track_focus(trigger_focus))
  |> ignore
  if state.open && state.menu is Some(menu) {
    // 打开期间滚轮不穿过菜单去滚下面的界面；`occlude` 时点击也不穿过
    let (width, height) = window.viewport_size()
    // 挡板铺满整个窗口，系统栏后面也要挡住
    let covered = window.insets().effective()
    let backdrop = @ui.div()
      .w(width)
      .h(height)
      .on_scroll_wheel((_, window, _) => window.stop_propagation())
    if self.occlude {
      backdrop.occlude() |> ignore
    }
    element.child(
      @ui.deferred(
        @ui.Positioner::corner(TopLeft, { x: 0.0, y: 0.0, })
        .margin_edges({
          top: -covered.top,
          right: -covered.right,
          bottom: -covered.bottom,
          left: -covered.left,
        })
        .child(backdrop),
      ).with_priority(menu_layer_priority),
    )
    |> ignore
    element.child(
      @ui.deferred(
        // 在鼠标位置，菜单往终点边展开：从右往左时锚角左右对调
        @ui.Positioner::corner(
          @ui.logical_anchor(self.anchor, @ui.LayoutDirection::global(app)),
          state.position,
        )
        .fit(self.fit)
        .margin(8.0)
        .popup_window(on_dismiss=dismiss_menu(menu))
        .child(menu),
      ).with_priority(menu_layer_priority),
    )
    |> ignore
  }
  element.into_any()
}
