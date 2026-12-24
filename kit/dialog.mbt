// 对话框，移植自 gpui-kit 的 `dialog/dialog.rs`（Apache-2.0）：模态对话框的
// 样式层。头部、标题、内容、底栏，宽度、距顶偏移、居中，背景遮罩（点它关不
// 关）、关闭按钮、Escape 取消和回车确认、焦点陷阱、可滚动的内容区和最大高度、
// 叠着的几个对话框、入场退场动画，都在这里。
//
// 对话框由 `Root` 托管：`open_dialog(window, build)` 把构建函数交给根层，根层
// 每帧调用它得到一个 `Dialog` 再画出来，所以构建函数要便宜，持久的状态（输入框
// 实体、滚动位置）放在外面。

///|
/// 对话框在窗口里的编号，`open_dialog` 返回它，用 `close_dialog_by_id` 关闭
/// 那一个，即使上面还叠着别的对话框。窗口存在期间编号不重复。
#derive(Eq, Hash, Debug)
pub struct DialogId(Int32)

///|
pub impl Compare for DialogId with fn compare(self, other) {
  self.0.compare(other.0)
}

///|
/// 对话框默认的内边距，像素。
let dialog_padding : Float = 16.0

///|
/// 对话框和窗口边缘至少留出的距离（gpui-kit 的 `spacing_tokens().lg`）。
let dialog_margin : Float = 16.0

///|
/// 对话框的按钮配置。每个字段在设置之前都是“没设置”，没设置的字段渲染时用
/// 各自的默认值；把一个配置交给 `Dialog::button_props` 只覆盖它设置了的字段，
/// 对话框已有的东西保留：`AlertDialog::confirm` 要的取消按钮、先前 `on_ok`
/// 装上的回调。
pub struct DialogButtonProps {
  priv mut ok_text : String?
  priv mut ok_variant : ButtonVariant?
  priv mut cancel_text : String?
  priv mut cancel_variant : ButtonVariant?
  priv mut show_cancel : Bool?
  priv mut on_ok : DialogDecision?
  priv mut on_cancel : DialogDecision?
  priv mut on_close : DialogClosed?
}

///|
pub fn DialogButtonProps::new() -> DialogButtonProps {
  {
    ok_text: None,
    ok_variant: None,
    cancel_text: None,
    cancel_variant: None,
    show_cancel: None,
    on_ok: None,
    on_cancel: None,
    on_close: None,
  }
}

///|
/// 确定按钮的文字，默认“确定”。
pub fn DialogButtonProps::ok_text(
  self : DialogButtonProps,
  text : String,
) -> DialogButtonProps {
  self.ok_text = Some(text)
  self
}

///|
/// 确定按钮的样式，默认 `Primary`。
pub fn DialogButtonProps::ok_variant(
  self : DialogButtonProps,
  variant : ButtonVariant,
) -> DialogButtonProps {
  self.ok_variant = Some(variant)
  self
}

///|
/// 取消按钮的文字，默认“取消”。
pub fn DialogButtonProps::cancel_text(
  self : DialogButtonProps,
  text : String,
) -> DialogButtonProps {
  self.cancel_text = Some(text)
  self
}

///|
/// 取消按钮的样式，默认 `Default`。
pub fn DialogButtonProps::cancel_variant(
  self : DialogButtonProps,
  variant : ButtonVariant,
) -> DialogButtonProps {
  self.cancel_variant = Some(variant)
  self
}

///|
/// 默认底栏是否画取消按钮，默认不画。
pub fn DialogButtonProps::show_cancel(
  self : DialogButtonProps,
  show : Bool,
) -> DialogButtonProps {
  self.show_cancel = Some(show)
  self
}

///|
/// 确认时的回调，返回 `true` 才关闭对话框，返回 `false` 对话框保持打开。
pub fn DialogButtonProps::on_ok(
  self : DialogButtonProps,
  handler : DialogDecision,
) -> DialogButtonProps {
  self.on_ok = Some(handler)
  self
}

///|
/// 取消时的回调，返回 `true` 才关闭对话框，返回 `false` 对话框保持打开。
pub fn DialogButtonProps::on_cancel(
  self : DialogButtonProps,
  handler : DialogDecision,
) -> DialogButtonProps {
  self.on_cancel = Some(handler)
  self
}

