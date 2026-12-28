///|
/// 状态变更后要做的事。`update` 结束、回到最外层时统一执行，
/// 观察者因此不会看到更新到一半的状态，也不会被重入调用。
priv enum Effect {
  /// 实体调用了 `notify`
  Notify(Int32)
  /// 其他延后执行的工作（事件投递等）
  Callback(() -> Unit)
}

///|
/// 取消订阅的句柄。没有析构函数，需要显式调用 `unsubscribe`；
/// 通过 `Context` 建立的订阅在订阅方实体释放时自动取消。
struct Subscription {
  mut cancel : (() -> Unit)?
}

///|
pub fn Subscription::unsubscribe(self : Subscription) -> Unit {
  if self.cancel is Some(cancel) {
    self.cancel = None
    cancel()
  }
}

///|
/// 应用：持有全部实体的观察关系、效果队列、按键绑定和文字系统。
struct App {
  text_system : @text.TextSystem
  mut next_id : Int32
  /// 被观察实体编号 -> (订阅编号, 回调)
  observers : @hashmap.HashMap[Int32, Array[(Int32, (App) -> Unit)]]
  /// 实体编号 -> 它通过 `Context` 建立的订阅，实体释放时一并取消
  owned : @hashmap.HashMap[Int32, Array[Subscription]]
  effects : Array[Effect]
  mut effect_head : Int32
  /// 队列里已有的 `Notify`，同一实体的多次通知只处理一次
  pending_notifies : @hashset.HashSet[Int32]
  mut update_depth : Int32
  mut flushing : Bool
  windows : Array[Window]
  /// 系统文件对话框，见 `documents.mbt`
  mut file_dialogs : FileDialogs?
  window_requests : Array[WindowRequest]
  mut checking_quit : Bool
  bindings : Array[KeyBinding]
  /// 挂起的按键序列最多等多久（毫秒），见 `App::set_pending_input_timeout`
  mut pending_input_timeout : Double
  /// 哪些挂起的序列会计时，见 `App::set_pending_input_timeout_policy`
  mut pending_input_policy : PendingInputTimeout
  /// 滚动条的显示方式，见 `App::set_scrollbar_visibility`
  mut scrollbar_visibility : ScrollbarVisibility
  /// 剪贴板读写；默认只在进程内保存，平台层换成系统剪贴板
  mut clipboard : (() -> String?, (String) -> Unit)
  /// 剪贴板里有没有文字，见 `App::clipboard_has_text`
  mut clipboard_has_text : () -> Bool
  /// 请系统授权一次粘贴，见 `App::set_paste_request`；没有为 `None`
  mut paste_request : ((Window, Entity[TextInput]) -> Unit)?
  /// 读剪贴板里的图片（统一成 PNG 字节）；默认没有图片
  mut clipboard_image : () -> Bytes?
  /// 读剪贴板里的文件路径（访达里复制的文件）；默认没有
  mut clipboard_files : () -> Array[String]
  /// 多格式的剪贴板读写；`None` 时只能写文字，见 `clipboard.mbt`
  mut clipboard_backend : ClipboardBackend?
  /// 系统当前的键盘布局，见 `keyboard_layout.mbt`
  mut keyboard_layout : KeyboardLayout?
  /// 键盘布局变化的观察者（订阅编号, 回调）
  keyboard_layout_observers : Array[(Int32, (KeyboardLayout?, App) -> Unit)]
  /// 发系统通知（标题, 正文）；默认什么也不做
  mut notifier : (String, String) -> Unit
  /// 设置 Dock 图标的角标文字，空串清除；默认什么也不做
  mut dock_badge : (String) -> Unit
  /// 让 Dock 图标跳动（参数：是否一直跳到用户回来）；默认什么也不做
  mut dock_attention : (Bool) -> Unit
  /// 当前时间（毫秒，单调递增）；默认从创建 `App` 起算，平台层换成系统时钟，
  /// 测试里可以换成假时钟
  mut clock : () -> Double
  /// 动画的时间比 `clock` 慢多少（毫秒），见 `App::hold_motion`
  mut motion_lag : Double
  /// 后台任务的结果通道，第一次提交后台任务时创建，见 `background.mbt`
  mut background : @background.Executor?
  /// 还没交付的后台任务 -> 完成后在主线程调用的回调
  background_callbacks : @hashmap.HashMap[
    @background.TaskId,
    (@background.Job, App) -> Unit,
  ]
  /// 图片的缓存上限和下载，见 `image_cache.mbt`、`image_fetch.mbt`
  images : ImageCache
  /// 正在收听的消息流，按登记顺序，见 `App::listen`
  mut streams : Array[StreamListener]
  /// 还没到点的定时器（编号 -> 定时器），见 `timer.mbt`
  timers : Map[Int32, PendingTimer]
  /// 用 `async fn` 写的任务，见 `task.mbt`
  tasks : Tasks
  /// 减少动态效果，见 `App::reduce_motion`
  mut reduce_motion : Bool
  /// 应用自己设置过 `reduce_motion`，之后不再跟随系统设置
  mut reduce_motion_owned : Bool
  /// 降低透明度，见 `App::reduce_transparency`
  mut reduce_transparency : Bool
  /// 应用自己设置过 `reduce_transparency`，之后不再跟随系统设置
  mut reduce_transparency_owned : Bool
  /// 文字缩放倍数，见 `App::text_scale`
  mut text_scale : Float
  /// 应用自己设置过 `text_scale`，之后不再跟随系统设置
  mut text_scale_owned : Bool
  /// 整个应用的布局方向，见 `LayoutDirection::global`
  mut layout_direction : LayoutDirection
  /// 应用自己设置过布局方向，之后不再跟随系统语言
  mut layout_direction_owned : Bool
  /// 正在进行的拖动（元素的拖动，或从系统拖进窗口的文件），见 `drag_drop.mbt`
  mut active_drag : AnyDrag?
  /// 正在进行的系统拖放（从窗口里往外拖），见 `drag_out.mbt`
  mut drag_out : DragOutSession?
  /// 宿主开始一次系统拖放；`None` 表示平台不支持
  mut drag_out_start : ((DragOutRequest, Window) -> Unit)?
  /// 输入框的光标是否闪烁，见 `App::set_caret_blink`
  mut caret_blink : Bool
  /// 界面语言的状态：系统偏好、支持的语言、当前语言，见 `locale.mbt`
  locale_state : LocaleState
  /// 桌面外壳：应用名、菜单栏、托盘、通知回调，见 `desktop_shell.mbt`、`menu.mbt`
  shell : DesktopShell
  /// 显示器和窗口能力，见 `display.mbt`
  desktop : Desktop
  /// 平台交来的生命周期、链接和恢复的状态，见 `lifecycle.mbt`
  host : HostState
}

