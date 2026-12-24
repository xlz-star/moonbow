// 拖放（与 GPUI 的 `on_drag`、`on_drag_move`、`drag_over`、`group_drag_over`、
// `on_drop`、`can_drop`、`cx.active_drag` 相同）。
//
// 一次拖动有一个“载荷类型”。GPUI 用 `TypeId` 区分，MoonBit 没有，所以每种载荷
// 声明一个 `DragType[T]` 值（包里的 `let`，声明一次），拖动、放下、悬停样式都拿它
// 当钥匙：
//
// ```
// let file_drag : @ui.DragType[FileRow] = @ui.DragType::new()
//
// div().id("row").on_drag(file_drag, row, (row, offset, _, app) => preview(row, app))
// div().on_drop(file_drag, (row, window, app) => move_row(row, ...))
// ```
//
// 钥匙里存着拖动期间的值（带类型），窗口里的“正在拖动”记录只存类型编号、预览、
// 光标偏移和清理函数，所以不需要 `Any`，没有拖放监听者的元素也没有额外开销。
//
// 流程：
//
// 1. 左键在带 `on_drag` 的元素上按下，指针移动超过 `drag_threshold` 才开始拖动：
//    构造预览视图，记下按下的点相对元素左上角的偏移，登记成 `App::active_drag`。
//    元素必须有 `id`。
// 2. 拖动期间每次移动整窗重绘，预览画在 `鼠标位置 - 偏移` 处，盖住所有元素（包括
//    推迟绘制的）；`Div::hover`、组悬停、`on_hover` 都不生效，光标取拖动元素的
//    光标；`on_drag_move` 收到所有同类型拖动的移动事件。
// 3. 松开鼠标：鼠标下最上层、登记了同类型 `on_drop` 的元素收到值（`can_drop`
//    为假的收不到，也不再交给下面的），然后拖动结束。

///|
/// 开始拖动前指针要移动的距离（逻辑像素，与 GPUI 的 `DRAG_THRESHOLD` 相同）。
pub let drag_threshold : Float = 2.0

///|
let drag_type_ids : Ref[Int32] = Ref(0)

///|
/// 一种拖动载荷的类型钥匙，每种载荷声明一个（包里的 `let`），拖动的发起、
/// 放下、悬停样式都用它。拖动期间它存着载荷的值，见 `DragType::value`。
pub struct DragType[T] {
  priv id : Int32
  priv mut value : T?
}

///|
/// 新建一种拖动载荷的类型钥匙。每种载荷只建一次：两个钥匙即使载荷类型相同也
/// 是两种拖动。
pub fn[T] DragType::new() -> DragType[T] {
  drag_type_ids.val += 1
  { id: drag_type_ids.val, value: None, }
}

///|
/// 正在拖动这种载荷时它的值；没有在拖这种载荷时为 `None`。
pub fn[T] DragType::value(self : DragType[T]) -> T? {
  self.value
}

///|
/// 正在拖动的东西：窗口里只留这种与类型无关的记录。
priv struct AnyDrag {
  /// 载荷类型的钥匙编号
  key : Int32
  /// 本帧的预览元素（预览视图每帧重新渲染）
  preview : () -> AnyElement
  /// 按下的点相对元素左上角的偏移：预览画在 `鼠标位置 - 偏移`
  cursor_offset : Point
  /// 拖动期间用的光标，取拖动元素的 `cursor`
  mut cursor_style : CursorStyle?
  /// 拖动结束时清理：清掉钥匙里的值、释放预览视图
  clear : () -> Unit
  /// 能拖到别的应用时的内容，见 `drag_out.mbt`；交出去过或不支持时换成 `None`
  mut out : DragOutSource?
}

///|
/// 拖动元素的发起方：开始拖动时按偏移构造预览，登记载荷。
priv struct DragSource {
  begin : (Point, Window, App) -> AnyDrag
}

