///|
priv struct Host {
  window : @ui.Window
  background : @scene.Rgba
  mut init : ((@ui.Window, @ui.App) -> Unit)?
  on_render_error : (String) -> Unit
  mut renderer : @native_gpu.Renderer?
  mut size : (UInt32, UInt32)
  /// 和原生编辑器的同步状态，见 `@ui.PlatformEditor`
  editor : @ui.PlatformEditor
}

///|
// 每个进程只启动一次。即使平台重建视图，应用和根实体也继续存活。
let running : Ref[Host?] = Ref(None)

///|
extern "C" fn clipboard_text() -> String = "gpui_mobile_clipboard_text"

///|
#borrow(text)
extern "C" fn set_clipboard_text(text : String) -> Unit = "gpui_mobile_set_clipboard_text"

///|
pub fn start(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background : @scene.Rgba,
  on_render_error~ : (String) -> Unit = message => abort(message),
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
  )
  let window = @ui.Window::new(app)
  running.val = Some({
    window,
    background,
    init: Some(init),
    on_render_error,
    renderer: None,
    size: (0U, 0U),
    editor: @ui.PlatformEditor::new(window),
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
  app.set_system_layout_direction(if (traits & 4) != 0 { Rtl } else { Ltr })
  if host.init is Some(init) {
    host.init = None
    if app.text_system().load_system_fonts() == 0 {
      println("Moonbow: 没有找到系统字体")
    }
    init(window, app)
  }
  app.poll_background() |> ignore
  window.advance_time() |> ignore
  let synchronous = @host.ANDROID && (traits & 8) != 0
  let ready = host.draw(view, width, height, scale, synchronous) catch {
    @native_gpu.AcquireFailed => {
      window.refresh()
      true
    }
    // EGL_CONTEXT_LOST：下一帧从 CPU 图集重建全部 GPU 资源。
    @native_gpu.PresentFailed(0x300EU) => {
      host.release_renderer()
      window.refresh()
      true
    }
    err => {
      // -1 为正常休眠，-2 通知宿主在帧回调返回后断开窗口，避免重入事件分发。
      (host.on_render_error)("Moonbow: 移动端呈现失败：\{err}")
      return -2.0
    }
  }
  // 保留脏标记，下一次 vsync 使用最新的输入和动画状态，不排队旧场景。
  if !ready {
    return 0.0
  }
  host.sync_input()
  if window.is_dirty() {
    return 0.0
  }
  let next = match (window.next_frame_at(), app.next_timer_at()) {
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
fn Host::draw(
  self : Host,
  view : UInt64,
  width : UInt32,
  height : UInt32,
  scale : Float,
  synchronous : Bool,
) -> Bool raise {
  let window = self.window
  let resized = self.size != (width, height)
  let defer_present = @host.ANDROID &&
    !synchronous &&
    !resized &&
    self.renderer is Some(_)
  let renderer = match self.renderer {
    None => {
      let renderer = @native_gpu.Renderer::new(view, width, height)
      self.renderer = Some(renderer)
      window.refresh()
      renderer
    }
    Some(renderer) => {
      guard renderer.frame_ready(wait=!defer_present) else { return false }
      if resized {
        renderer.resize(width, height)
      }
      renderer
    }
  }
  self.size = (width, height)
  if window.render_root(
      Float::from_uint(width) / scale,
      Float::from_uint(height) / scale,
      scale,
    ) {
    renderer.draw(
      window.scene(),
      window.atlas(),
      self.background,
      defer_present~,
    )
  }
  true
}

///|
fn Host::release_renderer(self : Host) -> Unit {
  if self.renderer is Some(renderer) {
    renderer.release()
    self.renderer = None
  }
}

///|
// 平台识别触摸手势。返回值用于系统返回兜底、面板与列表的手势仲裁。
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
        host.release_renderer()
        host.editor.detach()
      }
    }
    // 后台收到内存警告时先释放 GPU 资源，回到前台由 draw 重建，保留输入和应用状态。
    7 => host.release_renderer()
    14..<=27 => return dispatch_gesture(window, kind, x, y, dx, dy)
    _ => dispatch_touch(window, kind, { x, y, }, dx, dy)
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
    17 => window.dispatch_back(Invoked)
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
fn dispatch_touch(
  window : @ui.Window,
  kind : Int32,
  position : @ui.Point,
  dx : Float,
  dy : Float,
) -> Unit {
  let modifiers = @ui.Modifiers::none()
  match kind {
    3 | 8 => {
      // 轻点或长按胜出时一次交付按下和松开，避免手指抬起时误点新菜单。
      let button : @ui.MouseButton = if kind == 8 { Right } else { Left }
      window.dispatch_mouse_event(Down({ position, button, modifiers, }))
      window.dispatch_mouse_event(Up({ position, button, modifiers, }))
      window.mouse_exited()
    }
    4 | 5 | 6 => {
      window.dispatch_mouse_event(
        ScrollWheel({
          position,
          delta_x: dx,
          delta_y: dy,
          modifiers,
          precise: true,
          touch_phase: match kind {
            4 => Started
            6 => Ended
            _ => Moved
          },
        }),
      )
      if kind == 6 {
        window.mouse_exited()
      }
    }
    _ => abort("未知的移动端事件")
  }
}
