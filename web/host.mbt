// 浏览器宿主：把页面事件翻译成 `@ui.Window` 的输入，窗口变脏时在动画帧里画出根视图，
// 再交给 JS 渲染器呈现。结构与 `internal/mobile`（移动端）、`platform`（桌面）一致。
//
// JS 一侧只有一个事件入口（`dispatch`），事件种类见 `EV_*`；MoonBit 一侧所有状态都在
// `Host` 里，JS 不保存任何框架状态。

///|
const EV_FRAME : Int32 = 0

///|
const EV_RESIZE : Int32 = 1

///|
const EV_MOUSE_MOVE : Int32 = 2

///|
const EV_MOUSE_DOWN : Int32 = 3

///|
const EV_MOUSE_UP : Int32 = 4

///|
const EV_MOUSE_LEAVE : Int32 = 5

///|
const EV_WHEEL : Int32 = 6

///|
const EV_KEY : Int32 = 7

///|
const EV_IME_PREEDIT : Int32 = 8

///|
const EV_IME_COMMIT : Int32 = 9

///|
const EV_IME_DELETE : Int32 = 10

///|
const EV_FOCUS : Int32 = 11

///|
const EV_SCHEME : Int32 = 12

///|
const EV_MOTION : Int32 = 13

///|
const EV_LANGUAGES : Int32 = 14

///|
const EV_POINTER : Int32 = 15

///|
const EV_TAP : Int32 = 16

///|
const EV_LONG_PRESS : Int32 = 17

///|
const EV_TOUCH_SCROLL : Int32 = 18

///|
const EV_DROP : Int32 = 19

///|
const EV_A11Y_ACTION : Int32 = 20

///|
const EV_A11Y_ACTIVE : Int32 = 21

///|
const EV_IMAGE_DONE : Int32 = 22

///|
const EV_TOUCH_END : Int32 = 23

///|
priv struct Host {
  app : @ui.App
  window : @ui.Window
  background : @scene.Rgba
  gfx : Gfx
  /// 画布的 CSS 尺寸和设备像素比
  mut width : Float
  mut height : Float
  mut dpr : Float
  mut presented_frame : Int32
  mut cursor : @ui.CursorStyle
  mut ime_enabled : Bool
  mut ime_area : @scene.Bounds?
  mut ime_mode : Int32
  /// 这次触摸按下时的焦点和落点，见 `Host::keyboard_after_touch`
  mut touch_focus : Int32?
  mut touch_on_input : Bool
  mut touch_on_clickable : Bool
  /// 读屏订阅：读屏镜像启用时才有
  mut a11y : @ui.Subscription?
}

///|
/// 每个页面只有一个应用。
let running : Ref[Host?] = Ref(None)

///|
/// 修饰键位：1 Ctrl、2 Alt、4 Shift、8 Meta。
fn modifiers_of(bits : Int32) -> @ui.Modifiers {
  {
    control: (bits & 1) != 0,
    alt: (bits & 2) != 0,
    shift: (bits & 4) != 0,
    platform: (bits & 8) != 0,
  }
}

///|
fn point_of(x : Double, y : Double) -> @ui.Point {
  { x: Float::from_double(x), y: Float::from_double(y), }
}

