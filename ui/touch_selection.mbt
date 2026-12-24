// 触屏文字选择：长按选词、两个选择手柄、放大镜位置信息和编辑菜单。输入框
// （`TextInput`）和可选文本（`Text::selectable`）共用这一套。
//
// - 手柄由框架自绘，各平台一致：每个手柄是一根贴着插入点的竖线，上面（起点）
//   或下面（终点）带一个圆头。拖动用单指平移手势识别（`Div::on_pan` 同一套），
//   所以需要宿主把原始触点交给 `Window::dispatch_pointer`。拖动时只改选区，
//   跨行也一样；越过另一端时两个手柄互换角色。
// - 编辑菜单有两种：宿主有系统菜单（iOS `UIEditMenuInteraction`、Android 浮动
//   ActionMode 等）时，框架通过 `Window::take_selection_sync` 把锚点矩形和可用动作
//   交给宿主，宿主把用户的选择回传 `Window::perform_edit_action`；没有系统菜单
//   的宿主，框架在手柄层里自己画一条简单的菜单。
// - 放大镜只给位置信息：拖动手柄时 `Magnifier` 说明被放大的点、手指位置和建议的
//   放大镜中心，由宿主用系统放大镜实现。

///|
/// 编辑菜单的动作。
#derive(Eq, Debug)
pub(all) enum EditAction {
  Cut
  Copy
  Paste
  /// 在光标处选中一个词（选区为空时）
  Select
  SelectAll
}

///|
/// 动作的编号：0 到 4，和宿主协议里的位掩码（`1 << 编号`）对应。
pub fn EditAction::code(self : EditAction) -> Int32 {
  match self {
    Cut => 0
    Copy => 1
    Paste => 2
    Select => 3
    SelectAll => 4
  }
}

///|
pub fn EditAction::from_code(code : Int32) -> EditAction? {
  match code {
    0 => Some(Cut)
    1 => Some(Copy)
    2 => Some(Paste)
    3 => Some(Select)
    4 => Some(SelectAll)
    _ => None
  }
}

///|
/// 框架自绘菜单上的文字。系统菜单由系统本地化。
pub fn EditAction::label(self : EditAction) -> String {
  match self {
    Cut => "剪切"
    Copy => "复制"
    Paste => "粘贴"
    Select => "选择"
    SelectAll => "全选"
  }
}

///|
#derive(Eq, Debug)
pub(all) struct EditMenuItem {
  action : EditAction
  /// 当前状态下这个动作是否可用，例如没有选区时不能复制，密码框不能剪切和复制，
  /// 剪贴板没有文字时不能粘贴。系统菜单只显示可用的
  enabled : Bool
}

///|
/// 请求宿主显示系统编辑菜单。
#derive(Eq, Debug)
pub(all) struct EditMenuRequest {
  /// 菜单实例：每次重新显示（拖完手柄、执行了全选）都会换新值。宿主回传动作
  /// 或关闭时带上它，过期的回调被忽略
  token : Int32
  /// 菜单要避开的矩形：选区（逐行的矩形取并集），选区为空时是光标。窗口逻辑像素
  anchor : @scene.Bounds
  /// 固定顺序：剪切、复制、粘贴、选择、全选
  items : Array[EditMenuItem]
}

///|
/// 可用动作的位掩码：第 `EditAction::code` 位为 1 表示可用。
pub fn EditMenuRequest::available_mask(self : EditMenuRequest) -> Int32 {
  let mut mask = 0
  for item in self.items {
    if item.enabled {
      mask = mask | (1 << item.action.code())
    }
  }
  mask
}

///|
/// 拖动手柄时放大镜需要的位置信息，窗口逻辑像素。
#derive(Eq, Debug)
pub(all) struct Magnifier {
  /// 被放大的点：正在拖动的那一端的插入点，取所在行的竖直中点
  focus : Point
  /// 手指当前的位置
  finger : Point
  /// 建议的放大镜中心：在被放大的点上方，已收进窗口
  center : Point
  /// 建议的放大倍数
  scale : Float
}

