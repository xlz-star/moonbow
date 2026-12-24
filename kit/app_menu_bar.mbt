// 窗口里的菜单栏，移植自 gpui-kit 的 `menu/app_menu_bar.rs`（Apache-2.0）：一排
// 菜单名，点哪个就在下面打开它的菜单；打开着菜单时，鼠标移到别的菜单名上、
// 或者在顶层菜单里按左右键，就换成那个菜单；Esc 或选中某项后关闭，焦点回到
// 打开前的位置，选中某项的动作也从那里发出。
//
// gpui-kit 的菜单栏读应用注册的菜单（`OwnedMenu`），这里的框架没有应用菜单，
// 由调用方把菜单描述交给 `AppMenuBar::new`。菜单栏窄得放不下所有菜单名时可以
// 横向滚动：横向的滚动和普通滚轮的竖向滚动都能拨它（`ScrollableMask::vertical_wheel`），
// 不画滚动条。

///|
let app_menu_bar_context : String = "AppMenuBar"

///|
/// 应用菜单里的一项。
pub(all) enum OwnedMenuItem {
  /// 动作项：选中时发出 `action`
  Action(
    name~ : String,
    action~ : @ui.Action,
    checked~ : Bool,
    disabled~ : Bool,
  )
  Separator
  /// 子菜单
  Submenu(OwnedMenu)
}

///|
/// 应用菜单：菜单栏上的一个菜单。
pub(all) struct OwnedMenu {
  name : String
  items : Array[OwnedMenuItem]
}

///|
/// 动作项。
pub fn OwnedMenuItem::action(
  name : String,
  action : @ui.Action,
  checked~ : Bool = false,
  disabled~ : Bool = false,
) -> OwnedMenuItem {
  Action(name~, action~, checked~, disabled~)
}

///|
/// 菜单栏。是一个实体，用 `AppMenuBar::new` 建。
pub struct AppMenuBar {
  priv mut menus : Array[@ui.Entity[AppMenu]]
  priv mut selected_index : Int32?
  /// 打开第一个菜单时的焦点：在菜单之间切换时不变，关闭时还给它，菜单项的动作
  /// 也从它发出
  priv mut action_context : @ui.FocusHandle?
  /// 鼠标按下菜单名之前的焦点：按下的同时按钮自己会拿到焦点，菜单项的动作要从
  /// 之前的焦点（编辑区之类）发出，才到得了那里的处理函数
  priv mut focus_before_press : @ui.FocusHandle?
  /// 横向滚动位置：菜单栏窄得放不下所有菜单名时用
  priv scroll : @ui.ScrollHandle
  /// 换掉的菜单：不在换的当场释放（可能正在它的更新里），下次画的时候再释放
  priv stale : Array[@ui.Entity[AppMenu]]
}

///|
/// 菜单栏上的一个菜单：菜单名按钮，打开时在它下面画菜单。
priv struct AppMenu {
  menu_bar : @ui.Entity[AppMenuBar]
  ix : Int32
  name : String
  menu : OwnedMenu
  mut popup_menu : @ui.Entity[PopupMenu]?
  /// 已经关闭、等着释放的弹出菜单
  stale : Array[@ui.Entity[PopupMenu]]
  /// 菜单名上一次预绘制时的范围
  mut bounds : @scene.Bounds
}

///|
/// 新建菜单栏，一个菜单一个按钮，从左到右。
pub fn AppMenuBar::new(
  app : @ui.App,
  menus : Array[OwnedMenu],
) -> @ui.Entity[AppMenuBar] {
  app.new_entity(cx => {
    let bar : AppMenuBar = {
      menus: [],
      selected_index: None,
      action_context: None,
      focus_before_press: None,
      scroll: @ui.ScrollHandle::new(),
      stale: [],
    }
    bar.load(menus, cx)
    bar
  })
}

///|
/// 换一套菜单。
pub fn AppMenuBar::reload(
  self : AppMenuBar,
  menus : Array[OwnedMenu],
  cx : @ui.Context[AppMenuBar],
) -> Unit {
  self.stale.append(self.menus)
  self.load(menus, cx)
  cx.notify()
}

