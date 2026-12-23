// 面包屑，移植自 gpui-kit 的 `breadcrumb.rs`（Apache-2.0）：一排层级路径，各项之间
// 隔一个指向终点边的小箭头（从右往左时朝左），最后一项是当前位置，用前景色；其余
// 用次要文字色。
//
// 与 gpui-kit 的不同：
//
// - `Breadcrumb::new` 要给 `id`（组件库里有交互的元素都按 id 保存焦点）；各项的
//   元素编号取 `"{id}-{下标}"`；
// - 有 `on_click` 的项能用 Tab 聚焦、回车或空格激活（需要先 `setup`），键盘切过去时
//   画焦点环；悬停时文字变前景色（gpui-kit 悬停没有变化）；
// - 项可以带前置图标（`BreadcrumbItem::icon`）；
// - 读屏：整个面包屑是一个 `Navigation`（名字“面包屑”，可以在 `refine` 里改）；有
//   `on_click` 的项是 `Link`，其余（包括禁用的）是不能点的列表项；最后一项带“当前页”
//   （`a11y_current(Page)`）；分隔的小箭头和项前的图标是装饰，读屏跳过。

///|
/// 面包屑里的一项。
pub struct BreadcrumbItem {
  priv label : String
  priv mut icon : @icons.IconName?
  priv mut disabled : Bool
  priv mut on_click : ((@ui.ClickEvent, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn BreadcrumbItem::new(label : String) -> BreadcrumbItem {
  { label, icon: None, disabled: false, on_click: None, refine: None, }
}

///|
/// 文字前面的图标。
pub fn BreadcrumbItem::icon(
  self : BreadcrumbItem,
  icon : @icons.IconName,
) -> BreadcrumbItem {
  self.icon = Some(icon)
  self
}

///|
/// 禁用：文字变成次要色，不响应点击和按键。
pub fn BreadcrumbItem::disabled(
  self : BreadcrumbItem,
  disabled : Bool,
) -> BreadcrumbItem {
  self.disabled = disabled
  self
}

///|
/// 点击或聚焦后按回车、空格时调用。没有处理函数的项只是文字。
pub fn BreadcrumbItem::on_click(
  self : BreadcrumbItem,
  handler : (@ui.ClickEvent, @ui.Window, @ui.App) -> Unit,
) -> BreadcrumbItem {
  self.on_click = Some(handler)
  self
}

///|
/// 在这一项自己的样式之后再追加样式。
pub fn BreadcrumbItem::refine(
  self : BreadcrumbItem,
  f : (@ui.Div) -> @ui.Div,
) -> BreadcrumbItem {
  self.refine = Some(f)
  self
}

///|
/// 面包屑。
///
/// ```mbt nocheck
/// Breadcrumb::new("path")
///   .child(BreadcrumbItem::new("首页").on_click((_, _, _) => go_home()))
///   .child(BreadcrumbItem::new("文档"))
/// ```
pub struct Breadcrumb {
  priv id : String
  priv items : Array[BreadcrumbItem]
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建面包屑。`id` 在同一个父元素下要唯一，各项的焦点按它保存。
pub fn Breadcrumb::new(id : String) -> Breadcrumb {
  { id, items: [], refine: None, }
}

///|
pub fn Breadcrumb::child(
  self : Breadcrumb,
  item : BreadcrumbItem,
) -> Breadcrumb {
  self.items.push(item)
  self
}

///|
pub fn Breadcrumb::children(
  self : Breadcrumb,
  items : Array[BreadcrumbItem],
) -> Breadcrumb {
  self.items.append(items)
  self
}

///|
/// 在面包屑自己的样式之后再追加样式。
pub fn Breadcrumb::refine(
  self : Breadcrumb,
  f : (@ui.Div) -> @ui.Div,
) -> Breadcrumb {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Breadcrumb with fn into_any(self) {
  @ui.component(self)
}

///|
fn BreadcrumbItem::render_item(
  self : BreadcrumbItem,
  id : String,
  last : Bool,
  window : @ui.Window,
  app : @ui.App,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let c = theme.colors
  let color = if last && !self.disabled {
    c.foreground
  } else {
    c.muted_foreground
  }
  let root = h_flex()
    .flex_row_dir(app)
    .gap(rem(0.25))
    .rounded(theme.radius / 2.0)
    .text_color(color)
  if self.icon is Some(icon) {
    root.child(@icons.icon(icon).size(rem(0.875)).decorative()) |> ignore
  }
  root.child(self.label) |> ignore
  match self.on_click {
    Some(handler) if !self.disabled => {
      nav_activatable(root, id, window, radius=theme.radius / 2.0, handler)
      |> ignore
      root.hover(style => style.text_color(c.foreground)) |> ignore
    }
    _ => root.id(id) |> ignore
  }
  if window.accessibility_recording() {
    if self.on_click is Some(_) && !self.disabled {
      root.a11y_role(Link) |> ignore
    } else {
      // 不能点的项：文字合成一个列表项，名字是整行文字
      root.a11y_role(ListItem).a11y_merge_descendants() |> ignore
      if self.disabled {
        root.a11y_disabled() |> ignore
      }
    }
    if last {
      root.a11y_current(Page) |> ignore
    }
  }
  match self.refine {
    Some(f) => f(root).into_any()
    None => root.into_any()
  }
}

///|
pub impl @ui.RenderOnce for Breadcrumb with fn render(self, window, app) {
  let theme = Theme::global()
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let root = h_flex()
    .id(self.id)
    .flex_row_dir(app)
    .gap(rem(0.375))
    .text_size(rem(0.875))
    .text_color(theme.colors.muted_foreground)
  if window.accessibility_recording() {
    root.a11y_role(Navigation).a11y_label(KitStrings::of(window).breadcrumb)
    |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  let count = self.items.length()
  for i, item in self.items {
    let last = i == count - 1
    root.child(item.render_item("\{self.id}-\{i}", last, window, app)) |> ignore
    if !last {
      // 箭头从一项指向下一项，朝终点边
      root.child(
        @icons.icon(if rtl { ChevronLeft } else { ChevronRight })
        .size(rem(0.875))
        .text_color(theme.colors.muted_foreground)
        .decorative(),
      )
      |> ignore
    }
  }
  root.into_any()
}
