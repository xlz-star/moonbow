// 对话框行为层里不带样式的零件，移植自 gpui-kit `crates/base` 的 `dialog.rs`、
// `alert_dialog.rs`（Apache-2.0）：背景、弹出内容、警示对话框的各个部分，以及
// 警示对话框的宿主 `BaseAlertDialog`。样式层（`Dialog`、`AlertDialog`）不需要
// 它们，自己搭对话框外观的应用用它们。

///|
/// 零件共用的实现：带编号的容器，可以挡住下面的鼠标。
priv struct Part {
  id : String
  /// 弹出内容挡住自己的按下，不让它落到下面的背景上把对话框关了
  occlude : Bool
  children : Array[@ui.AnyElement]
  mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
fn Part::new(id : String, occlude : Bool) -> Part {
  { id, occlude, children: [], refine: None, }
}

///|
fn Part::build(self : Part) -> @ui.AnyElement {
  let root = @ui.div().id(self.id)
  if self.occlude {
    root.occlude() |> ignore
  }
  root.children(self.children) |> ignore
  apply_refine(root, self.refine)
  root.into_any()
}

///|
/// 不带样式的背景零件，放在 `BaseDialog::backdrop` 里。
pub struct DialogBackdrop {
  priv part : Part
}

///|
pub fn DialogBackdrop::new() -> DialogBackdrop {
  { part: Part::new("dialog-backdrop", false), }
}

///|
pub fn[E : @ui.IntoElement] DialogBackdrop::child(
  self : DialogBackdrop,
  element : E,
) -> DialogBackdrop {
  self.part.children.push(element.into_any())
  self
}

///|
pub fn DialogBackdrop::refine(
  self : DialogBackdrop,
  f : (@ui.Div) -> @ui.Div,
) -> DialogBackdrop {
  self.part.refine = Some(chain_refine(self.part.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogBackdrop with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogBackdrop with fn render(self, _w, _a) {
  self.part.build()
}

///|
/// 不带样式的弹出内容零件，放在 `BaseDialog::popup` 里。它挡住落在自己身上的
/// 按下，所以点内容不会落到下面的背景上把对话框关掉。
pub struct DialogPopup {
  priv part : Part
}

///|
pub fn DialogPopup::new() -> DialogPopup {
  { part: Part::new("dialog-popup", true), }
}

///|
pub fn[E : @ui.IntoElement] DialogPopup::child(
  self : DialogPopup,
  element : E,
) -> DialogPopup {
  self.part.children.push(element.into_any())
  self
}

///|
pub fn DialogPopup::refine(
  self : DialogPopup,
  f : (@ui.Div) -> @ui.Div,
) -> DialogPopup {
  self.part.refine = Some(chain_refine(self.part.refine, f))
  self
}

///|
pub impl @ui.IntoElement for DialogPopup with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for DialogPopup with fn render(self, _w, _a) {
  self.part.build()
}

///|
/// 警示对话框的背景零件。
pub struct AlertDialogBackdrop {
  priv part : Part
}

///|
pub fn AlertDialogBackdrop::new() -> AlertDialogBackdrop {
  { part: Part::new("alert-dialog-backdrop", false), }
}

///|
pub fn[E : @ui.IntoElement] AlertDialogBackdrop::child(
  self : AlertDialogBackdrop,
  element : E,
) -> AlertDialogBackdrop {
  self.part.children.push(element.into_any())
  self
}

///|
pub fn AlertDialogBackdrop::refine(
  self : AlertDialogBackdrop,
  f : (@ui.Div) -> @ui.Div,
) -> AlertDialogBackdrop {
  self.part.refine = Some(chain_refine(self.part.refine, f))
  self
}

///|
pub impl @ui.IntoElement for AlertDialogBackdrop with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AlertDialogBackdrop with fn render(self, _w, _a) {
  self.part.build()
}

///|
/// 警示对话框的弹出内容零件，挡住落在自己身上的按下。
pub struct AlertDialogPopup {
  priv part : Part
}

///|
pub fn AlertDialogPopup::new() -> AlertDialogPopup {
  { part: Part::new("alert-dialog-popup", true), }
}

///|
pub fn[E : @ui.IntoElement] AlertDialogPopup::child(
  self : AlertDialogPopup,
  element : E,
) -> AlertDialogPopup {
  self.part.children.push(element.into_any())
  self
}

///|
pub fn AlertDialogPopup::refine(
  self : AlertDialogPopup,
  f : (@ui.Div) -> @ui.Div,
) -> AlertDialogPopup {
  self.part.refine = Some(chain_refine(self.part.refine, f))
  self
}

///|
pub impl @ui.IntoElement for AlertDialogPopup with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AlertDialogPopup with fn render(self, _w, _a) {
  self.part.build()
}

///|
/// 警示对话框的标题零件。
pub struct AlertDialogTitle {
  priv part : Part
}

///|
pub fn AlertDialogTitle::new() -> AlertDialogTitle {
  { part: Part::new("alert-dialog-title", false), }
}

///|
pub fn[E : @ui.IntoElement] AlertDialogTitle::child(
  self : AlertDialogTitle,
  element : E,
) -> AlertDialogTitle {
  self.part.children.push(element.into_any())
  self
}

///|
pub fn AlertDialogTitle::refine(
  self : AlertDialogTitle,
  f : (@ui.Div) -> @ui.Div,
) -> AlertDialogTitle {
  self.part.refine = Some(chain_refine(self.part.refine, f))
  self
}

///|
pub impl @ui.IntoElement for AlertDialogTitle with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AlertDialogTitle with fn render(self, _w, _a) {
  self.part.build()
}

///|
/// 警示对话框的描述零件。
pub struct AlertDialogDescription {
  priv part : Part
}

///|
pub fn AlertDialogDescription::new() -> AlertDialogDescription {
  { part: Part::new("alert-dialog-description", false), }
}

///|
pub fn[E : @ui.IntoElement] AlertDialogDescription::child(
  self : AlertDialogDescription,
  element : E,
) -> AlertDialogDescription {
  self.part.children.push(element.into_any())
  self
}

///|
pub fn AlertDialogDescription::refine(
  self : AlertDialogDescription,
  f : (@ui.Div) -> @ui.Div,
) -> AlertDialogDescription {
  self.part.refine = Some(chain_refine(self.part.refine, f))
  self
}

///|
pub impl @ui.IntoElement for AlertDialogDescription with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AlertDialogDescription with fn render(self, _w, _a) {
  self.part.build()
}

///|
/// 警示对话框的触发元素，同 `DialogTrigger`。
pub struct AlertDialogTrigger {
  priv base : DialogTrigger
}

///|
pub fn[E : @ui.IntoElement] AlertDialogTrigger::new(
  trigger : E,
) -> AlertDialogTrigger {
  { base: DialogTrigger::new(trigger), }
}

///|
pub fn AlertDialogTrigger::on_open(
  self : AlertDialogTrigger,
  open : (@ui.Window, @ui.App) -> Unit,
) -> AlertDialogTrigger {
  { base: self.base.on_open(open), }
}

///|
pub fn AlertDialogTrigger::handle(
  self : AlertDialogTrigger,
  handle : DialogHandle,
) -> AlertDialogTrigger {
  { base: self.base.handle(handle), }
}

///|
pub impl @ui.IntoElement for AlertDialogTrigger with fn into_any(self) {
  @ui.component(self.base)
}

///|
pub impl @ui.RenderOnce for AlertDialogTrigger with fn render(self, _w, _a) {
  @ui.component(self.base)
}

///|
/// 点它（或者里面的东西）就取消警示对话框：从焦点所在向外派发 `cancel`。
pub struct AlertDialogClose {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn AlertDialogClose::new() -> AlertDialogClose {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] AlertDialogClose::child(
  self : AlertDialogClose,
  element : E,
) -> AlertDialogClose {
  self.children.push(element.into_any())
  self
}

///|
pub fn AlertDialogClose::refine(
  self : AlertDialogClose,
  f : (@ui.Div) -> @ui.Div,
) -> AlertDialogClose {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for AlertDialogClose with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AlertDialogClose with fn render(self, window, _a) {
  let root = @ui.div()
    .id("alert-dialog-close")
    .on_click((_, window, _) => window.dispatch_action(cancel) |> ignore)
  apply_refine(root, self.refine)
  if window.accessibility_recording() {
    root.a11y_role(Button).a11y_merge_descendants() |> ignore
  }
  root.children(self.children).into_any()
}

///|
/// 同 `AlertDialogClose`，放在取消按钮外面。
pub struct AlertDialogCancel {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn AlertDialogCancel::new() -> AlertDialogCancel {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] AlertDialogCancel::child(
  self : AlertDialogCancel,
  element : E,
) -> AlertDialogCancel {
  self.children.push(element.into_any())
  self
}

///|
pub fn AlertDialogCancel::refine(
  self : AlertDialogCancel,
  f : (@ui.Div) -> @ui.Div,
) -> AlertDialogCancel {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for AlertDialogCancel with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AlertDialogCancel with fn render(self, window, _a) {
  let root = @ui.div()
    .id("alert-dialog-cancel")
    .on_click((_, window, _) => window.dispatch_action(cancel) |> ignore)
  apply_refine(root, self.refine)
  if window.accessibility_recording() {
    root.a11y_role(Button).a11y_merge_descendants() |> ignore
  }
  root.children(self.children).into_any()
}

///|
/// 点它（或者里面的东西）就确认警示对话框：从焦点所在向外派发 `confirm`。
pub struct AlertDialogAction {
  priv children : Array[@ui.AnyElement]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn AlertDialogAction::new() -> AlertDialogAction {
  { children: [], refine: None, }
}

///|
pub fn[E : @ui.IntoElement] AlertDialogAction::child(
  self : AlertDialogAction,
  element : E,
) -> AlertDialogAction {
  self.children.push(element.into_any())
  self
}

///|
pub fn AlertDialogAction::refine(
  self : AlertDialogAction,
  f : (@ui.Div) -> @ui.Div,
) -> AlertDialogAction {
  self.refine = Some(chain_refine(self.refine, f))
  self
}

///|
pub impl @ui.IntoElement for AlertDialogAction with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AlertDialogAction with fn render(self, window, _a) {
  let root = @ui.div()
    .id("alert-dialog-action")
    .on_click((_, window, _) => window.dispatch_action(confirm) |> ignore)
  apply_refine(root, self.refine)
  if window.accessibility_recording() {
    root.a11y_role(Button).a11y_merge_descendants() |> ignore
  }
  root.children(self.children).into_any()
}

///|
/// 警示对话框的宿主：在 `BaseDialog` 上去掉“点背景关闭”，其余相同。
pub struct BaseAlertDialog {
  priv inner : BaseDialog
}

///|
pub fn BaseAlertDialog::new(app : @ui.App) -> BaseAlertDialog {
  let inner = BaseDialog::new(app).close_on_backdrop_press(false)
  inner.alert = true
  { inner, }
}

///|
pub fn BaseAlertDialog::open(
  self : BaseAlertDialog,
  open : Bool,
) -> BaseAlertDialog {
  { inner: self.inner.open(open), }
}

///|
pub fn BaseAlertDialog::handle(
  self : BaseAlertDialog,
  handle : DialogHandle,
) -> BaseAlertDialog {
  { inner: self.inner.handle(handle), }
}

///|
pub fn BaseAlertDialog::on_open_change(
  self : BaseAlertDialog,
  handler : DialogOpenChange,
) -> BaseAlertDialog {
  { inner: self.inner.on_open_change(handler), }
}

///|
pub fn[E : @ui.IntoElement] BaseAlertDialog::backdrop(
  self : BaseAlertDialog,
  element : E,
) -> BaseAlertDialog {
  { inner: self.inner.backdrop(element), }
}

///|
pub fn[E : @ui.IntoElement] BaseAlertDialog::popup(
  self : BaseAlertDialog,
  element : E,
) -> BaseAlertDialog {
  { inner: self.inner.popup(element), }
}

///|
pub fn[E : @ui.IntoElement] BaseAlertDialog::child(
  self : BaseAlertDialog,
  element : E,
) -> BaseAlertDialog {
  { inner: self.inner.child(element), }
}

///|
pub fn BaseAlertDialog::close_on_escape(
  self : BaseAlertDialog,
  value : Bool,
) -> BaseAlertDialog {
  { inner: self.inner.close_on_escape(value), }
}

///|
pub fn BaseAlertDialog::dismiss_below_y(
  self : BaseAlertDialog,
  value : Float,
) -> BaseAlertDialog {
  { inner: self.inner.dismiss_below_y(value), }
}

///|
pub fn BaseAlertDialog::on_ok(
  self : BaseAlertDialog,
  handler : DialogDecision,
) -> BaseAlertDialog {
  { inner: self.inner.on_ok(handler), }
}

///|
pub fn BaseAlertDialog::on_cancel(
  self : BaseAlertDialog,
  handler : DialogDecision,
) -> BaseAlertDialog {
  { inner: self.inner.on_cancel(handler), }
}

///|
pub fn BaseAlertDialog::on_close(
  self : BaseAlertDialog,
  handler : DialogClosed,
) -> BaseAlertDialog {
  { inner: self.inner.on_close(handler), }
}

///|
pub fn BaseAlertDialog::layer(
  self : BaseAlertDialog,
  topmost : Bool,
) -> BaseAlertDialog {
  { inner: self.inner.layer(topmost), }
}

///|
pub fn BaseAlertDialog::focus_handle(
  self : BaseAlertDialog,
  value : @ui.FocusHandle,
) -> BaseAlertDialog {
  { inner: self.inner.focus_handle(value), }
}

///|
pub fn BaseAlertDialog::request_close(
  self : BaseAlertDialog,
  handler : DialogCloseRequest,
) -> BaseAlertDialog {
  { inner: self.inner.request_close(handler), }
}

///|
pub fn BaseAlertDialog::refine(
  self : BaseAlertDialog,
  f : (@ui.Div) -> @ui.Div,
) -> BaseAlertDialog {
  { inner: self.inner.refine(f), }
}

///|
pub impl @ui.IntoElement for BaseAlertDialog with fn into_any(self) {
  @ui.component(self.inner)
}

///|
pub impl @ui.RenderOnce for BaseAlertDialog with fn render(self, _w, _a) {
  @ui.component(self.inner)
}
