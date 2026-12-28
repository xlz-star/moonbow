///|
/// 测量叶子节点时某个方向上的可用空间。
#derive(Eq, Debug)
pub(all) enum AvailableSpace {
  Definite(Float)
  /// 按内容的最小宽度量。文字在这种宽度和最大内容宽度下都不折行（与 GPUI
  /// 相同，见 `text.mbt`），所以文字的最小内容宽度就是它的完整宽度
  MinContent
  /// 按内容的最大宽度量
  MaxContent
}

///|
/// 叶子节点的测量函数：参数是已确定的宽、高（未确定为 `None`）和两个方向的可用空间，
/// 返回 (宽, 高)，单位是逻辑像素。
pub type MeasureFn = (Float?, Float?, AvailableSpace, AvailableSpace) -> (
  Float,
  Float,
)

///|
/// 继承到当前元素的文字样式和颜色。
#derive(Eq, Debug)
pub(all) struct ResolvedText {
  /// 生效的样式：字号和行高已经乘过 `scale`，直接交给文本系统排版
  style : @text.TextStyle
  color : @scene.Rgba
  /// 不换行：文字排成一行（`Div::whitespace_nowrap`）
  nowrap : Bool
  /// 超出宽度时截短并加省略号，否则只裁剪（`Div::text_ellipsis`）
  ellipsis : Bool
  /// 截短时省略号放在哪里（`Div::text_ellipsis_middle` 等）
  ellipsis_at : @text.EllipsisAt
  /// 最多几行，0 表示不限（`Div::line_clamp`）
  max_lines : Int32
  /// 代替 `color` 给文字着色的渐变（`Div::text_gradient`）
  fill : @scene.Background?
  /// 每一行在文字元素宽度里的水平对齐
  align : @text.TextAlign
  /// 文字缩放倍数，见 `Window::text_scale`
  scale : Float
  /// 没乘倍数的字号和行高：子元素从它们继承，倍数因此只乘一次
  font_size : Float
  line_height : Float
}

///|
/// 排版时最多几行，超出的截短并加省略号；0 表示不截短。不换行又要省略号时是一行，
/// `line_clamp` 比单独的 `text_ellipsis` 优先。
fn ResolvedText::line_limit(self : ResolvedText) -> Int32 {
  if self.nowrap && self.ellipsis {
    1
  } else if self.max_lines > 0 {
    self.max_lines
  } else if self.ellipsis {
    1
  } else {
    0
  }
}

///|
/// 省略号的位置：只有要求了省略号的单行文字才能不在末尾。
fn ResolvedText::ellipsis_place(self : ResolvedText) -> @text.EllipsisAt {
  if self.ellipsis {
    self.ellipsis_at
  } else {
    End
  }
}

///|
/// 截短的方式相同，换行方式也相同。
fn ResolvedText::same_lines(self : ResolvedText, other : ResolvedText) -> Bool {
  let limit = self.line_limit()
  limit == other.line_limit() &&
  self.nowrap == other.nowrap &&
  (limit != 1 || self.ellipsis_place() == other.ellipsis_place())
}

///|
/// 换成 `scale` 倍，从没乘倍数的字号和行高重新算。
fn ResolvedText::scaled_to(self : ResolvedText, scale : Float) -> ResolvedText {
  if scale == self.scale {
    return self
  }
  {
    ..self,
    style: {
      ..self.style,
      font_size: self.font_size * scale,
      line_height: self.line_height * scale,
    },
    scale,
  }
}

///|
/// 布局结果：位置相对父元素左上角。
priv struct NodeLayout {
  x : Float
  y : Float
  width : Float
  height : Float
}

