// 界面测试的入口：在没有窗口的情况下运行应用，注入输入，推进时间，按检查树
// 断言。运行时参照 GPUI 的 `TestAppContext`（确定性调度、假时钟、假平台），写
// 测试用的 API 参照 Flutter 的 `WidgetTester`。
//
// 每个测试环境有自己的应用，默认开一个窗口，测试之间不共享状态。`open_window`
// 在同一个应用里再开窗口，每个 `Tester` 操作其中一个窗口：
// - 时钟从 0 开始，只在 `pump`、`pump_and_settle` 时前进；
// - 后台任务不起线程，在 `run_until_parked` 时按种子决定的顺序在当前线程上执行；
// - 默认加载方块测试字体（见 `test_font`），排版不受本机字体影响；
// - 剪贴板、文件选择、桌面通知都是假的，测试可以读取记录；
// - 输入框的光标不闪烁、滚动条常显（不渐变），动画能停下来。

///|
/// 测试用的字体。
pub(all) enum Fonts {
  /// 方块测试字体：每个字符都是 1em 宽的方块，结果在各平台一致
  Block
  /// 本机系统字体：离屏渲染出来能看到真实文字，换台机器排版结果可能不同
  System
  /// 不加载字体：文字不占宽度、不画出来，场景里只有图形和图标
  Empty
}

///|
/// 输入方式。
#derive(Eq, Debug)
pub(all) enum InputMode {
  /// 桌面：点按前先移过去（有悬停），连击、右键
  Mouse
  /// 触屏：和移动端宿主一样，轻点一次交付按下和松开，之后没有悬停
  Touch
}

///|
/// 每一帧的时长（60 帧每秒），`pump_and_settle` 推进动画时用。
pub const FRAME_MS : Double = 1000.0 / 60.0

///|
struct Tester {
  app : @ui.App
  window : @ui.Window
  clock : Ref[Double]
  seed : UInt64
  mut width : Float
  mut height : Float
  scale : Float
  input : InputMode
  mut appearance : @ui.WindowAppearance
  env : Env
  clipboard : FakeClipboard
  notifications : Array[(String, String)]
  text_input : FakeTextInput
  /// 假窗口系统里的这个窗口，见 `desktop.mbt`
  native : FakeFrame
}

///|
/// 同一个测试环境里各个窗口共享的状态。
priv struct Env {
  /// 开着的窗口，按打开的顺序
  windows : Array[Tester]
  mut direction : @ui.LayoutDirection
  mut allow_pending : Bool
  mut file_picker : @ui.FileSelection
  /// 异步任务里没有任务接的错误，见 `Tester::take_task_errors`
  task_errors : Array[(Error, SourceLoc)]
  /// 开着的假文件对话框，按打开的顺序
  file_prompts : Array[FakeFilePrompt]
  /// 最近一次拖出窗口的拖动
  mut drag_out : FakeDragOut?
  /// `set_displays` 之后才有
  mut desktop : FakeDesktop?
  /// 从头启动时照原样再用，见 `Tester::restart`
  fonts : Fonts
  text_scale : Float
  setup : ((@ui.App) -> Unit)?
  /// 重新启动之后的测试环境，之后的检查和清理都交给它
  mut restarted : Tester?
  /// 见 `Tester::serve_workers`
  mut workers : @worker.Simulation?
}

///|
/// 方块测试字体，所有 `Tester` 共用一份。
let block_font : Ref[Bytes?] = Ref(None)