///|
fn AppMenuBar::load(
  self : AppMenuBar,
  menus : Array[OwnedMenu],
  cx : @ui.Context[AppMenuBar],
) -> Unit {
  let menu_bar = cx.entity()
  self.menus = menus.mapi((ix, menu) => {
    AppMenu::new(ix, menu, menu_bar, cx.app())
  })
  self.selected_index = None
  self.action_context = None
  self.focus_before_press = None
}

///|
/// 当前打开的是第几个菜单。
pub fn AppMenuBar::selected_index(self : AppMenuBar) -> Int32? {
  self.selected_index
}

///|
/// 当前打开着的菜单的实体。
pub fn AppMenuBar::open_menu(
  self : AppMenuBar,
  app : @ui.App,
) -> @ui.Entity[PopupMenu]? {
  guard self.selected_index is Some(ix) && ix < self.menus.length() else {
    return None
  }
  self.menus[ix].read(app).popup_menu
}

///|
fn AppMenuBar::move_left(
  self : AppMenuBar,
  window : @ui.Window,
  cx : @ui.Context[AppMenuBar],
) -> Unit {
  guard self.selected_index is Some(selected) else { return }
  let next = if selected == 0 {
    (self.menus.length() - 1).max(0)
  } else {
    selected - 1
  }
  self.set_selected_index(Some(next), window, cx)
}

///|
fn AppMenuBar::move_right(
  self : AppMenuBar,
  window : @ui.Window,
  cx : @ui.Context[AppMenuBar],
) -> Unit {
  guard self.selected_index is Some(selected) else { return }
  let next = if selected + 1 >= self.menus.length() { 0 } else { selected + 1 }
  self.set_selected_index(Some(next), window, cx)
}

///|
fn AppMenuBar::on_cancel(
  self : AppMenuBar,
  window : @ui.Window,
  cx : @ui.Context[AppMenuBar],
) -> Unit {
  self.set_selected_index(None, window, cx)
}

///|
/// 换打开的菜单。从没有到有时记下焦点（鼠标按下的话，是按下之前的）；关闭时
/// 把焦点还给它。
fn AppMenuBar::set_selected_index(
  self : AppMenuBar,
  ix : Int32?,
  window : @ui.Window,
  cx : @ui.Context[AppMenuBar],
) -> Unit {
  if self.selected_index is None && ix is Some(_) {
    self.action_context = match self.focus_before_press {
      Some(handle) => Some(handle)
      // 键盘打开：当前焦点就是菜单名按钮
      None => window.focused_handle()
    }
  } else if ix is None {
    if self.action_context is Some(handle) {
      handle.focus(window)
    }
    self.action_context = None
  }
  self.focus_before_press = None
  self.selected_index = ix
  cx.notify()
}

///|
/// 第 `ix` 个菜单名上一次画出来的范围，还没画过时宽高为 0。
pub fn AppMenuBar::menu_bounds(
  self : AppMenuBar,
  app : @ui.App,
  ix : Int32,
) -> @scene.Bounds {
  if ix >= 0 && ix < self.menus.length() {
    self.menus[ix].read(app).bounds
  } else {
    zero_bounds()
  }
}

///|
pub impl @ui.Render for AppMenuBar with fn render(self, window, cx) {
  for menu in self.stale {
    menu.read(cx.app()).release(cx.app())
    cx.app().release(menu)
  }
  self.stale.clear()
  let bar = h_flex()
    .id("app-menu-bar")
    .key_context(app_menu_bar_context)
    .on_action(
      select_left,
      cx.handler((this, window, cx) => this.move_left(window, cx)),
    )
    .on_action(
      select_right,
      cx.handler((this, window, cx) => this.move_right(window, cx)),
    )
    .on_action(
      cancel,
      cx.handler((this, window, cx) => this.on_cancel(window, cx)),
    )
    .size_full()
    .gap_x(4.0)
    .overflow_x_scroll(self.scroll)
    .hide_scrollbars()
    .children(self.menus)
  if window.accessibility_recording() {
    bar.a11y_role(MenuBar) |> ignore
  }
  @ui.div()
  .size_full()
  .child(bar)
  .child(ScrollableMask::vertical_wheel(self.scroll))
  .into_any()
}