///|
/// 在浏览器里运行 `app`：根视图画在页面的画布上（见 `runtime/moonbow.js`）。
///
/// `init` 里创建根视图，和桌面、移动端的写法一致：
///
/// ```moonbit nocheck
/// fn main {
///   let app = @ui.App::new()
///   @web.run(app, (window, app) => window.set_root(app.new_entity(Counter::new)))
/// }
/// ```
///
/// 页面（`moonbow.js` 的 `start`）在启动 wasm 之前已经取回字体、选好渲染后端。
/// 第一个字体设为默认字体，名字里带 Mono 的字体设为等宽字体。`run` 立即返回，
/// 之后的一切由页面事件驱动。
pub fn run(
  app : @ui.App,
  init : (@ui.Window, @ui.App) -> Unit,
  background~ : @scene.Rgba = @scene.rgb(0xFFFFFFU),
) -> Unit {
  guard running.val is None else { abort("@web.run 只能调用一次") }
  load_fonts(app.text_system())
  install_glyph_provider(app.text_system())
  app.set_clock(js_now)
  app.set_clipboard(
    () => {
      let text = js_clipboard_read()
      if text.is_empty() {
        None
      } else {
        Some(text)
      }
    },
    js_clipboard_write,
  )
  let prefs = js_host_info(4).to_int()
  app.set_system_reduce_motion((prefs & 2) != 0)
  app.set_system_locale_tags(language_tags(js_languages()))
  let window = @ui.Window::new(app)
  window.set_appearance(if (prefs & 1) != 0 { Dark } else { Light })
  let renderer = js_host_info(3).to_int()
  let host : Host = {
    app,
    window,
    background,
    gfx: Gfx::new(renderer),
    width: Float::from_double(js_host_info(0)),
    height: Float::from_double(js_host_info(1)),
    dpr: Float::from_double(js_host_info(2)),
    presented_frame: -1,
    cursor: Arrow,
    ime_enabled: false,
    ime_area: None,
    ime_mode: 0,
    touch_focus: None,
    touch_on_input: false,
    touch_on_clickable: false,
    a11y: None,
  }
  running.val = Some(host)
  window.on_invalidate(() => js_request_frame())
  js_register((kind, a, b, c, d, e, s, t) => dispatch(kind, a, b, c, d, e, s, t))
  app.update(() => init(window, app))
  window.refresh()
  js_request_frame()
}

///|
fn language_tags(text : String) -> Array[String] {
  text
  .split(",")
  .filter(tag => !tag.is_empty())
  .map(tag => tag.to_owned())
  .collect()
}

///|
/// 加载页面提供的字体。第一个字体是默认字体；族名带 `Mono` 的是等宽字体。
fn load_fonts(text : @text.TextSystem) -> Unit {
  let count = js_host_info(5).to_int()
  for i in 0..<count {
    let data = @jsbridge.unpack_bytes(js_font_data(i), js_font_length(i))
    guard text.load_font_family(data) is Some(family) else { continue }
    if i == 0 {
      text.set_default_family(family)
    } else if family.contains("Mono") {
      text.set_monospace_family(family)
    }
  }
}

///|
/// JS 到 MoonBit 的唯一入口。返回 1 表示事件已处理（JS 据此调用 `preventDefault`，
/// 指针事件里表示框架已接管这个触摸序列）。
fn dispatch(
  kind : Int32,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  s : String,
  t : String,
) -> Int32 {
  guard running.val is Some(host) else { return 0 }
  host.app.update(() => host.handle(kind, a, b, c, d, e, s, t))
}

