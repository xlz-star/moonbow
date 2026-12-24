// 头像，移植自 gpui-kit 的 `avatar/avatar.rs`、`avatar/avatar_group.rs`
// （Apache-2.0）：图片头像、没有图片时用姓名首字母（颜色按首字母固定取自 12 个
// OkLCH 色相，同一个人永远同一种颜色）、没有姓名时是占位图标；头像组把几个头像
// 叠在一起，超出上限的省略成一个“⋯”。
//
// 与 gpui-kit 的不同：
//
// - 首字母的色相取自 FNV-1a 哈希（gpui-kit 取 GPUI 的 `hash`），所以同一个名字在
//   两边的颜色不一定相同，其余（12 个色相、明度、色度、深浅色各一套）一致；
// - 图片是框架的 `@ui.ImageSource`：本地文件、内存数据、RGBA 像素、网络地址和随包资源；
// - 图片加载失败时画首字母或占位图标，和 gpui-kit 一样；
// - 占位图标默认是内置的 Lucide `user`，可以用 `Avatar::placeholder` 换成 `icons`
//   包里的图标；
// - 读屏：设了姓名的头像是一个有名字的图片（`Image`，名字就是姓名），里面的首字母
//   不单独出现；没设姓名的（匿名占位图标、只有图片）是纯装饰，不进读屏树。头像组是
//   一个 `Group`，被 `limit` 省略掉的头像合成一个“还有 N 位”。

///|
/// 头像尺寸对应的边长（逻辑像素）：大 80、中 48、小 24、特小 16，`Px` 直接给边长。
fn Size::avatar_px(self : Size) -> Float {
  match self {
    Large => 80.0
    Medium => 48.0
    Small => 24.0
    XSmall => 16.0
    Px(v) => v
  }
}

///|
/// 首字母的字号：大号 30 加粗，中号 14，小号 12，特小 0.65rem；自定义边长取边长
/// 的 0.4 倍（两个宽字母，例如“MW”，约 1.9 em 宽，0.4 倍刚好在边框里排成一行）。
fn Size::avatar_text_size(self : Size) -> Float {
  match self {
    Large => 30.0
    Medium => rem(0.875)
    Small => rem(0.75)
    XSmall => rem(0.65)
    Px(v) => v * 0.4
  }
}

///|
/// 取姓名的首字母：按空格分词，取前两个词的第一个字符；只有一个字符（单个词）时
/// 取整段的前两个字符；结果转大写。
pub fn avatar_initials(name : String) -> String {
  let result = StringBuilder()
  let mut count = 0
  for word in name.split(" ") {
    if count >= 2 {
      break
    }
    let word = word.to_owned()
    for c in word {
      result.write_char(c)
      count += 1
      break
    }
  }
  let mut text = result.to_string()
  if text.char_length() == 1 {
    let sb = StringBuilder()
    let mut taken = 0
    for c in name {
      if taken >= 2 {
        break
      }
      sb.write_char(c)
      taken += 1
    }
    text = sb.to_string()
  }
  text.to_upper()
}

///|
/// 头像按首字母取的三个颜色：底色、文字色、描边色。
priv struct AvatarIdentity {
  background : @scene.Rgba
  foreground : @scene.Rgba
  border : @scene.Rgba
}

///|
/// 色环上的色相数。
let avatar_hue_count : Int32 = 12

///|
fn oklch(lightness : Double, chroma : Double, hue : Double) -> @scene.Rgba {
  let radians = hue * 3.14159265358979323846 / 180.0
  oklab_to_rgb(
    lightness,
    chroma * @math.cos(radians),
    chroma * @math.sin(radians),
  )
}

///|
/// 色环上第 `step` 格的颜色。色环是 12 个等距的 OkLCH 色相，明度和色度固定：
/// 比 HSL 转色相更均匀，每个头像的视觉分量一样，文字在每个色相上都看得清。
fn AvatarIdentity::from_hue(step : Int32, dark : Bool) -> AvatarIdentity {
  let hue = (step * 360 / avatar_hue_count).to_double()
  if dark {
    {
      background: oklch(0.30, 0.05, hue),
      foreground: oklch(0.82, 0.11, hue),
      border: oklch(0.36, 0.06, hue),
    }
  } else {
    {
      background: oklch(0.97, 0.032, hue),
      foreground: oklch(0.50, 0.145, hue),
      border: oklch(0.89, 0.05, hue),
    }
  }
}