///|
pub fn App::new() -> App {
  let memory = MemoryClipboard::new()
  let start = @bench.monotonic_clock_start()
  let app = {
    text_system: @text.TextSystem::new(),
    next_id: 0,
    observers: @hashmap.HashMap([]),
    owned: @hashmap.HashMap([]),
    effects: [],
    effect_head: 0,
    pending_notifies: @hashset.HashSet([]),
    update_depth: 0,
    flushing: false,
    windows: [],
    file_dialogs: None,
    window_requests: [],
    checking_quit: false,
    bindings: [],
    pending_input_timeout: default_pending_input_timeout,
    pending_input_policy: Always,
    scrollbar_visibility: WhenScrolling,
    clipboard: (
      () => memory.item.text,
      text => memory.item = ClipboardItem::new(text~),
    ),
    clipboard_has_text: () => memory.item.text is Some(text) && !text.is_empty(),
    paste_request: None,
    clipboard_image: () => memory.png(),
    clipboard_files: () => memory.item.files,
    clipboard_backend: Some(memory.backend()),
    keyboard_layout: None,
    keyboard_layout_observers: [],
    notifier: (_, _) => (),
    dock_badge: _ => (),
    dock_attention: _ => (),
    clock: () => @bench.monotonic_clock_end(start) / 1000.0,
    motion_lag: 0.0,
    background: None,
    background_callbacks: @hashmap.HashMap([]),
    images: ImageCache::new(),
    streams: [],
    timers: Map([]),
    tasks: Tasks::new(),
    reduce_motion: false,
    reduce_motion_owned: false,
    reduce_transparency: false,
    reduce_transparency_owned: false,
    text_scale: 1.0,
    text_scale_owned: false,
    layout_direction: Ltr,
    layout_direction_owned: false,
    locale_state: LocaleState::new(),
    shell: DesktopShell::new(),
    desktop: Desktop::new(),
    host: HostState::new(),
    active_drag: None,
    drag_out: None,
    drag_out_start: None,
    caret_blink: true,
  }
  app.bind_keys(text_input_bindings(), source=Framework)
  app
}

