///|
/// 可逆的底部面板动画。收起时保留遮罩，直到动画完成再移除整个面板。
pub struct Sheet {
  priv id : String
  progress : Float
  visible : Bool
}

///|
pub fn Sheet::new(
  window : @ui.Window,
  id : String,
  open : Bool,
  duration~ : Double = 240,
) -> Sheet {
  let progress = @ui.Presence::new(id, open)
    .with_transition(
      @ui.Transition::new(duration).with_easing(Custom(@ui.ease_out_cubic)),
    )
    .sample(window).progress
  { id, progress, visible: open || progress > 0, }
}

///|
pub fn Sheet::render(
  self : Sheet,
  card : @ui.Div,
  dismiss : (@ui.Window, @ui.App) -> Unit,
  backdrop~ : @ui.Div = @ui.div().bg(@scene.rgba(0x00000066U)),
  inset~ : Float = 0,
  distance~ : Float = 26,
) -> @ui.Div {
  let t = self.progress
  let scrim = backdrop
    .id("\{self.id}.scrim")
    .absolute()
    .top(0)
    .left(0)
    .size_full()
    .occlude()
    .opacity(t)
    .on_click((_, w, app) => dismiss(w, app))
  @ui.div()
  .absolute()
  .top(0)
  .left(0)
  .size_full()
  .flex_col()
  .items_center()
  .justify_end()
  .pb(inset)
  .child(scrim)
  .child(card.occlude().translate(0, distance * (1 - t)).opacity(t))
}