///|
/// 首字母决定的色相格（FNV-1a，对 UTF-16 码元逐个哈希）。
fn avatar_hue_step(initials : String) -> Int32 {
  let mut hash : UInt32 = 2166136261U
  for i in 0..<initials.length() {
    hash = (hash ^ initials.code_unit_at(i).to_uint()) * 16777619U
  }
  (hash % avatar_hue_count.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn AvatarIdentity::of(initials : String, dark : Bool) -> AvatarIdentity {
  AvatarIdentity::from_hue(avatar_hue_step(initials), dark)
}

///|
/// 头像：图片、姓名首字母或占位图标。
///
/// ```mbt nocheck
/// Avatar::new().name("Jason Lee").large()
/// Avatar::new().src(File("avatar.png"))
/// ```
pub struct Avatar {
  priv mut src : @ui.ImageSource?
  priv mut name : String?
  priv mut initials : String
  priv mut placeholder : @icons.IconName?
  priv mut size : Size
  /// 头像组里叠在前一个上面：起点边外边距
  priv mut margin_start : Float?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 没有图片、没有姓名的头像：占位图标，中号。
pub fn Avatar::new() -> Avatar {
  {
    src: None,
    name: None,
    initials: "",
    placeholder: None,
    size: Medium,
    margin_start: None,
    refine: None,
  }
}

///|
/// 头像图片，铺满头像：不是正方形的图片按中心裁剪。图片加载失败时画首字母或
/// 占位图标。
pub fn Avatar::src(self : Avatar, source : @ui.ImageSource) -> Avatar {
  self.src = Some(source)
  self
}

///|
/// 用户的姓名。没有图片（或图片加载失败）时头像画姓名的首字母，颜色按首字母固定。
pub fn Avatar::name(self : Avatar, name : String) -> Avatar {
  self.name = Some(name)
  self.initials = avatar_initials(name)
  self
}

///|
/// 占位图标，默认是 Lucide 的 `user`。没有姓名、没有图片时显示。
pub fn Avatar::placeholder(self : Avatar, icon : @icons.IconName) -> Avatar {
  self.placeholder = Some(icon)
  self
}

///|
pub fn Avatar::with_size(self : Avatar, size : Size) -> Avatar {
  self.size = size
  self
}

///|
pub fn Avatar::xsmall(self : Avatar) -> Avatar {
  self.with_size(XSmall)
}

///|
pub fn Avatar::small(self : Avatar) -> Avatar {
  self.with_size(Small)
}

///|
pub fn Avatar::large(self : Avatar) -> Avatar {
  self.with_size(Large)
}

///|
/// 在头像根元素自己的样式之后再追加样式（点击处理、外边距、底色……）。
pub fn Avatar::refine(self : Avatar, f : (@ui.Div) -> @ui.Div) -> Avatar {
  self.refine = Some(f)
  self
}

///|
/// 这个头像显示的首字母；没有设姓名时为空串。
pub fn Avatar::initials(self : Avatar) -> String {
  self.initials
}

///|
pub impl @ui.IntoElement for Avatar with fn into_any(self) {
  @ui.component(self)
}

///|
/// 没有图片（或图片没加载出来）时头像里的内容：首字母，或占位图标。读屏开着时
/// （`hide_text`）首字母不单独出现：它已经是头像名字的一部分。
fn Avatar::fallback(
  self : Avatar,
  identity : AvatarIdentity?,
  hide_text~ : Bool,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let inner = h_flex()
    .size_full()
    .justify_center()
    .rounded(theme.radius_full())
    .overflow_hidden()
  match identity {
    Some(identity) => {
      if hide_text {
        inner.a11y_exclude() |> ignore
      }
      inner
      .bg(identity.background)
      .text_color(identity.foreground)
      .child(
        @ui.div()
        .text_size(self.size.avatar_text_size())
        // 圆的大小固定，首字母放大会伸到圆外面
        .max_text_scale(1.0)
        .font_weight(if self.size is Large { 600 } else { 400 })
        .whitespace_nowrap()
        .child(self.initials),
      )
      .into_any()
    }
    None => {
      let icon_size = self.size.avatar_px() * 0.6
      let icon = match self.placeholder {
        Some(name) => @icons.icon(name).size(icon_size).decorative()
        None => nav_icon(User).size(icon_size).decorative()
      }
      inner.child(icon).into_any()
    }
  }
}

///|
pub impl @ui.RenderOnce for Avatar with fn render(self, window, app) {
  let theme = Theme::global()
  let edge = self.size.avatar_px()
  let identity = if self.name is Some(_) {
    Some(AvatarIdentity::of(self.initials, theme.is_dark()))
  } else {
    None
  }
  // 描边染色属于首字母；图片和匿名占位图标用中性的边框色
  let border_color = match (identity, self.src) {
    (Some(identity), None) => identity.border
    _ => theme.colors.border
  }
  let root = @ui.div()
    .size(edge)
    .flex_none()
    .rounded(theme.radius_full())
    .overflow_hidden()
    .bg(theme.tokens.secondary)
    .text_color(theme.colors.background)
    .border(1.0)
    .border_color(border_color)
  // 内容区去掉 1 像素描边
  let inner = (edge - 2.0).max(0.0)
  let recording = window.accessibility_recording()
  match self.src {
    Some(source) =>
      root.child(
        @ui.img(source)
        .size(inner)
        .flex_none()
        .object_fit(Cover)
        .rounded(inner / 2.0)
        .decorative()
        .fallback(self.fallback(identity, hide_text=recording)),
      )
      |> ignore
    None => root.child(self.fallback(identity, hide_text=recording)) |> ignore
  }
  if recording && self.name is Some(name) {
    root.a11y_role(Image).a11y_label(name) |> ignore
  }
  if self.margin_start is Some(margin) {
    root.ms(margin, app) |> ignore
  }
  match self.refine {
    Some(f) => f(root).into_any()
    None => root.into_any()
  }
}

///|
/// 头像组：几个头像叠在一起（后一个压住前一个边缘的 30%），第一个在起点边、
/// 画在最上面；超过 `limit` 的头像不显示，开了 `ellipsis` 时末尾多一个“⋯”。
pub struct AvatarGroup {
  priv avatars : Array[Avatar]
  priv mut size : Size
  priv mut limit : Int32
  priv mut ellipsis : Bool
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 空的头像组，中号，最多显示 3 个。
pub fn AvatarGroup::new() -> AvatarGroup {
  { avatars: [], size: Medium, limit: 3, ellipsis: false, refine: None, }
}

///|
pub fn AvatarGroup::child(self : AvatarGroup, avatar : Avatar) -> AvatarGroup {
  self.avatars.push(avatar)
  self
}

///|
pub fn AvatarGroup::children(
  self : AvatarGroup,
  avatars : Array[Avatar],
) -> AvatarGroup {
  self.avatars.append(avatars)
  self
}

///|
/// 最多显示几个头像，超出的不显示。默认 3。
pub fn AvatarGroup::limit(self : AvatarGroup, limit : Int32) -> AvatarGroup {
  self.limit = limit
  self
}

///|
/// 超出 `limit` 时在末尾显示一个“⋯”头像。默认不显示。
pub fn AvatarGroup::ellipsis(self : AvatarGroup) -> AvatarGroup {
  self.ellipsis = true
  self
}

///|
/// 组里所有头像的尺寸（覆盖各头像自己的）。
pub fn AvatarGroup::with_size(self : AvatarGroup, size : Size) -> AvatarGroup {
  self.size = size
  self
}

///|
pub fn AvatarGroup::xsmall(self : AvatarGroup) -> AvatarGroup {
  self.with_size(XSmall)
}

///|
pub fn AvatarGroup::small(self : AvatarGroup) -> AvatarGroup {
  self.with_size(Small)
}

///|
pub fn AvatarGroup::large(self : AvatarGroup) -> AvatarGroup {
  self.with_size(Large)
}

///|
/// 在头像组自己的样式之后再追加样式。
pub fn AvatarGroup::refine(
  self : AvatarGroup,
  f : (@ui.Div) -> @ui.Div,
) -> AvatarGroup {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for AvatarGroup with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for AvatarGroup with fn render(self, window, app) {
  let theme = Theme::global()
  let overlap = -self.size.avatar_px() * 0.3
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  // 子元素倒着放：先放的头像后画，压在上面；整行再反过来，第一个头像在起点边
  // `justify_end`：反向排的行的“末端”在物理左边，正向排（从右往左）的在右边，
  // 头像都靠起点边，行比头像宽时也一样
  let root = h_flex()
  if rtl {
    root.justify_end() |> ignore
  } else {
    root.flex_row_reverse().justify_start() |> ignore
  }
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  if text is Some(text) {
    root.a11y_role(Group).a11y_label(text.avatar_group) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  let shown = self.avatars.length().min(self.limit.max(0))
  if self.ellipsis && self.avatars.length() > self.limit {
    // 末尾的“⋯”：灰底、灰字，和头像一样大，离前一个头像隔 0.25rem
    let edge = self.size.avatar_px()
    let more = h_flex()
      .size(edge)
      .flex_none()
      .justify_center()
      .rounded(theme.radius_full())
      .bg(theme.tokens.secondary)
      .text_color(theme.colors.muted_foreground)
      .border(1.0)
      .border_color(theme.colors.border)
      .text_size(self.size.avatar_text_size())
      .max_text_scale(1.0)
      .ms(rem(0.25), app)
    let dots = @ui.div().child("⋯")
    if text is Some(text) {
      // 读屏：一个“还有 N 位”的图片，“⋯”本身不单独出现
      let hidden = kit_integer(
        window.locale(),
        self.avatars.length() - self.limit,
      )
      more.a11y_role(Image).a11y_label(kit_format(text.avatar_more, [hidden]))
      |> ignore
      dots.a11y_exclude() |> ignore
    }
    root.child(more.child(dots)) |> ignore
  }
  let mut i = shown - 1
  while i >= 0 {
    let avatar = self.avatars[i]
    avatar.size = self.size
    if i > 0 {
      avatar.margin_start = Some(overlap)
    }
    root.child(avatar) |> ignore
    i -= 1
  }
  root.into_any()
}