///|
/// 设置输入框的光标是否闪烁（默认闪烁）。关闭后光标常亮，聚焦的输入框不再每半秒
/// 请求重绘；界面测试用它让动画能停下来（与 Flutter 的
/// `EditableText.debugDeterministicCursor` 相同）。
pub fn App::set_caret_blink(self : App, blink : Bool) -> Unit {
  if self.caret_blink != blink {
    self.caret_blink = blink
    self.refresh_windows()
  }
}

///|
/// 换掉剪贴板的读写函数（平台层接入系统剪贴板时调用）。`has_text` 见
/// `App::clipboard_has_text`，不给时读一次内容来判断。之后只能写文字，其他格式由
/// `App::set_clipboard_backend` 接入。
pub fn App::set_clipboard(
  self : App,
  read : () -> String?,
  write : (String) -> Unit,
  has_text~ : () -> Bool = () => read() is Some(text) && !text.is_empty(),
) -> Unit {
  self.clipboard = (read, write)
  self.clipboard_has_text = has_text
  self.clipboard_backend = None
}

///|
/// 系统不让应用直接读别的应用复制的内容、要用户每次点系统的粘贴按钮授权时（鸿蒙），由平台
/// 层登记。输入框粘贴时读不到内容、剪贴板里又有文字，就调用 `request`；授权后平台把文字
/// 交给 `TextInput::paste_text`。
pub fn App::set_paste_request(
  self : App,
  request : (Window, Entity[TextInput]) -> Unit,
) -> Unit {
  self.paste_request = Some(request)
}

///|
/// 换掉读剪贴板图片和文件路径的函数（平台层接入系统剪贴板时调用，测试里可以
/// 换成假的）。只传其中一个时，另一个保持不变。
pub fn App::set_clipboard_media(
  self : App,
  image? : () -> Bytes?,
  files? : () -> Array[String],
) -> Unit {
  if image is Some(read) {
    self.clipboard_image = read
  }
  if files is Some(read) {
    self.clipboard_files = read
  }
}

///|
/// 换掉发通知、设角标、让 Dock 图标跳动的函数（平台层接入系统时调用，测试里
/// 可以换成假的）。只传其中几个时，其余保持不变。
pub fn App::set_desktop(
  self : App,
  notify? : (String, String) -> Unit,
  badge? : (String) -> Unit,
  attention? : (Bool) -> Unit,
) -> Unit {
  if notify is Some(f) {
    self.notifier = f
  }
  if badge is Some(f) {
    self.dock_badge = f
  }
  if attention is Some(f) {
    self.dock_attention = f
  }
}

///|
/// 当前时间（毫秒）。光标闪烁、连击判断和定时重绘都用它。
pub fn App::now(self : App) -> Double {
  (self.clock)()
}

///|
/// 动画用的时间（毫秒）：`App::now` 减去 `App::hold_motion` 期间的时间。框架的动画都按
/// 它走，自己按时间算动画时也用它；定时器和 `Window::request_frame_at` 仍然用 `App::now`。
pub fn App::motion_time(self : App) -> Double {
  self.now() - self.motion_lag
}

///|
/// 执行 `f`，期间动画的时间不走。平台层在画完一帧之后调用会占住主线程的系统接口时用
/// （iOS 弹出、收起键盘要等几十到几百毫秒）：画面停着的这段时间不算进动画，下一帧接着
/// 走，不会跳过去一截。
pub fn[T] App::hold_motion(self : App, f : () -> T) -> T {
  let before = self.motion_time()
  let result = f()
  self.motion_lag += self.motion_time() - before
  result
}

///|
/// 是否减少动态效果。为真时位移类动画直接到达终点、不再请求重绘：
/// `with_animation` 只播一次的停在终点、循环的停在起点；`Window::transition`、
/// `Window::spring`、关键帧、`Presence` 和 `Sequence` 直接取目标值（构造时
/// 用 `ReducedMotion::Continue` 的过渡除外）。平台层启动时读取系统的
/// “减少动态效果”设置。动画不能是传达状态的唯一方式。
pub fn App::reduce_motion(self : App) -> Bool {
  self.reduce_motion
}

///|
/// 设置是否减少动态效果，所有窗口全部重绘。调用之后应用自己负责这个设置，
/// 不再跟随系统。
pub fn App::set_reduce_motion(self : App, reduce : Bool) -> Unit {
  self.reduce_motion_owned = true
  self.apply_reduce_motion(reduce)
}