///|
/// 新建测试环境。`setup` 在打开窗口之前调用，用来登记按键绑定、组件库等
/// （例如 `@kit.setup`）。`text_scale` 是系统的文字缩放倍数。`saved_state` 是上次运行时
/// `Tester::save_state` 返回的文字，应用像被系统回收以后重新打开那样启动。
pub fn Tester::new(
  width~ : Float = 800.0,
  height~ : Float = 600.0,
  scale~ : Float = 1.0,
  seed~ : UInt64 = 0UL,
  fonts~ : Fonts = Block,
  input~ : InputMode = Mouse,
  appearance~ : @ui.WindowAppearance = Light,
  direction~ : @ui.LayoutDirection = Ltr,
  text_scale~ : Float = 1.0,
  saved_state~ : String = "",
  setup? : (@ui.App) -> Unit,
) -> Tester {
  let app = @ui.App::new()
  let clock = Ref(0.0)
  app.set_clock(() => clock.val)
  app.set_deterministic_background(seed)
  // 通道替身的结果走应用的定时器，和真机一样在下一轮事件里交付，pump 时推进。
  @channel.set_mock_scheduler(Some(f => app.after(0.0, _ => f()) |> ignore))
  app.set_caret_blink(false)
  // 滚动条常显：不渐变、不请求帧，动画才能停下来；测淡入淡出的用例自己切回
  // `WhenScrolling`
  app.set_scrollbar_visibility(Always)
  app.set_system_reduce_motion(false)
  app.set_system_layout_direction(direction)
  app.set_system_text_scale(text_scale)
  match fonts {
    Block => {
      let data = match block_font.val {
        Some(data) => data
        None => {
          let data = test_font()
          block_font.val = Some(data)
          data
        }
      }
      app.text_system().load_font(data)
      app.text_system().set_default_family(TEST_FONT_FAMILY)
    }
    System => app.text_system().load_system_fonts() |> ignore
    Empty => ()
  }
  let clipboard = FakeClipboard::new()
  clipboard.install(app)
  let notifications = []
  app.set_desktop(notify=(title, body) => notifications.push((title, body)))
  let task_errors = []
  app.set_task_error_handler((err, loc) => task_errors.push((err, loc)))
  app.restore_state(saved_state)
  if setup is Some(setup) {
    setup(app)
  }
  let env : Env = {
    windows: [],
    direction,
    allow_pending: false,
    file_picker: Cancelled,
    task_errors,
    file_prompts: [],
    drag_out: None,
    desktop: None,
    fonts,
    text_scale,
    setup,
    restarted: None,
    workers: None,
  }
  app.set_file_dialogs(choose=_ => env.file_picker, prompt=(
    request,
    window,
    done,
  ) => env.open_file_prompt(request, window, done))
  app.set_drag_out((request, window) => {
    env.drag_out = Some({ request, source: window, inside: None, })
  })
  let window = @ui.Window::new(app)
  let tester : Tester = {
    app,
    window,
    clock,
    seed,
    width,
    height,
    scale,
    input,
    appearance,
    env,
    clipboard,
    notifications,
    text_input: FakeTextInput::new(window),
    native: FakeFrame::new(),
  }
  tester.attach()
  app.set_lifecycle(Active)
  tester
}

///|
/// 窗口登记进测试环境，成为活动窗口。
fn Tester::attach(self : Tester) -> Unit {
  self.window.set_appearance(self.appearance)
  self.window.set_inspect(true)
  self.text_input.after_edit = () => self.pump()
  self.env.windows.push(self)
  self.make_active()
}

///|
/// 在同一个应用里再开一个窗口，返回操作它的 `Tester`。时钟、后台任务、剪贴板、
/// 通知、文件选择和原来的共享；`pump`、`pump_and_settle` 推进所有窗口，测试
/// 结束时一起检查、释放。新窗口成为活动窗口（拿到键盘焦点），大小和外观默认
/// 和这个窗口一样。
pub fn Tester::open_window(
  self : Tester,
  width? : Float,
  height? : Float,
  appearance? : @ui.WindowAppearance,
) -> Tester {
  let window = @ui.Window::new(self.app)
  let tester : Tester = {
    ..self,
    window,
    width: width.unwrap_or(self.width),
    height: height.unwrap_or(self.height),
    appearance: appearance.unwrap_or(self.appearance),
    text_input: FakeTextInput::new(window),
    native: FakeFrame::new(),
  }
  tester.attach()
  tester.pump()
  tester
}

///|
/// 关掉这个窗口：释放它，之后不再推进、检查它，这个 `Tester` 也不要再用。关掉
/// 的是活动窗口时，最后打开的那个窗口成为活动窗口。
pub fn Tester::close_window(self : Tester) -> Unit {
  let windows = self.env.windows
  windows.retain(w => !physical_equal(w.window, self.window))
  let was_active = self.window.is_active()
  self.window.dispose()
  if was_active && windows.last() is Some(last) {
    last.make_active()
  }
  self.pump()
}

///|
/// 让这个窗口成为活动窗口（拿到键盘焦点），其余窗口失去焦点，画一帧。
pub fn Tester::activate(self : Tester) -> Unit {
  self.make_active()
  self.pump()
}