///|
fn Host::handle(
  self : Host,
  kind : Int32,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  s : String,
  t : String,
) -> Int32 {
  let window = self.window
  match kind {
    EV_FRAME => {
      self.frame()
      0
    }
    EV_RESIZE => {
      self.width = Float::from_double(a)
      self.height = Float::from_double(b)
      self.dpr = Float::from_double(c)
      window.refresh()
      0
    }
    EV_MOUSE_MOVE => {
      window.dispatch_mouse_event(
        Move({ position: point_of(a, b), modifiers: modifiers_of(c.to_int()), }),
      )
      0
    }
    EV_MOUSE_DOWN | EV_MOUSE_UP => {
      let button : @ui.MouseButton = match d.to_int() {
        0 => Left
        1 => Middle
        2 => Right
        _ => Other
      }
      let position = point_of(a, b)
      let modifiers = modifiers_of(c.to_int())
      window.dispatch_mouse_event(
        if kind == EV_MOUSE_DOWN {
          Down({ button, position, modifiers, })
        } else {
          Up({ button, position, modifiers, })
        },
      )
      0
    }
    EV_MOUSE_LEAVE => {
      window.mouse_exited()
      0
    }
    EV_WHEEL => {
      let bits = e.to_int()
      window.dispatch_mouse_event(
        ScrollWheel({
          position: point_of(a, b),
          delta_x: Float::from_double(c),
          delta_y: Float::from_double(d),
          modifiers: modifiers_of(bits & 15),
          precise: (bits & 16) != 0,
          touch_phase: Moved,
        }),
      )
      0
    }
    EV_KEY => {
      let bits = e.to_int()
      let modifiers = modifiers_of(bits & 15)
      window.set_modifiers(modifiers)
      // 单独按下或松开修饰键：只更新修饰键状态
      guard !s.is_empty() else { return 0 }
      let handled = window.dispatch_key_down({
        keystroke: {
          modifiers,
          key: s,
          key_char: if t.is_empty() {
            None
          } else {
            Some(t)
          },
        },
        is_held: (bits & 16) != 0,
      })
      if handled {
        1
      } else {
        0
      }
    }
    EV_IME_PREEDIT => {
      window.dispatch_ime_preedit(
        s,
        if a.to_int() < 0 {
          None
        } else {
          Some((a.to_int(), b.to_int()))
        },
      )
      0
    }
    EV_IME_COMMIT => {
      window.dispatch_ime_commit(s)
      0
    }
    EV_IME_DELETE => {
      window.dispatch_ime_delete_surrounding(a.to_int(), b.to_int())
      0
    }
    EV_FOCUS => {
      window.set_active(a != 0.0)
      if a == 0.0 {
        window.mouse_exited()
        window.cancel_pointers()
      }
      0
    }
    EV_SCHEME => {
      window.set_appearance(if a != 0.0 { Dark } else { Light })
      0
    }
    EV_MOTION => {
      self.app.set_system_reduce_motion(a != 0.0)
      0
    }
    EV_LANGUAGES => {
      self.app.set_system_locale_tags(language_tags(s))
      0
    }
    EV_POINTER => {
      let phase : @ui.PointerPhase = match a.to_int() {
        0 => Down
        1 => Move
        2 => Up
        _ => Cancel
      }
      // 落点要在这次触摸改变画面之前看：编辑菜单点一下就没了，按钮也可能换了位置
      if phase is Down {
        let position = point_of(c, d)
        self.touch_focus = window.focused_id()
        self.touch_on_input = window.text_input_contains(position)
        self.touch_on_clickable = window.clickable_contains(position)
      }
      let claimed = window.dispatch_pointer({
        id: b.to_int(),
        phase,
        position: point_of(c, d),
        time: e,
        more: !t.is_empty(),
      })
      if claimed {
        1
      } else {
        0
      }
    }
    EV_TAP => {
      window.dispatch_tap(point_of(a, b))
      0
    }
    EV_LONG_PRESS => {
      window.dispatch_long_press(point_of(a, b))
      0
    }
    EV_TOUCH_END => self.keyboard_after_touch()
    EV_TOUCH_SCROLL => {
      let phase : @ui.TouchPhase = match e.to_int() {
        0 => Started
        1 => Moved
        _ => Ended
      }
      // 返回画面有没有跟着动，JS 推算惯性时靠它停下来
      let moved = window.dispatch_scroll({
        position: { x: Float::from_double(a), y: Float::from_double(b), },
        delta_x: Float::from_double(c),
        delta_y: Float::from_double(d),
        modifiers: @ui.Modifiers::none(),
        precise: true,
        touch_phase: phase,
      })
      if phase is Ended {
        window.mouse_exited()
      }
      if moved {
        1
      } else {
        0
      }
    }
    EV_DROP => {
      // 进入时浏览器还拿不到文件，只知道个数（`d`）：给对应个数的空路径；放下时是各个
      // 文件的 `blob:` 地址，一行一个
      let paths = match a.to_int() {
        0 => Array::makei(d.to_int(), _ => "")
        2 =>
          if s.is_empty() {
            []
          } else {
            s.split("\n").map(p => p.to_owned()).collect()
          }
        _ => []
      }
      let position = point_of(b, c)
      window.dispatch_file_drop(
        match a.to_int() {
          0 => Entered(paths~, position~)
          1 => Pending(position~)
          2 => Submit(paths~, position~)
          _ => Exited
        },
      )
      0
    }
    EV_A11Y_ACTION => if self.a11y_perform(s) { 1 } else { 0 }
    EV_A11Y_ACTIVE => {
      self.set_accessibility(a != 0.0)
      0
    }
    EV_IMAGE_DONE => {
      @image.finish_job(a.to_int(), b.to_int(), c.to_int(), s, t)
      window.refresh()
      0
    }
    _ => 0
  }
}