///|
/// 触屏选择需要宿主呈现的内容。`menu` 是系统编辑菜单（宿主没有声明支持系统菜单
/// 时恒为 `None`），`magnifier` 是放大镜，两者都为 `None` 表示宿主应关闭它们。
#derive(Eq, Debug)
pub(all) struct SelectionUiSync {
  menu : EditMenuRequest?
  magnifier : Magnifier?
}

///|
#derive(Eq, Debug)
pub(all) enum HandleRole {
  /// 选区起点的手柄：圆头在插入点上方
  RangeStart
  /// 选区终点的手柄：圆头在插入点下方
  RangeEnd
}

///|
/// 选择手柄当前的几何，窗口逻辑像素。
#derive(Eq, Debug)
pub(all) struct SelectionHandle {
  role : HandleRole
  /// 手柄贴着的插入点：宽度很小、高度是所在行的行高
  caret : @scene.Bounds
  /// 圆头的圆心
  knob : Point
  /// 命中区域：以圆头为中心，不小于 44 x 44
  hit : @scene.Bounds
}

///|
/// 触屏选择操作的文字：输入框和可选文本各自提供一份，每帧在绘制时登记。几何
/// 都是窗口逻辑像素，函数读的是实时状态。
priv struct SelectionOwner {
  key : String
  /// 当前选区，UTF-16 偏移，起点不大于终点
  range : () -> (Int32, Int32)
  set_range : ((Int32, Int32)) -> Unit
  text_length : () -> Int32
  /// 窗口里的点对应的文本偏移
  index_at : (Point) -> Int32
  /// 偏移处的插入点矩形
  caret_at : (Int32) -> @scene.Bounds
  /// 选区逐行的矩形
  range_rects : () -> Array[@scene.Bounds]
  /// 文字区域的可见范围：手柄只在这里面显示
  visible : @scene.Bounds
  editable : Bool
  /// 密码框：不能复制和剪切
  secure : Bool
  accent : @scene.Rgba
  cut : () -> Unit
  copy : () -> Unit
  paste : () -> Unit
  select_word : () -> Unit
}

///|
priv struct HandleDrag {
  /// 不动的那一端
  anchor : Int32
  /// 手指相对被拖动那一端插入点中点的偏移，拖动期间保持不变
  grab : Point
  mut moving : Int32
}

///|
priv struct TouchSelection {
  /// 触屏选择激活的文字（`SelectionOwner::key`）
  mut active : String?
  /// 激活的文字最近登记的内容
  mut owner : SelectionOwner?
  mut next_owner : SelectionOwner?
  mut menu_visible : Bool
  /// 菜单针对的选区：选区变了就收起菜单
  mut menu_range : (Int32, Int32)
  mut paste_enabled : Bool
  mut token : Int32
  mut drag : HandleDrag?
  mut magnifier : Magnifier?
  mut system_menu : Bool
  /// 正在分发的鼠标事件来自触屏，见 `Window::touch_input`
  mut touch_origin : Bool
  /// 可选文本（`Text::selectable`）当前的选区：标识和范围
  mut text_range : (String, (Int32, Int32))?
  /// 宿主上次收到的内容
  mut sent : SelectionUiSync
  // ---- 最近一帧的布局 ----
  mut handles : Array[SelectionHandle]
  mut buttons : Array[(EditAction, @scene.Bounds)]
  /// 手柄和自绘菜单的命中区域在 `Window::hitboxes` 里的范围，不含终点
  mut hitboxes : (Int32, Int32)
}

///|
fn TouchSelection::new() -> TouchSelection {
  {
    active: None,
    owner: None,
    next_owner: None,
    menu_visible: false,
    menu_range: (0, 0),
    paste_enabled: false,
    token: 0,
    drag: None,
    magnifier: None,
    system_menu: false,
    touch_origin: false,
    text_range: None,
    sent: { menu: None, magnifier: None, },
    handles: [],
    buttons: [],
    hitboxes: (0, 0),
  }
}