///|
fn Tester::make_active(self : Tester) -> Unit {
  // 先让别的窗口失去焦点，再让这个得到，和平台上的顺序一样
  for other in self.env.windows {
    if !physical_equal(other.window, self.window) {
      other.window.set_active(false)
    }
  }
  self.window.set_active(true)
}

///|
pub fn Tester::app(self : Tester) -> @ui.App {
  self.app
}

///|
pub fn Tester::window(self : Tester) -> @ui.Window {
  self.window
}

///|
/// 这个测试环境的种子（`run` 的每一轮不同）。
pub fn Tester::seed(self : Tester) -> UInt64 {
  self.seed
}

///|
/// 窗口的逻辑尺寸（宽、高），`resize` 之后是新的尺寸。
pub fn Tester::size(self : Tester) -> (Float, Float) {
  (self.width, self.height)
}

///|
/// 设备像素和逻辑像素的比例（`Tester::new` 的 `scale`）。
pub fn Tester::scale(self : Tester) -> Float {
  self.scale
}

///|
pub fn Tester::input_mode(self : Tester) -> InputMode {
  self.input
}

///|
pub fn Tester::appearance(self : Tester) -> @ui.WindowAppearance {
  self.appearance
}

///|
pub fn Tester::direction(self : Tester) -> @ui.LayoutDirection {
  self.env.direction
}

///|
/// 假时钟的当前时间，毫秒。
pub fn Tester::now(self : Tester) -> Double {
  self.clock.val
}

///|
/// 新建视图作为窗口的根，画一帧，返回视图实体。
pub fn[V : @ui.Render] Tester::mount(
  self : Tester,
  build : (@ui.Context[V]) -> V,
) -> @ui.Entity[V] {
  let entity = self.app.new_entity(build)
  self.window.set_root(entity)
  self.pump()
  entity
}

///|
/// 没有自己状态的界面：`build` 每次重画时调用，返回根元素。用于直接测试组件，
/// 状态放在测试里的 `Ref` 或数组中。`build` 读的状态变了框架并不知道，改完
/// 要调用 `redraw`。
pub fn Tester::mount_element(
  self : Tester,
  build : () -> @ui.AnyElement,
) -> Unit {
  self.window.set_root(self.app.new_entity(_ => ElementView::{ build, }))
  self.pump()
}

///|
priv struct ElementView {
  build : () -> @ui.AnyElement
}

///|
impl @ui.Render for ElementView with fn render(self, _window, _cx) {
  (self.build)()
}

///|
/// 整个窗口重画（相当于 `window.refresh()` 之后画一帧）。`mount_element` 的
/// `build` 读的状态变了以后调用。
pub fn Tester::redraw(self : Tester) -> Unit {
  self.window.refresh()
  self.pump()
}

///|
/// 读取视图状态（相当于 `entity.read(app)`）。
pub fn[V] Tester::read(self : Tester, entity : @ui.Entity[V]) -> V {
  entity.read(self.app)
}

///|
/// 修改视图状态（相当于 `entity.update(app, f)`），之后画一帧。
pub fn[V, R] Tester::update(
  self : Tester,
  entity : @ui.Entity[V],
  f : (V, @ui.Context[V]) -> R,
) -> R {
  let result = entity.update(self.app, f)
  self.pump()
  result
}

///|
/// 改变窗口大小（逻辑像素），画一帧。
pub fn Tester::resize(self : Tester, width : Float, height : Float) -> Unit {
  self.width = width
  self.height = height
  self.pump()
}

///|
/// 切换浅色或深色外观，画一帧。
pub fn Tester::set_appearance(
  self : Tester,
  appearance : @ui.WindowAppearance,
) -> Unit {
  self.appearance = appearance
  self.window.set_appearance(appearance)
  self.pump()
}

///|
/// 模拟移动端铺满屏幕时被系统占住的地方，画一帧：`safe_area` 是状态栏、刘海和手势条，
/// `keyboard` 是软键盘从屏幕底边量起的高度。不传的是 0，见 `Window::insets`。
pub fn Tester::set_insets(
  self : Tester,
  safe_area~ : @scene.Edges = @scene.Edges::all(0.0),
  keyboard~ : Float = 0.0,
) -> Unit {
  self.window.set_insets({
    safe_area,
    ime: { ..@scene.Edges::all(0.0), bottom: keyboard, },
  })
  self.pump()
}

