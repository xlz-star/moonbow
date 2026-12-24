///|
/// 命中区域编号：跨帧递增，不会重复。
#derive(Eq, Debug)
pub struct HitboxId(Int32)

///|
/// 命中区域：元素在预绘制阶段登记，事件分发和悬停判断都基于它。
priv struct Hitbox {
  id : Int32
  /// 局部坐标，已经和当时的裁剪区域求过交集
  bounds : @scene.Bounds
  /// 登记时有变换：窗口坐标换回局部坐标的逆变换
  inverse : @scene.Transform?
  /// 变换后按窗口坐标的裁剪
  clip : @scene.Bounds
  /// 挡住它下面的命中区域
  occlude : Bool
  cursor : CursorStyle?
  mut touch : TouchTarget?
  /// 多指手势的处理器，见 `multitouch.mbt`
  mut multi : MultiTarget?
  /// 登记它的元素所在的视图，悬停状态变了时重画；-1 表示不在任何视图里
  view : Int32
  /// 元素跟踪的焦点句柄编号，没有为 -1，见 `Window::text_input_contains`
  mut focus : Int32
  /// 元素能点，见 `Window::clickable_contains`
  mut clickable : Bool
  /// 按住能拖动窗口，见 `Div::window_drag_area`
  mut window_drag : Bool
}

///|
/// 鼠标事件监听者：绘制阶段登记，捕获阶段按绘制顺序调用，冒泡阶段按相反顺序调用。
pub type MouseListener = (MouseEvent, DispatchPhase, Window, App) -> Unit

///|
/// 键盘分发树的节点：带焦点、按键上下文或键盘监听的元素各占一个。
priv struct DispatchNode {
  parent : Int32
  focus_id : Int32?
  context : KeyContext?
  key_down : Array[(KeyDownEvent, Window, App) -> Unit]
  /// 捕获阶段的按下，和两个阶段的松开，见 `key_up.mbt`
  keys : KeyListeners?
  actions : Array[(Action, (Window, App) -> Unit)]
  capture_actions : Array[(Action, (Window, App) -> Unit)]
  /// 节点的焦点句柄，`focus_id` 就是它的编号
  focus : FocusHandle?
  /// 元素上登记的焦点监听者，见 `Div::on_focus`
  focus_listeners : Array[FocusNodeListener]
  /// 焦点陷阱：容器的分发节点带着它，见 `Div::focus_trap`
  trap : FocusTrap?
}

///|
/// 键盘分发树的根节点：没有元素获得焦点时，按键从这里开始分发。
fn root_dispatch_node() -> DispatchNode {
  {
    parent: -1,
    focus_id: None,
    context: None,
    key_down: [],
    keys: None,
    actions: [],
    capture_actions: [],
    focus: None,
    focus_listeners: [],
    trap: None,
  }
}

///|
fn Window::begin_interaction_frame(self : Window) -> Unit {
  self.hitboxes.clear()
  self.mouse_listeners.clear()
  self.hover_checks.clear()
  // 本帧的分发树建在 `next_dispatch_nodes` 里，上一次画出来的 `dispatch_nodes`
  // 一直可读，画完才交换
  self.next_dispatch_nodes.clear()
  self.next_dispatch_nodes.push(root_dispatch_node())
  self.dispatch_current = 0
  self.tab_stops.clear()
  self.element_ids.clear()
  self.inspect_records.clear()
  self.inspect_parent = -1
  self.parent_bounds.clear()
  self.parent_borders.clear()
  self.next_element_states.clear()
  self.next_rendered_views.clear()
  self.next_input_handler = None
}

///|
fn Window::end_interaction_frame(self : Window) -> Unit {
  // 本帧建好的分发树成为“上一次画出来的”；下面的焦点陷阱、焦点事件都按它算
  let tree = self.dispatch_nodes
  self.dispatch_nodes = self.next_dispatch_nodes
  self.next_dispatch_nodes = tree
  let rendered = self.rendered_views
  self.rendered_views = self.next_rendered_views
  self.next_rendered_views = rendered
  self.input_handler = self.next_input_handler
  self.refresh_touch()
  self.refresh_multi()
  self.caches.end_frame()
  // 本帧没用到的元素状态随之丢弃
  let states = self.element_states
  self.element_states = self.next_element_states
  self.next_element_states = states
  // 焦点陷阱本帧的出现和消失：此时分发树是本帧的
  self.update_focus_traps()
  // 焦点事件：焦点陷阱先挪过焦点的话，这一帧就一起算
  self.dispatch_focus_events()
}