///|
/// `on_drag_move` 的监听者。
priv struct DragMoveListener {
  key : Int32
  handler : (MouseMoveEvent, @scene.Bounds, Window, App) -> Unit
}

///|
/// `drag_over` 的样式：载荷类型相同、鼠标在元素上时生效。
priv struct DragOverStyle {
  key : Int32
  style : (Window, App) -> StyleRefinement?
}

///|
/// `group_drag_over` 的样式：载荷类型相同、鼠标在组上时生效。
priv struct GroupDragOver {
  key : Int32
  group : String
  style : StyleRefinement
}

///|
/// `on_drop` 的监听者：载荷类型相同时，值交给 `handler`。
priv struct TypedDrop {
  key : Int32
  handler : (Window, App) -> Unit
}

///|
/// `can_drop` 的判断：对同一种载荷，一个元素可以有几个，全都通过才算能放。
priv struct CanDrop {
  key : Int32
  allowed : (Window, App) -> Bool
}

///|
/// 一个元素上的拖放设置。没有拖放监听者的元素这个字段是 `None`。
priv struct DragDrop {
  mut source : DragSource?
  /// 拖到别的应用时的内容，见 `Div::drag_out`
  mut out : DragOutSource?
  moves : Array[DragMoveListener]
  overs : Array[DragOverStyle]
  group_overs : Array[GroupDragOver]
  drops : Array[TypedDrop]
  can_drops : Array[CanDrop]
}

///|
fn DragDrop::new() -> DragDrop {
  {
    source: None,
    out: None,
    moves: [],
    overs: [],
    group_overs: [],
    drops: [],
    can_drops: [],
  }
}

///|
fn Div::dnd(self : Div) -> DragDrop {
  let ia = self.ia()
  match ia.dnd {
    Some(dnd) => dnd
    None => {
      let dnd = DragDrop::new()
      ia.dnd = Some(dnd)
      dnd
    }
  }
}

///|
/// `on_drag_move` 收到的事件：拖动期间的一次鼠标移动。
pub(all) struct DragMoveEvent[T] {
  /// 触发它的鼠标移动（位置是元素所在的局部坐标）
  event : MouseMoveEvent
  /// 元素的范围（元素所在的局部坐标）
  bounds : @scene.Bounds
  /// 正在拖动的载荷
  drag : T
}

///|
/// 什么也不画的视图：不需要预览的拖动（拖动条、改宽度的分隔条）用它。
pub(all) struct Empty {}

///|
pub impl Render for Empty with fn render(_self, _window, _cx) {
  div().into_any()
}

///|
/// 一个空的预览视图，给 `Div::on_drag` 的构造函数返回。
pub fn Empty::view(app : App) -> Entity[Empty] {
  app.new_entity(_ => Empty::{ })
}

// ---- 元素上的构建方法 ----

///|
/// 让元素可以被拖动，载荷是 `value`（类型钥匙 `kind`）。左键按下后指针移动超过
/// `drag_threshold` 才开始：调用 `make_preview` 构造预览视图，参数是载荷和按下的点
/// 相对元素左上角的偏移；预览画在 `鼠标位置 - 偏移` 处，盖住所有元素。要用
/// `Div::on_drag_move` 或 `Div::on_drop` 接着处理这次拖动。元素必须先用 `id` 命名，
/// 一个元素只能调用一次。
///
/// 不需要预览时，让 `make_preview` 返回 `Empty::view(app)`。
pub fn[T, V : Render] Div::on_drag(
  self : Div,
  kind : DragType[T],
  value : T,
  make_preview : (T, Point, Window, App) -> Entity[V],
) -> Div {
  let dnd = self.dnd()
  if dnd.source is Some(_) {
    abort("同一个元素上不能调用两次 on_drag")
  }
  dnd.source = Some({
    begin: (offset, window, app) => {
      let preview = make_preview(value, offset, window, app)
      kind.value = Some(value)
      {
        key: kind.id,
        preview: () => view(preview),
        cursor_offset: offset,
        cursor_style: None,
        clear: () => {
          kind.value = None
          app.release(preview)
        },
        out: None,
      }
    },
  })
  self
}

