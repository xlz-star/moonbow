// 文字标签，移植自 gpui-kit 的 `label.rs`（Apache-2.0）：一段文字，可以带副文字
// （接在后面、用 `muted` 色）、遮盖成圆点、把匹配的部分用蓝色标出来。从右往左的布局
// 里文字靠起点边（右边），从左往右时沿用继承来的对齐。
//
// 与 gpui-kit 的不同：
//
// - 区间是 UTF-16 偏移（`String` 的下标），不是 UTF-8 字节；
// - 读屏里是静态文字（`Label` 角色，内容在值里；遮盖的文字读出来也是圆点）；
// - 元素编号默认没有（gpui-kit 取调用处的位置），要编号用 `Label::id`。

///|
/// 遮盖文字用的字符。
let masked_char : String = "•"

///|
/// 高亮的匹配方式。
#derive(Eq, Debug)
pub(all) enum HighlightsMatch {
  /// 只匹配整段文字（主文字加副文字）的开头，不分大小写
  Prefix(String)
  /// 匹配所有出现的地方，不分大小写
  Full(String)
}

///|
pub fn HighlightsMatch::as_str(self : HighlightsMatch) -> String {
  match self {
    Prefix(text) | Full(text) => text
  }
}

///|
pub fn HighlightsMatch::is_prefix(self : HighlightsMatch) -> Bool {
  self is Prefix(_)
}