// ---- 重绘调度 ----

///|
/// 窗口需要重绘时调用，平台层在这里请求重绘。
pub fn Window::on_invalidate(self : Window, f : () -> Unit) -> Unit {
  self.on_invalidate = Some(f)
}

///|
/// 标记窗口需要重绘，而且下一帧全部重画、不沿用缓存视图。焦点变化、图片加载
/// 完成等不知道影响了哪些视图的变化用它；悬停、按下和滚动只让所在的视图重画
/// （`Window::redraw_view`）。
pub fn Window::refresh(self : Window) -> Unit {
  self.caches.refresh_all = true
  self.request_redraw()
}

///|
/// 请求重绘，但不让缓存视图失效：实体通知和定时重绘只让相关的视图重画。
fn Window::request_redraw(self : Window) -> Unit {
  self.redraw_requests += 1
  if !self.dirty {
    self.dirty = true
    if self.on_invalidate is Some(f) {
      f()
    }
  }
}

///|
/// 上一帧之后是否有需要重绘的变化。
pub fn Window::is_dirty(self : Window) -> Bool {
  self.dirty
}

///|
fn Window::record_view(self : Window, id : Int32) -> Unit {
  self.next_rendered_views.insert(id)
  self.caches.views.push(id)
}

///|
/// 视图通知：上一帧渲染过它时重绘，包含它的缓存视图不再沿用上一帧的结果。
fn Window::invalidate_view(self : Window, id : Int32) -> Unit {
  if self.rendered_views.contains(id) {
    self.caches.notified.insert(id)
    self.request_redraw()
  }
}

///|
/// 正在预绘制或绘制的元素所在的视图（实体编号）；在组件里（`RenderOnce`）是 -1，
/// 沿用外层的视图。元素的监听者在绘制时记下它，之后改了外观就用
/// `Window::redraw_view` 只让这个视图重画。
pub fn Window::current_view(self : Window) -> Int32 {
  self.painting_view
}

///|
/// 视图 `view`（绘制时 `Window::current_view` 记下的）里的元素外观变了：重绘，
/// 缓存视图里只有包含它的重画。不在任何视图里、或者上一帧没渲染过它时全部重画。
pub fn Window::redraw_view(self : Window, view : Int32) -> Unit {
  if view >= 0 && self.rendered_views.contains(view) {
    self.invalidate_view(view)
  } else {
    self.refresh()
  }
}

///|
/// 在视图 `view` 里预绘制或绘制：期间登记的命中区域、按下和滚动都算这个视图
/// 的。`view` 为 -1（组件）时沿用外层的视图。
fn Window::in_view(self : Window, view : Int32, f : () -> Unit) -> Unit {
  guard view >= 0 else { return f() }
  let outer = self.painting_view
  self.painting_view = view
  f()
  self.painting_view = outer
}

///|
/// 本帧编号为 `id` 的命中区域所在的视图；找不到时是 -1。
fn Window::hitbox_view(self : Window, id : Int32) -> Int32 {
  for hitbox in self.hitboxes {
    if hitbox.id == id {
      return hitbox.view
    }
  }
  -1
}

// ---- 元素编号 ----

///|
/// 在元素编号 `id` 下执行 `f` 并返回其结果；`id` 为 `None` 时不压栈。
pub fn[T] Window::with_element_id(
  self : Window,
  id : String?,
  f : () -> T,
) -> T {
  match id {
    Some(id) => {
      self.element_ids.push(id)
      let result = f()
      self.element_ids.pop() |> ignore
      result
    }
    None => f()
  }
}

///|
/// 从根到当前元素的编号路径，跨帧稳定。
pub fn Window::global_element_id(self : Window) -> String {
  self.element_ids.join("/")
}

///|
/// 元素（全局元素编号）进入按下状态，所在的视图（`view`）重画按下样式。
fn Window::press(self : Window, global_id : String, view : Int32) -> Unit {
  self.pressed.set(global_id, view)
  self.redraw_view(view)
}