///|
/// 窗口：持有字形图集和场景，负责驱动元素树完成一帧的布局、预绘制和绘制，
/// 并把输入事件分发给上一帧登记的监听者。元素在各阶段通过它登记布局、
/// 读取继承的文字样式、设置裁剪区域、登记命中区域和事件监听、输出图元。
///
/// 元素看到的坐标和尺寸都是逻辑像素；写进场景时按 `scale` 换算成设备像素。
struct Window {
  app : App
  /// 窗口编号（应用内唯一）
  id : Int32
  /// 画过的帧数，每画一帧加一
  mut frame_count : Int32
  atlas : @scene.Atlas
  /// 矢量图形（路径、SVG 图标）的光栅化缓存，图块放在 `atlas` 里
  vectors : @vector.VectorCache
  /// 图片的加载状态和像素，见 `image_cache.mbt`
  images : WindowImages
  scene : @scene.Scene
  mut scale : Float
  /// 当前登记布局节点的布局树：平时是元素树的那棵，缓存视图重画内容时换成
  /// 它自己的那棵，见 `layout_nodes.mbt`
  mut layout_state : LayoutState
  mut round_layout : Bool
  mut round_text_baseline : Bool
  content_masks : Array[@scene.ContentMask]
  /// 相邻图元常用同一遮罩。缓存最近一次从逻辑像素到设备像素的换算。
  mut last_mask : @scene.ContentMask
  mut scaled_mask : @scene.ContentMask
  text_styles : Array[ResolvedText]
  /// 祖先 `Div::locale` 覆盖的语言，最里面的在末尾，见 `Window::locale`
  locale_stack : Array[@i18n.Locale]
  /// 当前局部坐标（逻辑像素）到窗口坐标的变换，见 `Window::with_transform`
  mut transform : @scene.Transform
  /// 变换之后按窗口坐标（逻辑像素）再做的裁剪：进入变换前外层的裁剪区域
  mut clip : @scene.ContentMask
  /// 绘制阶段外层的文字颜色（状态样式改的或元素自己设的），见
  /// `Window::inherited_text_color`
  paint_text_colors : Array[@scene.Rgba]
  /// 绘制阶段外层的组：组名 -> (命中区域, 全局元素编号) 的栈，见 `Div::group`
  groups : @hashmap.HashMap[String, Array[(HitboxId, String)]]
  // ---- 每帧重建的交互数据，事件分发时使用上一帧的结果 ----
  hitboxes : Array[Hitbox]
  /// 下一个命中区域的编号：跨帧递增，缓存视图重放的监听者拿着的编号仍然有效
  mut next_hitbox_id : Int32
  mouse_listeners : Array[MouseListener]
  /// 悬停检查：鼠标直接离开窗口时没有最后一次“移出”的移动事件，`mouse_exited` 逐个调用它们，
  /// 让 `Div::on_hover` 的监听者收到离开。和 `mouse_listeners` 一样每帧重建，缓存视图重放
  hover_checks : Array[(Window, App) -> Unit]
  gestures : Gestures
  /// 多指触点和手势识别，见 `multitouch.mbt`
  multi : MultiTouchState
  /// 原生视图的登记和同步状态，见 `platform_view.mbt`
  platform_views : PlatformViews
  /// 触屏文字选择：手柄、编辑菜单和放大镜，见 `touch_selection.mbt`
  touch_sel : TouchSelection
  /// 超出窗口的弹层，见 `popup_surface.mbt`
  popups : PopupSurfaces
  /// 位置、大小和状态，见 `window_placement.mbt`
  placement_state : WindowPlacementState
  /// 种类、父子窗口和排队的命令，见 `window_control.mbt`
  relations : WindowRelations
  // 首次录制转场页时，子树只输出图元。
  mut inert : Bool
  /// 上一次画出来的键盘分发树：两帧之间的按键、动作分发，以及渲染、预绘制、
  /// 绘制期间的反查（焦点路径、快捷键提示）都看它；每帧画完时和
  /// `next_dispatch_nodes` 交换
  mut dispatch_nodes : Array[DispatchNode]
  /// 本帧正在建的键盘分发树，画完才成为 `dispatch_nodes`；`dispatch_current` 是它里面的下标
  mut next_dispatch_nodes : Array[DispatchNode]
  mut dispatch_current : Int32
  /// Tab 顺序，每帧重新登记，见 `tab_stop.mbt`
  tab_stops : TabStopMap
  element_ids : Array[String]
  /// 本帧推迟到整棵树之后预绘制和绘制的元素，见 `deferred.mbt`
  deferred_draws : Array[DeferredDraw]
  /// 推迟的元素的预绘制和绘制顺序（`deferred_draws` 的下标）：按优先级，同
  /// 优先级按登记顺序，见 `Window::prepaint_deferred`
  deferred_order : Array[Int32]
  /// 正在预绘制的推迟元素的有效优先级：它里面再推迟的元素至少取这个值
  mut deferred_floor : Int32?
  /// 正在预绘制的推迟元素的下标，主树里为 -1
  mut deferred_current : Int32
  /// 预绘制时外层的父元素：从外到内每个容器的范围（边框盒，局部坐标），
  /// `Positioner` 取栈顶作默认锚点
  parent_bounds : Array[@scene.Bounds]
  /// 布局时外层的父元素的边框宽度：`Positioner` 的宽度跟锚点一致时，用它把
  /// 内边距盒撑到边框盒
  parent_borders : Array[@scene.Edges]
  /// 绘制时外层的滚动容器，从外到内
  scroll_frames : Array[ScrollFrame]
  /// 本帧渲染过的视图实体；它们 `notify` 时窗口需要重绘
  mut rendered_views : @hashset.HashSet[Int32]
  mut next_rendered_views : @hashset.HashSet[Int32]
  /// 获得焦点的文字输入元素登记的输入处理器。
  mut input_handler : RegisteredInput?
  mut next_input_handler : RegisteredInput?
  input_reveal : InputReveal
  /// 正在预绘制或绘制的元素所在的视图（实体编号），不在任何视图里时是 -1。
  /// 命中区域、按下和滚动按它记，这些状态变了只让这个视图重画
  mut painting_view : Int32
  // ---- 跨帧保留的交互状态 ----
  mut mouse_position : Point?
  /// 单指拖动期间记录最后消费位移的内容，供平台在抬手后单独推进。
  mut scroll_motion : ScrollMotion?
  mut tracking_scroll : Bool
  /// 鼠标下的命中区域，最上层在前
  mut hovered : Array[Int32]
  mut modifiers : Modifiers
  /// 按下了左键、还没松开的元素（全局元素编号）和它所在的视图
  pressed : @hashmap.HashMap[String, Int32]
  /// 按下样式生效的元素：和 `pressed` 一起清，但默认动作被阻止时不记（元素的点击
  /// 不受影响，只是不画按下样式）
  activated : @hashmap.HashMap[String, Int32]
  /// 左键按下、还没开始拖动的 `on_drag` 元素（全局元素编号）和按下的位置，见
  /// `drag_drop.mbt`；松开左键时清空
  pending_drag : @hashmap.HashMap[String, Point]
  mut focused : Int32?
  mut focus_revision : Int32
  /// 上一帧登记的焦点陷阱，按容器的焦点句柄编号，见 `focus_trap.mbt`
  mut focus_traps : @hashmap.HashMap[Int32, TrapRecord]
  /// 焦点变化事件的订阅和上一帧的焦点路径，见 `focus_events.mbt`
  focus_events : FocusEvents
  /// 多键序列的挂起状态和观察者，见 `key_sequence.mbt`
  key_sequence : KeySequenceState
  /// 送到过按下、还没松开的键，按按下的顺序，见 `key_up.mbt`
  held_keys : Array[Keystroke]
  /// 开着的文件对话框，见 `Window::prompt_files`
  file_prompts : Array[FilePrompt]
  mut propagate : Bool
  /// 正在分发的按下只用来关闭弹层，见 `Window::consume_press`；每个事件开始分发时清掉
  mut press_consumed : Bool
  /// 正在分发的事件的默认动作被阻止了，见 `Window::prevent_default`；每个事件开始
  /// 分发时清掉
  mut default_prevented : Bool
  /// 上一次按下鼠标的时间、位置和按键，用来数连击
  mut last_down : (Double, Point, MouseButton)?
  /// 当前这次按下是连续第几次点击（双击为 2）
  mut click_count : Int32
  /// 元素请求结束输入法当前的组字，平台层处理后清除
  mut ime_reset : Bool
  /// 窗口在前台（拥有键盘焦点），平台层按聚焦事件更新，见 `Window::set_active`
  mut active : Bool
  /// 前台状态变化的观察者（订阅编号, 回调）
  active_observers : Array[(Int32, (Bool, Window, App) -> Unit)]
  /// 最近一次输入来自键盘（而不是鼠标按下），见 `Window::last_input_was_keyboard`
  mut keyboard_input : Bool
  /// 系统外观（浅色或深色），平台层按系统设置更新，见 `Window::appearance`
  mut appearance : WindowAppearance
  /// 外观变化的观察者（订阅编号, 回调）
  appearance_observers : Array[(Int32, (WindowAppearance, Window, App) -> Unit)]
  mut close_guard : (() -> Bool)?
  mut closing : Bool
  mut disposed : Bool
  closed : Array[() -> Unit]
  mut pending_title : (String, Bool)?
  /// 应用设置的底色，见 `Window::set_background`
  mut background : @scene.Rgba?
  /// 被系统栏和软键盘占住的地方，见 `Window::insets`
  mut insets : WindowInsets
  /// 应用指定的系统栏图标颜色，见 `Window::set_system_bars`
  mut system_bars : (SystemBarIcons?, SystemBarIcons?)
  mut raise_window : Bool
  // ---- 重绘调度 ----
  mut dirty : Bool
  /// 请求过多少次重绘，见 `Window::dispatch_scroll`
  mut redraw_requests : Int32
  mut on_invalidate : (() -> Unit)?
  mut root : (() -> AnyElement)?
  mut last_frame : (Float, Float, Float)
  /// 本帧绘制时请求的下一帧时间（`App::now` 的时间基）
  mut next_frame_at : Double?
  /// 跨帧保存的元素状态（动画、过渡、弹簧等），见 `element_state.mbt`
  mut element_states : @hashmap.HashMap[String, ElementState]
  mut next_element_states : @hashmap.HashMap[String, ElementState]
  /// 已经报告过共用的动画状态的键，见 `motion_id.mbt`
  shared_motions : @hashset.HashSet[String]
  /// 共享元素这一帧的位置和正在飞的，见 `shared_element.mbt`
  shared : SharedElements
  /// 视图缓存，见 `view_cache.mbt`
  caches : ViewCaches
  /// 预绘制时登记检查记录，见 `inspect.mbt`
  mut inspecting : Bool
  /// 本帧登记的检查记录，按预绘制顺序
  inspect_records : Array[InspectRecord]
  /// 正在预绘制的元素的检查记录（`inspect_records` 的下标），没有时是 -1
  mut inspect_parent : Int32
  /// 本帧正在生成无障碍语义：有订阅者（或占用者）时从帧开始到帧末为真，其余
  /// 时候为假。元素预绘制时只看这一个布尔值，见 `accessibility.mbt`
  mut a11y_on : Bool
  a11y : A11yState
}

