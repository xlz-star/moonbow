// 第三批组件（图表、设置页、通知、停靠面板）共用的小工具：`icons` 包和第二批支持文件
// 里没有的 Lucide 图标（ISC 许可，见 `icons/LICENSE`），写法和 `cb_svg` 一致。

///|
priv enum CcIcon {
  TriangleAlert
  PanelRight
  PanelLeft
}

///|
fn CcIcon::svg(self : CcIcon) -> String {
  match self {
    TriangleAlert =>
      cb_svg(
        "<path d=\"m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3\"/><path d=\"M12 9v4\"/><path d=\"M12 17h.01\"/>",
      )
    PanelRight =>
      cb_svg(
        "<rect width=\"18\" height=\"18\" x=\"3\" y=\"3\" rx=\"2\"/><path d=\"M15 3v18\"/>",
      )
    PanelLeft =>
      cb_svg(
        "<rect width=\"18\" height=\"18\" x=\"3\" y=\"3\" rx=\"2\"/><path d=\"M9 3v18\"/>",
      )
  }
}

///|
/// 图标元素：默认 16 px、不随 flex 伸缩，颜色继承文字颜色。
fn cc_icon(name : CcIcon, size~ : Float = 16.0) -> @ui.Svg {
  @ui.svg(name.svg()).size(size).flex_none().decorative()
}

///|
/// 沿起点到终点排开、垂直居中的 flex 行：从右往左的布局里自动镜像（`h_flex` 是物理的左到右）。
fn dir_row(app : @ui.App) -> @ui.Div {
  @ui.div().flex().flex_row_dir(app).items_center()
}