///|
/// 关闭之后的回调，在 `on_ok`、`on_cancel` 之后调用。
pub fn DialogButtonProps::on_close(
  self : DialogButtonProps,
  handler : DialogClosed,
) -> DialogButtonProps {
  self.on_close = Some(handler)
  self
}

///|
fn[T] merge_field(slot : T?, value : T?) -> T? {
  if value is Some(_) {
    value
  } else {
    slot
  }
}

///|
/// 接过 `other` 设置了的所有字段，其余保留。
fn DialogButtonProps::merge(
  self : DialogButtonProps,
  other : DialogButtonProps,
) -> Unit {
  self.ok_text = merge_field(self.ok_text, other.ok_text)
  self.ok_variant = merge_field(self.ok_variant, other.ok_variant)
  self.cancel_text = merge_field(self.cancel_text, other.cancel_text)
  self.cancel_variant = merge_field(self.cancel_variant, other.cancel_variant)
  self.show_cancel = merge_field(self.show_cancel, other.show_cancel)
  self.on_ok = merge_field(self.on_ok, other.on_ok)
  self.on_cancel = merge_field(self.on_cancel, other.on_cancel)
  self.on_close = merge_field(self.on_close, other.on_close)
}

///|
fn DialogButtonProps::copy(self : DialogButtonProps) -> DialogButtonProps {
  { ..self, }
}

///|
/// 默认底栏是否画取消按钮。
fn DialogButtonProps::is_cancel_shown(self : DialogButtonProps) -> Bool {
  self.show_cancel.unwrap_or(false)
}

///|
/// 确认的回调，默认同意关闭。
fn DialogButtonProps::ok_handler(self : DialogButtonProps) -> DialogDecision {
  match self.on_ok {
    Some(handler) => handler
    None => (_, _, _) => true
  }
}

///|
/// 取消的回调，默认同意关闭。
fn DialogButtonProps::cancel_handler(
  self : DialogButtonProps,
) -> DialogDecision {
  match self.on_cancel {
    Some(handler) => handler
    None => (_, _, _) => true
  }
}

///|
/// 关闭之后的回调，默认什么也不做。
fn DialogButtonProps::close_handler(self : DialogButtonProps) -> DialogClosed {
  match self.on_close {
    Some(handler) => handler
    None => (_, _, _) => ()
  }
}

///|
fn DialogButtonProps::render_ok(
  self : DialogButtonProps,
  window : @ui.Window,
  _app : @ui.App,
) -> @ui.AnyElement {
  DialogButton::{
    anchor_key: "dialog-ok-anchor",
    button: Button::new("ok")
    .label(self.ok_text.unwrap_or(KitStrings::of(window).ok))
    .with_variant(self.ok_variant.unwrap_or(ButtonVariant::Primary)),
    action: confirm,
  }
  |> @ui.component
}

///|
fn DialogButtonProps::render_cancel(
  self : DialogButtonProps,
  window : @ui.Window,
  _app : @ui.App,
) -> @ui.AnyElement {
  DialogButton::{
    anchor_key: "dialog-cancel-anchor",
    button: Button::new("cancel")
    .label(self.cancel_text.unwrap_or(KitStrings::of(window).cancel))
    .with_variant(self.cancel_variant.unwrap_or(ButtonVariant::Default)),
    action: cancel,
  }
  |> @ui.component
}

///|
/// 默认的对话框按钮：点它向所在的对话框派发 `action`，不管此刻焦点在哪里。
priv struct DialogButton {
  /// 每个按钮不同：确定、取消两个兄弟在同一个作用域里渲染
  anchor_key : String
  button : Button
  action : @ui.Action
}

///|
impl @ui.RenderOnce for DialogButton with fn render(self, window, _app) {
  let anchor = DialogAnchor::new(self.anchor_key, window)
  let action = self.action
  @ui.component(
    self.button
    .child(anchor.element())
    .on_click((window, _) => anchor.dispatch(action, window)),
  )
}