///|
/// 元素树外层默认的文字样式，倍数为 1；每一帧从它乘上 `App::text_scale` 开始。
pub let default_text : ResolvedText = {
  let style = @text.TextStyle::new()
  {
    style,
    color: @scene.rgb(0x000000U),
    nowrap: false,
    ellipsis: false,
    ellipsis_at: End,
    max_lines: 0,
    fill: None,
    align: Left,
    scale: 1.0,
    font_size: style.font_size,
    line_height: style.line_height,
  }
}

///|
/// 新建窗口并登记到 `app`；实体通知会让渲染过它的窗口重绘。
pub fn Window::new(app : App) -> Window {
  let window = {
    app,
    id: app.next_id(),
    frame_count: 0,
    atlas: @scene.Atlas::new(),
    vectors: @vector.VectorCache::new(),
    images: WindowImages::new(),
    scene: @scene.Scene::new(),
    scale: 1.0,
    layout_state: LayoutState::new(),
    round_layout: true,
    round_text_baseline: false,
    content_masks: [],
    last_mask: @scene.unmasked,
    scaled_mask: @scene.unmasked,
    text_styles: [],
    locale_stack: [],
    hitboxes: [],
    transform: @scene.Transform::identity(),
    clip: @scene.unmasked,
    paint_text_colors: [],
    groups: @hashmap.HashMap([]),
    next_hitbox_id: 0,
    hover_checks: [],
    mouse_listeners: [],
    gestures: Gestures::new(),
    multi: MultiTouchState::new(),
    platform_views: PlatformViews::new(),
    touch_sel: TouchSelection::new(),
    popups: PopupSurfaces::new(),
    placement_state: WindowPlacementState::new(),
    relations: WindowRelations::new(),
    inert: false,
    dispatch_nodes: [root_dispatch_node()],
    next_dispatch_nodes: [],
    dispatch_current: 0,
    tab_stops: TabStopMap::new(),
    element_ids: [],
    deferred_draws: [],
    deferred_order: [],
    deferred_floor: None,
    deferred_current: -1,
    parent_bounds: [],
    parent_borders: [],
    scroll_frames: [],
    rendered_views: @hashset.HashSet([]),
    next_rendered_views: @hashset.HashSet([]),
    input_handler: None,
    next_input_handler: None,
    input_reveal: InputReveal::new(),
    painting_view: -1,
    mouse_position: None,
    scroll_motion: None,
    tracking_scroll: false,
    hovered: [],
    modifiers: Modifiers::none(),
    pressed: @hashmap.HashMap([]),
    activated: @hashmap.HashMap([]),
    pending_drag: @hashmap.HashMap([]),
    focused: None,
    focus_revision: 0,
    focus_traps: @hashmap.HashMap([]),
    focus_events: FocusEvents::new(),
    key_sequence: KeySequenceState::new(),
    held_keys: [],
    file_prompts: [],
    propagate: true,
    press_consumed: false,
    default_prevented: false,
    last_down: None,
    click_count: 0,
    ime_reset: false,
    active: true,
    active_observers: [],
    keyboard_input: false,
    appearance: Light,
    appearance_observers: [],
    close_guard: None,
    closing: false,
    disposed: false,
    closed: [],
    pending_title: None,
    background: None,
    insets: WindowInsets::none(),
    system_bars: (None, None),
    raise_window: false,
    dirty: true,
    redraw_requests: 0,
    on_invalidate: None,
    root: None,
    last_frame: (0.0, 0.0, 0.0),
    next_frame_at: None,
    element_states: @hashmap.HashMap([]),
    next_element_states: @hashmap.HashMap([]),
    shared_motions: @hashset.HashSet([]),
    shared: SharedElements::new(),
    caches: ViewCaches::new(),
    inspecting: false,
    inspect_records: [],
    inspect_parent: -1,
    a11y_on: false,
    a11y: A11yState::new(),
  }
  app.windows.push(window)
  window
}

