///|
priv struct Host {
  window : @ui.Window
  background : @scene.Rgba
  mut init : ((@ui.Window, @ui.App) -> Unit)?
  renderer : @recovery.Slot[@native_gpu.Renderer]
  notice : RenderNotice
  /// 按视图句柄和物理像素尺寸创建渲染器
  create : (UInt64, UInt32, UInt32) -> @native_gpu.Renderer raise
  mut size : (UInt32, UInt32)
  /// 已经提交的帧，见 `Window::frame_count`；-1 表示要重新提交
  mut presented_frame : Int32
  /// 和原生编辑器的同步状态，见 `@ui.PlatformEditor`
  editor : @ui.PlatformEditor
}

///|
fn Host::new(
  window : @ui.Window,
  init : (@ui.Window, @ui.App) -> Unit,
  background : @scene.Rgba,
  on_render_error : (String) -> Unit,
  create : (UInt64, UInt32, UInt32) -> @native_gpu.Renderer raise,
) -> Host {
  let notice = RenderNotice::new()
  {
    window,
    background,
    init: Some(init),
    renderer: @recovery.Slot::new(
      clock=() => window.app().now(),
      release=renderer => renderer.release(),
      on_error=message => {
        on_render_error("Moonbow: 移动端呈现失败：\{message}")
        notice.fail()
      },
    ),
    notice,
    create,
    size: (0U, 0U),
    presented_frame: -1,
    editor: @ui.PlatformEditor::new(window),
  }
}

///|
// 每个进程只启动一次。即使平台重建视图，应用和根实体也继续存活。
let running : Ref[Host?] = Ref(None)

///|
extern "C" fn clipboard_text() -> String = "gpui_mobile_clipboard_text"

///|
/// 剪贴板里有没有文字，不读内容。
extern "C" fn clipboard_has_text() -> Bool = "gpui_mobile_clipboard_has_text"

///|
#borrow(text)
extern "C" fn set_clipboard_text(text : String) -> Unit = "gpui_mobile_set_clipboard_text"

///|
/// 登记应用，之后由宿主驱动 `frame` 和 `event`。渲染出错时按 `@recovery.Backoff` 的节奏重建，
/// 应用照常运行；立即重建也失败时调用一次 `on_render_error`，默认写进系统日志。
/// `edge_to_edge` 为真时画布铺满屏幕，见 `Window::insets`。
pub fn start(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background : @scene.Rgba,
  edge_to_edge~ : Bool = false,
  on_render_error~ : (String) -> Unit = @native_gpu.log,
) -> Unit {
  app.set_clipboard(
    () => {
      let text = clipboard_text()
      if text.is_empty() {
        None
      } else {
        Some(text)
      }
    },
    set_clipboard_text,
    has_text=() => clipboard_has_text(),
  )
  // 只有一个铺满的窗口，位置、大小由系统决定
  app.set_window_features([])
  let window = @ui.Window::new(app)
  window.set_system_edit_menu(sinks.show_edit_menu is Some(_))
  running.val = Some(
    Host::new(window, init, background, on_render_error, (view, width, height) => {
      @native_gpu.Renderer::new(view, width, height)
    }),
  )
  bind_app_events(
    state => lifecycle(state),
    url => open_link(url),
    () => saved_state(),
    text => restore(text),
  )
  system_bars.sink = Some((status, navigation) => {
    show_system_bars(status, navigation)
  })
  bind_insets(edge_to_edge, (top, right, bottom, left, ime) => {
    set_insets(top, right, bottom, left, ime)
  })
}

///|
pub fn stop() -> Unit {
  running.val = None
}

///|
pub fn defer_reply(reply : () -> Unit) -> Unit {
  if running.val is Some(host) {
    host.window.app().after(0.0, _ => reply()) |> ignore
  } else {
    reply()
  }
}