///|
/// 鼠标按下菜单名之前量焦点的探针：在捕获阶段（比按钮抢焦点的冒泡阶段早）看到
/// 落在自己范围里的左键按下，就把当时的焦点交给 `on_press`。绝对定位铺满
/// 父元素，不画任何东西。
priv struct PressProbe {
  on_press : (@ui.Window) -> Unit
}

///|
impl @ui.Element for PressProbe with fn request_layout(_self, window) {
  let style = @ui.Style::new()
  style.position = Absolute
  style.inset = @ui.Sides::all(Px(0.0))
  window.request_layout(style, [])
}

///|
impl @ui.Element for PressProbe with fn prepaint(_self, _bounds, _window) {

}

///|
impl @ui.Element for PressProbe with fn paint(self, bounds, window) {
  let on_press = self.on_press
  window.on_mouse_event((event, phase, window, _) => {
    if phase is Capture &&
      event is Down(press) &&
      press.button is Left &&
      bounds.contains(press.position.x, press.position.y) {
      on_press(window)
    }
  })
}

///|
fn AppMenu::new(
  ix : Int32,
  menu : OwnedMenu,
  menu_bar : @ui.Entity[AppMenuBar],
  app : @ui.App,
) -> @ui.Entity[AppMenu] {
  app.new_entity(_ => {
    menu_bar,
    ix,
    name: menu.name,
    menu,
    popup_menu: None,
    stale: [],
    bounds: zero_bounds(),
  })
}

///|
/// 释放它建过的菜单。
fn AppMenu::release(self : AppMenu, app : @ui.App) -> Unit {
  if self.popup_menu is Some(menu) {
    release_menu(menu, app)
    self.popup_menu = None
  }
  for menu in self.stale {
    release_menu(menu, app)
  }
  self.stale.clear()
}

///|
/// 菜单栏打开着的是不是这个菜单。
fn AppMenu::is_open(self : AppMenu, app : @ui.App) -> Bool {
  self.menu_bar.read(app).selected_index == Some(self.ix)
}

///|
/// 取这个菜单的弹出菜单：没建过就建，建过的沿用（选中的子菜单等状态保留），
/// 并把焦点交给它。
fn AppMenu::build_popup_menu(
  self : AppMenu,
  window : @ui.Window,
  cx : @ui.Context[AppMenu],
) -> @ui.Entity[PopupMenu] {
  let app = cx.app()
  let menu_bar = self.menu_bar
  let action_context = menu_bar.read(app).action_context
  let popup_menu = match self.popup_menu {
    Some(menu) => menu
    None => {
      let items = self.menu.items
      let popup_menu = PopupMenu::build(window, app, (menu, window, cx) => {
        menu.with_menu_items(items, window, cx)
      })
      popup_menu.update(app, (menu, _) => {
        // 触屏上点别的菜单名直接换过去，不用点两次
        menu.press_through = Some((position, app) => {
          menu_bar.read(app).menus
          .iter()
          .any(name => name.read(app).bounds.contains(position.x, position.y))
        })
        // 顶层菜单里按左右键没有子菜单可开合时，换到相邻的菜单
        menu.edge_handler = Some((is_left, window, app) => {
          menu_bar.update(app, (bar, cx) => {
            if is_left {
              bar.move_left(window, cx)
            } else {
              bar.move_right(window, cx)
            }
          })
        })
        menu.dismiss_listeners.push(
          cx.handler((this, window, cx) => this.handle_dismiss(window, cx)),
        )
      })
      self.popup_menu = Some(popup_menu)
      popup_menu
    }
  }
  popup_menu.update(app, (menu, cx) => {
    menu.set_action_context(action_context, cx)
  })
  // 已经在菜单里（含子菜单）的焦点不抢回来：按上一次画出来的焦点路径判断。刚
  // 打开、还没画过的子菜单拿到了焦点时，它还不在那棵树里，不算焦点在别处
  let focus_handle = popup_menu.read(app).focus_handle
  let focused_elsewhere = match window.focused_id() {
    Some(id) =>
      window.is_focus_rendered(id) && !focus_handle.contains_focused(window)
    None => true
  }
  if focused_elsewhere {
    focus_handle.focus(window)
  }
  popup_menu
}