///|
/// 平台层读到系统的“减少动态效果”设置时调用；应用自己设置过时不覆盖。
pub fn App::set_system_reduce_motion(self : App, reduce : Bool) -> Unit {
  if !self.reduce_motion_owned {
    self.apply_reduce_motion(reduce)
  }
}

///|
fn App::apply_reduce_motion(self : App, reduce : Bool) -> Unit {
  if self.reduce_motion != reduce {
    self.reduce_motion = reduce
    for window in self.windows {
      window.refresh()
    }
  }
}

///|
/// 是否降低透明度。为真时应用应当把半透明、模糊和玻璃效果换成不透明的底色。
/// 框架不会自动替换 `Div::backdrop_blur` 和 `Div::liquid_glass`：换成什么颜色
/// 文字才看得清，只有应用知道。跟随系统设置，运行中改变时重绘；Linux 和鸿蒙没有
/// 应用能读到的设置，总是假。
pub fn App::reduce_transparency(self : App) -> Bool {
  self.reduce_transparency
}

///|
/// 设置是否降低透明度，所有窗口全部重绘。调用之后应用自己负责这个设置，
/// 不再跟随系统。
pub fn App::set_reduce_transparency(self : App, reduce : Bool) -> Unit {
  self.reduce_transparency_owned = true
  self.apply_reduce_transparency(reduce)
}

///|
/// 平台层读到系统的“降低透明度”设置时调用；应用自己设置过时不覆盖。
pub fn App::set_system_reduce_transparency(self : App, reduce : Bool) -> Unit {
  if !self.reduce_transparency_owned {
    self.apply_reduce_transparency(reduce)
  }
}

///|
fn App::apply_reduce_transparency(self : App, reduce : Bool) -> Unit {
  if self.reduce_transparency != reduce {
    self.reduce_transparency = reduce
    for window in self.windows {
      window.refresh()
    }
  }
}

///|
/// 文字缩放倍数，1 是标准大小。平台层读取系统的字号设置，之后随系统改变。
pub fn App::text_scale(self : App) -> Float {
  self.text_scale
}

///|
/// 设置文字缩放倍数，所有窗口全部重绘；不大于 0 的值忽略。调用之后应用自己
/// 负责这个设置，不再跟随系统：不想随系统缩放时传 1。
pub fn App::set_text_scale(self : App, scale : Float) -> Unit {
  self.text_scale_owned = true
  self.apply_text_scale(scale)
}

///|
/// 平台层读到系统的字号设置时调用；应用自己设置过时不覆盖。
pub fn App::set_system_text_scale(self : App, scale : Float) -> Unit {
  if !self.text_scale_owned {
    self.apply_text_scale(scale)
  }
}

///|
fn App::apply_text_scale(self : App, scale : Float) -> Unit {
  if scale > 0.0 && self.text_scale != scale {
    self.text_scale = scale
    for window in self.windows {
      window.refresh()
    }
  }
}

///|
/// 换掉时钟（平台层接入系统时钟，或测试里控制时间）。
pub fn App::set_clock(self : App, clock : () -> Double) -> Unit {
  self.clock = clock
}

///|
/// 读剪贴板里的文字；没有文字时返回 `None`。iOS 和 Android 会告诉用户应用读了剪贴板，iOS
/// 还可能先弹窗征求同意，所以只在用户要粘贴时调用；只想知道能不能粘贴，用
/// `App::clipboard_has_text`。
pub fn App::read_clipboard(self : App) -> String? {
  (self.clipboard.0)()
}

///|
/// 剪贴板里有没有文字。移动端不读内容，不会触发系统的提示和授权。
pub fn App::clipboard_has_text(self : App) -> Bool {
  (self.clipboard_has_text)()
}

///|
/// 用文字换掉剪贴板的内容。几种格式一起写用 `App::write_clipboard_item`。
pub fn App::write_clipboard(self : App, text : String) -> Unit {
  (self.clipboard.1)(text)
}

///|
/// 读剪贴板里的图片，统一成 PNG 字节；剪贴板里没有图片时返回 `None`。截图、
/// 浏览器里“复制图片”得到的 TIFF、JPEG 等会转成 PNG，所以可能要花几十毫秒，
/// 只在用户粘贴时调用。
pub fn App::read_clipboard_image(self : App) -> Bytes? {
  (self.clipboard_image)()
}

