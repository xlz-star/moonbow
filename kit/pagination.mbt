// 分页，移植自 gpui-kit 的 `pagination.rs`、`base/pagination.rs`（Apache-2.0）：上一页、
// 页码、下一页一排按钮，当前页是描边按钮、其余是幽灵按钮；页数多时中间收成省略号，
// 点省略号弹出被省略的页码菜单（最多列离当前页最近的 100 页）。当前页和总页数由调用方
// 保存，点页码、上一页、下一页时 `on_click` 收到要去的页码（1 起算）。
//
// 与 gpui-kit 的不同：
//
// - `Pagination::new` 的 `id` 用字符串；按钮的元素编号是 `"{id}-prev"`、`"{id}-next"`、
//   `"{id}-page-{n}"`、`"{id}-ellipsis-{起}-{止}"`；
// - 页码用 `Int32`；省略的页是半开区间 `[起, 止)`（`PaginationItem::Ellipsis(起, 止)`）；
// - 读屏：整个分页是一个 `Navigation`（名字“分页”，说明是“第 N 页，共 M 页”）；页码按钮
//   的名字是“第 N 页”，当前页带“当前页”（`a11y_current(Page)`）；上一页、下一页在第一页、
//   最后一页时禁用；省略号按钮是弹出页码菜单的按钮。

///|
/// 分页里一个可见的位置。
#derive(Eq, Debug)
pub(all) enum PaginationItem {
  /// 页码（1 起算）
  Page(Int32)
  /// 被省略的页 `[起, 止)`
  Ellipsis(Int32, Int32)
}

///|
/// 总共 `total` 页、当前第 `current` 页、最多显示 `visible`（至少 5）个位置时，
/// 分页里依次要显示的页码和省略号：首页、末页总是显示；中间围着当前页，隔得远的
/// 部分收成省略号。只有一页（或没有页）时没有任何位置。
pub fn pagination_items(
  current : Int32,
  total : Int32,
  visible : Int32,
) -> Array[PaginationItem] {
  if total <= 1 {
    return []
  }
  let visible = visible.max(5)
  if total <= visible {
    return Array::makei(total, i => Page(i + 1))
  }
  let pages : Array[PaginationItem] = [Page(1)]
  let side = (visible - 3) / 2
  let start = if current <= side + 1 {
    2
  } else if current > total - side - 1 {
    total - side - 1
  } else {
    current - side
  }
  if start > 2 {
    pages.push(Ellipsis(2, start))
  }
  let end = if current >= total - side {
    total - 1
  } else if current <= side + 1 {
    side + 2
  } else {
    current + side
  }
  for page in start..<=end {
    pages.push(Page(page))
  }
  if end < total - 1 {
    pages.push(Ellipsis(end + 1, total))
  }
  pages.push(Page(total))
  pages
}

///|
/// 省略号菜单最多列出的页数：菜单每帧都重画全部项，页数太多每次悬停都要重画上千行。
let pagination_max_menu_pages : Int32 = 100

///|
/// 省略号菜单列出的页：被省略的页里离当前页最近的、最多 100 页，返回半开区间。
fn pagination_menu_range(
  start : Int32,
  end : Int32,
  current : Int32,
) -> (Int32, Int32) {
  if end - start <= pagination_max_menu_pages {
    (start, end)
  } else if start > current {
    (start, start + pagination_max_menu_pages)
  } else {
    (end - pagination_max_menu_pages, end)
  }
}