///|
fn Window::is_pressed(self : Window, global_id : String) -> Bool {
  self.pressed.contains(global_id)
}

///|
/// 元素进入按下样式生效的状态，和 `press` 分开：按下的默认动作被阻止时元素照样
/// 算按下（点击照常），只是不画按下样式。
fn Window::show_active(self : Window, global_id : String, view : Int32) -> Unit {
  self.activated.set(global_id, view)
  self.redraw_view(view)
}

///|
fn Window::is_activated(self : Window, global_id : String) -> Bool {
  self.activated.contains(global_id)
}

// ---- 命中测试 ----

///|
/// 登记命中区域（逻辑像素），自动按当前裁剪区域裁剪。应在预绘制阶段调用，
/// 先登记的在下层。
pub fn Window::insert_hitbox(
  self : Window,
  bounds : @scene.Bounds,
  occlude~ : Bool = false,
  cursor? : CursorStyle,
) -> HitboxId {
  if self.inert {
    return HitboxId(-1)
  }
  let id = self.next_hitbox_id
  self.next_hitbox_id += 1
  let bounds = bounds.intersect(self.content_mask().bounds)
  if occlude && self.a11y_on {
    self.a11y_occluder(bounds)
  }
  let (bounds, inverse, clip) : (
    @scene.Bounds,
    @scene.Transform?,
    @scene.Bounds,
  ) = if self.transform.is_identity() {
    (bounds, None, @scene.unbounded)
  } else {
    match self.transform.inverse() {
      Some(inverse) => (bounds, Some(inverse), self.clip.bounds)
      // 缩放为 0：什么也点不到
      None => (@scene.Bounds::new(0.0, 0.0, 0.0, 0.0), None, self.clip.bounds)
    }
  }
  self.hitboxes.push({
    id,
    bounds,
    inverse,
    clip,
    occlude,
    cursor,
    touch: None,
    multi: None,
    view: self.painting_view,
    focus: -1,
    clickable: false,
    window_drag: false,
  })
  HitboxId(id)
}

///|
fn Window::count_click(self : Window, e : MouseDownEvent) -> Unit {
  let now = self.app.now()
  self.click_count = match self.last_down {
    Some((t, p, button)) if button == e.button &&
      now - t <= double_click_interval &&
      (p.x - e.position.x).abs() <= double_click_distance &&
      (p.y - e.position.y).abs() <= double_click_distance =>
      self.click_count + 1
    _ => 1
  }
  self.last_down = Some((now, e.position, e.button))
}

///|
/// 鼠标是否在命中区域上（没有被上层不透明区域挡住）。
pub fn Window::is_hovered(self : Window, hitbox : HitboxId) -> Bool {
  self.hovered.contains(hitbox.0)
}

///|
fn Hitbox::contains(self : Hitbox, p : Point) -> Bool {
  let (x, y) = match self.inverse {
    Some(inverse) => inverse.apply(p.x, p.y)
    None => (p.x, p.y)
  }
  self.bounds.contains(x, y) && self.clip.contains(p.x, p.y)
}

///|
fn Window::hit_test(self : Window, position : Point?) -> Array[Int32] {
  let result = []
  guard position is Some(p) else { return result }
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    let hitbox = self.hitboxes[i]
    if hitbox.contains(p) {
      result.push(hitbox.id)
      if hitbox.occlude {
        break
      }
    }
  }
  result
}

///|
/// 鼠标移动或移出后重新命中测试；悬停状态变了的命中区域，所在的视图重画。
fn Window::update_hover(self : Window) -> Unit {
  let hovered = self.hit_test(self.mouse_position)
  if hovered != self.hovered {
    for id in hovered {
      if !self.hovered.contains(id) {
        self.redraw_view(self.hitbox_view(id))
      }
    }
    for id in self.hovered {
      if !hovered.contains(id) {
        self.redraw_view(self.hitbox_view(id))
      }
    }
    self.hovered = hovered
  }
}

