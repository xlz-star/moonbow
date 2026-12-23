// 可搜索列表（下拉框、组合框）里的一项和它的行元素，移植自 gpui-kit 的
// `searchable_list/item.rs`、`delegate.rs` 里的 `SearchableListItem`（Apache-2.0）。
//
// gpui-kit 里 `SearchableListItem` 是 trait，带关联类型 `Value`；MoonBit 的 trait
// 没有关联类型，所以这里用一个带值类型参数 `V` 的结构体，自定义显示、筛选
// 用字段里的函数（对应 trait 里可以覆盖的方法）。`V` 是区分各项的值，要能比较
// 相等。

///|
/// 可搜索列表里的一项。
pub struct SearchableItem[V] {
  /// 区分各项的值
  value : V
  /// 下拉行和触发框里默认显示的短标题；也是读屏软件读出的值，所以自定义显示
  /// 时它仍要能单独当文字看
  title : String
  /// 灰显，不能点击、选中
  disabled : Bool
  priv display_title : (() -> @ui.AnyElement)?
  priv render : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  priv render_highlighted : ((String, @ui.Window, @ui.App) -> @ui.AnyElement)?
  priv matches : ((String) -> Bool)?
}

///|
/// 一项：`value` 区分各项，`title` 是显示的文字。
pub fn[V] SearchableItem::new(value : V, title : String) -> SearchableItem[V] {
  {
    value,
    title,
    disabled: false,
    display_title: None,
    render: None,
    render_highlighted: None,
    matches: None,
  }
}

///|
/// 值就是标题的一项（字符串列表）。
pub fn SearchableItem::of(title : String) -> SearchableItem[String] {
  SearchableItem::new(title, title)
}

///|
/// 一组字符串变成一组值就是标题的项。
pub fn SearchableItem::of_strings(
  titles : Array[String],
) -> Array[SearchableItem[String]] {
  titles.map(title => SearchableItem::of(title))
}

///|
/// 灰显，不能点击、选中。
pub fn[V] SearchableItem::disabled(
  self : SearchableItem[V],
  disabled : Bool,
) -> SearchableItem[V] {
  { ..self, disabled, }
}

///|
/// 触发框里显示的元素，代替 `title`（比如“国家（US）”而不是“United States”）。
/// 只管显示，读屏软件读出的值仍是 `title`。
pub fn[V] SearchableItem::with_display_title(
  self : SearchableItem[V],
  display : () -> @ui.AnyElement,
) -> SearchableItem[V] {
  { ..self, display_title: Some(display), }
}

///|
/// 下拉行里这一项的内容（图标、头像、副标题……），代替 `title`。
pub fn[V] SearchableItem::with_render(
  self : SearchableItem[V],
  render : (@ui.Window, @ui.App) -> @ui.AnyElement,
) -> SearchableItem[V] {
  { ..self, render: Some(render), }
}

///|
/// 开了 `highlight_matches` 时下拉行的内容：参数是搜索词。要自定义行内容又要
/// 高亮时，和 `with_render` 一起设。
pub fn[V] SearchableItem::with_render_highlighted(
  self : SearchableItem[V],
  render : (String, @ui.Window, @ui.App) -> @ui.AnyElement,
) -> SearchableItem[V] {
  { ..self, render_highlighted: Some(render), }
}

///|
/// 这一项是否匹配搜索词，代替默认的“标题含搜索词，不分大小写”。
pub fn[V] SearchableItem::with_matches(
  self : SearchableItem[V],
  matches : (String) -> Bool,
) -> SearchableItem[V] {
  { ..self, matches: Some(matches), }
}

///|
/// 是否匹配搜索词。默认是标题含搜索词，不分大小写。
pub fn[V] SearchableItem::matches(
  self : SearchableItem[V],
  query : String,
) -> Bool {
  match self.matches {
    Some(f) => f(query)
    None => self.title.to_lower().contains(query.to_lower())
  }
}

///|
/// 触发框里显示的元素：自定义的，没有就是标题。
fn[V] SearchableItem::display(self : SearchableItem[V]) -> @ui.AnyElement? {
  match self.display_title {
    Some(f) => Some(f())
    None => None
  }
}