///|
priv struct DialogProps {
  mut width : Float
  mut max_width : Float?
  mut margin_top : Float?
  mut centered : Bool
  mut close_button : Bool
  mut overlay : Bool
  mut overlay_closable : Bool
  /// 这个对话框的背景要不要画出遮罩：只有最新的没在退场的那个画，叠着的
  /// 几个遮罩不叠加
  mut overlay_visible : Bool
  mut keyboard : Bool
  mut entrance : DialogEntrance
}

///|
fn DialogProps::new() -> DialogProps {
  {
    width: 448.0,
    max_width: None,
    margin_top: None,
    centered: false,
    close_button: true,
    overlay: true,
    overlay_closable: true,
    overlay_visible: false,
    keyboard: true,
    entrance: SlideDown,
  }
}

///|
fn DialogProps::copy(self : DialogProps) -> DialogProps {
  { ..self, }
}

///|
/// 对话框内容区（`Dialog::content`）的构建函数。
pub type DialogContentBuilder = (DialogContent, @ui.Window, @ui.App) -> DialogContent

///|
/// 对话框里滚动区的滚动位置，按对话框的作用域跨帧保存。
let dialog_scrolls : @ui.KeyedState[@ui.ScrollHandle] = @ui.KeyedState::new()

///|
/// 模态对话框。
///
/// ```
/// @kit.open_dialog(window, (dialog, _, _) => {
///   dialog.title("重命名").child("给文件起个新名字").footer(
///     @kit.DialogFooter::new().child(@kit.DialogClose::new().trigger(b => b.label("取消"))),
///   )
/// })
/// ```
pub struct Dialog {
  priv mut title : @ui.AnyElement?
  priv mut header : @ui.AnyElement?
  priv mut footer : @ui.AnyElement?
  priv children : Array[@ui.AnyElement]
  priv mut trigger : @ui.AnyElement?
  priv mut content : DialogContentBuilder?
  priv mut props : DialogProps
  priv button_props : DialogButtonProps
  priv mut padding_top : Float?
  priv mut padding_right : Float?
  priv mut padding_bottom : Float?
  priv mut padding_left : Float?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  priv mut initial_focus : @ui.FocusHandle?
  /// 是警示对话框：背景不关闭它
  priv mut alert : Bool
  // 下面几项由根层在每帧画它之前填写
  priv mut focus : @ui.FocusHandle
  /// 它下面还开着的对话框个数，决定向下错开多少
  priv mut stack_depth : Int32
  priv mut topmost : Bool
  priv mut motion : DialogMotion?
  priv mut id : Int32
}

///|
pub fn Dialog::new(app : @ui.App) -> Dialog {
  {
    title: None,
    header: None,
    footer: None,
    children: [],
    trigger: None,
    content: None,
    props: DialogProps::new(),
    button_props: DialogButtonProps::new(),
    padding_top: None,
    padding_right: None,
    padding_bottom: None,
    padding_left: None,
    refine: None,
    initial_focus: None,
    alert: false,
    focus: app.focus_handle(),
    stack_depth: 0,
    topmost: true,
    motion: None,
    id: 0,
  }
}

///|
/// 触发元素：设了它，对话框渲染成这个元素，点它才打开对话框（用 `title`、
/// `child` 等设的内容不会显示，内容用 `content` 给）。
pub fn[E : @ui.IntoElement] Dialog::trigger(
  self : Dialog,
  trigger : E,
) -> Dialog {
  self.trigger = Some(trigger.into_any())
  self
}

///|
/// 内容区的构建函数：声明式用法里在打开时调用。
pub fn Dialog::content(self : Dialog, builder : DialogContentBuilder) -> Dialog {
  self.content = Some(builder)
  self
}

///|
/// 标题，画在头部下面、内容上面。
pub fn[E : @ui.IntoElement] Dialog::title(self : Dialog, title : E) -> Dialog {
  self.title = Some(title.into_any())
  self
}

///|
/// 头部，画在标题和内容上面（`AlertDialog` 用它放图标、标题和描述）。
fn[E : @ui.IntoElement] Dialog::header(self : Dialog, header : E) -> Dialog {
  self.header = Some(header.into_any())
  self
}