///|
/// 鼠标下应显示的光标：拖动期间是被拖动元素的光标（没有设置就是箭头，元素自己的
/// 光标不生效），否则由最上层设置了光标样式的命中区域决定。
pub fn Window::cursor_style(self : Window) -> CursorStyle {
  if self.app.active_drag is Some(drag) {
    return drag.cursor_style.unwrap_or(Arrow)
  }
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    let hitbox = self.hitboxes[i]
    if hitbox.cursor is Some(cursor) && self.hovered.contains(hitbox.id) {
      return cursor
    }
  }
  Arrow
}

// ---- 鼠标事件 ----

///|
/// 登记鼠标事件监听者。应在绘制阶段调用。在 `Window::with_transform` 里登记
/// 的监听者收到的事件位置是局部坐标。
pub fn Window::on_mouse_event(self : Window, listener : MouseListener) -> Unit {
  if self.inert {
    return
  }
  if self.transform.is_identity() {
    self.mouse_listeners.push(listener)
  } else if self.transform.inverse() is Some(inverse) {
    self.mouse_listeners.push((event, phase, window, app) => {
      listener(event.to_local(inverse), phase, window, app)
    })
  }
}

///|
/// 登记悬停检查，在绘制阶段调用（`Div::on_hover` 用）：鼠标离开窗口（`mouse_exited`、
/// 文件拖动 `Exited`）时在悬停状态更新之后调用，检查元素是不是从悬停变成了没悬停。
/// 这条路径补上了“没有最后一次移动事件”的离开：重画会重置监听者记录的“是否悬停”，
/// 所以离开必须在重画之前同步送出。
fn Window::on_hover_check(self : Window, check : (Window, App) -> Unit) -> Unit {
  if self.inert ||
    (!self.transform.is_identity() && self.transform.inverse() is None) {
    return
  }
  self.hover_checks.push(check)
}

///|
/// 停止当前事件继续向外（或向后）传递。
pub fn Window::stop_propagation(self : Window) -> Unit {
  self.propagate = false
}

///|
/// 这次按下只用来关闭弹层：在 `Div::on_mouse_down_out` 里调用后，其余弹层的“点外面”
/// 照常收到（嵌套的弹层一起关），下面的元素收不到按下，也就没有点击和获得焦点。
/// `stop_propagation` 会连后面的弹层一起截断：外层先收到，里面的就不关了。
pub fn Window::consume_press(self : Window) -> Unit {
  self.press_consumed = true
}

///|
pub fn Window::set_modifiers(self : Window, modifiers : Modifiers) -> Unit {
  self.modifiers = modifiers
}

///|
pub fn Window::modifiers(self : Window) -> Modifiers {
  self.modifiers
}

///|
pub fn Window::mouse_position(self : Window) -> Point? {
  self.mouse_position
}

///|
/// 分发鼠标事件：先按绘制顺序走捕获阶段，再按相反顺序走冒泡阶段。
///
/// 松开之前先投递按下引起的焦点变化：触屏轻点和很快的点击在同一帧里按下又松开，
/// 等到帧末再投递，失去焦点的回调会晚于按钮的点击。
pub fn Window::dispatch_mouse_event(self : Window, event : MouseEvent) -> Unit {
  if self.is_blocked() {
    // 按在被模态子窗口挡住的窗口上：提醒用户先处理子窗口
    if event is Down(_) {
      self.activate()
    }
    return
  }
  if event is Up(_) {
    self.app.update(() => {
      self.update_focus_traps()
      self.dispatch_focus_events()
    })
  }
  self.app.update(() => {
    if self.gestures.tracking_back || self.pointer_pan(event) {
      return
    }
    self.mouse_position = Some(event.position())
    self.update_hover()
    self.propagate = true
    self.press_consumed = false
    self.default_prevented = false
    if event is Down(e) {
      self.count_click(e)
      self.set_input_modality(false)
    }
    if event is ScrollWheel(e) {
      self.input_reveal.track_scroll(e)
    }
    // 分发过程中不会重绘，监听者列表不会变；拷贝一份以防监听者自己调用 draw
    let listeners = self.mouse_listeners.copy()
    for listener in listeners {
      if !self.propagate {
        break
      }
      listener(event, Capture, self, self.app)
    }
    if !self.press_consumed {
      for i = listeners.length() - 1; i >= 0 && self.propagate; i = i - 1 {
        listeners[i](event, Bubble, self, self.app)
      }
    }
    // 松开时按下的元素都离开按下状态，所在的视图重画（按下时在 `press` 里重画）
    if event is Up(e) {
      // 没起动的拖动作废：之后移动再远也不会开始
      if e.button is Left {
        self.pending_drag.clear()
        self.app.release_drag_out()
      }
      self.release_presses()
    }
    // 拖动期间：移动让窗口重绘，预览跟着鼠标；松开结束拖动（放下的元素在冒泡阶段
    // 已经取走了载荷）
    if self.app.has_active_drag() {
      if event is Move(e) {
        self.refresh()
        self.update_drag_out(e.position)
      } else if event is Up(_) {
        self.app.end_active_drag() |> ignore
        self.refresh()
      }
    }
  })
}