///|
pub fn Window::app(self : Window) -> App {
  self.app
}

///|
/// 请求在 `at`（`App::now` 的时间，毫秒）时重绘一次，例如光标闪烁、动画。
/// 只在本帧有效：到时重绘后，还需要继续的元素在绘制时再次请求。
pub fn Window::request_frame_at(self : Window, at : Double) -> Unit {
  self.next_frame_at = match self.next_frame_at {
    Some(t) if t <= at => Some(t)
    _ => Some(at)
  }
  self.caches.frame_requests.push(at)
}

///|
/// 请求尽快再画一帧（动画用），到下一个刷新周期重绘；同样只在本帧有效。
pub fn Window::request_animation_frame(self : Window) -> Unit {
  self.request_frame_at(self.app.now())
}

///|
/// 最近一次绘制请求的下一帧时间；平台层据此定时唤醒。
pub fn Window::next_frame_at(self : Window) -> Double? {
  self.next_frame_at
}

///|
/// 到了请求的时间时把窗口标脏，返回是否标脏。平台层在事件循环空闲前调用。
/// 不会让缓存视图全部失效：只有请求过这个时间的缓存视图重画。
pub fn Window::advance_time(self : Window) -> Bool {
  match self.next_frame_at {
    Some(t) if self.app.now() >= t => {
      self.next_frame_at = None
      self.request_redraw()
      true
    }
    _ => false
  }
}

///|
/// 正在分发的鼠标按下是连续第几次点击：间隔不超过 `double_click_interval`
/// 毫秒、位置相差不超过 `double_click_distance` 的同一按键算连击。
pub fn Window::click_count(self : Window) -> Int32 {
  self.click_count
}

///|
let double_click_interval : Double = 500.0

///|
let double_click_distance : Float = 4.0

///|
pub fn Window::scene(self : Window) -> @scene.Scene {
  self.scene
}

///|
pub fn Window::atlas(self : Window) -> @scene.Atlas {
  self.atlas
}

///|
pub fn Window::text_system(self : Window) -> @text.TextSystem {
  self.app.text_system
}

///|
/// 本帧的缩放系数（设备像素 / 逻辑像素）。
pub fn Window::scale(self : Window) -> Float {
  self.scale
}

///|
/// 窗口内容区的尺寸（宽, 高，逻辑像素）：最近一次绘制传入的尺寸，布局和预绘制
/// 期间就是本帧的尺寸。还没画过时是 (0, 0)。被系统栏和软键盘盖住的部分也算在内，
/// 要扣掉它们用 `Window::safe_bounds`。
pub fn Window::viewport_size(self : Window) -> (Float, Float) {
  let (width, height, _) = self.last_frame
  (width, height)
}

