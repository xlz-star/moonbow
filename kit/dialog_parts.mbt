// 对话框的组成部分，移植自 gpui-kit 的 `dialog/` 下的 `header.rs`、`title.rs`、
// `description.rs`、`content.rs`、`footer.rs`、`dispatch_anchor.rs`（Apache-2.0）：
// 头部、标题、描述、内容、底栏，以及关闭、确认两个会向所在对话框派发动作的
// 包装。

///|
/// 控件自己的焦点节点：控件靠它向自己所在的对话框派发动作，而不是向恰好持有
/// 焦点的元素派发。
///
/// `Window::dispatch_action` 沿焦点元素向外找处理者；点按钮时焦点不一定在
/// 对话框里（总把焦点抢回去的原生视图、置顶窗口），按钮就成了摆设：点击落了
/// 下来，动作派发出去，路径上却没有这个对话框。这里在控件里放一个零尺寸的
/// 焦点节点，派发时先把焦点借给它——它的祖先正好到这个对话框为止，叠着的
/// 对话框也不会弄混——派发完再把焦点还回去。
///
/// 在控件渲染时创建（状态按控件的作用域保存），把 `element` 放进控件里。
priv struct DialogAnchor {
  handle : @ui.FocusHandle
}

///|
fn DialogAnchor::new(key : String, window : @ui.Window) -> DialogAnchor {
  { handle: window.use_focus_handle(key), }
}

///|
/// 零尺寸、不参与布局的节点，只给焦点句柄在分发树里一个位置。它不会被悬停，
/// 自己拿不到焦点，也不在 Tab 顺序里。
fn DialogAnchor::element(self : DialogAnchor) -> @ui.Div {
  @ui.div().absolute().size(0.0).track_focus(self.handle)
}

///|
/// 从锚点向外派发 `action`。派发时对话框可能把焦点挪走了（关闭时回到打开它的
/// 地方），焦点还停在锚点上才还给原来的元素。
fn DialogAnchor::dispatch(
  self : DialogAnchor,
  action : @ui.Action,
  window : @ui.Window,
) -> Unit {
  let previous = window.focused_id()
  self.handle.focus(window)
  window.dispatch_action(action) |> ignore
  if window.focused_id() == Some(self.handle.id()) {
    match previous {
      Some(id) => window.focus(id)
      None => window.blur()
    }
  }
}

