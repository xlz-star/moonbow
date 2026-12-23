///|
/// 双栏的尺寸和拖动状态。比例按扣除分隔条后的可用宽度或高度计算。
pub struct Resizable {
  priv mut dragging : Bool
  priv mut ratio : Float
}

///|
pub fn Resizable::new(ratio~ : Float = 0.5) -> Resizable {
  { dragging: false, ratio: ratio.clamp(min=0, max=1), }
}

///|
pub fn Resizable::ratio(self : Resizable) -> Float {
  self.ratio
}

///|
pub fn Resizable::cancel(self : Resizable) -> Unit {
  self.dragging = false
}

///|
/// 将拖动监听器注册到包含两栏的父元素，返回两栏长度和分隔条。
/// origin 为父元素在窗口主轴上的起点，vertical 表示上下排列。分隔条在读屏里是可增减的
/// 分隔条（`Splitter`，每次增减 5%）。
pub fn Resizable::split(
  self : Resizable,
  parent : @ui.Div,
  extent : Float,
  vertical~ : Bool = false,
  origin~ : Float = 0,
  thickness~ : Float = 7,
  minimum~ : Float = 0,
  line~ : @scene.Rgba = Theme::global().colors.input,
  active~ : @scene.Rgba = Theme::global().colors.ring,
  hover~ : @scene.Rgba = Theme::global().colors.input,
  window~ : @ui.Window,
) -> (Float, Float, @ui.Div) {
  let bar = thickness.clamp(min=0, max=extent.max(0))
  let space = (extent - bar).max(0)
  let limit = minimum.clamp(min=0, max=space / 2)
  let first = (space * self.ratio).round().clamp(min=limit, max=space - limit)
  let divider = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .justify_center()
    .cursor(if vertical { ResizeRow } else { ResizeColumn })
    .hover(s => s.bg(hover))
    .on_mouse_down(Left, (_, w, _) => {
      self.dragging = true
      w.stop_propagation()
      w.refresh()
    })
  let rule = @ui.div().bg(if self.dragging { active } else { line })
  if vertical {
    divider.w_full().h(bar).child(rule.h(1).w_full()) |> ignore
  } else {
    divider.w(bar).h_full().child(rule.w(1).h_full()) |> ignore
  }
  if window.accessibility_recording() {
    let nudge = (delta : Float, w : @ui.Window) => {
      if space > 0 {
        self.ratio = (self.ratio + delta).clamp(
          min=limit / space,
          max=(space - limit) / space,
        )
        w.refresh()
      }
    }
    divider
    .a11y_role(Splitter)
    .a11y_label(KitStrings::of(window).resize)
    // 左右并排的两栏之间是竖着的分隔条
    .a11y_orientation(if vertical { Horizontal } else { Vertical })
    .a11y_range(self.ratio.to_double() * 100.0, min=0.0, max=100.0, step=5.0)
    .a11y_on_increment((w, _) => nudge(0.05, w))
    .a11y_on_decrement((w, _) => nudge(-0.05, w))
    |> ignore
  }
  parent
  .on_mouse_move((e, w, _) => {
    if self.dragging && space > 0 {
      let at = (if vertical { e.position.y } else { e.position.x }) -
        origin -
        bar / 2
      self.ratio = at.clamp(min=limit, max=space - limit) / space
      w.refresh()
    }
  })
  .on_mouse_up(Left, (_, w, _) => {
    if self.dragging {
      self.cancel()
      w.refresh()
    }
  })
  |> ignore
  (first, space - first, divider)
}