///|
/// 在 `f` 里绘制的每个图元分别乘上不透明度 `opacity`（0 到 1），与外层的相乘。
pub fn Window::with_opacity(
  self : Window,
  opacity : Float,
  f : () -> Unit,
) -> Unit {
  let outer = self.scene.opacity()
  self.scene.set_opacity(outer * opacity)
  f()
  self.scene.set_opacity(outer)
}

///|
/// 先合成 `f` 绘制的所有图元，再将结果按 `opacity` 混合到父层。可以嵌套。
pub fn Window::with_group_opacity(
  self : Window,
  opacity : Float,
  f : () -> Unit,
) -> Unit {
  self.scene.with_group_opacity(opacity, f)
}

///|
/// 在 `transform`（作用在当前局部坐标上，逻辑像素）下执行 `f`，可以嵌套。
/// 期间画的图元都经它变换；登记的命中区域按变换后的形状命中；鼠标监听收到
/// 的事件位置换回局部坐标。`Window::content_mask` 期间是局部坐标下的保守
/// 范围，精确的裁剪在变换后按窗口坐标做。
pub fn Window::with_transform(
  self : Window,
  transform : @scene.Transform,
  f : () -> Unit,
) -> Unit {
  if transform.is_identity() {
    return f()
  }
  let outer_transform = self.transform
  let outer_clip = self.clip
  // 外层的裁剪换到窗口坐标；外层有旋转时只能取包围盒
  let mask = self.content_mask()
  self.clip = outer_clip.intersect(
    if outer_transform.is_identity() {
      mask
    } else {
      outer_transform.map_mask(mask)
    },
  )
  self.transform = transform.then(outer_transform)
  self.content_masks.push(self.local_clip())
  self.sync_scene_transform()
  f()
  self.content_masks.pop() |> ignore
  self.transform = outer_transform
  self.clip = outer_clip
  self.sync_scene_transform()
}

///|
/// 换成 `transform`（从窗口坐标算起）执行 `f`，不受外层裁剪：推迟绘制的元素
/// 回到原位置的变换时用。
fn Window::with_absolute_transform(
  self : Window,
  transform : @scene.Transform,
  f : () -> Unit,
) -> Unit {
  if transform.is_identity() && self.transform.is_identity() {
    return f()
  }
  let outer_transform = self.transform
  let outer_clip = self.clip
  self.clip = self.content_mask()
  self.transform = transform
  self.content_masks.push(self.local_clip())
  self.sync_scene_transform()
  f()
  self.content_masks.pop() |> ignore
  self.transform = outer_transform
  self.clip = outer_clip
  self.sync_scene_transform()
}

///|
/// 变换后的裁剪换回局部坐标的包围盒（比精确范围大，只用于剔除）；变换退化时
/// 为空。
fn Window::local_clip(self : Window) -> @scene.ContentMask {
  match self.transform.inverse() {
    Some(inverse) =>
      @scene.ContentMask::new(inverse.map_bounds(self.clip.bounds))
    None => @scene.ContentMask::new(@scene.Bounds::new(0.0, 0.0, 0.0, 0.0))
  }
}

///|
fn Window::sync_scene_transform(self : Window) -> Unit {
  if self.transform.is_identity() {
    self.scene.set_transform(@scene.Transform::identity(), @scene.unmasked)
  } else {
    self.scene.set_transform(
      self.transform.scale_translation(self.scale),
      self.clip.scale(self.scale),
    )
  }
}

///|
/// 当前局部坐标（逻辑像素）到窗口坐标的变换。
pub fn Window::transform(self : Window) -> @scene.Transform {
  self.transform
}

///|
/// 窗口坐标的点换成当前局部坐标；变换退化时原样返回。
pub fn Window::to_local(self : Window, point : Point) -> Point {
  match self.transform.inverse() {
    Some(inverse) if !self.transform.is_identity() => {
      let (x, y) = inverse.apply(point.x, point.y)
      { x, y, }
    }
    _ => point
  }
}

///|
/// chicle 只会在节点编号非法时出错；元素树由框架构建，出错说明框架有缺陷。
fn[T] layout_call(f : () -> T raise) -> T {
  f() catch {
    e => abort("布局树内部错误：\{e}")
  }
}

///|
/// 画一帧：在 `width` x `height` 逻辑像素的窗口里布局并绘制 `root`，结果写入 `scene`。
/// 根元素放在一个与窗口等大的块级容器中。
pub fn Window::draw(
  self : Window,
  root : AnyElement,
  width : Float,
  height : Float,
  scale : Float,
) -> Unit {
  self.app.update(() => self.draw_frame(root, width, height, scale))
}

///|
/// 画过的帧数，每次绘制加一。按帧判断某样东西上一帧有没有画出来时用。
pub fn Window::frame_count(self : Window) -> Int32 {
  self.frame_count
}