///|
/// 读剪贴板里的文件路径（在访达里复制的文件、文件夹），没有时返回空数组。
/// 复制的是图片文件时，`read_clipboard_image` 不一定为空：先检查文件，当作
/// 附件按路径读取。
pub fn App::read_clipboard_files(self : App) -> Array[String] {
  (self.clipboard_files)()
}

///|
/// 发一条系统通知。应用在前台时通常不用发，见 `App::active_window`。
pub fn App::show_notification(
  self : App,
  title : String,
  body : String,
) -> Unit {
  (self.notifier)(title, body)
}

///|
/// 在前台（拥有键盘焦点）的窗口；应用不在前台时为 `None`。
pub fn App::active_window(self : App) -> Window? {
  for window in self.windows {
    if window.is_active() {
      return Some(window)
    }
  }
  None
}

///|
/// 设置 Dock 图标的角标文字（例如未读数）；空串清除角标。
pub fn App::set_dock_badge(self : App, text : String) -> Unit {
  (self.dock_badge)(text)
}

///|
/// 让 Dock 图标跳动以提醒用户，只在应用不在前台时有效。`critical` 为 `false`
/// 时跳一下，为 `true` 时一直跳到用户切回这个应用。
pub fn App::request_attention(self : App, critical~ : Bool = false) -> Unit {
  (self.dock_attention)(critical)
}

///|
pub fn App::text_system(self : App) -> @text.TextSystem {
  self.text_system
}

///|
fn App::next_id(self : App) -> Int32 {
  self.next_id += 1
  self.next_id
}

///|
/// 在一次更新中执行 `f`；最外层更新结束时处理排队的效果。
pub fn[R] App::update(self : App, f : () -> R) -> R {
  self.update_depth += 1
  let result = f()
  self.update_depth -= 1
  if self.update_depth == 0 {
    self.flush_effects()
  }
  result
}

///|
/// 当前最外层更新结束后调用。渲染中的组件可用它在本帧结束后释放业务资源。
pub fn App::after_update(self : App, callback : () -> Unit) -> Unit {
  self.push_effect(Callback(callback))
}

///|
fn App::push_effect(self : App, effect : Effect) -> Unit {
  self.effects.push(effect)
  if self.update_depth == 0 {
    self.flush_effects()
  }
}

///|
/// 按顺序处理效果；处理过程中新产生的效果排在后面继续处理。
fn App::flush_effects(self : App) -> Unit {
  if self.flushing {
    return
  }
  self.flushing = true
  while self.effect_head < self.effects.length() {
    let effect = self.effects[self.effect_head]
    self.effect_head += 1
    match effect {
      Notify(id) => {
        self.pending_notifies.remove(id)
        for window in self.windows {
          window.invalidate_view(id)
        }
        if self.observers.get(id) is Some(list) {
          // 回调里可能增删订阅，先拷贝一份
          for entry in list.copy() {
            (entry.1)(self)
          }
        }
      }
      Callback(f) => f()
    }
  }
  self.effects.clear()
  self.effect_head = 0
  self.flushing = false
}

///|
fn App::notify(self : App, id : Int32) -> Unit {
  if self.pending_notifies.insert_and_check(id) {
    self.push_effect(Notify(id))
  }
}

///|
/// 登记按键绑定；同一深度里后登记的优先，来源（`KeyBindingSource`）强的盖过弱的。
/// 给了 `source` 时这批绑定都按它登记，不管绑定自己带的来源（框架或组件库登记自带
/// 的键位用 `Framework`，应用的键位预设用 `Base`，不给时各绑定保持 `KeyBinding::new`
/// 时的来源，默认 `User`）。
pub fn App::bind_keys(
  self : App,
  bindings : Array[KeyBinding],
  source? : KeyBindingSource,
) -> Unit {
  match source {
    Some(source) =>
      self.bindings.append(bindings.map(b => b.with_source(source)))
    None => self.bindings.append(bindings)
  }
}

///|
/// 实体的存储。值在构造回调返回后才写入，构造期间为 `None`。
priv struct Slot[T] {
  /// 释放后要调用的回调，按登记的先后，见 `App::observe_release`；没有登记过时是 `None`。
  /// 不用 `Array`：它删除元素后仍留着引用，回调引用了实体自己时会成环，永远不释放
  mut release_observers : Map[Int32, (T, App) -> Unit]?
  mut value : T?
  mut leased : Bool
  mut released : Bool
}