///|
/// 下拉行里这一项的内容，默认是标题。
fn[V] SearchableItem::render_content(
  self : SearchableItem[V],
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  match self.render {
    Some(f) => f(window, app)
    None => @ui.text(self.title).into_any()
  }
}

///|
/// 下拉行里这一项的内容，搜索词匹配的部分高亮。默认是高亮后的标题。
fn[V] SearchableItem::render_highlighted_content(
  self : SearchableItem[V],
  query : String,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  match self.render_highlighted {
    Some(f) => f(query, window, app)
    None => highlight_matches(self.title, query).into_any()
  }
}

///|
/// 把 `text` 里等于搜索词 `query` 的每一段（不分大小写）用主题的
/// `list_highlight_foreground` 色画出来。匹配方式同可搜索列表的筛选：不分大小写
/// 的子串。
pub fn highlight_matches(text : String, query : String) -> @ui.StyledText {
  let style = @ui.HighlightStyle::new(
    color=Theme::global().colors.list_highlight_foreground,
  )
  let styled = @ui.styled_text(text)
  for range in match_ranges(text, query) {
    styled.highlight(range.0, range.1, style) |> ignore
  }
  styled
}

///|
/// 一个字符转成小写后的字符（有的字符小写不止一个字符）。
fn lowercase_chars(c : Char) -> Array[Char] {
  let chars : Array[Char] = []
  for lower in @case_mapping.full_lowercase(c) {
    chars.push(lower)
  }
  chars
}

///|
/// `text` 里（UTF-16 偏移）不分大小写等于 `query` 的各段，互不重叠。
fn match_ranges(text : String, query : String) -> Array[(Int32, Int32)] {
  let wanted : Array[Char] = []
  for c in query {
    for lower in lowercase_chars(c) {
      wanted.push(lower)
    }
  }
  let ranges : Array[(Int32, Int32)] = []
  if wanted.is_empty() {
    return ranges
  }
  // (字符, UTF-16 起点, UTF-16 长度)
  let chars : Array[(Char, Int32, Int32)] = []
  let mut offset = 0
  for c in text {
    let len = if c.to_int() >= 0x10000 { 2 } else { 1 }
    chars.push((c, offset, len))
    offset += len
  }
  let mut next_start = 0
  for i in 0..<chars.length() {
    if chars[i].1 < next_start {
      continue
    }
    if match_len(chars, i, wanted) is Some(len) {
      ranges.push((chars[i].1, chars[i].1 + len))
      next_start = chars[i].1 + len
    }
  }
  ranges
}

///|
/// 从第 `from` 个字符起，小写形式依次等于 `wanted` 的 UTF-16 长度。
fn match_len(
  chars : Array[(Char, Int32, Int32)],
  from : Int32,
  wanted : Array[Char],
) -> Int32? {
  let mut matched = 0
  let mut length = 0
  for i in from..<chars.length() {
    let (c, _, len) = chars[i]
    for lower in lowercase_chars(c) {
      if matched >= wanted.length() || wanted[matched] != lower {
        return None
      }
      matched += 1
    }
    length += len
    if matched == wanted.length() {
      return Some(length)
    }
  }
  None
}