///|
fn Window::draw_frame(
  self : Window,
  root : AnyElement,
  width : Float,
  height : Float,
  scale : Float,
) -> Unit {
  // 尺寸或缩放变了时不沿用缓存视图
  self.caches.begin_frame(
    self.app.now(),
    self.last_frame != (width, height, scale),
  )
  // 绘制过程中再有通知，会把它重新标脏，下一帧继续重绘
  self.dirty = false
  self.frame_count += 1
  self.last_frame = (width, height, scale)
  // 需要定时重绘的元素在本帧绘制时重新请求
  self.next_frame_at = None
  self.scene.clear()
  self.transform = @scene.Transform::identity()
  self.clip = @scene.unmasked
  self.scale = scale
  self.last_mask = @scene.unmasked
  self.scaled_mask = @scene.unmasked.scale(scale)
  self.begin_layout_frame()
  self.begin_image_frame()
  self.a11y_begin_frame()
  self.content_masks.clear()
  self.content_masks.push(
    @scene.ContentMask::new(@scene.Bounds::new(0.0, 0.0, width, height)),
  )
  self.text_styles.clear()
  self.locale_stack.clear()
  self.paint_text_colors.clear()
  self.groups.clear()
  self.text_styles.push(default_text.scaled_to(self.app.text_scale))
  self.begin_interaction_frame()
  self.platform_views.entries.clear()
  self.shared.begin_frame()
  self.begin_selection_frame()
  let previous = self.gestures.target
  self.gestures.target = None
  self.deferred_draws.clear()
  self.popups.begin_frame()
  let child = root.request_layout(self)
  // 正在拖动的东西的预览：布局和根元素一起算，预绘制、绘制在推迟的元素之后
  let preview = self.request_drag_preview()
  // 触屏选择的手柄层：画在推迟的元素之上、拖动预览之下
  let selection = self.request_selection_layer()
  let layers = [child]
  if selection is Some((_, id)) {
    layers.push(id)
  }
  if preview is Some((_, wrapper)) {
    layers.push(wrapper)
  }
  // 根元素放在与窗口等大的块级容器里
  let viewport = self.request_layout(
    { ..Style::new(), width: Px(width), height: Px(height), },
    layers,
  )
  self.commit_layout()
  self.compute_layout(viewport, Definite(width), Definite(height))
  root.prepaint_at(0.0, 0.0, self)
  self.prepaint_deferred()
  self.prepaint_selection_layer(selection)
  self.prepaint_drag_preview(preview)
  // 共享元素这一帧都在哪里已经清楚，绘制阶段据此决定原地画还是在途中
  self.resolve_shared_elements()
  // 命中区域已登记完，绘制阶段据此判断悬停
  let hovered = self.hit_test(self.mouse_position)
  self.redraw_stale_hover(hovered)
  self.hovered = hovered
  root.paint(self)
  self.paint_deferred()
  self.paint_shared_flights()
  self.paint_selection_layer(selection)
  self.paint_drag_preview(preview)
  self.finish_platform_views()
  self.finish_selection_ui()
  self.end_interaction_frame()
  self.reveal_input()
  if previous is Some(target) {
    let same = self.gestures.target is Some(next) &&
      next.id == target.id &&
      (!self.gestures.tracking_pan || next.pan is Some(_))
    if !same {
      self.cancel_gestures(previous)
    }
  }
  self.app.text_system.finish_frame()
  self.atlas.use_scene(self.scene)
  for surface in self.popups.list {
    self.atlas.use_scene(surface.scene)
  }
  self.atlas.finish_frame()
  self.end_image_frame()
  self.a11y_end_frame()
}

///|
/// 设置桌面窗口关闭请求的处理函数。返回 false 取消关闭，例如用户取消保存时。
pub fn Window::on_close_requested(self : Window, allow : () -> Bool) -> Unit {
  self.close_guard = Some(allow)
}

///|
/// 桌面宿主在释放窗口之前调用。没有注册处理函数时直接关闭。
pub fn Window::can_close(self : Window) -> Bool {
  match self.close_guard {
    Some(allow) => allow()
    None => true
  }
}

///|
/// 设置根视图：每帧由它生成元素树。
pub fn[V : Render] Window::set_root(self : Window, root : Entity[V]) -> Unit {
  self.root = Some(() => view(root))
  self.refresh()
}

///|
/// 绘制根视图。窗口不脏且尺寸、缩放都没变时沿用上一帧的场景，返回 `false`。
pub fn Window::render_root(
  self : Window,
  width : Float,
  height : Float,
  scale : Float,
) -> Bool {
  guard self.root is Some(root) else { return false }
  if !self.dirty && self.last_frame == (width, height, scale) {
    return false
  }
  self.draw(root(), width, height, scale)
  true
}

///|
fn available_space(space : @layout_geometry.AvailableSpace) -> AvailableSpace {
  match space {
    AvailDefinite(v) => Definite(Float::from_double(v))
    AvailMinContent => MinContent
    AvailMaxContent => MaxContent
  }
}

///|
/// 当前继承到的文字样式，字号和行高已经乘过文字缩放倍数。
pub fn Window::text_style(self : Window) -> ResolvedText {
  self.text_styles[self.text_styles.length() - 1]
}

///|
/// 文字缩放倍数。布局、预绘制和绘制期间是当前子树的生效倍数：`App::text_scale`，
/// 不超过祖先设的 `Div::max_text_scale`；其余时候是 `App::text_scale`。
///
/// `text_size`、`line_height` 和 `text_style` 已经算上它。自己构造 `TextStyle` 排版的
/// 控件要把字号和行高乘上它，放文字又固定高度的控件要按它长高。
pub fn Window::text_scale(self : Window) -> Float {
  // 帧外栈底是上一帧的倍数，可能已经过时
  if self.text_styles.length() > 1 {
    self.text_style().scale
  } else {
    self.app.text_scale
  }
}