///|
/// 对话框的头部，一般放标题和描述。
pub struct DialogHeader {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn DialogHeader::new() -> DialogHeader {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] DialogHeader::child(
  self : DialogHeader,
  element : E,
) -> DialogHeader {
  self.children.push(element.into_any())
  self
}

///|
pub fn DialogHeader::refine(
  self : DialogHeader,
  f : (@ui.Div) -> @ui.Div,
) -> DialogHeader {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogHeader with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogHeader with fn render(self, _window, _app) {
  let root = v_flex().gap(8.0)
  apply_refine(root, self.refine)
  root.children(self.children).into_any()
}

///|
/// 把两次 `refine` 接起来：先前的在前，后给的覆盖它。
fn chain_refine(
  previous : ((@ui.Div) -> @ui.Div)?,
  f : (@ui.Div) -> @ui.Div,
) -> (@ui.Div) -> @ui.Div {
  div => {
    let div = match previous {
      Some(previous) => previous(div)
      None => div
    }
    f(div)
  }
}

///|
fn apply_refine(div : @ui.Div, refine : ((@ui.Div) -> @ui.Div)?) -> Unit {
  if refine is Some(f) {
    f(div) |> ignore
  }
}

///|
/// 对话框的标题：16 像素、半粗、行高 1.25。
pub struct DialogTitle {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn DialogTitle::new() -> DialogTitle {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] DialogTitle::child(
  self : DialogTitle,
  element : E,
) -> DialogTitle {
  self.children.push(element.into_any())
  self
}

///|
pub fn DialogTitle::refine(
  self : DialogTitle,
  f : (@ui.Div) -> @ui.Div,
) -> DialogTitle {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogTitle with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogTitle with fn render(self, window, _app) {
  let root = @ui.div()
    .id("dialog-title")
    .text_size(rem(1.0))
    .font_weight(600)
    .line_height(rem(1.25))
  apply_refine(root, self.refine)
  if window.accessibility_recording() {
    root.a11y_heading(2) |> ignore
  }
  root.children(self.children).into_any()
}

///|
/// 对话框的描述：14 像素、次要文字色，一般放在标题下面。
pub struct DialogDescription {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn DialogDescription::new() -> DialogDescription {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] DialogDescription::child(
  self : DialogDescription,
  element : E,
) -> DialogDescription {
  self.children.push(element.into_any())
  self
}

///|
pub fn DialogDescription::refine(
  self : DialogDescription,
  f : (@ui.Div) -> @ui.Div,
) -> DialogDescription {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogDescription with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogDescription with fn render(self, window, _app) {
  let root = @ui.div()
    .id("dialog-description")
    .text_size(rem(0.875))
    .line_height(rem(1.25))
    .text_color(Theme::global().colors.muted_foreground)
  apply_refine(root, self.refine)
  if window.accessibility_recording() {
    // 要有自己的节点，对话框才能把它登记成说明（`described_by`）
    root.a11y_role(Label) |> ignore
  }
  root.children(self.children).into_any()
}

///|
/// 对话框的内容区，`Dialog::content` 的构建函数拿到的就是它。
pub struct DialogContent {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn DialogContent::new() -> DialogContent {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] DialogContent::child(
  self : DialogContent,
  element : E,
) -> DialogContent {
  self.children.push(element.into_any())
  self
}

///|
pub fn DialogContent::refine(
  self : DialogContent,
  f : (@ui.Div) -> @ui.Div,
) -> DialogContent {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogContent with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogContent with fn render(self, _window, _app) {
  let root = v_flex().w_full().flex_1().rounded(Theme::global().radius_lg)
  apply_refine(root, self.refine)
  root.children(self.children).into_any()
}

///|
/// 对话框的底栏，一般放操作按钮，靠右排列（主要操作在末端）。
pub struct DialogFooter {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn DialogFooter::new() -> DialogFooter {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] DialogFooter::child(
  self : DialogFooter,
  element : E,
) -> DialogFooter {
  self.children.push(element.into_any())
  self
}

///|
pub fn DialogFooter::refine(
  self : DialogFooter,
  f : (@ui.Div) -> @ui.Div,
) -> DialogFooter {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogFooter with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogFooter with fn render(self, window, app) {
  let theme = Theme::global()
  // 从右往左时整排镜像，主要的按钮仍然在终点边
  let root = h_flex()
    .flex_row_dir(app)
    .gap(8.0)
    .justify_flex_end()
    .line_height(rem(1.25))
    .corner_radii({
      top_left: 0.0,
      top_right: 0.0,
      bottom_right: theme.radius_lg,
      bottom_left: theme.radius_lg,
    })
  if window.text_scale() > 1.0 {
    // 文字放大后按钮一行可能放不下：换行，不伸到对话框外面
    root.flex_wrap() |> ignore
  }
  apply_refine(root, self.refine)
  root.children(self.children).into_any()
}

///|
/// 底栏里的按钮可以标明自己是取消还是确认，默认都不是。
pub(open) trait DialogFooterButton {
  fn is_cancel(Self) -> Bool = _
  fn is_action(Self) -> Bool = _
}

///|
impl DialogFooterButton with fn is_cancel(_) {
  false
}

///|
impl DialogFooterButton with fn is_action(_) {
  false
}

///|
/// 关闭包装：点它（或者它里面的东西）就向所在的对话框派发取消。用
/// `trigger` 给一个按钮时，按钮自己负责点击，包装不再另外处理。
///
/// 焦点等状态按元素编号路径保存：同一个父元素下放几个关闭包装时，给它们不同的
/// `id`，免得几个按钮共用一个焦点。
pub struct DialogClose {
  priv id : String
  priv children : Array[@ui.AnyElement]
  priv mut trigger : ((Button) -> @ui.AnyElement)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn DialogClose::new(id~ : String = "dialog-close") -> DialogClose {
  { id, children: [], trigger: None, refine: None, }
}

///|
/// 样式化一个无障碍名为“关闭”的按钮，点击就是取消。按钮已经支持鼠标、键盘
/// 激活，构建函数只需要给外观。
pub fn[E : @ui.IntoElement] DialogClose::trigger(
  self : DialogClose,
  build : (Button) -> E,
) -> DialogClose {
  self.trigger = Some(button => build(button).into_any())
  self
}

///|
pub fn[E : @ui.IntoElement] DialogClose::child(
  self : DialogClose,
  element : E,
) -> DialogClose {
  self.children.push(element.into_any())
  self
}

///|
pub fn DialogClose::refine(
  self : DialogClose,
  f : (@ui.Div) -> @ui.Div,
) -> DialogClose {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogClose with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogClose with fn render(self, window, _app) {
  let anchor = DialogAnchor::new("\{self.id}-anchor", window)
  let root = @ui.div().id(self.id).child(anchor.element())
  if self.trigger is Some(build) {
    let button = Button::new("\{self.id}-button").on_click((window, _) => {
      anchor.dispatch(cancel, window)
    })
    if window.accessibility_recording() {
      // 只有图标的关闭按钮：读屏念“关闭”
      button.fallback_label = Some(KitStrings::of(window).close)
    }
    root.child(build(button)) |> ignore
  } else {
    root.on_click((_, window, _) => anchor.dispatch(cancel, window)) |> ignore
    if window.accessibility_recording() {
      root.a11y_role(Button).a11y_merge_descendants() |> ignore
    }
  }
  apply_refine(root, self.refine)
  root.children(self.children).into_any()
}

///|
/// 确认包装：点它就向所在的对话框派发确认，里面放自己的按钮。用 `trigger` 给一个
/// 按钮时，按钮点击、键盘激活都派发确认，包装不再另外处理点击。
pub struct DialogAction {
  priv id : String
  priv children : Array[@ui.AnyElement]
  priv mut trigger : ((Button) -> @ui.AnyElement)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn DialogAction::new(id~ : String = "dialog-action") -> DialogAction {
  { id, children: [], trigger: None, refine: None, }
}

///|
/// 样式化一个点击就是确认的按钮（鼠标、键盘激活都算）。
pub fn[E : @ui.IntoElement] DialogAction::trigger(
  self : DialogAction,
  build : (Button) -> E,
) -> DialogAction {
  self.trigger = Some(button => build(button).into_any())
  self
}

///|
pub fn[E : @ui.IntoElement] DialogAction::child(
  self : DialogAction,
  element : E,
) -> DialogAction {
  self.children.push(element.into_any())
  self
}

///|
pub fn DialogAction::refine(
  self : DialogAction,
  f : (@ui.Div) -> @ui.Div,
) -> DialogAction {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogAction with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogAction with fn render(self, window, _app) {
  let anchor = DialogAnchor::new("\{self.id}-anchor", window)
  let root = @ui.div().id(self.id).child(anchor.element())
  if self.trigger is Some(build) {
    root.child(
      build(
        Button::new("\{self.id}-button").on_click((window, _) => {
          anchor.dispatch(confirm, window)
        }),
      ),
    )
    |> ignore
  } else {
    root.on_click((_, window, _) => anchor.dispatch(confirm, window)) |> ignore
    if window.accessibility_recording() {
      root.a11y_role(Button).a11y_merge_descendants() |> ignore
    }
  }
  apply_refine(root, self.refine)
  root.children(self.children).into_any()
}
