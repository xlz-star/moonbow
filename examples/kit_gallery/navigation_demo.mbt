// 导航与布局组件的演示：侧边栏（展开、折叠成图标、分组、徽标、子菜单）、面包屑、分页、
// 工具栏、状态栏、标题栏（macOS 和 Windows 两种排布）、头像和头像组。各控件的状态都存在这里，
// 操作了就改，`notify` 重画。键盘操作需要先 `@kit.setup(app)`。

///|
/// 演示页的逻辑宽度。
pub let navigation_demo_width : Float = 940.0

///|
pub let navigation_demo_height : Float = 1720.0

///|
/// 一块带标题的卡片。
fn na_section(title : String, description : String) -> @ui.Div {
  let theme = @kit.Theme::global()
  let c = theme.colors
  @kit.v_flex()
  .gap(12.0)
  .p(16.0)
  .rounded(theme.radius_lg)
  .border(1.0)
  .border_color(c.border)
  .bg(c.background)
  .child(
    @kit.v_flex()
    .gap(2.0)
    .child(@ui.div().text_size(@kit.rem(1.0)).font_weight(600).child(title))
    .child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(c.muted_foreground)
      .child(description),
    ),
  )
}

///|
/// 带小标题的一行。
fn na_line(label : String, content : @ui.Div) -> @ui.Div {
  @kit.h_flex()
  .gap(12.0)
  .child(
    @ui.div()
    .w(72.0)
    .flex_none()
    .text_size(@kit.rem(0.75))
    .text_color(@kit.Theme::global().colors.muted_foreground)
    .child(label),
  )
  .child(content.min_w(0.0))
}

///|
/// 一张 24x24 的渐变图片，当头像用。
fn na_picture() -> @ui.ImageSource {
  let pixels : Array[Byte] = []
  for y in 0..<24 {
    for x in 0..<24 {
      pixels.push((40 + x * 8).to_byte())
      pixels.push((120 + y * 4).to_byte())
      pixels.push((220 - x * 3 - y * 3).to_byte())
      pixels.push((255 : Int32).to_byte())
    }
  }
  Rgba(key="na-picture", width=24, height=24, pixels=Bytes::from_array(pixels))
}

///|
pub struct NavigationDemo {
  /// 左边那个能操作的侧边栏是不是折叠着
  mut collapsed : Bool
  /// 侧边栏里当前的页面
  mut active : String
  /// 分页的当前页
  mut page : Int32
  mut small_page : Int32
  /// 工具栏上的开关
  mut bold : Bool
  mut italic : Bool
  /// 最近一次操作，显示在状态栏里
  mut last : String
  /// 状态栏放不下时横向滚动
  status_scroll : @ui.ScrollHandle
}

///|
pub fn NavigationDemo::new(_cx : @ui.Context[NavigationDemo]) -> NavigationDemo {
  {
    collapsed: false,
    active: "inbox",
    page: 5,
    small_page: 2,
    bold: false,
    italic: true,
    last: "就绪",
    status_scroll: @ui.ScrollHandle::new(),
  }
}

///|
fn NavigationDemo::menu(
  self : NavigationDemo,
  cx : @ui.Context[NavigationDemo],
) -> @kit.SidebarMenu {
  let entity = cx.entity()
  let go = (id : String, label : String) => {
    (_ : @ui.ClickEvent, _ : @ui.Window, app : @ui.App) => {
      entity.update(app, (this, cx) => {
        this.active = id
        this.last = "打开 \{label}"
        cx.notify()
      })
    }
  }
  @kit.SidebarMenu::new()
  .child(
    @kit.SidebarMenuItem::new("首页")
    .id("home")
    .icon(Folder)
    .active(self.active == "home")
    .on_click(go("home", "首页")),
  )
  .child(
    @kit.SidebarMenuItem::new("收件箱")
    .id("inbox")
    .icon(Inbox)
    .badge("12")
    .active(self.active == "inbox")
    .on_click(go("inbox", "收件箱")),
  )
  .child(
    @kit.SidebarMenuItem::new("文档")
    .id("docs")
    .icon(FileText)
    .default_open(true)
    .click_to_toggle(true)
    .children([
      @kit.SidebarMenuItem::new("指南")
      .id("guide")
      .active(self.active == "guide")
      .on_click(go("guide", "指南")),
      @kit.SidebarMenuItem::new("参考")
      .id("reference")
      .active(self.active == "reference")
      .on_click(go("reference", "参考")),
    ]),
  )
  .child(
    @kit.SidebarMenuItem::new("归档")
    .id("archive")
    .icon(Archive)
    .disabled(true),
  )
}

