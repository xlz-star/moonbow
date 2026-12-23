// 导航类组件额外用到的 Lucide 图标（https://lucide.dev，ISC 许可，见 `icons/LICENSE`）。
// `icons` 包里没有这几个，这里按同样的格式（24x24 画布、2 px 圆头描边、描边写成
// 黑色，绘制时只看 alpha 按文字颜色着色）就地给出，不改 `icons` 包。

///|
/// 把图标的图元拼成 Lucide 格式的 SVG。
fn nav_svg(body : String) -> String {
  "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"black\" stroke-width=\"2\" stroke-linecap=\"round\" stroke-linejoin=\"round\">\{body}</svg>"
}

///|
/// 额外的图标，对应 Lucide 同名图标。
priv enum NavIcon {
  User
  PanelLeftClose
  PanelLeftOpen
}

///|
fn NavIcon::svg(self : NavIcon) -> String {
  match self {
    User =>
      nav_svg(
        "<path d=\"M19 21v-2a4 4 0 0 0-4-4H9a4 4 0 0 0-4 4v2\"/><circle cx=\"12\" cy=\"7\" r=\"4\"/>",
      )
    PanelLeftClose =>
      nav_svg(
        "<rect width=\"18\" height=\"18\" x=\"3\" y=\"3\" rx=\"2\"/><path d=\"M9 3v18\"/><path d=\"m16 15-3-3 3-3\"/>",
      )
    PanelLeftOpen =>
      nav_svg(
        "<rect width=\"18\" height=\"18\" x=\"3\" y=\"3\" rx=\"2\"/><path d=\"M9 3v18\"/><path d=\"m14 9 3 3-3 3\"/>",
      )
  }
}

///|
/// 图标元素：默认 16 px、不随 flex 伸缩，颜色继承文字颜色，和 `@icons.icon` 一致。
fn nav_icon(name : NavIcon) -> @ui.Svg {
  @ui.svg(name.svg()).size(16.0).flex_none()
}