///|
/// 鼠标离开窗口。
pub fn Window::mouse_exited(self : Window) -> Unit {
  self.mouse_position = None
  self.update_hover()
  // 没有“移出”的移动事件：悬停监听者在这里收到离开，赶在下一帧重置它们的记录之前
  if !self.hover_checks.is_empty() {
    self.app.update(() => {
      for check in self.hover_checks.copy() {
        check(self, self.app)
      }
    })
  }
}

// ---- 文件拖放 ----

///|
/// 松开鼠标：按下的元素都离开按下状态，所在的视图重画（按下时在 `press` 里重画）。
fn Window::release_presses(self : Window) -> Unit {
  for _, view in self.pressed {
    self.redraw_view(view)
  }
  self.pressed.clear()
  for _, view in self.activated {
    self.redraw_view(view)
  }
  self.activated.clear()
}

///|
/// 分发系统拖进来的文件（与 GPUI 一样，是一次 `ExternalPaths` 类型的拖动）：拖进
/// 窗口时登记成正在进行的拖动，之后的位置、放下都走鼠标移动、松开的分发，所以
/// 元素用 `Div::on_drop(external_paths, ..)`、`Div::drag_over(external_paths, ..)`
/// 接收，悬停样式在拖动期间不生效，放下时交给鼠标下最上层、登记了
/// 的元素。拖进、放下和离开会让窗口整体重绘（提示可能出现在任何地方）。
///
/// - `Entered`：已经有拖动（元素的，或上一次还没结束的文件拖动）时不换掉它，
///   和 GPUI 一样只登记没有拖动的时候；位置照常按一次鼠标移动分发
/// - `Pending`：不管有没有在拖动，都按一次鼠标移动分发
/// - `Submit`：按一次左键松开分发；文件拖动正在进行时，载荷换成平台这时送来
///   的路径（与 GPUI 不同：那里放下事件不带路径）。没有元素接收时载荷也随之作废
/// - `Exited`：拖动作废。鼠标留在窗口外，所以悬停也一并清掉
///
/// 从这个应用拖出去的东西（`Div::drag_out`）回到窗口里时也走这里，恢复原来的拖动。
pub fn Window::dispatch_file_drop(self : Window, event : FileDropEvent) -> Unit {
  if self.is_blocked() {
    return
  }
  self.app.update(() => {
    if self.return_drag_out(event) {
      return
    }
    match event {
      Entered(paths~, position~) => {
        if !self.app.has_active_drag() {
          self.app.begin_external_drag(paths)
        }
        self.dispatch_mouse_event(
          Move({ position, modifiers: self.modifiers, }),
        )
      }
      Pending(position~) =>
        self.dispatch_mouse_event(
          Move({ position, modifiers: self.modifiers, }),
        )
      Submit(paths~, position~) => {
        if self.app.is_external_drag() {
          external_paths.value = Some({ paths, })
        }
        self.dispatch_mouse_event(
          Up({ button: Left, position, modifiers: self.modifiers, }),
        )
        // 松开后拖动结束，没有元素接收时载荷随之作废（`dispatch_mouse_event` 已经
        // 结束了它）；重绘让提示消失
        self.refresh()
      }
      Exited => {
        let was_dragging = self.app.end_active_drag()
        // 鼠标留在窗口外，悬停一并清掉（悬停监听者收到离开）
        self.mouse_exited()
        if was_dragging {
          self.refresh()
        }
      }
    }
  })
}