///|
fn NavigationDemo::sidebar(
  self : NavigationDemo,
  id : String,
  collapsed : Bool,
  cx : @ui.Context[NavigationDemo],
) -> @kit.Sidebar {
  @kit.Sidebar::new(id)
  .collapsed(collapsed)
  .width(220.0)
  .header(
    @kit.SidebarHeader::new("\{id}-team").child(
      @kit.h_flex()
      .gap(8.0)
      .child(@kit.Avatar::new().name("Moon Bow").small())
      .child(
        @ui.div()
        .text_size(@kit.rem(0.875))
        .font_weight(500)
        .child("月弓团队"),
      ),
    ),
  )
  .child(
    @kit.SidebarGroup::new("平台")
    .suffix((_, _) => {
      @kit.Button::new("\{id}-add")
      .icon(Plus)
      .ghost()
      .xsmall()
      .a11y_label("添加项目")
    })
    .child(self.menu(cx)),
  )
  .child(
    @kit.SidebarGroup::new("设置").child(
      @kit.SidebarMenu::new().child(
        @kit.SidebarMenuItem::new("偏好设置")
        .id("\{id}-prefs")
        .icon(Settings),
      ),
    ),
  )
  .footer(
    @kit.SidebarHeader::new("\{id}-user").child(
      @kit.h_flex()
      .gap(8.0)
      .child(@kit.Avatar::new().name("Ada Lovelace").small())
      .child(@ui.div().text_size(@kit.rem(0.875)).child("Ada")),
    ),
  )
}