// ---- 窗口接口 ----

///|
/// 宿主是否提供系统编辑菜单。提供时框架不再自己画菜单，改用
/// `Window::take_selection_sync` 请求宿主显示。
pub fn Window::set_system_edit_menu(self : Window, supported : Bool) -> Unit {
  self.touch_sel.system_menu = supported
}

///|
/// 正在分发的鼠标事件是不是触屏合成的（轻点、长按）。输入框和可选文本用它区分
/// 手指长按（选词）和鼠标右键（上下文菜单）。
pub fn Window::touch_input(self : Window) -> Bool {
  self.touch_sel.touch_origin
}

///|
/// 当前有没有激活的触屏选择（手柄或菜单显示着）。
pub fn Window::touch_selection_active(self : Window) -> Bool {
  self.touch_sel.active is Some(_)
}

///|
/// 触屏选择激活的文字的标识。
fn Window::touch_selection_key(self : Window) -> String? {
  self.touch_sel.active
}

///|
/// 开始触屏选择：显示手柄（选区非空时）和编辑菜单。
fn Window::begin_touch_selection(self : Window, owner : SelectionOwner) -> Unit {
  let t = self.touch_sel
  t.active = Some(owner.key)
  t.owner = Some(owner)
  t.next_owner = Some(owner)
  t.drag = None
  t.magnifier = None
  self.show_edit_menu(owner)
  self.refresh()
}

///|
/// 结束触屏选择：收起手柄、菜单和放大镜。
pub fn Window::end_touch_selection(self : Window) -> Unit {
  let t = self.touch_sel
  guard t.active is Some(_) else { return }
  t.active = None
  t.owner = None
  t.next_owner = None
  t.menu_visible = false
  t.drag = None
  t.magnifier = None
  t.handles = []
  t.buttons = []
  self.refresh()
}

///|
/// 输入框和可选文本在绘制时登记自己（只有触屏选择激活时才需要）。
fn Window::register_selection_owner(
  self : Window,
  owner : SelectionOwner,
) -> Unit {
  if self.touch_sel.active == Some(owner.key) {
    self.touch_sel.next_owner = Some(owner)
  }
}

///|
fn Window::show_edit_menu(self : Window, owner : SelectionOwner) -> Unit {
  let t = self.touch_sel
  t.menu_visible = true
  t.menu_range = (owner.range)()
  t.token += 1
  // 不读内容：那样长按一下系统就会提示应用读了剪贴板，iOS 还会弹窗征求同意
  t.paste_enabled = owner.editable && self.app.clipboard_has_text()
}

///|
fn SelectionOwner::items(
  self : SelectionOwner,
  paste_enabled : Bool,
) -> Array[EditMenuItem] {
  let (start, end) = (self.range)()
  let has_range = start != end
  let length = (self.text_length)()
  [
    { action: Cut, enabled: self.editable && !self.secure && has_range, },
    { action: Copy, enabled: !self.secure && has_range, },
    { action: Paste, enabled: paste_enabled, },
    { action: Select, enabled: !has_range && length > 0, },
    { action: SelectAll, enabled: length > 0 && (start != 0 || end != length), },
  ]
}

///|
/// 选区的外接矩形（选区为空时是光标），收进文字区域的可见范围。看不见时为 `None`。
fn SelectionOwner::anchor(self : SelectionOwner) -> @scene.Bounds? {
  let (start, end) = (self.range)()
  let rects = if start == end {
    [(self.caret_at)(start)]
  } else {
    (self.range_rects)()
  }
  let mut union : @scene.Bounds? = None
  for r in rects {
    union = match union {
      None => Some(r)
      Some(u) => Some(union_bounds(u, r))
    }
  }
  guard union is Some(u) else { return None }
  let visible = u.intersect(self.visible)
  if visible.is_empty() {
    None
  } else {
    Some(visible)
  }
}