// ---- 前台状态 ----

///|
/// 窗口是否在前台（拥有键盘焦点）。没有平台层时恒为 `true`。例如：回复完成时
/// 只有窗口不在前台才发系统通知。
pub fn Window::is_active(self : Window) -> Bool {
  self.active
}

///|
/// 平台层在窗口得到或失去键盘焦点时调用。状态变了才会整体重绘并通知观察者。
pub fn Window::set_active(self : Window, active : Bool) -> Unit {
  guard self.active != active else { return }
  self.app.update(() => {
    if !active {
      self.cancel_touch()
      self.cancel_pointers()
      self.end_touch_selection()
      self.cancel_gestures(self.gestures.target)
      // 系统只把松开送给有键盘焦点的窗口
      self.release_keys()
      self.dismiss_popups()
    }
    self.active = active
    self.focus_revision += 1
    self.refresh()
    for entry in self.active_observers.copy() {
      (entry.1)(active, self, self.app)
    }
  })
}

///|
/// 窗口进入或离开前台时调用 `f`，参数是新的状态。
pub fn Window::observe_active(
  self : Window,
  f : (Bool, Window, App) -> Unit,
) -> Subscription {
  let key = self.app.next_id()
  self.active_observers.push((key, f))
  { cancel: Some(() => self.active_observers.retain(entry => entry.0 != key)), }
}

// ---- 焦点 ----

///|
pub fn Window::focus(self : Window, id : Int32) -> Unit {
  if self.inert {
    return
  }
  if self.focused != Some(id) {
    self.focused = Some(id)
    self.focus_revision += 1
    self.clear_pending_keystrokes()
    self.refresh()
  }
}

///|
pub fn Window::blur(self : Window) -> Unit {
  if self.inert {
    return
  }
  if self.focused is Some(_) {
    self.focused = None
    self.focus_revision += 1
    self.clear_pending_keystrokes()
    self.refresh()
  }
}

///|
/// 阻止正在分发的事件的默认动作（与 GPUI 的 `Window::prevent_default` 相同）。
/// 目前的默认动作：可获得焦点的元素（`Div::track_focus`）在鼠标按下时获得焦点，
/// 外层可获得焦点的元素在内层已经取得焦点后不再抢，元素的按下样式（`Div::active`、
/// `group_active`）也只在没人阻止时生效。
///
/// 鼠标按下的冒泡阶段由内向外分发，同一个元素自己的 `on_mouse_down` 先于它自己
/// 的获得焦点：元素想按下时不拿焦点（按钮、复选框那样）就在自己的 `on_mouse_down`
/// 里调用它；里面的元素调用，外层的也不会拿焦点。每个事件开始分发时清掉。
pub fn Window::prevent_default(self : Window) -> Unit {
  self.default_prevented = true
}

///|
/// 正在分发的事件的默认动作是否已经被阻止，见 `Window::prevent_default`。
pub fn Window::default_prevented(self : Window) -> Bool {
  self.default_prevented
}

///|
/// 按 Tab 顺序把焦点移到下一个（`reverse` 时为上一个）停靠点：先按 `tab_index`
/// （每个 `Div::tab_group` 里单独数），相同的按绘制顺序，见 `tab_stop.mbt`；
/// 焦点不在 Tab 顺序里（没有焦点，或焦点元素这一帧没有画出来）时取第一个（最后一个），
/// 到头了绕回另一头。焦点在不是停靠点的元素（比如容器）上时，从它所在的位置往后找。
/// 焦点在焦点陷阱（`Div::focus_trap`）里时只在这个陷阱里的停靠点之间循环，顺序
/// 同上，嵌套时是最内层的陷阱；陷阱里没有停靠点时焦点留在容器上。
pub fn Window::focus_next(self : Window, reverse~ : Bool = false) -> Unit {
  let trap = self.active_trap_node()
  let target = match trap {
    Some(node) => {
      let members = self.focus_ids_within(node)
      let accept = id => members.contains(id)
      if reverse {
        self.tab_stops.prev(self.focused, accept~)
      } else {
        self.tab_stops.next(self.focused, accept~)
      }
    }
    None =>
      if reverse {
        self.tab_stops.prev(self.focused)
      } else {
        self.tab_stops.next(self.focused)
      }
  }
  match target {
    Some(id) => self.focus(id)
    None =>
      if trap is Some(node) && self.dispatch_nodes[node].trap is Some(trap) {
        self.focus(trap.handle.id)
      }
  }
}