///|
/// 切换布局方向（整个应用），画一帧。
pub fn Tester::set_direction(
  self : Tester,
  direction : @ui.LayoutDirection,
) -> Unit {
  self.env.direction = direction
  self.app.set_system_layout_direction(direction)
  self.pump()
}

///|
/// 改系统的文字缩放倍数（整个应用），画一帧。应用自己调用过 `App::set_text_scale` 时
/// 和真机一样不起作用。
pub fn Tester::set_text_scale(self : Tester, scale : Float) -> Unit {
  self.app.set_system_text_scale(scale)
  self.pump()
}

///|
/// 窗口脏了就画，画到不再脏为止（焦点、焦点陷阱这类变化在帧末处理，会让窗口
/// 再脏一次，真实平台也会紧接着再画一帧），返回是否画了。
fn Tester::frame(self : Tester) -> Bool {
  let mut drawn = false
  for _ in 0..<8 {
    guard self.window.render_root(self.width, self.height, self.scale) else {
      break
    }
    drawn = true
  }
  self.text_input.sync()
  drawn
}

///|
/// 每个窗口各自 `frame`，返回是否有窗口画了。
fn Env::frame(self : Env) -> Bool {
  let mut drawn = self.sync_desktop()
  for tester in self.windows.copy() {
    drawn = tester.frame() || drawn
  }
  drawn
}

///|
/// 每个窗口调用到点的帧请求，返回是否有窗口到点。
fn Env::advance_time(self : Env) -> Bool {
  let mut due = false
  for tester in self.windows.copy() {
    due = tester.window.advance_time() || due
  }
  due
}

///|
/// 所有窗口里最早的帧请求。
fn Env::next_frame_at(self : Env) -> Double? {
  let mut next = None
  for tester in self.windows {
    next = earliest(next, tester.window.next_frame_at())
  }
  next
}

///|
/// 时钟前进 `ms` 毫秒，交付完成的后台任务、到点的定时器和消息流，执行可以继续的
/// 异步任务（`@ui.App::spawn`），到了请求的时间就画一帧。所有窗口都推进。不执行还没开始的后台任务，见
/// `run_until_parked`。
pub fn Tester::pump(self : Tester, ms~ : Double = 0.0) -> Unit {
  self.clock.val += ms
  self.app.poll_background() |> ignore
  self.env.advance_time() |> ignore
  self.env.frame() |> ignore
}

///|
/// 时钟不动，把能做的都做完：执行所有已提交的后台任务（按种子决定的顺序）并
/// 交付，调用到点的定时器，交付消息流，画帧，直到没有新的事情发生。
/// 动画请求的下一帧只推进一次：时钟不动，再画也是同一帧。
pub fn Tester::run_until_parked(self : Tester) -> Unit {
  let mut ticked = false
  for _ in 0..<10000 {
    let delivered = self.app.poll_background()
    let due = !ticked && self.env.advance_time()
    ticked = ticked || due
    let drawn = self.env.frame()
    if delivered == 0 && !due && !drawn {
      return
    }
  }
  abort(
    "run_until_parked：一万轮之后仍有新的工作，可能是零延迟的定时器互相触发",
  )
}

///|
/// 反复推进时钟到下一个定时器或下一帧（动画每帧前进 `FRAME_MS`），直到没有
/// 定时器、没有帧请求为止。超过 `timeout` 毫秒还没停下来时报错，说明是什么
/// 一直没停（例如无限转圈的加载动画）。消息流不在等待之列。
pub fn Tester::pump_and_settle(
  self : Tester,
  timeout~ : Double = 10000.0,
) -> Unit raise TesterError {
  let start = self.clock.val
  while true {
    self.run_until_parked()
    let next = earliest(self.env.next_frame_at(), self.app.next_timer_at())
    guard next is Some(at) else { return }
    let target = if at <= self.clock.val {
      self.clock.val + FRAME_MS
    } else {
      at
    }
    if target - start > timeout {
      raise Unsettled(pending=self.describe_pending())
    }
    self.clock.val = target
  }
}

///|
fn earliest(a : Double?, b : Double?) -> Double? {
  match (a, b) {
    (Some(x), Some(y)) => Some(x.min(y))
    (Some(x), None) => Some(x)
    (None, y) => y
  }
}