///|
/// 编辑菜单里某个动作现在是否可用。
pub fn Window::edit_action_enabled(self : Window, action : EditAction) -> Bool {
  guard self.touch_sel.owner is Some(owner) else { return false }
  owner
  .items(self.touch_sel.paste_enabled)
  .any(item => item.action == action && item.enabled)
}

///|
/// 执行编辑菜单的动作（系统菜单的回调或框架自绘菜单的按钮）。动作当前不可用
/// 或没有激活的触屏选择时返回 `false`。
pub fn Window::perform_edit_action(self : Window, action : EditAction) -> Bool {
  guard self.touch_sel.owner is Some(owner) && self.edit_action_enabled(action) else {
    return false
  }
  self.app.update(() => {
    let t = self.touch_sel
    match action {
      Cut => {
        (owner.cut)()
        self.end_touch_selection()
      }
      Copy => {
        (owner.copy)()
        // 手柄留着，方便接着调整；菜单收起
        t.menu_visible = false
      }
      Paste => {
        (owner.paste)()
        self.end_touch_selection()
      }
      Select => {
        (owner.select_word)()
        self.show_edit_menu(owner)
      }
      SelectAll => {
        (owner.set_range)((0, (owner.text_length)()))
        self.show_edit_menu(owner)
      }
    }
    self.refresh()
    true
  })
}

///|
/// 宿主关闭了系统菜单（点到别处、滚动）。`token` 不是当前菜单的忽略。
pub fn Window::dismiss_edit_menu(self : Window, token : Int32) -> Unit {
  let t = self.touch_sel
  if t.menu_visible && t.token == token {
    t.menu_visible = false
  }
}

///|
/// 需要宿主呈现的内容和宿主上次收到的不同时返回新内容，否则返回 `None`。宿主在
/// 每一帧画完之后调用。
pub fn Window::take_selection_sync(self : Window) -> SelectionUiSync? {
  let t = self.touch_sel
  let menu = if t.system_menu &&
    t.menu_visible &&
    t.drag is None &&
    t.owner is Some(owner) {
    match owner.anchor() {
      Some(anchor) =>
        Some({ token: t.token, anchor, items: owner.items(t.paste_enabled), })
      None => None
    }
  } else {
    None
  }
  let next : SelectionUiSync = { menu, magnifier: t.magnifier, }
  if next == t.sent {
    return None
  }
  t.sent = next
  Some(next)
}

///|
/// 选择手柄现在的几何：选区非空、手柄在文字可见范围内时才有。
pub fn Window::selection_handles(self : Window) -> Array[SelectionHandle] {
  self.touch_sel.handles.copy()
}

///|
/// 框架自绘菜单现在各按钮的位置；没有显示自绘菜单时为空。
pub fn Window::edit_menu_buttons(
  self : Window,
) -> Array[(EditAction, @scene.Bounds)] {
  self.touch_sel.buttons.copy()
}

// ---- 每帧的流程 ----

///|
fn Window::begin_selection_frame(self : Window) -> Unit {
  self.touch_sel.next_owner = None
}

///|
/// 本帧画完：激活的文字没再登记（失去焦点、元素消失）或选区变得没有意义时收起。
fn Window::finish_selection_ui(self : Window) -> Unit {
  let t = self.touch_sel
  guard t.active is Some(key) else { return }
  guard t.next_owner is Some(owner) && owner.key == key else {
    self.end_touch_selection()
    return
  }
  t.owner = Some(owner)
  if t.drag is Some(_) {
    return
  }
  let range = (owner.range)()
  if t.menu_visible && range != t.menu_range {
    t.menu_visible = false
  }
  if range.0 == range.1 && !t.menu_visible {
    self.end_touch_selection()
  }
}

// ---- 手柄拖动 ----