///|
/// 处理完积压的工作并画一帧。返回多少毫秒之后再调用：0 是下一次垂直同步，-1 是一直休眠，等输入
/// 或后台结果唤醒。
pub fn frame(
  view : UInt64,
  width : UInt32,
  height : UInt32,
  scale : Float,
  traits : Int32,
) -> Double {
  let host = running.val.unwrap()
  let window = host.window
  let app = window.app()
  window.set_appearance(if (traits & 1) != 0 { Dark } else { Light })
  app.set_system_reduce_motion((traits & 2) != 0)
  app.set_system_reduce_transparency((traits & 4) != 0)
  if host.init is Some(init) {
    host.init = None
    if app.text_system().load_system_fonts() == 0 {
      println("Moonbow: 没有找到系统字体")
    }
    init(window, app)
  }
  app.poll_background() |> ignore
  // 等待重建渲染器时没有画面可以更新，动画先停着
  if !host.renderer.is_waiting() {
    window.advance_time() |> ignore
  }
  let synchronous = @host.ANDROID && (traits & 8) != 0
  // 保留脏标记，下一次 vsync 使用最新的输入和动画状态，不排队旧场景。
  if !host.draw(view, width, height, scale, synchronous) {
    return 0.0
  }
  // 弹出、收起键盘时系统接口会占住主线程，刚开始的动画不能把这段时间算进去
  app.hold_motion(() => host.sync_input())
  flush_selection(window)
  host.next_delay()
}

///|
/// 离下一次调用 `frame` 还有多少毫秒，见 `frame`。
fn Host::next_delay(self : Host) -> Double {
  let window = self.window
  let app = window.app()
  let retry = self.renderer.retry_in()
  if retry is None && window.is_dirty() {
    return 0.0
  }
  let frame = match retry {
    Some(ms) => Some(app.now() + ms)
    None => window.next_frame_at()
  }
  let next = match (frame, app.next_timer_at()) {
    (Some(a), Some(b)) => Some(a.min(b))
    (Some(a), None) => Some(a)
    (None, b) => b
  }
  match next {
    Some(t) => (t - app.now()).max(0.0)
    None => -1.0
  }
}

///|
/// 生成一帧并提交。上一帧还在提交、这次什么也没做时返回 false。没有渲染器时照常生成：输入法、
/// 读屏和原生视图都跟着最新的状态走，只是不提交画面。
fn Host::draw(
  self : Host,
  view : UInt64,
  width : UInt32,
  height : UInt32,
  scale : Float,
  synchronous : Bool,
) -> Bool {
  let window = self.window
  let slot = self.renderer
  let resized = self.size != (width, height)
  let deferrable = @host.ANDROID && !synchronous && !resized
  if slot.attempt(renderer => {
      renderer.frame_ready(wait=@host.ANDROID && !deferrable)
    })
    is Some(false) {
    return false
  }
  if resized {
    slot.attempt(renderer => renderer.resize(width, height)) |> ignore
  }
  self.size = (width, height)
  // 首帧和重建后的第一帧同步提交
  let defer_present = deferrable && slot.is_ready()
  let ready = slot.acquire(() => {
    let renderer = (self.create)(view, width, height)
    self.presented_frame = -1
    window.refresh()
    renderer
  })
  window.render_root(
    Float::from_uint(width) / scale,
    Float::from_uint(height) / scale,
    scale,
  )
  |> ignore
  let background = window.background().unwrap_or(self.background)
  flush_background(background)
  flush_system_bars(window)
  // 原生视图的位置和裁剪随这一帧一起生效：先通知宿主，再提交画面
  flush_platform_views(window)
  if ready && self.presented_frame != window.frame_count() {
    let presented = slot.present((renderer, recovering) => {
      renderer.draw(window.scene(), window.atlas(), background, defer_present~)
      if recovering {
        renderer.frame_ready(wait=true) |> ignore
      }
    })
    if presented {
      self.presented_frame = window.frame_count()
      self.notice.present()
    }
  }
  true
}

///|
// 平台识别触摸手势。返回值用于系统返回兜底、面板与列表的手势仲裁；滚动位移（5）返回画面
// 有没有跟着动，宿主推算惯性时返回 false 就该停下。
pub fn event(
  kind : Int32,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
) -> Bool {
  let host = running.val.unwrap()
  let window = host.window
  match kind {
    0 => {
      window.set_active(true)
      window.refresh()
    }
    1 | 2 => {
      window.mouse_exited()
      window.set_modifiers(@ui.Modifiers::none())
      window.set_active(false)
      if kind == 2 {
        // 之后是另一个窗口，这个窗口上的失败不再算数
        host.renderer.release()
        host.renderer.reset()
        host.notice.detach()
        host.editor.detach()
        window.reset_platform_views()
        window.end_touch_selection()
      }
    }
    // 内存警告：清掉没在显示的图片。在后台（x 为 0）时连 GPU 资源一起释放，回到前台由
    // draw 重建，保留输入和应用状态。
    7 => {
      window.app().clear_unused_images()
      if x == 0 {
        host.renderer.release()
      }
    }
    4 | 5 | 6 => return dispatch_scroll(window, kind, { x, y, }, dx, dy)
    14..<=27 => return dispatch_gesture(window, kind, x, y, dx, dy)
    _ => dispatch_touch(window, kind, { x, y, })
  }
  false
}