///|
/// 底栏，画在对话框底部，一般放操作按钮。
///
/// 普通 `Dialog` 不会按 `button_props` 画按钮：它只给 `confirm`、`cancel`
/// 两个动作装上回调。按钮自己用 `DialogFooter` 搭，或者用 `AlertDialog`——
/// 没设底栏时它按 `button_props` 搭一个默认的。
pub fn[E : @ui.IntoElement] Dialog::footer(self : Dialog, footer : E) -> Dialog {
  self.footer = Some(footer.into_any())
  self
}

///|
/// 正文：一个可滚动的区域，内容比最大高度高时出现滚动条。可以调用多次。
pub fn[E : @ui.IntoElement] Dialog::child(self : Dialog, child : E) -> Dialog {
  self.children.push(child.into_any())
  self
}

///|
/// 按钮配置。只覆盖配置里设置了的字段，其余保留，所以和 `on_ok`、
/// `AlertDialog::confirm` 的先后顺序无关。
pub fn Dialog::button_props(
  self : Dialog,
  button_props : DialogButtonProps,
) -> Dialog {
  self.button_props.merge(button_props)
  self
}

///|
/// 关闭之后的回调，在 `on_ok`、`on_cancel` 之后调用。
pub fn Dialog::on_close(self : Dialog, handler : DialogClosed) -> Dialog {
  self.button_props.on_close = Some(handler)
  self
}

///|
/// 确认的回调（回车、确定按钮），返回 `true` 才关闭，返回 `false` 对话框保持
/// 打开，应用可以稍后用 `close_dialog_by_id` 再关（异步确认）。
pub fn Dialog::on_ok(self : Dialog, handler : DialogDecision) -> Dialog {
  self.button_props.on_ok = Some(handler)
  self
}

///|
/// 取消的回调（Escape、点背景、取消按钮、关闭按钮），返回 `true` 才关闭，
/// 返回 `false` 对话框保持打开。
pub fn Dialog::on_cancel(self : Dialog, handler : DialogDecision) -> Dialog {
  self.button_props.on_cancel = Some(handler)
  self
}

///|
/// 右上角的关闭按钮，默认有。
pub fn Dialog::close_button(self : Dialog, close_button : Bool) -> Dialog {
  self.props.close_button = close_button
  self
}

///|
/// 距窗口顶部的偏移，默认窗口高度的十分之一。
pub fn Dialog::margin_top(self : Dialog, margin_top : Float) -> Dialog {
  self.props.margin_top = Some(margin_top)
  self
}

///|
/// 在窗口里垂直居中，不管多高，代替 `margin_top`。
pub fn Dialog::centered(self : Dialog) -> Dialog {
  self.props.centered = true
  self
}

///|
/// 宽度，默认 448 像素。不会比窗口宽度减去两边的边距更宽。
pub fn Dialog::width(self : Dialog, width : Float) -> Dialog {
  self.props.width = width
  self
}

///|
/// 同 `width`。
pub fn Dialog::w(self : Dialog, width : Float) -> Dialog {
  self.props.width = width
  self
}

///|
/// 最大宽度，默认不限。
pub fn Dialog::max_w(self : Dialog, max_width : Float) -> Dialog {
  self.props.max_width = Some(max_width)
  self
}

///|
/// 有没有背景遮罩，默认有。
pub fn Dialog::overlay(self : Dialog, overlay : Bool) -> Dialog {
  self.props.overlay = overlay
  self
}

///|
/// 点背景是否关闭，默认关闭。警示对话框不会因为点背景而关闭。
pub fn Dialog::overlay_closable(
  self : Dialog,
  overlay_closable : Bool,
) -> Dialog {
  self.props.overlay_closable = overlay_closable
  self
}

///|
/// 是否响应键盘：Escape 取消、回车确认，默认响应。
pub fn Dialog::keyboard(self : Dialog, keyboard : Bool) -> Dialog {
  self.props.keyboard = keyboard
  self
}

///|
/// 入场方式，默认 `SlideDown`。表面和背景一起动，关闭时倒着播回去；减少动态
/// 效果或者 `None` 时直接显示最终状态。
pub fn Dialog::entrance(self : Dialog, entrance : DialogEntrance) -> Dialog {
  self.props.entrance = entrance
  self
}