///|
/// 有状态对象的句柄。状态通过 `update` 修改，修改后调用 `notify`
/// 通知观察者；渲染过它的窗口会在下一帧重绘。
struct Entity[T] {
  id : Int32
  slot : Slot[T]
}

///|
/// 不阻止释放的句柄，用 `upgrade` 取回实体。
struct WeakEntity[T] {
  id : Int32
  slot : Slot[T]
}

///|
/// 实体更新期间的上下文：可以通知、观察其他实体、订阅事件。
struct Context[T] {
  app : App
  entity : Entity[T]
}

///|
/// 新建实体。`build` 收到的上下文可用于建立订阅、创建焦点句柄等。
pub fn[T] App::new_entity(self : App, build : (Context[T]) -> T) -> Entity[T] {
  let entity : Entity[T] = {
    id: self.next_id(),
    slot: {
      release_observers: None,
      value: None,
      leased: true,
      released: false,
    },
  }
  // 构造期间子实体发出的通知可能回调到当前实体，必须先完成初始化再投递。
  self.update(() => {
    entity.slot.value = Some(build({ app: self, entity, }))
    entity.slot.leased = false
  })
  entity
}

///|
pub fn[T] Entity::id(self : Entity[T]) -> Int32 {
  self.id
}

///|
fn[T] Slot::get(self : Slot[T], id : Int32) -> T {
  guard !self.released else { abort("实体 \{id} 已释放") }
  match self.value {
    Some(value) => value
    None => abort("实体 \{id} 还在构造中")
  }
}

///|
/// 读取状态。不要在读出的值上做修改：改动不会通知任何人。
pub fn[T] Entity::read(self : Entity[T], _app : App) -> T {
  self.slot.get(self.id)
}

///|
/// 修改状态。同一实体的 `update` 不能嵌套（例如在自己的观察回调里再更新自己），
/// 嵌套属于程序缺陷，直接中止。
pub fn[T, R] Entity::update(
  self : Entity[T],
  app : App,
  f : (T, Context[T]) -> R,
) -> R {
  let value = self.slot.get(self.id)
  guard !self.slot.leased else {
    abort("实体 \{self.id} 正在更新，不能重入")
  }
  app.update(() => {
    self.slot.leased = true
    let result = f(value, { app, entity: self, })
    self.slot.leased = false
    result
  })
}

///|
pub fn[T] Entity::notify(self : Entity[T], app : App) -> Unit {
  app.notify(self.id)
}

///|
pub fn[T] Entity::downgrade(self : Entity[T]) -> WeakEntity[T] {
  { id: self.id, slot: self.slot, }
}

///|
/// 实体已释放时返回 `None`。
pub fn[T] WeakEntity::upgrade(self : WeakEntity[T]) -> Entity[T]? {
  if self.slot.released {
    None
  } else {
    Some({ id: self.id, slot: self.slot, })
  }
}

///|
/// 释放实体：之后不能再读写，弱引用取不回，它的观察者被移除，
/// 它通过 `Context` 建立的订阅被取消。最后调用 `observe_release` 和
/// `Context::on_release` 登记的回调。
pub fn[T] App::release(self : App, entity : Entity[T]) -> Unit {
  let slot = entity.slot
  if slot.released {
    return
  }
  let value = slot.value
  let observers = slot.release_observers
  slot.released = true
  slot.value = None
  slot.release_observers = None
  self.observers.remove(entity.id)
  if self.owned.get(entity.id) is Some(subscriptions) {
    self.owned.remove(entity.id)
    for subscription in subscriptions {
      subscription.unsubscribe()
    }
  }
  if value is Some(value) &&
    observers is Some(observers) &&
    !observers.is_empty() {
    // 常在别的实体的更新里释放，等更新结束再回调，回调里才能更新那个实体
    self.after_update(() => {
      let callbacks = observers.values().collect()
      observers.clear()
      for f in callbacks {
        f(value, self)
      }
    })
  }
}

///|
/// 在任意位置观察 `entity` 的释放：释放之后，当前最外层更新结束时调用一次 `f`，
/// 参数是它最后的状态。
pub fn[T] App::observe_release(
  self : App,
  entity : Entity[T],
  f : (T, App) -> Unit,
) -> Subscription {
  let slot = entity.slot
  guard !slot.released else { abort("实体 \{entity.id} 已释放") }
  let key = self.next_id()
  let observers = match slot.release_observers {
    Some(observers) => observers
    None => {
      let observers = Map([])
      slot.release_observers = Some(observers)
      observers
    }
  }
  observers.set(key, f)
  { cancel: Some(() => observers.remove(key)), }
}