///|
fn NavigationDemo::sidebars(
  self : NavigationDemo,
  cx : @ui.Context[NavigationDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let theme = @kit.Theme::global()
  let frame = (content : @ui.Div) => {
    content
    .h(440.0)
    .rounded(theme.radius)
    .border(1.0)
    .border_color(theme.colors.border)
    .overflow_hidden()
  }
  let card = na_section(
    "侧边栏", "分组、徽标、子菜单、页眉页脚；折叠成图标后悬停显示名字；Tab 进入后上下方向键移动，右键（从右往左时左键）展开子菜单",
  )
  let interactive = frame(
    @kit.h_flex()
    .items_start()
    .child(self.sidebar("nav", self.collapsed, cx))
    .child(
      @kit.v_flex()
      .flex_1()
      .min_w(0.0)
      .gap(8.0)
      .p(12.0)
      .child(
        @kit.SidebarToggleButton::new()
        .collapsed(self.collapsed)
        .on_click((_, app) => {
          entity.update(app, (this, cx) => {
            this.collapsed = !this.collapsed
            cx.notify()
          })
        }),
      )
      .child(
        @ui.div()
        .text_size(@kit.rem(0.875))
        .child("当前页面：\{self.active}"),
      ),
    ),
  )
  let icons_only = frame(
    @kit.h_flex()
    .items_start()
    .child(self.sidebar("nav-icons", true, cx))
    .child(
      @ui.div()
      .flex_1()
      .min_w(0.0)
      .p(12.0)
      .text_size(@kit.rem(0.8125))
      .text_color(theme.colors.muted_foreground)
      .child(
        "折叠成图标：宽 48，名字、分组标题、徽标文字都收起，徽标变成图标上的小圆点",
      ),
    ),
  )
  card.child(
    flow()
    .child(interactive.w(480.0).min_w(0.0))
    .child(icons_only.w(380.0).min_w(0.0)),
  )
}

///|
fn NavigationDemo::crumbs_and_pages(
  self : NavigationDemo,
  cx : @ui.Context[NavigationDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let set_page = (small : Bool) => {
    (page : Int32, _ : @ui.Window, app : @ui.App) => {
      entity.update(app, (this, cx) => {
        if small {
          this.small_page = page
        } else {
          this.page = page
        }
        this.last = "第 \{page} 页"
        cx.notify()
      })
    }
  }
  na_section(
    "面包屑与分页", "面包屑的最后一项是当前位置；分页页数多时中间收成省略号，点省略号弹出被省略的页码",
  )
  .child(
    na_line(
      "面包屑",
      @ui.div().child(
        @kit.Breadcrumb::new("crumbs")
        .child(
          @kit.BreadcrumbItem::new("首页")
          .icon(Folder)
          .on_click((_, _, app) => {
            entity.update(app, (this, cx) => {
              this.last = "回到首页"
              cx.notify()
            })
          }),
        )
        .child(@kit.BreadcrumbItem::new("文档").on_click((_, _, _) => ()))
        .child(@kit.BreadcrumbItem::new("组件").disabled(true))
        .child(@kit.BreadcrumbItem::new("分页")),
      ),
    ),
  )
  .child(
    na_line(
      "分页",
      @ui.div().child(
        @kit.Pagination::new("pages")
        .current_page(self.page)
        .total_pages(20)
        .refine(root => root.flex_wrap())
        .on_click(set_page(false)),
      ),
    ),
  )
  .child(
    na_line(
      "小号",
      @ui.div().child(
        @kit.Pagination::new("pages-small")
        .small()
        .current_page(self.small_page)
        .total_pages(5)
        .refine(root => root.flex_wrap())
        .on_click(set_page(true)),
      ),
    ),
  )
  .child(
    na_line(
      "紧凑",
      @ui.div().child(
        @kit.Pagination::new("pages-compact")
        .compact()
        .current_page(self.small_page)
        .total_pages(5)
        .on_click(set_page(true)),
      ),
    ),
  )
}

///|
fn NavigationDemo::bars(
  self : NavigationDemo,
  cx : @ui.Context[NavigationDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let theme = @kit.Theme::global()
  let toggle = (name : String, value : Bool) => {
    (_ : @ui.Window, app : @ui.App) => {
      entity.update(app, (this, cx) => {
        if name == "bold" {
          this.bold = !value
        } else {
          this.italic = !value
        }
        this.last = "\{name}：\{!value}"
        cx.notify()
      })
    }
  }
  let bar_frame = (content : @ui.Div) => {
    content
    .rounded(theme.radius)
    .border(1.0)
    .border_color(theme.colors.border)
    .overflow_hidden()
    .w(600.0)
  }
  na_section(
    "工具栏与状态栏", "工具栏：焦点在里面时左右方向键移动（到头绕回），按钮按工具栏尺寸排；状态栏分左、中、右三段",
  )
  .child(
    na_line(
      "工具栏",
      bar_frame(
        @kit.v_flex().child(
          @kit.Toolbar::new("toolbar")
          .child(@kit.Button::new("tb-new").icon(Plus).tooltip("新建"))
          .child(@kit.Button::new("tb-copy").icon(Copy).tooltip("复制"))
          .content(@kit.Separator::vertical().refine(d => d.h(16.0).mx(4.0)))
          .child(
            @kit.Button::new("tb-bold")
            .label("粗体")
            .selected(self.bold)
            .on_click(toggle("bold", self.bold)),
          )
          .child(
            @kit.Button::new("tb-italic")
            .label("斜体")
            .selected(self.italic)
            .on_click(toggle("italic", self.italic)),
          )
          .content(@ui.div().flex_1())
          .child(@kit.Button::new("tb-more").icon(Ellipsis).tooltip("更多")),
        ),
      ),
    ),
  )
  .child(
    na_line(
      "中号",
      bar_frame(
        @kit.v_flex().child(
          @kit.Toolbar::new("toolbar-md")
          .medium()
          .child(@kit.Button::new("tm-new").icon(Plus).label("新建"))
          .child(@kit.Button::new("tm-trash").icon(Trash).label("删除")),
        ),
      ),
    ),
  )
  .child(
    na_line(
      "状态栏",
      bar_frame(
        @kit.v_flex().child(
          @ui.div()
          .overflow_x_scroll(self.status_scroll)
          .hide_scrollbars()
          .child(
            @ui.div()
            .w(598.0)
            .child(
              @kit.StatusBar::new()
              .left(self.last)
              .left(@kit.Separator::vertical().refine(d => d.h(12.0)))
              .left("第 12 行，第 4 列")
              .child("未保存的更改")
              .right("UTF-8")
              .right("MoonBit"),
            ),
          ),
        ),
      ),
    ),
  )
}

///|
fn NavigationDemo::title_bars(self : NavigationDemo) -> @ui.Div {
  ignore(self)
  let bar = (platform : @kit.TitleBarPlatform, title : String) => {
    @kit.TitleBar::new()
    .platform(platform)
    .child(
      @kit.h_flex()
      .gap(8.0)
      .child(@icons.icon(FolderTree).size(@kit.rem(1.0)).decorative())
      .child(@ui.div().text_size(@kit.rem(0.875)).font_weight(500).child(title)),
    )
    .control(@kit.Button::new("share-\{title}").label("分享").ghost().small())
  }
  na_section(
    "标题栏", "34 高；macOS 在起点边给红绿灯留 80 像素（系统自己画），Windows、Linux 在终点边画最小化、最大化、关闭；栏上空白处拖动窗口、双击缩放（需要宿主接口 `@ui.WindowChrome`）",
  )
  .child(@ui.div().w_full().max_w(700.0).child(bar(MacOS, "macOS 排布")))
  .child(@ui.div().w_full().max_w(700.0).child(bar(Windows, "Windows 排布")))
}

///|
fn NavigationDemo::avatars(self : NavigationDemo) -> @ui.Div {
  ignore(self)
  let names = [
    "Ada Lovelace", "Bob Chen", "张三丰", "Dana", "Eve Ng", "Frank",
  ]
  let sizes : Array[(String, @kit.Size)] = [
    ("特小", XSmall),
    ("小", Small),
    ("中", Medium),
    ("大", Large),
  ]
  let by_size = @kit.h_flex().gap(12.0)
  for entry in sizes {
    by_size.child(@kit.Avatar::new().name("Ada Lovelace").with_size(entry.1))
    |> ignore
  }
  let colors = @kit.h_flex().flex_wrap().gap(8.0)
  for name in names {
    colors.child(@kit.Avatar::new().name(name)) |> ignore
  }
  na_section(
    "头像", "图片铺满裁成圆形；没有图片时用姓名首字母，颜色按首字母固定；没有姓名是占位图标；头像组叠在一起，超出的收成“⋯”",
  )
  .child(na_line("尺寸", by_size))
  .child(na_line("首字母", colors))
  .child(
    na_line(
      "图片",
      @kit.h_flex()
      .gap(12.0)
      .child(@kit.Avatar::new().src(na_picture()).name("Pic").large())
      .child(
        @kit.Avatar::new().src(File("/nonexistent.png")).name("Broken Link"),
      )
      .child(@kit.Avatar::new()),
    ),
  )
  .child(
    na_line(
      "头像组",
      @kit.h_flex()
      .gap(24.0)
      .child(
        @kit.AvatarGroup::new().children(
          names.map(n => @kit.Avatar::new().name(n)),
        ),
      )
      .child(
        @kit.AvatarGroup::new()
        .limit(4)
        .ellipsis()
        .small()
        .children(names.map(n => @kit.Avatar::new().name(n))),
      ),
    ),
  )
}

///|
pub impl @ui.Render for NavigationDemo with fn render(self, _window, cx) {
  let c = @kit.Theme::global().colors
  @kit.v_flex()
  .size_full()
  .gap(16.0)
  .p(20.0)
  .bg(c.background)
  .text_color(c.foreground)
  .child(self.sidebars(cx))
  .child(self.crumbs_and_pages(cx))
  .child(self.bars(cx))
  .child(self.title_bars())
  .child(self.avatars())
  .into_any()
}