// ---- 键盘分发树 ----

///|
fn Window::push_dispatch_node(
  self : Window,
  focus : FocusHandle?,
  context : KeyContext?,
  key_down : Array[(KeyDownEvent, Window, App) -> Unit],
  actions : Array[(Action, (Window, App) -> Unit)],
  capture_actions : Array[(Action, (Window, App) -> Unit)],
  focus_listeners : Array[FocusNodeListener],
  keys? : KeyListeners,
  trap? : FocusTrap,
) -> Unit {
  self.next_dispatch_nodes.push({
    parent: self.dispatch_current,
    focus_id: focus.map(handle => handle.id),
    focus,
    focus_listeners,
    context,
    key_down,
    keys,
    actions,
    capture_actions,
    trap,
  })
  self.dispatch_current = self.next_dispatch_nodes.length() - 1
}

///|
fn Window::pop_dispatch_node(self : Window) -> Unit {
  self.dispatch_current = self.next_dispatch_nodes[self.dispatch_current].parent
}

///|
/// 从获得焦点的节点到根节点的路径；焦点元素不在上一帧的树里时只有根节点。
fn Window::focus_path(self : Window) -> Array[Int32] {
  self.dispatch_path_from(self.focused)
}

///|
/// 从焦点句柄编号为 `focus_id` 的节点到根节点的路径；没有这个节点时只有根节点。
fn Window::dispatch_path_from(self : Window, focus_id : Int32?) -> Array[Int32] {
  let mut node = 0
  if focus_id is Some(id) {
    for i, n in self.dispatch_nodes {
      if n.focus_id == Some(id) {
        node = i
        break
      }
    }
  }
  let path = []
  while node >= 0 {
    path.push(node)
    node = self.dispatch_nodes[node].parent
  }
  path
}

///|
/// 焦点路径（从内到外）上带按键上下文的节点，按从外到内排好的上下文（GPUI 的
/// context stack）。
fn Window::context_stack(
  self : Window,
  path : Array[Int32],
) -> Array[KeyContext] {
  let stack = []
  for i = path.length() - 1; i >= 0; i = i - 1 {
    if self.dispatch_nodes[path[i]].context is Some(context) {
      stack.push(context)
    }
  }
  stack
}

///|
/// 绑定在上下文栈 `stack`（从外到内）下的深度，与 GPUI 的 `Keymap::binding_enabled`
/// 相同：没有上下文的绑定算在最深处，深度是 `stack.length()`，所以压过所有有上下文
/// 的绑定；有上下文的取谓词生效的最深层数（`KeyBindingContextPredicate::depth_of`）；
/// 栈里没有哪一层满足谓词时不生效，返回 -1。深度相同的，后登记的优先。
fn binding_depth(binding : KeyBinding, stack : Array[KeyContext]) -> Int32 {
  match binding.context_predicate {
    None => stack.length()
    Some(predicate) =>
      match predicate.depth_of(stack) {
        Some(depth) => depth
        None => -1
      }
  }
}

///|
/// 在焦点路径（从焦点到根）上分发动作：先从外向内调用 `capture_action`，有人
/// 停止传递就算处理掉；再从内向外调用用 `on_action` 注册了它的元素，默认第一个
/// 处理就停；处理函数里调用 `Window::propagate` 则继续交给更外层（同一个元素上
/// 后面登记的也算）。返回是否有人处理：所有处理函数都选择继续传递时没有人
/// 处理，返回 `false`。
fn Window::dispatch_action_on_path(
  self : Window,
  action : Action,
  path : Array[Int32],
) -> Bool {
  self.propagate = true
  for i = path.length() - 1; i >= 0; i = i - 1 {
    for entry in self.dispatch_nodes[path[i]].capture_actions {
      if entry.0 == action {
        (entry.1)(self, self.app)
        if !self.propagate {
          return true
        }
      }
    }
  }
  for node in path {
    for entry in self.dispatch_nodes[node].actions {
      if entry.0 == action {
        // 冒泡阶段默认停止传递，处理函数要继续往外传就调用 `Window::propagate`
        self.propagate = false
        (entry.1)(self, self.app)
        if !self.propagate {
          return true
        }
      }
    }
  }
  false
}