///|
/// 在任意位置观察 `entity`：它每次 `notify` 后调用 `f`。
pub fn[T] App::observe(
  self : App,
  entity : Entity[T],
  f : (Entity[T], App) -> Unit,
) -> Subscription {
  let key = self.next_id()
  let list = self.observers.get_or_init(entity.id, () => [])
  list.push((key, app => f(entity, app)))
  {
    cancel: Some(() => {
      if self.observers.get(entity.id) is Some(list) {
        list.retain(entry => entry.0 != key)
      }
    }),
  }
}

///|
/// 事件源：在状态里放一个 `EventEmitter`，用 `emit` 发出事件，用 `subscribe` 订阅。
/// 事件在当前更新结束后投递。
struct EventEmitter[E] {
  subscribers : Array[(Int32, (E, App) -> Unit)]
  mut next_key : Int32
}

///|
pub fn[E] EventEmitter::new() -> EventEmitter[E] {
  { subscribers: [], next_key: 0, }
}

///|
pub fn[E] EventEmitter::subscribe(
  self : EventEmitter[E],
  f : (E, App) -> Unit,
) -> Subscription {
  self.next_key += 1
  let key = self.next_key
  self.subscribers.push((key, f))
  { cancel: Some(() => self.subscribers.retain(entry => entry.0 != key)), }
}

///|
pub fn[E] App::emit(self : App, emitter : EventEmitter[E], event : E) -> Unit {
  self.push_effect(
    Callback(() => {
      for entry in emitter.subscribers.copy() {
        (entry.1)(event, self)
      }
    }),
  )
}

///|
/// 焦点句柄：交给元素的 `track_focus` 后，该元素获得焦点时按键事件从它开始分发。
struct FocusHandle {
  id : Int32
  /// Tab 顺序里的位置，默认 0，见 `FocusHandle::tab_index`
  mut tab_index : Int32
  mut tab_stop : Bool
}

///|
pub fn App::focus_handle(self : App) -> FocusHandle {
  { id: self.next_id(), tab_index: 0, tab_stop: false, }
}

///|
/// 设为 Tab 键切换焦点的停靠点，默认不是。不是停靠点的元素仍留在 Tab 顺序里，
/// 只是 Tab 不会停在它上面（从它出发的 Tab 照常往后找）。
pub fn FocusHandle::tab_stop(self : FocusHandle, value : Bool) -> FocusHandle {
  self.tab_stop = value
  self
}

///|
/// 设置在 Tab 顺序里的位置（与 GPUI 的 `FocusHandle::tab_index` 相同）：小的靠前，
/// 负数在 0 之前，相同的按绘制顺序，默认 0。顺序在每个 `Div::tab_group` 里单独
/// 数，组本身按自己的 `tab_index` 排进外层。只改位置，是不是停靠点看
/// `FocusHandle::tab_stop`。
pub fn FocusHandle::tab_index(self : FocusHandle, index : Int32) -> FocusHandle {
  self.tab_index = index
  self
}

///|
/// 在 Tab 顺序里的位置，见 `FocusHandle::tab_index`。
pub fn FocusHandle::get_tab_index(self : FocusHandle) -> Int32 {
  self.tab_index
}

///|
/// 是不是 Tab 键的停靠点，见 `FocusHandle::tab_stop`。
pub fn FocusHandle::is_tab_stop(self : FocusHandle) -> Bool {
  self.tab_stop
}

///|
pub fn FocusHandle::focus(self : FocusHandle, window : Window) -> Unit {
  window.focus(self.id)
}

///|
pub fn FocusHandle::is_focused(self : FocusHandle, window : Window) -> Bool {
  !window.inert && window.focused == Some(self.id)
}

///|
/// 句柄编号，`Window::focused_id` 返回的就是它。
pub fn FocusHandle::id(self : FocusHandle) -> Int32 {
  self.id
}

///|
/// 获得焦点，而且最近一次输入是键盘：按钮、复选框这类控件据此决定画不画
/// 焦点环（与 CSS 的 `:focus-visible` 相同）。
pub fn FocusHandle::is_focus_visible(
  self : FocusHandle,
  window : Window,
) -> Bool {
  self.is_focused(window) && window.last_input_was_keyboard()
}