///|
/// 可搜索列表里的一行（gpui-kit 的 `SearchableListItemElement`），下拉框、组合框
/// 共用：
///
/// - `selected` 是光标所在行的高亮底色，`List` 按键盘光标设置它；
/// - `checked` 决定右边的对勾显不显示，由适配器按当前选中设置，`List` 不改它。
pub struct SearchableListItemElement {
  priv ix : Int32
  priv mut size : Size
  priv mut selected : Bool
  priv mut checked : Bool
  priv mut disabled : Bool
  priv children : Array[@ui.AnyElement]
  priv mut check_icon : @icons.IconName?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// `ix` 是行在分区里的下标，用来给行起不重复的编号。
pub fn SearchableListItemElement::new(ix : Int32) -> SearchableListItemElement {
  {
    ix,
    size: Medium,
    selected: false,
    checked: false,
    disabled: false,
    children: [],
    check_icon: Some(Check),
    refine: None,
  }
}

///|
/// 右边的对勾是否显示。
pub fn SearchableListItemElement::checked(
  self : SearchableListItemElement,
  checked : Bool,
) -> SearchableListItemElement {
  self.checked = checked
  self
}

///|
/// 换掉默认的对勾图标。
pub fn SearchableListItemElement::check_icon(
  self : SearchableListItemElement,
  icon : @icons.IconName,
) -> SearchableListItemElement {
  self.check_icon = Some(icon)
  self
}

///|
pub fn SearchableListItemElement::disabled(
  self : SearchableListItemElement,
  disabled : Bool,
) -> SearchableListItemElement {
  self.disabled = disabled
  self
}

///|
pub fn SearchableListItemElement::with_size(
  self : SearchableListItemElement,
  size : Size,
) -> SearchableListItemElement {
  self.size = size
  self
}

///|
pub fn[E : @ui.IntoElement] SearchableListItemElement::child(
  self : SearchableListItemElement,
  child : E,
) -> SearchableListItemElement {
  self.children.push(child.into_any())
  self
}

///|
/// 在行自己的样式之后再追加样式。
pub fn SearchableListItemElement::refine(
  self : SearchableListItemElement,
  f : (@ui.Div) -> @ui.Div,
) -> SearchableListItemElement {
  self.refine = Some(f)
  self
}

///|
pub impl Selectable for SearchableListItemElement with fn selected(
  self,
  selected,
) {
  self.selected = selected
  self
}

///|
pub impl Selectable for SearchableListItemElement with fn is_selected(self) {
  self.selected
}

///|
pub impl @ui.IntoElement for SearchableListItemElement with fn into_any(self) {
  @ui.component(self)
}

///|
/// 一行左右的内边距：触发框用 1 像素边框加 `input_px` 内缩文字，弹出列表用
/// 4 像素内缩行，行补上两者的差，选中项的文字就和触发框里的对齐。
fn searchable_row_px(size : Size) -> Float {
  size.input_px() + 1.0 - dropdown_list_padding
}

///|
/// 弹出列表和行之间的内缩。
let dropdown_list_padding : Float = 4.0

///|
pub impl @ui.RenderOnce for SearchableListItemElement with fn render(
  self,
  _window,
  _app,
) {
  let theme = Theme::global()
  let c = theme.colors
  let text_size = match self.size {
    Px(v) => v * 0.875
    size => size.input_text_size()
  }
  let root = h_flex()
    .id("searchable-list-item-\{self.ix}")
    .gap_x(4.0)
    .py(self.size.list_py())
    .px(searchable_row_px(self.size))
    .rounded(theme.radius)
    .text_size(text_size)
    .text_color(c.foreground)
    .items_center()
    .justify_between()
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if !self.disabled && !self.selected {
    root.hover(style => {
      style.bg(c.accent.opacity(0.7)).text_color(c.accent_foreground)
    })
    |> ignore
  }
  if self.selected {
    root.bg(theme.tokens.accent).text_color(c.accent_foreground) |> ignore
  }
  if self.disabled {
    root.cursor(Arrow).text_color(c.muted_foreground) |> ignore
  }
  let content = h_flex()
    .flex_1()
    .min_w(0.0)
    .overflow_hidden()
    .children(self.children)
  let line = h_flex()
    .w_full()
    .min_w(0.0)
    .justify_between()
    .gap_x(4.0)
    .child(content)
  if self.check_icon is Some(icon) {
    // 对勾跟着行的文字颜色，压在 accent 底色上也看得清；没选中时占位不显示
    line.child(
      @ui.div()
      .flex_none()
      .opacity(if self.checked { 1.0 } else { 0.0 })
      .child(
        @icons.icon(icon)
        .size(Size::XSmall.icon_size())
        .flex_none()
        .decorative(),
      ),
    )
    |> ignore
  }
  root.child(line).into_any()
}