///|
fn dispatch_gesture(
  window : @ui.Window,
  kind : Int32,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
) -> Bool {
  if single_finger_suppressed(window, kind) {
    return false
  }
  match kind {
    14 => {
      let right = x == 1
      if @host.IOS &&
        right == @ui.LayoutDirection::global(window.app()).start_is_left() {
        return false
      }
      window.dispatch_back(Started(right~, progress=dx))
    }
    15 => window.dispatch_back(Progress(dx))
    16 => window.dispatch_back(Cancelled)
    17 =>
      system_back(
        window,
        @host.OHOS && accessibility_host.subscription is Some(_),
      )
    18 =>
      dy.abs() > dx.abs() && window.dispatch_vertical_pan(Begin({ x, y, }, dy))
    19 => window.dispatch_vertical_pan(Move(y))
    20 => window.dispatch_vertical_pan(End(y, dy))
    21 => window.dispatch_vertical_pan(Cancel)
    22 => window.handles_back()
    23 => window.dispatch_back(Released(dx, dy))
    24 => window.dispatch_touch(Down({ x, y, }))
    25 => window.dispatch_touch(Move({ x, y, }))
    26 => window.dispatch_touch(Up({ x, y, }))
    27 => window.dispatch_touch(Cancel)
    _ => false
  }
}

///|
/// 系统返回。鸿蒙没有读屏的“关闭”动作：`dismiss_first`（鸿蒙且读屏在听）时返回先关最上层
/// 可关闭的弹层，关了（包括业务守卫拒绝关闭、走了取消流程）就到此为止；没有可关闭的
/// 弹层时照常返回。
fn system_back(window : @ui.Window, dismiss_first : Bool) -> Bool {
  (dismiss_first && window.dismiss_accessibility()) ||
  window.dispatch_back(Invoked)
}

///|
/// Android 可选的手指与惯性分离路径。其余输入仍走共享移动宿主。
pub fn android_event(
  kind : Int32,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
) -> Bool {
  guard kind >= 9 && kind <= 13 else { return event(kind, x, y, dx, dy) }
  let window = running.val.unwrap().window
  if single_finger_suppressed(window, kind) {
    return false
  }
  window.dispatch_touch_scroll(
    {
      position: { x, y, },
      delta_x: dx,
      delta_y: dy,
      modifiers: @ui.Modifiers::none(),
      precise: true,
      touch_phase: match kind {
        9 => Started
        11 | 13 => Ended
        _ => Moved
      },
    },
    momentum=kind >= 12,
  )
}

///|
/// 宿主识别出的单指滚动：4 开始、5 位移、6 结束。返回画面有没有跟着动，见
/// `Window::dispatch_scroll`。
fn dispatch_scroll(
  window : @ui.Window,
  kind : Int32,
  position : @ui.Point,
  dx : Float,
  dy : Float,
) -> Bool {
  if single_finger_suppressed(window, kind) {
    return false
  }
  let moved = window.dispatch_scroll({
    position,
    delta_x: dx,
    delta_y: dy,
    modifiers: @ui.Modifiers::none(),
    precise: true,
    touch_phase: match kind {
      4 => Started
      6 => Ended
      _ => Moved
    },
  })
  if kind == 6 {
    window.mouse_exited()
  }
  moved
}

///|
fn dispatch_touch(
  window : @ui.Window,
  kind : Int32,
  position : @ui.Point,
) -> Unit {
  if single_finger_suppressed(window, kind) {
    return
  }
  // 轻点或长按胜出时一次交付按下和松开，避免手指抬起时误点新菜单。
  match kind {
    3 => window.dispatch_tap(position)
    8 => window.dispatch_long_press(position)
    _ => abort("未知的移动端事件")
  }
}