///|
/// 分页：上一页、页码、下一页。
///
/// ```mbt nocheck
/// Pagination::new("pages")
///   .current_page(page)
///   .total_pages(20)
///   .on_click(cx.listener((this, page : Int32, _, cx) => { this.page = page; cx.notify() }))
/// ```
pub struct Pagination {
  priv id : String
  priv mut size : Size
  priv mut current_page : Int32
  priv mut total_pages : Int32
  priv mut visible_pages : Int32
  priv mut disabled : Bool
  priv mut compact : Bool
  priv mut on_click : ((Int32, @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建分页：第 1 页、共 1 页、最多显示 5 个位置。`id` 在同一个父元素下要唯一。
pub fn Pagination::new(id : String) -> Pagination {
  {
    id,
    size: Medium,
    current_page: 1,
    total_pages: 1,
    visible_pages: 5,
    disabled: false,
    compact: false,
    on_click: None,
    refine: None,
  }
}

///|
/// 当前页（1 起算）。给了总页数之后会被夹进 `[1, 总页数]`。
pub fn Pagination::current_page(self : Pagination, page : Int32) -> Pagination {
  self.current_page = page.max(1)
  self
}

///|
/// 总页数，至少 1。
pub fn Pagination::total_pages(self : Pagination, pages : Int32) -> Pagination {
  self.total_pages = pages.max(1)
  self
}

///|
/// 最多显示几个位置（页码和省略号），至少 5，默认 5。
pub fn Pagination::visible_pages(self : Pagination, max : Int32) -> Pagination {
  self.visible_pages = max
  self
}

///|
/// 紧凑：只有上一页、下一页两个图标按钮，没有页码。
pub fn Pagination::compact(self : Pagination) -> Pagination {
  self.compact = true
  self
}

///|
pub fn Pagination::disabled(self : Pagination, disabled : Bool) -> Pagination {
  self.disabled = disabled
  self
}

///|
pub fn Pagination::with_size(self : Pagination, size : Size) -> Pagination {
  self.size = size
  self
}

///|
pub fn Pagination::small(self : Pagination) -> Pagination {
  self.with_size(Small)
}

///|
pub fn Pagination::large(self : Pagination) -> Pagination {
  self.with_size(Large)
}

///|
/// 点页码、上一页、下一页或选省略号菜单里的页时调用，参数是要去的页码。点当前页、
/// 越界的页、禁用时不调用。
pub fn Pagination::on_click(
  self : Pagination,
  handler : (Int32, @ui.Window, @ui.App) -> Unit,
) -> Pagination {
  self.on_click = Some(handler)
  self
}

///|
/// 在分页自己的样式之后再追加样式。
pub fn Pagination::refine(
  self : Pagination,
  f : (@ui.Div) -> @ui.Div,
) -> Pagination {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Pagination with fn into_any(self) {
  @ui.component(self)
}

///|
/// 去第 `page` 页：禁用、就是当前页、越界都不调用。
fn Pagination::request_page(
  self : Pagination,
  current : Int32,
  page : Int32,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  if self.disabled || page == current || page < 1 || page > self.total_pages {
    return
  }
  if self.on_click is Some(handler) {
    handler(page, window, app)
  }
}

///|
/// 上一页、下一页按钮。上一页朝起点边：从右往左时箭头朝右。
fn Pagination::nav_button(
  self : Pagination,
  current : Int32,
  prev : Bool,
  window : @ui.Window,
  app : @ui.App,
) -> Button {
  let strings = KitStrings::of(window)
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let target : Int32? = if self.disabled {
    None
  } else if prev {
    if current > 1 {
      Some(current - 1)
    } else {
      None
    }
  } else if current < self.total_pages {
    Some(current + 1)
  } else {
    None
  }
  let label = if prev { strings.previous_page } else { strings.next_page }
  let icon : @icons.IconName = if prev != rtl {
    ChevronLeft
  } else {
    ChevronRight
  }
  let button = Button::new("\{self.id}-\{if prev { "prev" } else { "next" }}")
    .ghost()
    .compact()
    .with_size(self.size)
    .disabled(target is None)
    .tooltip(label)
  if window.accessibility_recording() {
    button.a11y_label(label) |> ignore
  }
  if self.compact {
    button.icon(icon) |> ignore
  } else {
    let content = h_flex().flex_row_dir(app).gap(rem(0.5))
    if prev {
      content.child(@icons.icon(icon)).child(label) |> ignore
    } else {
      content.child(label).child(@icons.icon(icon)) |> ignore
    }
    button.child(content) |> ignore
  }
  if target is Some(page) {
    button.on_click((window, app) => {
      self.request_page(current, page, window, app)
    })
    |> ignore
  }
  button
}

///|
pub impl @ui.RenderOnce for Pagination with fn render(self, window, app) {
  let total = self.total_pages
  let current = self.current_page.clamp(min=1, max=total)
  let root = h_flex().id(self.id).flex_row_dir(app).px(8.0).py(8.0).gap(4.0)
  if window.text_scale() > 1.0 {
    // 文字放大后一行可能放不下：换行，不伸到外面去
    root.flex_wrap() |> ignore
  }
  let text = if window.accessibility_recording() {
    Some(KitStrings::of(window))
  } else {
    None
  }
  if text is Some(text) {
    root
    .a11y_role(Navigation)
    .a11y_label(text.pagination)
    .a11y_description(
      kit_format(text.page_of, [
        kit_integer(window.locale(), current),
        kit_integer(window.locale(), total),
      ]),
    )
    |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  root.child(self.nav_button(current, true, window, app)) |> ignore
  if !self.compact {
    for item in pagination_items(current, total, self.visible_pages) {
      match item {
        Page(page) => {
          let button = Button::new("\{self.id}-page-\{page}")
            .with_size(self.size)
            .compact()
            .label(page.to_string())
            .disabled(self.disabled)
          if text is Some(text) {
            button.a11y_label(
              kit_format(text.page, [kit_integer(window.locale(), page)]),
            )
            |> ignore
          }
          if page == current {
            button.outline() |> ignore
            if text is Some(_) {
              button.refine(r => r.a11y_current(Page)) |> ignore
            }
          } else {
            button
            .ghost()
            .on_click((window, app) => {
              self.request_page(current, page, window, app)
            })
            |> ignore
          }
          root.child(button) |> ignore
        }
        Ellipsis(start, end) => {
          let (from, to) = pagination_menu_range(start, end, current)
          let more = Button::new("\{self.id}-ellipsis-\{start}-\{end}")
            .ghost()
            .compact()
            .with_size(self.size)
            .icon(Ellipsis)
            .tooltip(KitStrings::of(window).more_pages)
            .disabled(self.disabled)
          if text is Some(text) {
            more.a11y_label(text.more_pages) |> ignore
          }
          root.child(
            more.dropdown_menu((menu, _, _) => {
              for page in from..<to {
                menu.item(
                  PopupMenuItem::new(page.to_string())
                  .checked(page == current)
                  .on_click((_, window, app) => {
                    self.request_page(current, page, window, app)
                  }),
                )
                |> ignore
              }
              menu.min_w(55.0).max_h(240.0).scrollable(true)
            }),
          )
          |> ignore
        }
      }
    }
  }
  root.child(self.nav_button(current, false, window, app)).into_any()
}