///|
/// 手指原地抬起时决定软键盘的去留：返回 1 要弹出，2 要收起，0 不动。输入处理器要在
/// 绘制时登记，而浏览器只在用户手势里弹键盘，所以就在这个事件里画完一帧。
fn Host::keyboard_after_touch(self : Host) -> Int32 {
  self.frame()
  let window = self.window
  // 没有输入框在接收文字时 `sync_ime` 已经关掉输入法
  if !window.accepts_text_input() {
    return 0
  }
  // 焦点跟着这次触摸到了一个输入框上（包括弹层里自动聚焦的），或者点在正在输入的控件上
  if window.focused_id() != self.touch_focus || self.touch_on_input {
    return 1
  }
  // 点在别处：按钮、开关等可点的东西保持原状，空白和静态文字收起
  if self.touch_on_clickable {
    0
  } else {
    2
  }
}

///|
/// 一个动画帧：交付后台任务和定时器，推进动画，画出根视图并呈现，同步光标、输入法
/// 和标题，最后安排下一次唤醒。
fn Host::frame(self : Host) -> Unit {
  let window = self.window
  let app = self.app
  app.poll_background() |> ignore
  window.advance_time() |> ignore
  let width = (self.width * self.dpr).round().to_int().max(1)
  let height = (self.height * self.dpr).round().to_int().max(1)
  window.render_root(self.width, self.height, self.dpr) |> ignore
  if self.presented_frame != window.frame_count() {
    self.presented_frame = window.frame_count()
    self.gfx.present(
      window.scene(),
      window.atlas(),
      width,
      height,
      window.background().unwrap_or(self.background),
    )
  }
  self.sync_cursor()
  self.sync_ime()
  if window.take_title() is Some((title, _)) {
    js_set_title(title)
  }
  if window.is_dirty() {
    js_request_frame()
    return
  }
  let next = match (window.next_frame_at(), app.next_timer_at()) {
    (Some(a), Some(b)) => Some(a.min(b))
    (Some(a), None) => Some(a)
    (None, b) => b
  }
  if next is Some(at) {
    js_request_wake((at - app.now()).max(0.0))
  }
}

///|
fn Host::sync_cursor(self : Host) -> Unit {
  let cursor = self.window.cursor_style()
  if cursor != self.cursor {
    self.cursor = cursor
    js_set_cursor(
      match cursor {
        Arrow => 0
        Pointer => 1
        Text => 2
        ResizeColumn => 3
        ResizeRow => 4
      },
    )
  }
}

///|
/// 框架声明的键盘类型换成 JS 一侧的编号（见 `runtime/moonbow.js` 的 `INPUT_MODES`）：
/// 前几种是 `inputmode`，密码框换成 `<input type="password">`。
fn input_mode(options : @ui.KeyboardOptions?) -> Int32 {
  guard options is Some(options) else { return 0 }
  match options.keyboard_type {
    Text => 0
    Number => 1
    Email => 2
    Url => 3
    Decimal => 4
    Password => 5
  }
}

///|
/// 有获得焦点的输入框时开启输入法，并把光标矩形告诉 JS 摆放候选框。
fn Host::sync_ime(self : Host) -> Unit {
  let window = self.window
  let wanted = window.accepts_text_input()
  let reset = window.take_ime_reset() && wanted
  let area = if wanted { window.ime_cursor_bounds() } else { None }
  let mode = input_mode(window.keyboard_options())
  if wanted == self.ime_enabled &&
    !reset &&
    area == self.ime_area &&
    mode == self.ime_mode {
    return
  }
  self.ime_enabled = wanted
  self.ime_area = area
  self.ime_mode = mode
  let rect = area.unwrap_or(@scene.Bounds::new(0.0, 0.0, 0.0, 0.0))
  js_ime_state(
    if wanted {
      1
    } else {
      0
    },
    if reset {
      1
    } else {
      0
    },
    rect.x.to_double(),
    rect.y.to_double(),
    rect.width.to_double(),
    rect.height.to_double(),
    mode,
  )
}