///|
fn Window::handle_pan(self : Window, event : PanEvent) -> Unit {
  let t = self.touch_sel
  guard t.owner is Some(owner) else { return }
  match event {
    Begin(position~, ..) => {
      let (start, end) = (owner.range)()
      // 抓住的是哪一端：圆头离手指近的
      let start_knob = handle_geometry(RangeStart, (owner.caret_at)(start)).knob
      let end_knob = handle_geometry(RangeEnd, (owner.caret_at)(end)).knob
      let moving_start = distance(position, start_knob) <=
        distance(position, end_knob)
      let moving = if moving_start { start } else { end }
      let anchor = if moving_start { end } else { start }
      let caret = (owner.caret_at)(moving)
      t.drag = Some({
        anchor,
        grab: {
          x: position.x - caret.x,
          y: position.y - (caret.y + caret.height / 2.0),
        },
        moving,
      })
      t.menu_visible = false
      self.refresh()
    }
    Update(position~, ..) =>
      if t.drag is Some(drag) {
        let target : Point = {
          x: position.x - drag.grab.x,
          y: position.y - drag.grab.y,
        }
        let mut index = (owner.index_at)(target)
        // 至少保留一个字符：手柄不能拖到和另一端重合
        if index == drag.anchor {
          index = drag.moving
        }
        drag.moving = index
        (owner.set_range)((index.min(drag.anchor), index.max(drag.anchor)))
        let caret = (owner.caret_at)(index)
        let focus : Point = { x: caret.x, y: caret.y + caret.height / 2.0, }
        let (width, _, _) = self.last_frame
        t.magnifier = Some({
          focus,
          finger: position,
          center: {
            x: focus.x.clamp(min=40.0, max=(width - 40.0).max(40.0)),
            y: (focus.y - 64.0).max(40.0),
          },
          scale: 1.25,
        })
        self.refresh()
      }
    End(..) | Cancel => {
      t.drag = None
      t.magnifier = None
      self.show_edit_menu(owner)
      self.refresh()
    }
  }
}

// ---- 手柄层：手柄和框架自绘菜单 ----

///|
/// 画在所有元素（包括推迟绘制的弹层）之上的一层，只在触屏选择激活时存在。
priv struct SelectionLayer {
  mut handles : Array[SelectionHandle]
  mut menu : (Array[(EditAction, @scene.Bounds)], @scene.Bounds)?
  mut hit_boxes : Array[(Int32, EditAction)]
  /// 手柄的命中区域：点到它们不收起选择
  mut handle_boxes : Array[Int32]
  mut accent : @scene.Rgba
  /// 自绘菜单的文字样式
  mut label : ResolvedText
}

///|
fn Window::request_selection_layer(self : Window) -> (AnyElement, LayoutId)? {
  guard self.touch_sel.active is Some(_) && !self.inert else { return None }
  let layer = AnyElement::new(SelectionLayer::{
    handles: [],
    menu: None,
    hit_boxes: [],
    handle_boxes: [],
    accent: @scene.rgb(0x2563EBU),
    label: menu_label,
  })
  Some((layer, layer.request_layout(self)))
}

///|
fn Window::prepaint_selection_layer(
  self : Window,
  layer : (AnyElement, LayoutId)?,
) -> Unit {
  let first = self.hitboxes.length()
  if layer is Some((element, _)) {
    element.prepaint_at(0.0, 0.0, self)
  }
  self.touch_sel.hitboxes = (first, self.hitboxes.length())
}

///|
fn Window::paint_selection_layer(
  self : Window,
  layer : (AnyElement, LayoutId)?,
) -> Unit {
  guard layer is Some((element, _)) else { return }
  element.paint(self)
}

///|
impl Element for SelectionLayer with fn request_layout(_self, window) {
  window.request_layout({ ..Style::new(), position: Absolute, }, [])
}

///|
/// 手柄圆头的半径和命中区域的边长。
let knob_radius : Float = 6.0

///|
let handle_hit_size : Float = 44.0

///|
/// 自绘菜单一个按钮的宽和高，文字放大时再加上文字多占的部分。
let menu_button_width : Float = 64.0

///|
let menu_height : Float = 36.0