///|
/// 在动作的处理函数里调用：这个处理函数没有处理完，让动作继续交给焦点路径上
/// 更外层的处理函数（与 GPUI 的 `cx.propagate()` 相同）。比如列表的 Escape 先
/// 关掉自己的搜索，没有可关的就交给外层的下拉框。只对冒泡阶段的 `on_action`
/// 有效；`capture_action` 照旧，要用 `stop_propagation` 才算处理掉。所有处理
/// 函数都传递下去时，按键绑定会接着试下一个动作，最后交给 `on_key_down`。
pub fn Window::propagate(self : Window) -> Unit {
  self.propagate = true
}

///|
/// 从焦点元素开始向外分发动作，交给第一个注册了它的元素。返回是否有人处理。
pub fn Window::dispatch_action(self : Window, action : Action) -> Bool {
  self.app.update(() => self.dispatch_action_on_path(action, self.focus_path()))
}

///|
/// 分发按键：先把它和挂起的按键序列一起匹配（`key_sequence.mbt`），序列还没走完就
/// 挂起、吃掉这次按键；整体匹配到绑定时按优先级依次分发它们的动作，有人处理就停
/// （与 GPUI 一致：优先的动作没人注册时轮到下一个）；都没人处理时，从焦点元素向外
/// 调用 `capture_key_down`、`on_key_down` 监听者。随后 Tab 切换焦点，单按 Escape 交给顶层
/// 返回处理器。返回事件是否被处理。
///
/// 宿主之后要用 `Window::dispatch_key_up` 送松开；软键盘这类没有松开的用
/// `Window::dispatch_soft_key`。
pub fn Window::dispatch_key_down(self : Window, event : KeyDownEvent) -> Bool {
  if self.is_blocked() {
    return false
  }
  self.app.update(() => {
    self.hold_key(event)
    self.default_prevented = false
    self.set_input_modality(true)
    let m = event.keystroke.modifiers
    let return_key = if event.keystroke.key == "enter" && m == Modifiers::none() {
      match self.keyboard_options() {
        Some(options) => options.return_key
        None => Default
      }
    } else {
      Default
    }
    if return_key is Newline {
      self.dispatch_ime_commit("\n")
      return true
    }
    let path = self.focus_path()
    let matched = self.advance_key_sequence(event.keystroke, path)
    // 序列走不通时，挂起的按键已经重放过，重放可能移动了焦点
    let path = self.focus_path()
    match matched {
      Pending(..) => return true
      Bound(bindings) =>
        for binding in bindings {
          if self.dispatch_action_on_path(binding.action, path) {
            return true
          }
        }
      Unmatched => ()
    }
    self.run_key_down_listeners(event, path)
    if self.propagate && return_key is Next {
      // 监听者也可以自行移交焦点或阻止默认动作。
      if !self.default_prevented && self.accepts_text_input() {
        self.focus_next()
      }
      return true
    }
    if self.propagate &&
      event.keystroke.key == "tab" &&
      !m.control &&
      !m.alt &&
      !m.platform {
      self.focus_next(reverse=m.shift)
      return true
    }
    if self.propagate &&
      !self.default_prevented &&
      !event.is_held &&
      event.keystroke.key == "escape" &&
      m == Modifiers::none() {
      return self.dispatch_back(Invoked)
    }
    // 没被绑定和监听者处理的可打印字符交给获得焦点的输入框
    if self.propagate &&
      !m.control &&
      !m.platform &&
      event.keystroke.key_char is Some(text) &&
      is_printable(text) &&
      self.active_input_handler() is Some(handler) {
      self.input_reveal.typed = true
      (handler.replace_text)(None, text)
      return true
    }
    !self.propagate
  })
}

///|
/// 当前获得焦点的焦点句柄编号。
pub fn Window::focused_id(self : Window) -> Int32? {
  self.focused
}