///|
/// 打开时优先获得焦点的元素，默认是里面第一个停靠点。
pub fn Dialog::initial_focus(self : Dialog, handle : @ui.FocusHandle) -> Dialog {
  self.initial_focus = Some(handle)
  self
}

///|
/// 四边的内边距，默认 16。头部、标题、内容、底栏的水平内边距、表面的上下
/// 内边距都取它们。
pub fn Dialog::p(self : Dialog, padding : Float) -> Dialog {
  self.padding_top = Some(padding)
  self.padding_right = Some(padding)
  self.padding_bottom = Some(padding)
  self.padding_left = Some(padding)
  self
}

///|
pub fn Dialog::px(self : Dialog, padding : Float) -> Dialog {
  self.padding_left = Some(padding)
  self.padding_right = Some(padding)
  self
}

///|
pub fn Dialog::py(self : Dialog, padding : Float) -> Dialog {
  self.padding_top = Some(padding)
  self.padding_bottom = Some(padding)
  self
}

///|
pub fn Dialog::pt(self : Dialog, padding : Float) -> Dialog {
  self.padding_top = Some(padding)
  self
}

///|
pub fn Dialog::pr(self : Dialog, padding : Float) -> Dialog {
  self.padding_right = Some(padding)
  self
}

///|
pub fn Dialog::pb(self : Dialog, padding : Float) -> Dialog {
  self.padding_bottom = Some(padding)
  self
}

///|
pub fn Dialog::pl(self : Dialog, padding : Float) -> Dialog {
  self.padding_left = Some(padding)
  self
}