///|
/// 自绘菜单的文字，没乘文字缩放倍数。
let menu_label : ResolvedText = {
  ..default_text,
  style: { ..default_text.style, font_size: 14.0, line_height: 20.0, },
  color: @scene.rgb(0xFFFFFFU),
  font_size: 14.0,
  line_height: 20.0,
}

///|
fn handle_geometry(role : HandleRole, caret : @scene.Bounds) -> SelectionHandle {
  let knob : Point = match role {
    RangeStart => { x: caret.x + 1.0, y: caret.y - knob_radius, }
    RangeEnd => { x: caret.x + 1.0, y: caret.bottom() + knob_radius, }
  }
  {
    role,
    caret,
    knob,
    hit: @scene.Bounds::new(
      knob.x - handle_hit_size / 2.0,
      knob.y - handle_hit_size / 2.0,
      handle_hit_size,
      handle_hit_size,
    ),
  }
}

///|
impl Element for SelectionLayer with fn prepaint(self, _bounds, window) {
  let t = window.touch_sel
  t.handles = []
  t.buttons = []
  self.handles = []
  self.menu = None
  self.hit_boxes = []
  self.handle_boxes = []
  guard t.owner is Some(owner) else { return }
  self.accent = owner.accent
  // 可编辑的只有获得焦点的输入框，它的手柄和菜单算在输入框里
  let input_focus = if owner.editable {
    window.focused.unwrap_or(-1)
  } else {
    -1
  }
  let (start, end) = (owner.range)()
  let visible = owner.visible.dilate(1.0)
  if start != end {
    for role in [RangeStart, RangeEnd] {
      let caret = (owner.caret_at)(
        match role {
          RangeStart => start
          RangeEnd => end
        },
      )
      if caret.intersect(visible).is_empty() {
        continue
      }
      let handle = handle_geometry(role, caret)
      self.handles.push(handle)
      let index = window.hitboxes.length()
      window.insert_hitbox(handle.hit, occlude=true) |> ignore
      if window.hitboxes.length() > index {
        self.handle_boxes.push(window.hitboxes[index].id)
        window.hitboxes[index].focus = input_focus
      }
      let name = match role {
        RangeStart => "touch-selection/start"
        RangeEnd => "touch-selection/end"
      }
      if window.hitboxes.length() > index {
        let handlers = MultiHandlers::new()
        handlers.pan = Some({
          min: 1,
          max: 1,
          axis: None,
          listener: (event, window, _) => window.handle_pan(event),
        })
        window.hitboxes[index].multi = Some({ id: name, handlers, children: 0, })
      }
    }
  }
  t.handles = self.handles.copy()
  // 框架自绘菜单：宿主没有系统菜单、菜单显示着、没有在拖动手柄
  if t.system_menu || !t.menu_visible || t.drag is Some(_) {
    return
  }
  guard owner.anchor() is Some(anchor) else { return }
  let items = owner.items(t.paste_enabled).filter(item => item.enabled)
  if items.is_empty() {
    return
  }
  let (width, height, _) = window.last_frame
  let margin = 8.0F
  // 文字放大时按钮跟着变大；一排放不下窗口时只放大到放得下为止
  let count = Float::from_int(items.length())
  let mut scale = window.text_scale()
  let mut button_width = menu_button_width
  let mut menu_height = menu_height
  if scale > 1.0 {
    let mut widest : Float = 1.0
    for item in items {
      let layout = layout_text(
        window.text_system(),
        item.action.label(),
        menu_label,
        None,
      )
      widest = widest.max(layout.width())
    }
    let room = ((width - margin * 2.0) / count - menu_button_width).max(0.0)
    let growth = (scale - 1.0).min(room / widest)
    scale = 1.0 + growth
    button_width += widest * growth
    menu_height += menu_label.line_height * growth
  }
  self.label = menu_label.scaled_to(scale)
  let menu_width = button_width * count
  // 优先放在锚点上方；放不下放下方，下方要给手柄让位
  let above = anchor.y - menu_height - knob_radius * 2.0 - margin
  let y = if above >= margin {
    above
  } else {
    (anchor.bottom() + knob_radius * 2.0 + 24.0).min(
      (height - menu_height - margin).max(margin),
    )
  }
  let x = (anchor.x + anchor.width / 2.0 - menu_width / 2.0).clamp(
    min=margin,
    max=(width - menu_width - margin).max(margin),
  )
  let rect = @scene.Bounds::new(x, y, menu_width, menu_height)
  let buttons = []
  for i, item in items {
    let button = @scene.Bounds::new(
      x + button_width * Float::from_int(i),
      y,
      button_width,
      menu_height,
    )
    buttons.push((item.action, button))
    let index = window.hitboxes.length()
    window.insert_hitbox(button, occlude=true) |> ignore
    if window.hitboxes.length() > index {
      self.hit_boxes.push((window.hitboxes[index].id, item.action))
      window.hitboxes[index].focus = input_focus
    }
  }
  self.menu = Some((buttons, rect))
  t.buttons = buttons.copy()
}