///|
/// 同种载荷的拖动期间，每次鼠标移动都调用，不管鼠标在不在元素上，也不管拖动
/// 是不是从这个元素开始的：拖动条、改尺寸的分隔条用它跟着鼠标。事件里有
/// 元素的范围（和位置在同一个坐标系）。
pub fn[T] Div::on_drag_move(
  self : Div,
  kind : DragType[T],
  handler : (DragMoveEvent[T], Window, App) -> Unit,
) -> Div {
  self.dnd().moves.push({
    key: kind.id,
    handler: (event, bounds, window, app) => {
      if kind.value is Some(drag) {
        handler({ event, bounds, drag, }, window, app)
      }
    },
  })
  self
}

///|
/// 拖着同种载荷经过元素（鼠标在它上面）时的外观：`f` 拿到空的样式覆盖、载荷，
/// 返回要覆盖的外观。拖动期间 `hover` 不生效。元素有 `can_drop` 且不通过时不生效。
pub fn[T] Div::drag_over(
  self : Div,
  kind : DragType[T],
  f : (StyleRefinement, T, Window, App) -> StyleRefinement,
) -> Div {
  self.dnd().overs.push({
    key: kind.id,
    style: (window, app) => {
      match kind.value {
        Some(drag) => Some(f(StyleRefinement::new(), drag, window, app))
        None => None
      }
    },
  })
  self
}

///|
/// 拖着同种载荷经过名为 `group` 的外层组（`Div::group`）时，本元素的外观。
pub fn[T] Div::group_drag_over(
  self : Div,
  kind : DragType[T],
  group : String,
  f : (StyleRefinement) -> StyleRefinement,
) -> Div {
  self.dnd().group_overs.push({
    key: kind.id,
    group,
    style: f(StyleRefinement::new()),
  })
  self
}

///|
/// 松开鼠标时，同种载荷放在元素上调用 `handler`（不管拖动是不是从这个元素开始的）。
/// 鼠标下登记了同种 `on_drop` 的元素有好几层时，最上层的收到，外层、下层的收不
/// 到；`can_drop` 不通过的元素收不到，也不再交给别的元素（载荷作废，与 GPUI 相同）。
pub fn[T] Div::on_drop(
  self : Div,
  kind : DragType[T],
  handler : (T, Window, App) -> Unit,
) -> Div {
  self.dnd().drops.push({
    key: kind.id,
    handler: (window, app) => {
      if kind.value is Some(drag) {
        handler(drag, window, app)
      }
    },
  })
  self
}

///|
/// 判断元素能不能接收同种载荷：不通过时不调用 `on_drop`，`drag_over` 的样式也
/// 不生效。同种载荷的几个判断全都通过才算能放。
pub fn[T] Div::can_drop(
  self : Div,
  kind : DragType[T],
  predicate : (T, Window, App) -> Bool,
) -> Div {
  self.dnd().can_drops.push({
    key: kind.id,
    allowed: (window, app) => {
      match kind.value {
        Some(drag) => predicate(drag, window, app)
        None => false
      }
    },
  })
  self
}

///|
/// 拖动期间，按本元素的 `drag_over`、`group_drag_over` 改外观：先是外层组的，再是
/// 元素自己的，后叠加的覆盖先叠加的；元素不能接收这种载荷（`can_drop`）时都不生效。
fn DragDrop::apply_drag_over(
  self : DragDrop,
  refined : Refined,
  hovered : Bool,
  window : Window,
) -> Unit {
  guard window.app.active_drag is Some(drag) else { return }
  guard self.accepts(drag.key, window, window.app) else { return }
  for entry in self.group_overs {
    if entry.key == drag.key && window.is_group_hovered(entry.group) {
      refined.apply(Some(entry.style), true)
    }
  }
  for entry in self.overs {
    if entry.key == drag.key && hovered {
      refined.apply((entry.style)(window, window.app), true)
    }
  }
}