///|
/// 在 `refinement` 覆盖后的文字样式下执行 `f`。`refinement` 里的字号和行高是没乘
/// 文字缩放倍数的值。
pub fn Window::with_text_style(
  self : Window,
  refinement : TextRefinement,
  f : () -> Unit,
) -> Unit {
  let base = self.text_style()
  let font_size = refinement.font_size.unwrap_or(base.font_size)
  let line_height = match refinement.line_height {
    Some(h) => h
    // 只改字号时行高跟着按比例变
    None =>
      if refinement.font_size is Some(_) {
        font_size * 1.4
      } else {
        base.line_height
      }
  }
  let scale = match refinement.max_scale {
    Some(max) => base.scale.min(max)
    None => base.scale
  }
  self.text_styles.push({
    style: {
      font_size: font_size * scale,
      line_height: line_height * scale,
      letter_spacing: match refinement.letter_spacing {
        None => base.style.letter_spacing
        spacing => spacing
      },
      family: refinement.family.unwrap_or(base.style.family),
      weight: refinement.weight.unwrap_or(base.style.weight),
      italic: refinement.italic.unwrap_or(base.style.italic),
      underline: refinement.underline.unwrap_or(base.style.underline),
      strikethrough: refinement.strikethrough.unwrap_or(
        base.style.strikethrough,
      ),
    },
    color: refinement.color.unwrap_or(base.color),
    nowrap: refinement.nowrap.unwrap_or(base.nowrap),
    ellipsis: refinement.ellipsis.unwrap_or(base.ellipsis),
    ellipsis_at: refinement.ellipsis_at.unwrap_or(base.ellipsis_at),
    max_lines: refinement.max_lines.unwrap_or(base.max_lines),
    // 另设了颜色的子树不再用祖先的渐变
    fill: if refinement.fill is None && refinement.color is None {
      base.fill
    } else {
      refinement.fill
    },
    align: refinement.align.unwrap_or(base.align),
    scale,
    font_size,
    line_height,
  })
  f()
  self.text_styles.pop() |> ignore
}

///|
/// 当前的裁剪区域（逻辑像素）。
pub fn Window::content_mask(self : Window) -> @scene.ContentMask {
  self.content_masks[self.content_masks.length() - 1]
}

///|
/// 把裁剪区域缩小到与 `mask`（四角半径为 `corner_radii` 的圆角矩形）的交集后
/// 执行 `f`。
pub fn Window::with_content_mask(
  self : Window,
  mask : @scene.Bounds,
  f : () -> Unit,
  corner_radii~ : @scene.Corners = @scene.Corners::all(0.0),
  corner_shape~ : @scene.CornerShape = Circular,
) -> Unit {
  self.with_mask(@scene.ContentMask::new(mask, corner_radii~, corner_shape~), f)
}

///|
fn Window::with_mask(
  self : Window,
  mask : @scene.ContentMask,
  f : () -> Unit,
) -> Unit {
  self.content_masks.push(self.content_mask().intersect(mask))
  f()
  self.content_masks.pop() |> ignore
}

///|
fn Window::device_mask(self : Window) -> @scene.ContentMask {
  let mask = self.content_mask()
  if !physical_equal(mask, self.last_mask) {
    self.last_mask = mask
    self.scaled_mask = mask.scale(self.scale)
  }
  self.scaled_mask
}

///|
fn Window::device(self : Window, b : @scene.Bounds) -> @scene.Bounds {
  let s = self.scale
  @scene.Bounds::new(b.x * s, b.y * s, b.width * s, b.height * s)
}

///|
fn Window::device_corners(self : Window, c : @scene.Corners) -> @scene.Corners {
  let s = self.scale
  {
    top_left: c.top_left * s,
    top_right: c.top_right * s,
    bottom_right: c.bottom_right * s,
    bottom_left: c.bottom_left * s,
  }
}

///|
/// 按 `style` 画路径 `path`，路径原点位于 (`x`, `y`)（逻辑像素），受当前裁剪
/// 区域限制。路径按设备像素光栅化并缓存，一直在画的相同路径只光栅化一次，不再画之后
/// 腾出空间。超过 8192 x 8192 像素（设备像素，按面积算）的不画，只打印一条日志。
///
/// `background` 是填充，纯色或渐变都行（与 GPUI 的 `paint_path` 相同）；渐变相对
/// 路径的包围盒（光栅化出来的范围，含描边的宽度）计算，和矩形上的渐变一样
/// 受不透明度、变换、遮罩影响。
pub fn[B : @scene.IntoBackground] Window::paint_path(
  self : Window,
  path : @vector.Path,
  x : Float,
  y : Float,
  background : B,
  style~ : @vector.PathStyle = @vector.PathStyle::fill(),
) -> Unit {
  self.vectors.paint_path(
    path,
    style,
    self.scene,
    self.atlas,
    x * self.scale,
    y * self.scale,
    self.scale,
    background.into_background(),
    content_mask=self.device_mask(),
  )
}

///|
/// 把 SVG 文档 `source` 缩放到 `bounds`（逻辑像素）画出来，按 alpha 通道用
/// `color` 着色，受当前裁剪区域限制。
pub fn Window::paint_svg(
  self : Window,
  source : String,
  bounds : @scene.Bounds,
  color : @scene.Rgba,
) -> Unit {
  self.vectors.paint_svg(
    source,
    self.scene,
    self.atlas,
    self.device(bounds),
    color,
    content_mask=self.device_mask(),
  )
}