///|
let menu_background : @scene.Rgba = @scene.rgb(0x1F2937U)

///|
impl Element for SelectionLayer with fn paint(self, _bounds, window) {
  let menu_boxes = self.hit_boxes.copy()
  let handle_boxes = self.handle_boxes.copy()
  window.on_mouse_event((event, phase, window, _) => {
    guard phase is Bubble else { return }
    match event {
      // 点到菜单按钮：交给按钮；点到手柄：保持；点到别处：收起选择
      Down(e) if e.button is Left => {
        for entry in menu_boxes {
          if window.is_hovered(HitboxId(entry.0)) {
            window.stop_propagation()
            return
          }
        }
        for id in handle_boxes {
          if window.is_hovered(HitboxId(id)) {
            return
          }
        }
        window.end_touch_selection()
      }
      Up(e) if e.button is Left =>
        for entry in menu_boxes {
          if window.is_hovered(HitboxId(entry.0)) {
            window.stop_propagation()
            window.perform_edit_action(entry.1) |> ignore
            return
          }
        }
      _ => ()
    }
  })
  for handle in self.handles {
    let caret = handle.caret
    // 竖线贴着插入点，圆头在起点的上方、终点的下方
    window.paint_quad(
      @scene.Bounds::new(caret.x, caret.y, 2.0, caret.height),
      background=self.accent,
    )
    window.paint_quad(
      @scene.Bounds::new(
        handle.knob.x - knob_radius,
        handle.knob.y - knob_radius,
        knob_radius * 2.0,
        knob_radius * 2.0,
      ),
      background=self.accent,
      corner_radii=@scene.Corners::all(knob_radius),
    )
  }
  guard self.menu is Some((buttons, rect)) else { return }
  window.paint_shadow(rect, @scene.Corners::all(8.0), {
    color: @scene.rgba(0x00000040U),
    offset_x: 0.0,
    offset_y: 2.0,
    blur: 8.0,
    spread: 0.0,
  })
  window.paint_quad(
    rect,
    background=menu_background,
    corner_radii=@scene.Corners::all(8.0),
  )
  let resolved = self.label
  for i, entry in buttons {
    let (action, button) = entry
    if i > 0 {
      window.paint_quad(
        @scene.Bounds::new(button.x, button.y + 8.0, 1.0, button.height - 16.0),
        background=@scene.rgba(0xFFFFFF30U),
      )
    }
    let layout = layout_text(
      window.text_system(),
      action.label(),
      resolved,
      None,
    )
    window.paint_text(
      layout,
      button.x + (button.width - layout.width()) / 2.0,
      button.y + (button.height - layout.height()) / 2.0,
      resolved.color,
    )
  }
}

///|
/// 当前系统编辑菜单的实例编号，见 `EditMenuRequest::token`。
pub fn Window::edit_menu_token(self : Window) -> Int32 {
  self.touch_sel.token
}