///|
/// 元素能不能接收正在拖动的 `key` 类型载荷：没有 `can_drop` 就能。
fn DragDrop::accepts(
  self : DragDrop,
  key : Int32,
  window : Window,
  app : App,
) -> Bool {
  for check in self.can_drops {
    if check.key == key && !(check.allowed)(window, app) {
      return false
    }
  }
  true
}

///|
/// 正在拖动的载荷类型编号。
fn App::active_drag_key(self : App) -> Int32? {
  match self.active_drag {
    Some(drag) => Some(drag.key)
    None => None
  }
}

// ---- 拖动的开始、结束 ----

///|
/// 在元素上登记拖放的鼠标监听者，`register_mouse_listeners` 调用。`bounds` 是元素在
/// 局部坐标里的范围。
fn DragDrop::register(
  self : DragDrop,
  hitbox : HitboxId,
  bounds : @scene.Bounds,
  cursor : CursorStyle?,
  global_id : String,
  window : Window,
) -> Unit {
  for listener in self.moves {
    window.on_mouse_event((event, phase, window, app) => {
      if phase is Capture &&
        event is Move(e) &&
        app.active_drag_key() == Some(listener.key) {
        (listener.handler)(e, bounds, window, app)
      }
    })
  }
  if self.source is Some(source) {
    // 按下时记下位置；移动超过阈值才真的开始拖动。内层的元素先开始，开始之后
    // 这次移动不再往外传，外层的拖动元素也就不会开始
    window.on_mouse_event((event, phase, window, app) => {
      guard phase is Bubble else { return }
      match event {
        Down(e) if e.button is Left && window.is_hovered(hitbox) =>
          window.pending_drag.set(global_id, e.position)
        Move(e) =>
          if !app.has_active_drag() &&
            window.pending_drag.get(global_id) is Some(start) {
            let dx = e.position.x - start.x
            let dy = e.position.y - start.y
            if (dx * dx + dy * dy).sqrt() > drag_threshold {
              window.pending_drag.remove(global_id)
              let offset = {
                x: e.position.x - bounds.x,
                y: e.position.y - bounds.y,
              }
              let drag = (source.begin)(offset, window, app)
              drag.cursor_style = cursor
              if self.out is Some(out) && out.key == drag.key {
                drag.out = Some(out)
              }
              app.active_drag = Some(drag)
              // 按下的元素不再算按住（也不会在松开时点击）
              window.release_presses()
              window.refresh()
              window.stop_propagation()
              window.update_drag_out(e.position, starting=true)
            }
          }
        _ => ()
      }
    })
  }
  if !self.drops.is_empty() {
    window.on_mouse_event((event, phase, window, app) => {
      guard phase is Bubble && event is Up(_) && window.is_hovered(hitbox) else {
        return
      }
      guard app.active_drag is Some(drag) else { return }
      let listeners = self.drops.filter(listener => listener.key == drag.key)
      guard !listeners.is_empty() else { return }
      // 载荷在监听者收到之前就取走：能不能放，都只有这一个元素有机会
      app.active_drag = None
      if self.accepts(drag.key, window, app) {
        for listener in listeners {
          (listener.handler)(window, app)
        }
        window.refresh()
        window.stop_propagation()
      }
      (drag.clear)()
    })
  }
}

///|
/// 是否正在拖动什么东西（元素的拖动，或者从系统拖进窗口的文件）。
pub fn App::has_active_drag(self : App) -> Bool {
  self.active_drag is Some(_)
}

///|
/// 正在拖动的东西用的光标；没有设置，或者没在拖动时为 `None`。
pub fn App::active_drag_cursor_style(self : App) -> CursorStyle? {
  match self.active_drag {
    Some(drag) => drag.cursor_style
    None => None
  }
}