///|
/// 调整表面的样式（底色、边框、阴影之类）。内边距用 `p`、`px`、`py` 等给，
/// 因为头部、标题、内容、底栏要按它们对齐。
pub fn Dialog::refine(self : Dialog, f : (@ui.Div) -> @ui.Div) -> Dialog {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
/// 变成警示对话框：背景不关闭它。
fn Dialog::with_base_alert_dialog(self : Dialog) -> Dialog {
  self.alert = true
  self.props.overlay_closable = false
  self
}

///|
fn Dialog::has_overlay(self : Dialog) -> Bool {
  self.props.overlay
}

///|
/// 把这个对话框的配置原样搬到另一个新建的对话框上：声明式的触发元素打开时用。
fn Dialog::config(self : Dialog) -> (Dialog) -> Dialog {
  let content = self.content
  let refine = self.refine
  let props = self.props.copy()
  let button_props = self.button_props.copy()
  let initial_focus = self.initial_focus
  let alert = self.alert
  let paddings = (
    self.padding_top,
    self.padding_right,
    self.padding_bottom,
    self.padding_left,
  )
  dialog => {
    dialog.alert = alert
    dialog.props = props.copy()
    dialog.refine = refine
    dialog.initial_focus = initial_focus
    dialog.button_props.merge(button_props.copy())
    dialog.padding_top = paddings.0
    dialog.padding_right = paddings.1
    dialog.padding_bottom = paddings.2
    dialog.padding_left = paddings.3
    dialog.content = content
    dialog
  }
}

///|
pub impl @ui.IntoElement for Dialog with fn into_any(self) {
  @ui.component(self)
}

///|
fn Dialog::render_trigger(
  self : Dialog,
  trigger : @ui.AnyElement,
) -> @ui.AnyElement {
  let configure = self.config()
  @ui.component(
    DialogTrigger::new(trigger).on_open((window, _) => {
      open_dialog(window, (dialog, _, _) => configure(dialog)) |> ignore
    }),
  )
}

///|
pub impl @ui.RenderOnce for Dialog with fn render(self, window, app) {
  if self.trigger is Some(trigger) {
    return self.render_trigger(trigger)
  }
  let theme = Theme::global()
  let props = self.props
  // 窗口里没被系统栏和软键盘盖住的部分
  let area = window.safe_bounds()
  let margin = dialog_margin
  let layer_offset = Float::from_int(self.stack_depth) * 16.0
  // 竖直方向：居中时以窗口中线为准，否则离顶部 `margin_top`（默认十分之一
  // 窗口高度）；叠着的对话框每层再向下错开 16
  let (anchor, base_y) : (@ui.Anchor, Float) = if props.centered {
    (LeftCenter, area.y + area.height / 2.0)
  } else {
    (TopLeft, area.y + props.margin_top.unwrap_or(area.height / 10.0))
  }
  let y = base_y + layer_offset
  let entrance = props.entrance
  let (closing, visibility) : (Bool, Float) = match self.motion {
    Some(motion) => (motion.closing, motion.visibility.clamp(min=0.0, max=1.0))
    None => (false, 1.0)
  }
  let fade_overlay = closing && props.overlay_visible
  // 不比窗口减去两边的边距更宽：小窗口里表面缩小，不会跑出窗口
  let width = props.width.min((area.width - margin * 2.0).max(0.0))
  let x = area.x + (area.width - width) / 2.0
  let max_height = (area.height - margin * 2.0 - layer_offset).max(0.0)
  let pad_top = self.padding_top.unwrap_or(dialog_padding)
  let pad_right = self.padding_right.unwrap_or(dialog_padding)
  let pad_bottom = self.padding_bottom.unwrap_or(dialog_padding)
  let pad_left = self.padding_left.unwrap_or(dialog_padding)
  // 最新的没在退场的对话框拥有 Escape、背景和焦点陷阱；退场的对话框只是
  // 留着把自己播完
  let is_topmost = !closing && self.topmost
  let ring = focus_ring_width
  // 头部、标题、内容、正文都裁剪自己的内容。对称的内边距和负外边距给控件
  // 画在边框外面的焦点环留出地方，又不挪动任何东西
  let inner = v_flex().flex_1().overflow_hidden().py(ring).my(-ring).gap(8.0)
  let close_right = (pad_right - 10.0).max(8.0)
  // 文字放大后标题更容易排到右端：给右上角 24 像素的关闭按钮让出位置
  let heading_right = if props.close_button && window.text_scale() > 1.0 {
    pad_right.max(close_right + 24.0 + 4.0)
  } else {
    pad_right
  }
  if self.header is Some(header) {
    inner.child(@ui.div().pl(pad_left).pr(heading_right).child(header))
    |> ignore
  }
  if self.title is Some(title) {
    inner.child(
      DialogTitle::new()
      .refine(d => d.pl(pad_left).pr(heading_right))
      .child(title),
    )
    |> ignore
  }
  if self.content is Some(builder) {
    inner.child(
      builder(
        DialogContent::new().refine(d => {
          d.gap(pad_bottom).pl(pad_left).pr(pad_right)
        }),
        window,
        app,
      ),
    )
    |> ignore
  }
  if !self.children.is_empty() {
    // 正文是滚动区：占剩下的高度，内容更高时在里面滚动。对称的内边距和
    // 负外边距同样给焦点环留地方
    let scroll = window.use_keyed_state(dialog_scrolls, "dialog-body-scroll", () => {
      @ui.ScrollHandle::new()
    })
    // 外层裁剪、占剩下的高度（参考实现的 `flex_1` + `overflow_hidden`），里面的
    // 竖列铺满它并滚动
    inner.child(
      @ui.div()
      .flex_1()
      .overflow_hidden()
      .my(-ring)
      .child(
        v_flex()
        .id("dialog-body")
        .size_full()
        .overflow_y_scroll(scroll)
        .py(ring)
        .pl(pad_left)
        .pr(pad_right)
        // 子元素放在一个不收缩的竖列里：滚动区容纳不下时，有固定高度的子元素
        // 不会被压扁，而是撑出滚动范围
        .child(v_flex().flex_none().children(self.children)),
      ),
    )
    |> ignore
  }
  let surface = v_flex()
    .id("dialog-surface")
    .bg(theme.tokens.background)
    .border(1.0)
    .border_color(theme.colors.border)
    .rounded(theme.radius_lg)
    .min_h(rem(6.0))
    .pt(pad_top)
    .pb(pad_bottom)
    .gap(pad_top.max(8.0))
  apply_refine(surface, self.refine)
  surface.px(0.0).occlude().w(width) |> ignore
  if props.max_width is Some(max_width) {
    surface.max_w(max_width) |> ignore
  }
  surface.max_h(max_height).child(inner) |> ignore
  if self.footer is Some(footer) {
    surface.child(
      @ui.div().flex_none().pl(pad_left).pr(pad_right).child(footer),
    )
    |> ignore
  }
  if props.close_button {
    let top = (pad_top - 10.0).max(8.0)
    surface.child(
      DialogClose::new(id="dialog-x")
      // 关闭按钮在终点边：从右往左时在左上角
      .refine(d => d.absolute().top(top).inset_e(close_right, app))
      .trigger(button => button.small().ghost().icon(X)),
    )
    |> ignore
  }
  if closing {
    // 退场的表面不接受输入。盖板画在内容之后，内容里的控件够不着鼠标
    surface.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .right(0.0)
      .bottom(0.0)
      .occlude()
      .on_mouse_down(Left, (_, window, _) => window.stop_propagation())
      .on_mouse_down(Right, (_, window, _) => window.stop_propagation())
      .on_mouse_down(Middle, (_, window, _) => window.stop_propagation())
      .on_scroll_wheel((_, window, _) => window.stop_propagation()),
    )
    |> ignore
  }
  // 根层把表面放进置顶绘制，祖先的不透明度管不到它，所以表面自己淡入淡出
  surface
  .opacity(visibility)
  .shadow(black(0.1 * visibility), offset_y=20.0, blur=12.5, spread=-5.0)
  .shadow(black(0.1 * visibility), offset_y=8.0, blur=5.0, spread=-6.0)
  |> ignore
  let positioner = @ui.Positioner::corner(anchor, {
      x,
      y: if entrance is SlideDown {
        y * visibility
      } else {
        y
      },
    })
    .margin(margin)
    .child(surface)
  if entrance is FadeSlide {
    // 位移在定好最终位置之后才知道：落点上方剩多少空间就最多位移多少
    let style = surface.style()
    let travel = theme.motion.distance_short
    positioner.on_position(resolved => {
      let available = (resolved.bounds.y - area.y - margin).max(0.0)
      let travel = travel.max(0.0).min(available)
      style.transform = @scene.Transform::translate(
        0.0,
        -travel * (1.0 - visibility),
      )
    })
    |> ignore
  }
  let on_ok = self.button_props.ok_handler()
  let on_cancel = self.button_props.cancel_handler()
  let on_close = self.button_props.close_handler()
  let host = BaseDialog::new(app)
    .focus_handle(self.focus)
    .layer(is_topmost)
    .focus_trap(!closing)
    .restore_focus(false)
    .auto_focus(false)
    .occlude(!closing)
    .close_on_escape(props.keyboard && !closing)
    .close_on_backdrop_press(props.overlay_closable && !closing && !self.alert)
    .on_ok((event, window, app) => !closing && on_ok(event, window, app))
    .on_cancel((event, window, app) => !closing && on_cancel(event, window, app))
    .on_close(on_close)
    .request_close((deferred, window, _) => {
      // 已经在退场的对话框不能再去关它下面的
      if !closing {
        if deferred {
          defer_close_dialog(window)
        } else {
          close_dialog(window)
        }
      }
    })
    .popup(positioner)
  if window.accessibility_recording() {
    host.alert = self.alert
    // 标题、描述零件的元素编号固定，读屏里它们是对话框的名字和说明
    host.labelled_by = ["dialog-title"]
    host.a11y_hidden = closing
    host.described_by = ["dialog-description"]
  }
  if props.overlay && !closing {
    host.backdrop(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .right(0.0)
      .bottom(0.0)
      .bg(
        if props.overlay_visible {
          theme.colors.overlay
        } else {
          @scene.transparent
        },
      ),
    )
    |> ignore
  }
  let wrapper = @ui.div().id("dialog").opacity(visibility)
  if fade_overlay {
    // 退场时背景不在宿主里：由这一层淡出，遮罩随表面一起淡掉，而不是一下子
    // 关掉
    wrapper.child(
      @ui.div()
      .absolute()
      .top(0.0)
      .left(0.0)
      .right(0.0)
      .bottom(0.0)
      .bg(theme.colors.overlay),
    )
    |> ignore
  }
  wrapper.child(host).into_any()
}