///|
/// 文字标签，对应 gpui-kit 的 `Label`。
pub struct Label {
  priv mut id : String?
  priv label : String
  priv mut secondary : String?
  priv mut masked : Bool
  priv mut highlights_text : HighlightsMatch?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建标签，`label` 是主文字。
pub fn Label::new(label : String) -> Label {
  {
    id: None,
    label,
    secondary: None,
    masked: false,
    highlights_text: None,
    refine: None,
  }
}

///|
/// 元素编号，同一个父元素下有几个标签时要给不同的。
pub fn Label::id(self : Label, id : String) -> Label {
  self.id = Some(id)
  self
}

///|
/// 副文字：接在主文字后面，用 `muted` 色。
pub fn Label::secondary(self : Label, secondary : String) -> Label {
  self.secondary = Some(secondary)
  self
}

///|
/// 把文字遮盖成圆点（密码、令牌），每个字符一个点。
pub fn Label::masked(self : Label, masked : Bool) -> Label {
  self.masked = masked
  self
}

///|
/// 要标出来的文字，不分大小写，匹配所有出现的地方。
pub fn Label::highlights(self : Label, text : String) -> Label {
  self.highlights_text = Some(Full(text))
  self
}

///|
/// 要标出来的文字，自己选匹配方式（`Prefix` 只匹配开头）。
pub fn Label::highlights_match(self : Label, text : HighlightsMatch) -> Label {
  self.highlights_text = Some(text)
  self
}

///|
/// 在标签自己的样式之后再追加样式。
pub fn Label::refine(self : Label, f : (@ui.Div) -> @ui.Div) -> Label {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Label with fn into_any(self) {
  @ui.component(self)
}

///|
/// 主文字和副文字之间隔一个空格连起来的整段文字。
fn Label::full_text(self : Label) -> String {
  match self.secondary {
    Some(secondary) => "\{self.label} \{secondary}"
    None => self.label
  }
}

///|
/// 下标 `index` 是不是字符的边界：UTF-16 里落在代理对后半截上不是。
fn is_char_boundary(text : String, index : Int32) -> Bool {
  if index >= text.length() {
    return true
  }
  let unit = text.code_unit_at(index).to_int()
  !(unit >= 0xDC00 && unit <= 0xDFFF)
}

///|
/// 整段文字里要着色的区间（UTF-16 偏移）：有副文字时先是主文字、副文字两段，再是
/// 搜索词的匹配。匹配不分大小写；`Full` 找所有出现的地方（互相重叠的也算），
/// `Prefix` 只看整段文字的开头。
fn Label::highlight_ranges(
  self : Label,
  full_text : String,
) -> Array[(Int32, Int32)] {
  let ranges : Array[(Int32, Int32)] = []
  if self.secondary is Some(_) {
    ranges.push((0, self.label.length()))
    ranges.push((self.label.length(), full_text.length()))
  }
  guard self.highlights_text is Some(matched) else { return ranges }
  let matched_str = matched.as_str()
  if matched_str.is_empty() {
    return ranges
  }
  let search_lower = @case_mapping.lowercase(matched_str)
  let full_text_lower = @case_mapping.lowercase(full_text)
  if matched.is_prefix() {
    // 前缀匹配：只看整段文字是不是以搜索词开头
    if full_text_lower.has_prefix(search_lower) {
      ranges.push((0, matched_str.length()))
    }
    return ranges
  }
  // 全部匹配：找出所有出现的地方
  let mut search_start = 0
  while search_start < full_text_lower.length() {
    guard full_text_lower[search_start:].find(search_lower[:]) is Some(pos) else {
      break
    }
    let match_start = search_start + pos
    let match_end = match_start + matched_str.length()
    if match_end <= full_text.length() {
      ranges.push((match_start, match_end))
    }
    search_start = match_start + 1
    while !is_char_boundary(full_text, search_start) &&
          search_start < full_text.length() {
      search_start += 1
    }
    if search_start >= full_text.length() {
      break
    }
  }
  ranges
}

///|
/// 两个样式叠起来：`top` 里设了的字段盖住 `base` 的。
fn overlay_style(
  base : @ui.HighlightStyle,
  top : @ui.HighlightStyle,
) -> @ui.HighlightStyle {
  {
    color: match top.color {
      Some(_) => top.color
      None => base.color
    },
    background: match top.background {
      Some(_) => top.background
      None => base.background
    },
    weight: match top.weight {
      Some(_) => top.weight
      None => base.weight
    },
    italic: match top.italic {
      Some(_) => top.italic
      None => base.italic
    },
    family: match top.family {
      Some(_) => top.family
      None => base.family
    },
    underline: match top.underline {
      Some(_) => top.underline
      None => base.underline
    },
    strikethrough: match top.strikethrough {
      Some(_) => top.strikethrough
      None => base.strikethrough
    },
  }
}

///|
/// 把可能互相重叠、没有排序的区间合成按起点排好、互不重叠的区间（`StyledText`
/// 要的样子）：重叠的部分按先后叠样式，后来的盖住先来的；什么也没设的区间不要。
fn combine_highlights(
  items : Array[(Int32, Int32, @ui.HighlightStyle)],
) -> Array[(Int32, Int32, @ui.HighlightStyle)] {
  let points : Array[Int32] = []
  for item in items {
    if item.0 < item.1 {
      points.push(item.0)
      points.push(item.1)
    }
  }
  points.sort()
  let combined : Array[(Int32, Int32, @ui.HighlightStyle)] = []
  let empty = @ui.HighlightStyle::new()
  for i in 0..<points.length() {
    if i + 1 >= points.length() || points[i] == points[i + 1] {
      continue
    }
    let (start, end) = (points[i], points[i + 1])
    let mut style = empty
    for item in items {
      if item.0 <= start && end <= item.1 {
        style = overlay_style(style, item.2)
      }
    }
    if style != empty {
      // 和前一段紧挨着、样式一样的并成一段
      if combined.length() > 0 &&
        combined[combined.length() - 1].1 == start &&
        combined[combined.length() - 1].2 == style {
        let last = combined[combined.length() - 1]
        combined[combined.length() - 1] = (last.0, end, style)
      } else {
        combined.push((start, end, style))
      }
    }
  }
  combined
}

///|
/// 文字上要着色的区间：遮盖了的标签没有；有副文字时副文字用 `muted` 色，搜索词的匹配用
/// 蓝色。
fn Label::measure_highlights(
  self : Label,
  text : String,
) -> Array[(Int32, Int32, @ui.HighlightStyle)]? {
  if self.masked {
    return None
  }
  let ranges = self.highlight_ranges(text)
  if ranges.is_empty() {
    return None
  }
  let colors = Theme::global().colors
  let items : Array[(Int32, Int32, @ui.HighlightStyle)] = []
  let mut added = 0
  if self.secondary is Some(_) {
    items.push((ranges[0].0, ranges[0].1, @ui.HighlightStyle::new()))
    items.push(
      (
        ranges[1].0,
        ranges[1].1,
        @ui.HighlightStyle::new(color=colors.muted_foreground),
      ),
    )
    added = 2
  }
  for i in added..<ranges.length() {
    items.push(
      (ranges[i].0, ranges[i].1, @ui.HighlightStyle::new(color=colors.blue)),
    )
  }
  Some(combine_highlights(items))
}

///|
pub impl @ui.RenderOnce for Label with fn render(self, window, app) {
  let theme = Theme::global()
  let mut text = self.full_text()
  if self.masked {
    let mut count = 0
    for _ in text {
      count += 1
    }
    text = masked_char.repeat(count)
  }
  let highlights = self.measure_highlights(text)
  let root = @ui.div()
    .line_height(rem(1.25))
    .text_color(theme.colors.foreground)
  if self.id is Some(id) {
    root.id(id) |> ignore
  }
  // 从右往左时靠起点边（右边）；从左往右沿用继承来的对齐
  if @ui.LayoutDirection::global(app).is_rtl() {
    root.text_start(app) |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if window.accessibility_recording() {
    // 高亮文字走自绘的 `StyledText`，它自己不登记语义，这里给整段文字登记一个静态文字
    root.a11y_role(Label).a11y_value(text) |> ignore
  }
  let styled = @ui.styled_text(text)
  if highlights is Some(highlights) {
    for item in highlights {
      styled.highlight(item.0, item.1, item.2) |> ignore
    }
  }
  root.child(styled).into_any()
}