///|
/// 设置正在拖动的东西用的光标，并重绘。没在拖动时什么也不做，返回 `false`。
pub fn App::set_active_drag_cursor_style(
  self : App,
  cursor : CursorStyle,
  window : Window,
) -> Bool {
  match self.active_drag {
    Some(drag) => {
      drag.cursor_style = Some(cursor)
      window.refresh()
      true
    }
    None => false
  }
}

///|
/// 取消正在进行的拖动，清掉预览，并让 `window` 重绘。没在拖动时返回 `false`。
/// 拖动不会再触发 `on_drop`。
pub fn App::stop_active_drag(self : App, window : Window) -> Bool {
  if self.end_active_drag() {
    window.refresh()
    true
  } else {
    false
  }
}

///|
/// 结束拖动并清理，返回有没有在拖动。
fn App::end_active_drag(self : App) -> Bool {
  match self.active_drag {
    Some(drag) => {
      self.active_drag = None
      (drag.clear)()
      true
    }
    None => false
  }
}

// ---- 预览 ----

///|
/// 正在拖动时，在布局阶段为预览登记节点：预览按自己的内容定大小，绝对定位在
/// 窗口左上角，预绘制时再挪到鼠标旁边。
fn Window::request_drag_preview(self : Window) -> (AnyElement, LayoutId)? {
  guard self.app.active_drag is Some(drag) else { return None }
  // 交给系统之后预览由系统画，拖回来也一样
  guard self.app.drag_out is None else { return None }
  guard self.mouse_position is Some(_) else { return None }
  let element = (drag.preview)()
  let id = element.request_layout(self)
  let wrapper = self.request_layout(
    { ..Style::new(), position: Absolute, display: Flex, },
    [id],
  )
  Some((element, wrapper))
}

///|
/// 预绘制预览：左上角在 `鼠标位置 - 偏移`。
fn Window::prepaint_drag_preview(
  self : Window,
  preview : (AnyElement, LayoutId)?,
) -> Unit {
  guard preview is Some((element, _)) else { return }
  guard self.app.active_drag is Some(drag) else { return }
  guard self.mouse_position is Some(position) else { return }
  element.prepaint_at(
    position.x - drag.cursor_offset.x,
    position.y - drag.cursor_offset.y,
    self,
  )
}

///|
/// 绘制预览，在推迟绘制的元素之后，所以盖住所有元素。
fn Window::paint_drag_preview(
  self : Window,
  preview : (AnyElement, LayoutId)?,
) -> Unit {
  guard preview is Some((element, _)) else { return }
  element.paint(self)
}

// ---- 系统文件拖进窗口 ----

///|
/// 从系统拖进窗口的文件，是一种正在进行的拖动（与 GPUI 的 `ExternalPaths` 相同）：
/// 用 `Div::on_drop(external_paths, ..)` 接收，`Div::drag_over(external_paths, ..)`
/// 给拖过的元素换外观，`external_paths.value()` 看正在拖的路径。
pub(all) struct ExternalPaths {
  /// 被拖的全部路径
  paths : Array[String]
}

///|
/// 系统文件拖放的类型钥匙，载荷是 `ExternalPaths`。
pub let external_paths : DragType[ExternalPaths] = DragType::new()

///|
/// 平台层送来的文件拖进窗口：登记成一次拖动，位置同样走鼠标移动、松开的分发，
/// 所以和元素的拖动一样有 `drag_over`、`on_drop`、`on_drag_move`，悬停样式也不
/// 生效。调用的人保证此时没有别的拖动（见 `Window::dispatch_file_drop`）。
fn App::begin_external_drag(self : App, paths : Array[String]) -> Unit {
  external_paths.value = Some({ paths, })
  self.active_drag = Some({
    key: external_paths.id,
    preview: () => div().into_any(),
    cursor_offset: { x: 0.0, y: 0.0, },
    cursor_style: None,
    clear: () => external_paths.value = None,
    out: None,
  })
}

///|
/// 正在拖进窗口的是不是系统文件。
fn App::is_external_drag(self : App) -> Bool {
  self.active_drag_key() == Some(external_paths.id)
}