///|
/// 焦点在这个句柄所在的元素上，或者在它里面的元素上（按上一帧的键盘分发树）。
pub fn FocusHandle::contains_focused(
  self : FocusHandle,
  window : Window,
) -> Bool {
  guard window.focused is Some(_) else { return false }
  for node in window.focus_path() {
    if window.dispatch_nodes[node].focus_id == Some(self.id) {
      return true
    }
  }
  false
}

// ---- Context ----

///|
pub fn[T] Context::app(self : Context[T]) -> App {
  self.app
}

///|
pub fn[T] Context::entity(self : Context[T]) -> Entity[T] {
  self.entity
}

///|
pub fn[T] Context::weak_entity(self : Context[T]) -> WeakEntity[T] {
  self.entity.downgrade()
}

///|
/// 通知观察者本实体已变化；渲染过本实体的窗口会重绘。
pub fn[T] Context::notify(self : Context[T]) -> Unit {
  self.app.notify(self.entity.id)
}

///|
pub fn[T, U] Context::new_entity(
  self : Context[T],
  build : (Context[U]) -> U,
) -> Entity[U] {
  self.app.new_entity(build)
}

///|
pub fn[T] Context::focus_handle(self : Context[T]) -> FocusHandle {
  self.app.focus_handle()
}

///|
pub fn[T, E] Context::emit(
  self : Context[T],
  emitter : EventEmitter[E],
  event : E,
) -> Unit {
  self.app.emit(emitter, event)
}

///|
fn[T] Context::own(
  self : Context[T],
  subscription : Subscription,
) -> Subscription {
  self.app.owned.get_or_init(self.entity.id, () => []).push(subscription)
  subscription
}

///|
/// 本实体观察 `other`：`other` 每次 `notify` 后，在本实体的更新中调用 `f`。
pub fn[T, U] Context::observe(
  self : Context[T],
  other : Entity[U],
  f : (T, Entity[U], Context[T]) -> Unit,
) -> Subscription {
  let this = self.weak_entity()
  self.own(
    self.app.observe(other, (other, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (state, cx) => f(state, other, cx))
      }
    }),
  )
}

///|
/// 本实体释放之后调用一次 `f`，参数是最后的状态：用来断开连接、关闭文件等。
/// 时机见 `App::observe_release`。
pub fn[T] Context::on_release(
  self : Context[T],
  f : (T, App) -> Unit,
) -> Subscription {
  self.app.observe_release(self.entity, f)
}

///|
/// 本实体观察 `other` 的释放：在本实体的更新中调用一次 `f`，参数是本实体的状态和
/// `other` 最后的状态。时机见 `App::observe_release`。
pub fn[T, U] Context::observe_release(
  self : Context[T],
  other : Entity[U],
  f : (T, U, Context[T]) -> Unit,
) -> Subscription {
  let this = self.weak_entity()
  self.own(
    self.app.observe_release(other, (last, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (state, cx) => f(state, last, cx))
      }
    }),
  )
}

///|
/// 本实体订阅 `emitter` 的事件，在本实体的更新中调用 `f`。
pub fn[T, E] Context::subscribe(
  self : Context[T],
  emitter : EventEmitter[E],
  f : (T, E, Context[T]) -> Unit,
) -> Subscription {
  let this = self.weak_entity()
  self.own(
    emitter.subscribe((event, app) => {
      if this.upgrade() is Some(this) {
        this.update(app, (state, cx) => f(state, event, cx))
      }
    }),
  )
}

///|
/// 把处理函数包装成元素可用的事件回调：事件到来时在本实体的更新中调用 `f`。
pub fn[T, E] Context::listener(
  self : Context[T],
  f : (T, E, Window, Context[T]) -> Unit,
) -> (E, Window, App) -> Unit {
  let this = self.weak_entity()
  (event, window, app) => {
    if this.upgrade() is Some(this) {
      this.update(app, (state, cx) => f(state, event, window, cx))
    }
  }
}

///|
/// 同 `listener`，用于没有事件参数的回调（动作处理）。
pub fn[T] Context::handler(
  self : Context[T],
  f : (T, Window, Context[T]) -> Unit,
) -> (Window, App) -> Unit {
  let this = self.weak_entity()
  (window, app) => {
    if this.upgrade() is Some(this) {
      this.update(app, (state, cx) => f(state, window, cx))
    }
  }
}
