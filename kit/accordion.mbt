// 折叠面板，移植自 gpui-kit 的 `accordion.rs`、`base/accordion.rs`（Apache-2.0）：
// 一摞纵向排列的项，每项一行标题（可带图标），点标题展开、收起内容。展开状态由调用方
// 保存：每一项用 `open` 说明自己是不是展开的，点标题时 `Accordion::on_toggle_click`
// 收到点完之后展开的那些项的下标；单选（默认）时展开一项会让别的项从这个列表里去掉，
// 要不要真的合上由调用方决定。内容按弹簧展开（`motion_reveal`），收起之后等弹簧停稳才
// 卸载，开了“减少动态效果”时一直挂着、直接跳到目标高度。
//
// 读屏里：标题行是带展开状态的按钮，读屏的点击、展开、收起和鼠标点标题走同一份
// 逻辑；内容面板是分组，名字取标题。

///|
/// 折叠面板的一项：标题行加点开才看得见的内容。用 `Accordion::item` 创建。
pub struct AccordionItem {
  priv mut icon : @icons.IconName?
  priv mut title : @ui.AnyElement
  priv children : Array[@ui.AnyElement]
  priv mut open : Bool
  priv mut disabled : Bool
  priv mut hover_style : ((@ui.StyleRefinement) -> @ui.StyleRefinement)?
  priv mut title_style : ((@ui.Div) -> @ui.Div)?
  priv mut content_style : ((@ui.Div) -> @ui.Div)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
pub fn AccordionItem::new() -> AccordionItem {
  {
    icon: None,
    title: @ui.div().into_any(),
    children: [],
    open: false,
    disabled: false,
    hover_style: None,
    title_style: None,
    content_style: None,
    refine: None,
  }
}

///|
/// 标题前面的图标，大小跟着折叠面板的尺寸。
pub fn AccordionItem::icon(
  self : AccordionItem,
  icon : @icons.IconName,
) -> AccordionItem {
  self.icon = Some(icon)
  self
}

///|
/// 标题，文字或者任意元素。
pub fn[E : @ui.IntoElement] AccordionItem::title(
  self : AccordionItem,
  title : E,
) -> AccordionItem {
  self.title = title.into_any()
  self
}

///|
/// 这一项是不是展开的，由调用方保存。
pub fn AccordionItem::open(self : AccordionItem, open : Bool) -> AccordionItem {
  self.open = open
  self
}

///|
pub fn AccordionItem::disabled(
  self : AccordionItem,
  disabled : Bool,
) -> AccordionItem {
  self.disabled = disabled
  self
}

///|
/// 标题行的额外样式。
pub fn AccordionItem::title_style(
  self : AccordionItem,
  f : (@ui.Div) -> @ui.Div,
) -> AccordionItem {
  self.title_style = Some(f)
  self
}

///|
/// 鼠标在标题行上时的样式，默认没有：标题行才是切换这一项的地方，悬停反馈属于它，
/// 不是整个项。
pub fn AccordionItem::hover(
  self : AccordionItem,
  f : (@ui.StyleRefinement) -> @ui.StyleRefinement,
) -> AccordionItem {
  self.hover_style = Some(f)
  self
}

///|
/// 标题下面内容的额外样式。
pub fn AccordionItem::content_style(
  self : AccordionItem,
  f : (@ui.Div) -> @ui.Div,
) -> AccordionItem {
  self.content_style = Some(f)
  self
}

///|
/// 整个项的额外样式。
pub fn AccordionItem::refine(
  self : AccordionItem,
  f : (@ui.Div) -> @ui.Div,
) -> AccordionItem {
  self.refine = Some(f)
  self
}

///|
/// 展开后显示的内容，可以加多个。
pub fn[E : @ui.IntoElement] AccordionItem::child(
  self : AccordionItem,
  child : E,
) -> AccordionItem {
  self.children.push(child.into_any())
  self
}

///|
pub struct Accordion {
  priv id : String
  priv mut multiple : Bool
  priv mut size : Size
  priv mut bordered : Bool
  priv mut disabled : Bool
  priv items : Array[AccordionItem]
  priv mut on_toggle_click : ((Array[Int32], @ui.Window, @ui.App) -> Unit)?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 新建折叠面板。`id` 在同一个父元素下要唯一，各项的弹簧状态按它保存。
pub fn Accordion::new(id : String) -> Accordion {
  {
    id,
    multiple: false,
    size: Medium,
    bordered: true,
    disabled: false,
    items: [],
    on_toggle_click: None,
    refine: None,
  }
}

///|
/// 能不能同时展开几项，默认不能。
pub fn Accordion::multiple(self : Accordion, multiple : Bool) -> Accordion {
  self.multiple = multiple
  self
}

///|
/// 有没有边框，默认有：画成一张圆角的卡片，各项之间用分隔线连起来。
pub fn Accordion::bordered(self : Accordion, bordered : Bool) -> Accordion {
  self.bordered = bordered
  self
}

///|
/// 整个面板禁用：点不开，也不报告变化。
pub fn Accordion::disabled(self : Accordion, disabled : Bool) -> Accordion {
  self.disabled = disabled
  self
}

///|
/// 加一项：`build` 拿到一个空项，把标题、内容、展开状态设上去。
pub fn Accordion::item(
  self : Accordion,
  build : (AccordionItem) -> AccordionItem,
) -> Accordion {
  self.items.push(build(AccordionItem::new()))
  self
}

///|
/// 点标题之后调用，参数是点完之后展开的那些项的下标（从小到大）。点在面板上别处
/// 也会调用，参数是现在展开的项。面板禁用时不调用。
pub fn Accordion::on_toggle_click(
  self : Accordion,
  handler : (Array[Int32], @ui.Window, @ui.App) -> Unit,
) -> Accordion {
  self.on_toggle_click = Some(handler)
  self
}

///|
pub fn Accordion::with_size(self : Accordion, size : Size) -> Accordion {
  self.size = size
  self
}

///|
pub fn Accordion::xsmall(self : Accordion) -> Accordion {
  self.with_size(XSmall)
}

///|
pub fn Accordion::small(self : Accordion) -> Accordion {
  self.with_size(Small)
}

///|
pub fn Accordion::large(self : Accordion) -> Accordion {
  self.with_size(Large)
}

///|
/// 在面板自己的样式之后再追加样式。
pub fn Accordion::refine(
  self : Accordion,
  f : (@ui.Div) -> @ui.Div,
) -> Accordion {
  self.refine = Some(f)
  self
}

///|
pub impl @ui.IntoElement for Accordion with fn into_any(self) {
  @ui.component(self)
}

///|
/// 一项：标题行（图标、标题、箭头）和按弹簧展开的内容。
fn AccordionItem::render_item(
  self : AccordionItem,
  window : @ui.Window,
  app : @ui.App,
  id : String,
  index : Int32,
  last : Bool,
  size : Size,
  disabled : Bool,
  on_toggle : (Bool) -> Unit,
  commit : (@ui.Window, @ui.App) -> Unit,
  count : Int32,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let c = theme.colors
  let text_size = match size {
    XSmall => rem(0.75)
    Large => rem(1.0)
    _ => rem(0.875)
  }
  let open = self.open
  let progress = window.spring(
    if open {
      Float::from_double(1.0)
    } else {
      0.0
    },
    theme.motion.spring_control,
    id="\{id}#panel-\{index}",
  )
  let trigger = h_flex()
    .flex_row_dir(app)
    .id("trigger-\{index}")
    .justify_between()
    .gap(rem(0.75))
    .font_weight(500)
  match size {
    XSmall => trigger.py(rem(0.25)).px(rem(0.375)) |> ignore
    Small => trigger.py(rem(0.375)).px(rem(0.5)) |> ignore
    Large => trigger.py(rem(0.75)).px(rem(1.0)) |> ignore
    _ => trigger.py(rem(0.5)).px(rem(0.75)) |> ignore
  }
  if open {
    trigger.text_color(c.foreground) |> ignore
  }
  if self.title_style is Some(f) {
    f(trigger) |> ignore
  }
  let title_row = h_flex()
    .flex_row_dir(app)
    .flex_1()
    .min_w(0.0)
    .gap(
      match size {
        XSmall | Small => rem(0.25)
        _ => rem(0.5)
      },
    )
  if self.icon is Some(icon) {
    title_row.child(
      @icons.icon(icon).size(size.icon_size()).flex_none().decorative(),
    )
    |> ignore
  }
  trigger.child(title_row.child(self.title)) |> ignore
  if !disabled {
    if self.hover_style is Some(f) {
      trigger.hover(f) |> ignore
    }
    trigger.child(
      @ui.div()
      .flex_none()
      .rotate(if open { Float::from_double(@math.PI) } else { 0.0 })
      .child(
        @icons.icon(ChevronDown)
        .size(Size::XSmall.icon_size())
        .decorative()
        .text_color(c.muted_foreground),
      ),
    )
    |> ignore
    trigger.on_click((_, _, _) => on_toggle(!open)) |> ignore
  }
  if window.accessibility_recording() {
    trigger
    .a11y_role(Button)
    .a11y_expanded(open)
    .a11y_position(index + 1, count)
    |> ignore
    if open {
      // 收起的面板不在树里，引用它会指到别处同名的面板上
      trigger.a11y_controls(["panel-\{index}"]) |> ignore
    }
    if disabled {
      trigger.a11y_disabled() |> ignore
    } else {
      // 读屏的点击不会冒泡到面板：把“交给调用方”也登记进来，和鼠标点标题一致
      trigger
      .a11y_on_action(Click, (_, window, app) => commit(window, app))
      .a11y_on_expand((window, app) => {
        if !open {
          on_toggle(true)
          commit(window, app)
        }
      })
      .a11y_on_collapse((window, app) => {
        if open {
          on_toggle(false)
          commit(window, app)
        }
      })
      |> ignore
    }
  }
  let item = v_flex()
    .id("item-\{index}")
    .w_full()
    .bg(theme.tokens.accordion)
    .overflow_hidden()
    .text_size(text_size)
  if !last {
    item.border_b(1.0).border_color(c.border) |> ignore
  }
  item.child(@ui.div().id("header-\{index}").w_full().child(trigger)) |> ignore
  // 展开着、弹簧还在动、或者开了“减少动态效果”（那时要先挂着量出内容的高度）才挂内容；
  // 停稳了的收起状态卸载，内容不占布局也不画。停稳的弹簧正好是 0，
  // 弹得过头掉到 0 以下时 `!=` 让它继续挂着
  if open || progress != 0.0 || app.reduce_motion() {
    let content = @ui.div()
    match size {
      XSmall => content.pb(rem(0.25)).px(rem(0.375)) |> ignore
      Small => content.pb(rem(0.375)).px(rem(0.5)) |> ignore
      Large => content.pb(rem(0.75)).px(rem(1.0)) |> ignore
      _ => content.pb(rem(0.5)).px(rem(0.75)) |> ignore
    }
    if self.content_style is Some(f) {
      f(content) |> ignore
    }
    content.children(self.children) |> ignore
    let panel = @ui.div()
      .id("panel-\{index}")
      .w_full()
      .child(
        @ui.motion_reveal(
          progress,
          content.into_any(),
          id="\{id}#content-\{index}",
        ),
      )
    if window.accessibility_recording() {
      panel.a11y_role(Group).a11y_labelled_by(["trigger-\{index}"]) |> ignore
      if !open {
        // 收起动画里、开了“减少动态效果”时内容还挂着（高度为 0），读屏不该读到
        panel.a11y_hidden() |> ignore
      }
    }
    item.child(panel) |> ignore
  }
  if self.refine is Some(f) {
    f(item) |> ignore
  }
  // 外面包一层占满剩余高度的盒子：面板有定高时各项平分
  @ui.div().flex_1().child(item).into_any()
}

///|
pub impl @ui.RenderOnce for Accordion with fn render(self, window, app) {
  let theme = Theme::global()
  let multiple = self.multiple
  let last_ix = self.items.length() - 1
  // 点完之后展开的项：先是各项自己说的展开状态，点标题时（子元素先于面板收到点击）
  // 按单选、多选改一遍，面板上的点击处理再把它交给调用方
  let open_indices : Ref[Array[Int32]] = Ref([])
  for i, item in self.items {
    if item.open {
      open_indices.val.push(i)
    }
  }
  let commit = (window : @ui.Window, app : @ui.App) => {
    if self.on_toggle_click is Some(handler) && !self.disabled {
      let indices = open_indices.val.copy()
      indices.sort()
      handler(indices, window, app)
    }
  }
  let root = v_flex().id(self.id).size_full()
  if window.accessibility_recording() {
    // 根上的 `on_click` 只是收标题冒泡上来的点击（见下面），读屏里面板本身不可点
    root.a11y_role(Group).a11y_ignore_click() |> ignore
  }
  if self.bordered {
    root
    .border(1.0)
    .border_color(theme.colors.border)
    .rounded(theme.radius_lg)
    .overflow_hidden()
    |> ignore
  }
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  for i, item in self.items {
    let disabled = self.disabled || item.disabled
    let on_toggle = (open : Bool) => {
      if open {
        if !multiple {
          open_indices.val.clear()
        }
        if !open_indices.val.contains(i) {
          open_indices.val.push(i)
        }
      } else {
        open_indices.val = open_indices.val.filter(ix => ix != i)
      }
    }
    root.child(
      item.render_item(
        window,
        app,
        self.id,
        i,
        i == last_ix,
        self.size,
        disabled,
        on_toggle,
        commit,
        self.items.length(),
      ),
    )
    |> ignore
  }
  if self.on_toggle_click is Some(_) && !self.disabled {
    root.on_click((_, window, app) => commit(window, app)) |> ignore
  }
  root.into_any()
}