///|
/// 弹出菜单关了：菜单栏回到没有打开菜单的状态。
fn AppMenu::handle_dismiss(
  self : AppMenu,
  window : @ui.Window,
  cx : @ui.Context[AppMenu],
) -> Unit {
  if self.popup_menu is Some(menu) {
    self.stale.push(menu)
  }
  self.popup_menu = None
  self.menu_bar.update(cx.app(), (bar, cx) => bar.on_cancel(window, cx))
}

///|
fn AppMenu::toggle(
  self : AppMenu,
  window : @ui.Window,
  cx : @ui.Context[AppMenu],
) -> Unit {
  let is_open = self.is_open(cx.app())
  let ix = self.ix
  self.menu_bar.update(cx.app(), (bar, cx) => {
    bar.set_selected_index(if is_open { None } else { Some(ix) }, window, cx)
  })
}

///|
/// 打开着别的菜单时，鼠标移到这个菜单名上就换成它；没有打开菜单时不动。
fn AppMenu::handle_hover(
  self : AppMenu,
  hovered : Bool,
  window : @ui.Window,
  cx : @ui.Context[AppMenu],
) -> Unit {
  guard hovered else { return }
  guard self.menu_bar.read(cx.app()).selected_index is Some(_) else { return }
  let ix = self.ix
  self.menu_bar.update(cx.app(), (bar, cx) => {
    bar.set_selected_index(Some(ix), window, cx)
  })
}

///|
impl @ui.Render for AppMenu with fn render(self, window, cx) {
  // 关闭了的菜单这时才能释放：关闭它的更新已经结束
  for menu in self.stale {
    release_menu(menu, cx.app())
  }
  self.stale.clear()
  let is_open = self.is_open(cx.app())
  // 按下时才切换，而且只在菜单栏还是画这一帧时的状态才切：点已经打开的菜单名
  // 时，菜单自己的“点外面”处理先（捕获阶段）把它关了，这里就不会又把它打开
  let toggle = cx.handler((this, window, cx) => {
    if this.is_open(cx.app()) == is_open {
      this.toggle(window, cx)
    }
  })
  let menu_bar = self.menu_bar
  let app = cx.app()
  let root = @ui.div()
    .id("app-menu-\{self.ix}")
    .on_hover(
      cx.listener((this, hovered, window, cx) => {
        this.handle_hover(hovered, window, cx)
      }),
    )
  let trigger = @ui.div()
    .id("trigger")
    // 点菜单名不拖动窗口
    .on_mouse_down(Left, (_, window, app) => {
      window.stop_propagation()
      toggle(window, app)
    })
    // 菜单名获得焦点时按回车、空格
    .on_action(press, toggle)
    .child(
      Button::new("menu")
      .small()
      .compact()
      .ghost()
      .label(self.name)
      .selected(is_open)
      .refine(div => div.py(2.0)),
    )
    .child(MenuProbe::new(bounds => self.bounds = bounds))
    .child(
      @ui.AnyElement::new(PressProbe::{
        on_press: window => {
          menu_bar.update(app, (bar, _) => {
            bar.focus_before_press = window.focused_handle()
          })
        },
      }),
    )
  if window.accessibility_recording() {
    // 菜单名合成一个“有弹出菜单的菜单项”：点击、展开、收起都切换它的菜单
    trigger
    .a11y_role(MenuItem)
    .a11y_merge_descendants()
    .a11y_has_popup(Menu)
    .a11y_expanded(is_open)
    .a11y_on_action(Click, (_, window, app) => toggle(window, app))
    .a11y_on_expand((window, app) => if !is_open { toggle(window, app) })
    .a11y_on_collapse((window, app) => if is_open { toggle(window, app) })
    |> ignore
  }
  root.child(trigger) |> ignore
  if is_open {
    // 菜单画在菜单名下面，4 像素的间距
    let menu = self.build_popup_menu(window, cx)
    root.child(
      @ui.deferred(
        @ui.Positioner::anchored(TopLeft)
        .offset(4.0)
        .margin(8.0)
        .popup_window(on_dismiss=dismiss_menu(menu))
        .child(menu),
      ).with_priority(menu_layer_priority),
    )
    |> ignore
  }
  root.into_any()
}