///|
/// 画一条从 (`x`, `y`) 开始、宽 `width` 的下划线（逻辑像素），`y` 是线的顶边。
/// 波浪线（拼写检查、诊断等）占 `thickness` 的 4 倍高，振幅为粗细的 1.5 倍。
pub fn Window::paint_underline(
  self : Window,
  x : Float,
  y : Float,
  width : Float,
  color : @scene.Rgba,
  thickness~ : Float = 1.0,
  wavy~ : Bool = false,
) -> Unit {
  guard width > 0.0 else { return }
  if !wavy {
    self.paint_quad(
      @scene.Bounds::new(x, y, width, thickness),
      background=color,
    )
    return
  }
  let amplitude = thickness * 1.5
  let half_wave = (thickness * 3.0).max(2.0)
  let mid = amplitude + thickness / 2.0
  let path = @vector.Path::new().move_to(0.0, mid)
  let mut at : Float = 0.0
  let mut up = true
  while at < width {
    let next = (at + half_wave).min(width)
    // 二次曲线的顶点在控制点偏移量的一半处
    let control = if up { mid - 2.0 * amplitude } else { mid + 2.0 * amplitude }
    path.quad_to((at + next) / 2.0, control, next, mid) |> ignore
    at = next
    up = !up
  }
  self.paint_path(path, x, y, color, style=@vector.PathStyle::stroke(thickness))
}

///|
/// 画一个矩形（逻辑像素），受当前裁剪区域限制。
pub fn[B : @scene.IntoBackground] Window::paint_quad(
  self : Window,
  bounds : @scene.Bounds,
  background~ : B,
  border_color~ : @scene.Rgba = @scene.transparent,
  border_widths~ : @scene.Edges = @scene.Edges::all(0.0),
  corner_radii~ : @scene.Corners = @scene.Corners::all(0.0),
  corner_shape~ : @scene.CornerShape = Circular,
) -> Unit {
  let s = self.scale
  self.scene.insert_quad(
    @scene.Quad::new(
      self.device(bounds),
      content_mask=self.device_mask(),
      background=background.into_background(),
      border_color~,
      corner_radii=self.device_corners(corner_radii),
      corner_shape~,
      border_widths={
        top: border_widths.top * s,
        right: border_widths.right * s,
        bottom: border_widths.bottom * s,
        left: border_widths.left * s,
      },
    ),
  )
}

///|
/// 先对当前背景应用可选颜色矩阵，再做高斯模糊。区域、圆角和 sigma 都使用逻辑像素。
pub fn Window::paint_backdrop_blur(
  self : Window,
  bounds : @scene.Bounds,
  sigma : Float,
  corner_radii~ : @scene.Corners = @scene.Corners::all(0.0),
  corner_shape~ : @scene.CornerShape = Circular,
  color_matrix? : @scene.ColorMatrix,
  glass? : @scene.LiquidGlass,
) -> Unit {
  self.scene.insert_backdrop_blur(
    self.device(bounds),
    sigma * self.scale,
    content_mask=self.device_mask(),
    corner_radii=self.device_corners(corner_radii),
    corner_shape~,
    color_matrix?,
    glass?=glass.map(g => {
      ..g,
      refraction: g.refraction * self.scale,
      depth: g.depth * self.scale,
    }),
  )
}

///|
/// 画元素 `bounds` 的盒阴影（逻辑像素），受当前裁剪区域限制。
pub fn Window::paint_shadow(
  self : Window,
  bounds : @scene.Bounds,
  corner_radii : @scene.Corners,
  shadow : BoxShadow,
  corner_shape~ : @scene.CornerShape = Circular,
) -> Unit {
  let shadow_bounds = @scene.Bounds::new(
    bounds.x + shadow.offset_x,
    bounds.y + shadow.offset_y,
    bounds.width,
    bounds.height,
  ).dilate(shadow.spread)
  self.scene.insert_shadow(
    @scene.Shadow::new(
      self.device(shadow_bounds),
      shadow.color,
      corner_radii=self.device_corners(corner_radii),
      corner_shape~,
      content_mask=self.device_mask(),
      blur_radius=shadow.blur * self.scale,
    ),
  )
}

///|
/// 是否将每行的文字基线相对行顶取整到逻辑像素，默认关闭。仅影响绘制，
/// 不改变行高、滚动偏移或选区，和 `set_layout_rounding` 独立。
pub fn Window::set_text_baseline_rounding(
  self : Window,
  enabled : Bool,
) -> Unit {
  if self.round_text_baseline != enabled {
    self.round_text_baseline = enabled
    self.refresh()
  }
}

///|
/// 画排好版的文字，(`x`, `y`) 是文本块左上角（逻辑像素），受当前裁剪区域限制。
/// 富文本的各部分按 `run_colors` 着色；`align` 让每一行在宽 `box_width` 的
/// 容器里靠左、居中或靠右（宽度比行窄时从左边溢出，与 GPUI 相同）；`fill` 用渐变代替
/// `color`。见 `@text.TextSystem::paint`。
pub fn Window::paint_text(
  self : Window,
  layout : @text.TextLayout,
  x : Float,
  y : Float,
  color : @scene.Rgba,
  run_colors~ : Array[@scene.Rgba] = [],
  align~ : @text.TextAlign = Left,
  box_width~ : Float = 0.0,
  fill? : @scene.Background,
) -> Unit {
  self.app.text_system.paint(
    layout,
    self.scene,
    self.atlas,
    x * self.scale,
    y * self.scale,
    self.scale,
    color,
    content_mask=self.device_mask(),
    run_colors~,
    align~,
    box_width~,
    round_baseline=self.round_text_baseline,
    fill?,
  )
}