///|
/// 还在进行的工作，报错时用。
fn Tester::describe_pending(self : Tester) -> String {
  let parts = []
  let now = self.clock.val
  let windows = self.env.windows
  for i, tester in windows {
    if tester.window.next_frame_at() is Some(at) {
      let which = if windows.length() > 1 { "第 \{i + 1} 个" } else { "" }
      parts.push(
        "\{which}窗口请求在 \{(at - now).to_int()} 毫秒后再画一帧（动画还在进行）",
      )
    }
  }
  let work = self.app.pending_work()
  if work.timers > 0 {
    let first = match self.app.next_timer_at() {
      Some(at) => "，最早的在 \{(at - now).to_int()} 毫秒后"
      None => ""
    }
    parts.push("\{work.timers} 个定时器\{first}")
  }
  if work.background > 0 {
    parts.push("\{work.background} 个后台任务")
  }
  if work.streams > 0 {
    parts.push("\{work.streams} 个消息流还在收听")
  }
  let tasks = self.app.pending_tasks()
  if !tasks.is_empty() {
    let places = tasks.map(loc => loc.to_string())
    parts.push(
      "\{tasks.length()} 个异步任务还没结束（启动于 \{places.join("、")}）",
    )
  }
  if parts.is_empty() {
    "没有"
  } else {
    parts.join("；")
  }
}

///|
/// 允许测试结束时还有没完成的工作（例如一直在转的加载动画），见 `run`。
pub fn Tester::allow_pending(self : Tester) -> Unit {
  self.env.allow_pending = true
}

///|
/// 异步任务里没有任务接的错误，按发生的顺序，取走后清空。测试结束时还有没取走的，
/// 测试失败。应用自己调用过 `@ui.App::set_task_error_handler` 时这里没有。
pub fn Tester::take_task_errors(self : Tester) -> Array[Error] {
  let errors = self.env.task_errors.map(entry => entry.0)
  self.env.task_errors.clear()
  errors
}

///|
/// 测试结束：把能做的做完，检查没有遗留的定时器、帧请求、后台任务、消息流和异步
/// 任务，也没有没人接的错误，再释放所有窗口。`run` 会自动调用。
pub fn Tester::finish(self : Tester) -> Unit raise TesterError {
  if self.env.restarted is Some(next) {
    return next.finish()
  }
  self.run_until_parked()
  let work = self.app.pending_work()
  let idle = work == { background: 0, timers: 0, streams: 0, } &&
    self.app.pending_tasks().is_empty() &&
    self.env.next_frame_at() is None
  let pending = if idle || self.env.allow_pending {
    None
  } else {
    Some(self.describe_pending())
  }
  let errors = self.env.task_errors.map(entry => {
    "\{entry.0}（任务启动于 \{entry.1}）"
  })
  self.dispose()
  if !errors.is_empty() {
    raise TaskFailed(errors~)
  }
  if pending is Some(pending) {
    raise PendingAtEnd(pending~)
  }
}

///|
fn Tester::dispose(self : Tester) -> Unit {
  if self.env.restarted is Some(next) {
    return next.dispose()
  }
  for tester in self.env.windows {
    tester.window.dispose()
  }
  self.env.windows.clear()
  @channel.clear_mocks()
  @channel.set_mock_scheduler(None)
  if self.env.workers is Some(workers) {
    self.env.workers = None
    workers.stop()
  }
}

// ---- 假平台 ----

///|
/// 假剪贴板里的文字；其他格式见 `Tester::clipboard_item`。
pub fn Tester::clipboard(self : Tester) -> String? {
  self.clipboard.item.text
}

///|
/// 换掉假剪贴板的内容，只留文字。
pub fn Tester::set_clipboard(self : Tester, text : String?) -> Unit {
  self.clipboard.item = @ui.ClipboardItem::new(text?)
}

///|
/// 发出的桌面通知（标题、正文），按顺序。
pub fn Tester::notifications(self : Tester) -> Array[(String, String)] {
  self.notifications
}

///|
/// 之后阻塞式的文件对话框（`App::choose_files`）返回 `selection`（默认是用户取消）。
/// `Window::prompt_files` 打开的用 `Tester::file_prompts` 回答。
pub fn Tester::set_file_picker_result(
  self : Tester,
  selection : @ui.FileSelection,
) -> Unit {
  self.env.file_picker = selection
}

///|
/// 模拟平台输入法，见 `FakeTextInput`。
pub fn Tester::text_input(self : Tester) -> FakeTextInput {
  self.text_input
}
