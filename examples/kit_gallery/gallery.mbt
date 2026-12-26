///|
/// 组件库展示页的逻辑尺寸。
pub let width : Float = 1180.0

///|
pub let height : Float = 1180.0

///|
/// 不跟着演示滚动的外壳（顶栏、演示的开关和切换条）里，文字最多放大几倍。
let chrome_text_cap : Float = 1.5

///|
/// 展示页的各页标题，标题栏中间的标签栏按这个顺序切换。第 0 页是基础组件，
/// 其余每页是一组组件的完整演示。
let page_titles : Array[String] = [
  "基础组件", "标签与滑块", "弹层与提示", "对话框", "菜单", "下拉选择",
  "组合框", "表格", "导航", "数据", "输入与选择", "轮播", "图表",
  "设置页", "通知", "停靠面板", "手机滚动", "剪贴板与文件", "窗口",
  "WebSocket", "生命周期与链接", "后台计算",
]

///|
/// “生命周期与链接”的页号，用链接打开应用时切到这一页。
const LIFECYCLE_PAGE : Int32 = 20

///|
/// 组件库展示页：第 0 页是按钮、表单控件、展示类组件、提示条、标签栏、折叠
/// 面板和弹出框，各控件的状态都存在这里，点了就改、`notify` 重画；其余各页是
/// 各组组件的演示视图。
pub struct KitGallery {
  mut clicks : Int32
  mut align : Int32
  mut marks : Array[Int32]
  /// 分段切换按钮组选中的是哪一项（-1 是都没选）
  mut view : Int32
  toggles : Array[Bool]
  checks : Array[Bool]
  mut indeterminate : Bool
  mut plan : Int32
  mut notifications : Bool
  mut wifi : Bool
  mut volume : Double
  mut progress : Float
  tabs : Array[Int32]
  mut open : Array[Int32]
  mut open_multi : Array[Int32]
  mut alert_visible : Bool
  input : @ui.Entity[@ui.TextInput]
  scroll : @ui.ScrollHandle
  mut page : Int32
  /// 页面标签条的滚动；窄窗口里放不下全部标签时横向滚动
  tab_scroll : @kit.TabScroll
  /// `set_page` 之后还没把当前页的标签滚进可见区域（要等标签条画过一帧）
  mut reveal_tab : Bool
  tabs_page : @ui.Entity[TabsSliderDemo]
  overlay_page : @ui.Entity[OverlayDemo]
  dialog_page : @ui.Entity[DialogDemo]
  menu_page : @ui.Entity[MenuDemo]
  select_page : @ui.Entity[SelectDemo]
  combobox_page : @ui.Entity[ComboboxDemo]
  table_page : @ui.Entity[TableDemo]
  navigation_page : @ui.Entity[NavigationDemo]
  data_page : @ui.Entity[DataDemo]
  inputs_page : @ui.Entity[InputsDemo]
  carousel_page : @ui.Entity[CarouselDemo]
  charts_page : @ui.Entity[ChartsDemo]
  settings_page : @ui.Entity[SettingsDemo]
  notifications_page : @ui.Entity[NotificationsDemo]
  dock_page : @ui.Entity[DockDemo]
  scroll_page : @ui.Entity[ScrollDemo]
  io_page : @ui.Entity[DesktopIoDemo]
  windows_page : @ui.Entity[WindowsDemo]
  websocket_page : @ui.Entity[WebSocketDemo]
  lifecycle_page : @ui.Entity[LifecycleDemo]
  worker_page : @ui.Entity[WorkerDemo]
}

///|
pub fn KitGallery::new(cx : @ui.Context[KitGallery]) -> KitGallery {
  let this = cx.weak_entity()
  cx
  .app()
  .on_open_link((url, app) => {
    guard this.upgrade() is Some(gallery) else { return }
    gallery.update(app, (gallery, cx) => {
      gallery.lifecycle_page.update(app, (page, cx) => page.receive(url, cx))
      // 网页一打开就有一个地址，不因此换页
      if !url.has_prefix("http") {
        gallery.set_page(LIFECYCLE_PAGE, cx)
      }
    })
  })
  // 在后台被系统回收后再打开时回到原来的页面
  let page = match cx.app().take_restored("gallery/page") {
    Some(Number(page, ..)) =>
      page.to_int().clamp(min=0, max=page_titles.length() - 1)
    _ => 0
  }
  cx.restorable("gallery/page", gallery => {
    Some(Json::number(gallery.page.to_double()))
  })
  |> ignore
  {
    clicks: 0,
    align: 0,
    marks: [0],
    view: 0,
    toggles: [true, false, false],
    checks: [true, false],
    indeterminate: true,
    plan: 1,
    notifications: true,
    wifi: false,
    volume: 40.0,
    progress: 60.0,
    tabs: [0, 1, 0, 2, 0],
    open: [0],
    open_multi: [0, 2],
    alert_visible: true,
    input: cx.new_entity(input => {
      @ui.TextInput::new(input, placeholder="输入点什么…", style_fn=() => {
        @kit.input_style()
      })
    }),
    scroll: @ui.ScrollHandle::new(),
    page,
    tab_scroll: @kit.TabScroll::new(),
    reveal_tab: page > 0,
    tabs_page: cx.new_entity(TabsSliderDemo::new),
    overlay_page: cx.new_entity(OverlayDemo::new),
    dialog_page: cx.new_entity(DialogDemo::new),
    menu_page: cx.new_entity(MenuDemo::new),
    select_page: cx.new_entity(SelectDemo::new),
    combobox_page: cx.new_entity(ComboboxDemo::new),
    table_page: cx.new_entity(TableDemo::new),
    navigation_page: cx.new_entity(NavigationDemo::new),
    data_page: cx.new_entity(DataDemo::new),
    inputs_page: cx.new_entity(InputsDemo::new),
    carousel_page: cx.new_entity(CarouselDemo::new),
    charts_page: cx.new_entity(ChartsDemo::new),
    settings_page: cx.new_entity(SettingsDemo::new),
    notifications_page: cx.new_entity(NotificationsDemo::new),
    dock_page: cx.new_entity(DockDemo::new),
    scroll_page: cx.new_entity(ScrollDemo::new),
    io_page: cx.new_entity(DesktopIoDemo::new),
    windows_page: cx.new_entity(WindowsDemo::new),
    websocket_page: cx.new_entity(WebSocketDemo::new),
    lifecycle_page: cx.new_entity(LifecycleDemo::new),
    worker_page: cx.new_entity(cx => WorkerDemo::new(cx)),
  }
}

///|
/// 在窗口里打开组件库展示页，跟随系统的浅色、深色外观。各平台的入口都只调用它。
pub fn mount_gallery(window : @ui.Window, app : @ui.App) -> Unit {
  @kit.setup(app)
  @kit.Theme::follow_system(window) |> ignore
  window.set_title("Moonbow 组件库")
  kit_gallery_root(app, window) |> ignore
}

///|
/// 把展示页包进根层（对话框画在根层上），设成窗口的根视图。
pub fn kit_gallery_root(
  app : @ui.App,
  window : @ui.Window,
) -> @ui.Entity[KitGallery] {
  let gallery = app.new_entity(KitGallery::new)
  window.set_root(app.new_entity(_ => @kit.Root::from_view(gallery)))
  gallery
}

///|
/// 切到第 `page` 页（从 0 起，超出范围时取最近的一页），并滚回顶部。
pub fn KitGallery::set_page(
  self : KitGallery,
  page : Int32,
  cx : @ui.Context[KitGallery],
) -> Unit {
  self.page = if page < 0 {
    0
  } else if page >= page_titles.length() {
    page_titles.length() - 1
  } else {
    page
  }
  self.scroll.scroll_to(0.0)
  self.reveal_tab = true
  cx.notify()
}

///|
/// 当前页的内容比可见区域高出多少（能往下滚的距离）。截整页图时按它加高。
pub fn KitGallery::content_overflow(self : KitGallery) -> Float {
  self.scroll.max_offset()
}

///|
/// 一块带标题的卡片。
fn section(title : String, description : String) -> @ui.Div {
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
/// 一行控件，放不下时折行；从右往左时从右边排起。
fn row(app : @ui.App) -> @ui.Div {
  @kit.h_flex().flex_row_dir(app).flex_wrap().gap(8.0)
}

///|
/// 一行前面的小标题。
fn caption(text : String) -> @ui.Div {
  @ui.div()
  .w(64.0)
  .flex_none()
  .text_size(@kit.rem(0.75))
  .text_color(@kit.Theme::global().colors.muted_foreground)
  .child(text)
}

///|
/// 带小标题的一行：控件放不下时在小标题后面折行。
fn line(app : @ui.App, label : String, content : @ui.Div) -> @ui.Div {
  @kit.h_flex()
  .flex_row_dir(app)
  .gap(8.0)
  .child(caption(label))
  .child(content.flex_1().min_w(0.0))
}

///|
fn KitGallery::buttons(
  self : KitGallery,
  cx : @ui.Context[KitGallery],
) -> @ui.Div {
  let click = cx.handler((this, _, cx) => {
    this.clicks += 1
    cx.notify()
  })
  let variants : Array[(String, @kit.ButtonVariant)] = [
    ("默认", Default),
    ("主要", Primary),
    ("次要", Secondary),
    ("危险", Danger),
    ("警告", Warning),
    ("成功", Success),
    ("信息", Info),
    ("幽灵", Ghost),
    ("链接", Link),
    ("文字", Text),
  ]
  let filled = row(cx.app())
  let outlined = row(cx.app())
  for i, entry in variants {
    let (label, variant) = entry
    filled.child(
      @kit.Button::new("variant-\{i}")
      .label(label)
      .with_variant(variant)
      .on_click(click),
    )
    |> ignore
    if i < 7 {
      outlined.child(
        @kit.Button::new("outline-\{i}")
        .label(label)
        .with_variant(variant)
        .outline()
        .on_click(click),
      )
      |> ignore
    }
  }
  let sizes = row(cx.app())
    .child(@kit.Button::new("xs").label("特小").xsmall().primary())
    .child(@kit.Button::new("sm").label("小").small().primary())
    .child(@kit.Button::new("md").label("中").primary())
    .child(@kit.Button::new("lg").label("大").large().primary())
    .child(@kit.Button::new("icon-sm").icon(Plus).small().a11y_label("添加"))
    .child(@kit.Button::new("icon-md").icon(Search).a11y_label("搜索"))
    .child(
      @kit.Button::new("icon-ghost").icon(Settings).ghost().a11y_label("设置"),
    )
  let states = row(cx.app())
    .child(
      @kit.Button::new("with-icon").icon(Upload).label("上传").on_click(click),
    )
    .child(
      @kit.Button::new("disabled").label("禁用").primary().disabled(true),
    )
    .child(
      @kit.Button::new("loading").label("保存中").primary().loading(true),
    )
    .child(@kit.Button::new("selected").label("已选中").selected(true))
    .child(@kit.Button::new("caret").label("更多").dropdown_caret(true))
    .child(
      @kit.Button::new("tooltip")
      .label("悬停看提示")
      .tooltip("提示文字：鼠标停留 0.5 秒后出现")
      .on_click(click),
    )
  let align_group = @kit.ButtonGroup::new("align")
    .outline()
    .children(
      ["左对齐", "居中", "右对齐"].mapi((i, label) => {
        @kit.Button::new("align-\{i}").label(label).selected(self.align == i)
      }),
    )
    .on_click(
      cx.listener((this, selected : Array[Int32], _, cx) => {
        if selected.length() > 0 {
          this.align = selected[0]
        }
        cx.notify()
      }),
    )
  let mark_group = @kit.ButtonGroup::new("marks")
    .multiple(true)
    .children(
      [("粗体", 0), ("斜体", 1), ("下划线", 2)].map(entry => {
        let (label, i) = entry
        @kit.Button::new("mark-\{i}")
        .label(label)
        .selected(self.marks.contains(i))
      }),
    )
    .on_click(
      cx.listener((this, selected : Array[Int32], _, cx) => {
        this.marks = selected
        cx.notify()
      }),
    )
  // 切换按钮：分段的单选组（可以一项都不选），和独立的多选切换按钮
  let view_group = @kit.ToggleGroup::new("view")
    .segmented()
    .single()
    .outline()
    .children(
      ["列表", "网格", "看板"].mapi((i, label) => {
        @kit.Toggle::new("view-\{i}").label(label).checked(self.view == i)
      }),
    )
    .on_click(
      cx.listener((this, next : Array[Bool], _, cx) => {
        this.view = -1
        for i, on in next {
          if on {
            this.view = i
          }
        }
        cx.notify()
      }),
    )
  let toggle_group = @kit.ToggleGroup::new("toggles")
    .children(
      ["粗体", "斜体", "下划线"].mapi((i, label) => {
        @kit.Toggle::new("toggle-\{i}")
        .label(label)
        .checked(self.toggles[i])
        .tooltip("切换\{label}")
      }),
    )
    .on_click(
      cx.listener((this, next : Array[Bool], _, cx) => {
        for i, on in next {
          this.toggles[i] = on
        }
        cx.notify()
      }),
    )
  // 分体按钮：动作加菜单，幽灵样式的两半悬停时一起浮出底色
  let split_menu = (
    menu : @kit.PopupMenu,
    _ : @ui.Window,
    _ : @ui.Context[@kit.PopupMenu],
  ) => {
    menu
    .item(@kit.PopupMenuItem::new("另存为…"))
    .item(@kit.PopupMenuItem::new("导出"))
  }
  let splits = row(cx.app())
    .child(
      @kit.DropdownButton::new("split-primary")
      .button(
        @kit.Button::new("split-primary-act").label("保存").on_click(click),
      )
      .primary()
      .dropdown_menu(split_menu),
    )
    .child(
      @kit.DropdownButton::new("split-outline")
      .button(
        @kit.Button::new("split-outline-act").label("发布").on_click(click),
      )
      .outline()
      .dropdown_menu(split_menu),
    )
    .child(
      @kit.DropdownButton::new("split-ghost")
      .button(
        @kit.Button::new("split-ghost-act")
        .label("更多操作")
        .on_click(click),
      )
      .ghost()
      .dropdown_menu(split_menu),
    )
  section(
    "按钮",
    "十种样式、描边、四档尺寸；点了 \{self.clicks} 次",
  )
  .child(line(cx.app(), "样式", filled))
  .child(line(cx.app(), "描边", outlined))
  .child(line(cx.app(), "尺寸", sizes))
  .child(line(cx.app(), "状态", states))
  .child(
    line(
      cx.app(),
      "按钮组",
      row(cx.app()).child(align_group).child(mark_group),
    ),
  )
  .child(
    line(
      cx.app(),
      "切换",
      row(cx.app()).child(view_group).child(toggle_group),
    ),
  )
  .child(line(cx.app(), "分体", splits))
}

///|
fn KitGallery::form(self : KitGallery, cx : @ui.Context[KitGallery]) -> @ui.Div {
  let entity = cx.entity()
  let checks = @kit.v_flex()
    .gap(10.0)
    .child(
      @kit.Checkbox::new("check-all")
      .label("全选")
      .indeterminate(self.indeterminate)
      .checked(self.checks[0] && self.checks[1])
      .on_click(
        cx.listener((this, checked : Bool, _, cx) => {
          this.checks[0] = checked
          this.checks[1] = checked
          this.indeterminate = false
          cx.notify()
        }),
      ),
    )
    .children(
      ["接收邮件通知", "每周摘要"].mapi((i, label) => {
        @kit.Checkbox::new("check-\{i}")
        .label(label)
        .checked(self.checks[i])
        .on_click((checked, _, app) => {
          entity.update(app, (this, cx) => {
            this.checks[i] = checked
            this.indeterminate = this.checks[0] != this.checks[1]
            cx.notify()
          })
        })
      }),
    )
    .child(
      @kit.Checkbox::new("check-terms")
      .label("同意服务条款")
      .child(
        @ui.div()
        .text_color(@kit.Theme::global().colors.muted_foreground)
        .child("禁用的复选框，带一行说明"),
      )
      .checked(true)
      .disabled(true),
    )
  let plans = @kit.RadioGroup::new("plan")
    .children([
      @kit.Radio::new("free").label("免费版"),
      @kit.Radio::new("pro").label("专业版"),
      @kit.Radio::new("team")
      .label("团队版（暂不可选）")
      .disabled(true),
    ])
    .selected_index(Some(self.plan))
    .on_change(
      cx.listener((this, index : Int32, _, cx) => {
        this.plan = index
        cx.notify()
      }),
    )
  let switches = @kit.v_flex()
    .gap(10.0)
    .child(
      @kit.Switch::new("notifications")
      .label("推送通知")
      .checked(self.notifications)
      .on_click(
        cx.listener((this, on : Bool, _, cx) => {
          this.notifications = on
          cx.notify()
        }),
      ),
    )
    .child(
      @kit.Switch::new("wifi")
      .label("无线网络")
      .small()
      .checked(self.wifi)
      .on_click(
        cx.listener((this, on : Bool, _, cx) => {
          this.wifi = on
          cx.notify()
        }),
      ),
    )
    .child(
      @kit.Switch::new("locked").label("禁用").checked(true).disabled(true),
    )
  let volume = @kit.h_flex()
    .flex_row_dir(cx.app())
    .gap(12.0)
    .child(caption("音量"))
    .child(
      @ui.div()
      .flex_1()
      .child(
        @kit.Slider::new("volume")
        .a11y_label("音量")
        .value(self.volume)
        .step(5.0)
        .on_change(
          cx.listener((this, value : Double, _, cx) => {
            this.volume = value
            cx.notify()
          }),
        ),
      ),
    )
    .child(
      @ui.div()
      .min_w(32.0)
      .text_color(@kit.Theme::global().colors.muted_foreground)
      .child(self.volume.to_int().to_string()),
    )
  section(
    "表单控件", "复选框、单选组、开关、滑块和输入框，方向键、空格可操作",
  )
  .child(
    flow()
    .flex_row_dir(cx.app())
    .gap(24.0)
    // 单选组自己是 flex_1，直接放进来不参与折行的宽度计算，包一层
    .child(flow_block(checks, 160.0))
    .child(flow_block(@ui.div(), 160.0).child(plans))
    .child(switches),
  )
  .child(volume)
  .child(
    @kit.h_flex()
    .flex_row_dir(cx.app())
    .gap(12.0)
    .child(caption("输入框"))
    .child(
      @ui.div().flex_1().text_size(@kit.rem(0.875)).child(@ui.view(self.input)),
    ),
  )
}

///|
fn KitGallery::display(
  self : KitGallery,
  cx : @ui.Context[KitGallery],
) -> @ui.Div {
  let theme = @kit.Theme::global()
  let c = theme.colors
  let avatar = (letter : String, color : String) => {
    @kit.h_flex()
    .size(32.0)
    .justify_center()
    .rounded(theme.radius_full())
    .bg(@kit.parse_color(color).unwrap_or(c.muted))
    .text_color(@scene.rgb(0xFFFFFFU))
    .font_weight(600)
    .child(letter)
  }
  let badges = row(cx.app())
    .gap(20.0)
    .child(
      @kit.Badge::new()
      .count(5)
      .child(@kit.Button::new("bell").icon(Bell).ghost().a11y_label("通知")),
    )
    .child(@kit.Badge::new().count(120).child(avatar("李", "blue-500")))
    .child(@kit.Badge::new().dot().child(avatar("王", "violet-500")))
    .child(
      @kit.Badge::new()
      .icon(Check)
      .color(c.success)
      .child(avatar("张", "emerald-500")),
    )
  let tags = row(cx.app())
    .child(@kit.Tag::new().primary().child("主要"))
    .child(@kit.Tag::new().child("次要"))
    .child(@kit.Tag::new().danger().child("危险"))
    .child(@kit.Tag::new().success().outline().child("描边"))
    .child(@kit.Tag::new().color("blue").child("蓝色"))
    .child(@kit.Tag::new().color("amber").child("琥珀"))
    .child(@kit.Tag::new().color("rose").small().child("小号"))
    .child(@kit.Tag::new().primary().rounded_full().child("胶囊"))
    .child(
      @kit.Tag::new()
      .custom(c.accent, c.accent_foreground, c.ring)
      .child("自定义"),
    )
  let keys = row(cx.app())
    .child(@kit.Kbd::parse("cmd-shift-p"))
    .child(@kit.Kbd::parse("cmd-k").outline())
    .child(@kit.Kbd::parse("enter"))
    .child(@kit.Kbd::parse("alt-left"))
    .child(@kit.Kbd::label(tab_keys_label()))
  let progress = @kit.h_flex()
    .flex_row_dir(cx.app())
    .gap(12.0)
    .child(caption("进度"))
    .child(
      @kit.v_flex()
      .flex_1()
      .gap(10.0)
      .child(@kit.Progress::new("progress").value(self.progress))
      .child(@kit.Progress::new("loading").loading(true).small()),
    )
    .child(
      @kit.Button::new("less")
      .icon(Minus)
      .a11y_label("减少进度")
      .small()
      .on_click(
        cx.handler((this, _, cx) => {
          this.progress = (this.progress - 20.0).max(0.0)
          cx.notify()
        }),
      ),
    )
    .child(
      @kit.Button::new("more")
      .icon(Plus)
      .a11y_label("增加进度")
      .small()
      .on_click(
        cx.handler((this, _, cx) => {
          this.progress = (this.progress + 20.0).min(100.0)
          cx.notify()
        }),
      ),
    )
  let loading = @kit.h_flex()
    .flex_row_dir(cx.app())
    .gap(12.0)
    .child(caption("加载"))
    .child(@kit.Spinner::new())
    .child(@kit.Spinner::new().large().color(c.primary))
    .child(
      @kit.h_flex()
      .flex_row_dir(cx.app())
      .flex_1()
      .gap(10.0)
      .child(
        @kit.Skeleton::new().refine(d => {
          d.size(32.0).flex_none().rounded(theme.radius_full())
        }),
      )
      .child(
        @kit.v_flex()
        .flex_1()
        .gap(6.0)
        .child(@kit.Skeleton::new().refine(d => d.h(10.0).rounded(4.0)))
        .child(
          @kit.Skeleton::new()
          .secondary(true)
          .refine(d => d.h(10.0).w_relative(0.6).rounded(4.0)),
        ),
      ),
    )
  section(
    "展示", "角标、标签、快捷键、分隔线、进度条、骨架屏",
  )
  .child(line(cx.app(), "角标", badges))
  .child(line(cx.app(), "标签", tags))
  .child(line(cx.app(), "快捷键", keys))
  .child(
    line(
      cx.app(),
      "文字",
      row(cx.app())
      .child(@kit.Label::new("项目名称").secondary("副文字"))
      .child(@kit.Separator::vertical().refine(d => d.h(16.0)))
      .child(@kit.Label::new("Hello World").highlights("o w"))
      .child(@kit.Separator::vertical().refine(d => d.h(16.0)))
      .child(@kit.Label::new("hunter2").masked(true)),
    ),
  )
  .child(@kit.Separator::horizontal().label("分隔线"))
  .child(progress)
  .child(@kit.Separator::horizontal().dashed())
  .child(loading)
}

///|
fn KitGallery::alerts(
  self : KitGallery,
  cx : @ui.Context[KitGallery],
) -> @ui.Div {
  let card = section("提示条", "四种语气，可带标题和关闭按钮")
    .child(
      @kit.Alert::info("info", "新版本已经可以下载。").title(
        "有更新",
      ),
    )
    .child(@kit.Alert::success("success", "设置已保存。").small())
    .child(
      @kit.Alert::warning(
        "warning", "磁盘空间不足 10%，部分功能可能变慢。",
      ).title("注意"),
    )
  if self.alert_visible {
    card.child(
      @kit.Alert::error("error", "连接失败：请检查网络后重试。")
      .title("出错了")
      .on_close(
        cx.listener((this, _, _, cx) => {
          this.alert_visible = false
          cx.notify()
        }),
      ),
    )
    |> ignore
  }
  card
}

///|
fn KitGallery::tab_bars(
  self : KitGallery,
  cx : @ui.Context[KitGallery],
) -> @ui.Div {
  let entity = cx.entity()
  let variants : Array[@kit.TabVariant] = [
    Tab,
    Outline,
    Pill,
    Segmented,
    Underline,
  ]
  let card = section(
    "标签栏", "Tab、Outline、Pill、Segmented、Underline 五种样式",
  )
  for v, variant in variants {
    card.child(
      @kit.TabBar::new("tabs-\{v}")
      .with_variant(variant)
      .children([
        @kit.Tab::new("概览").icon(Eye),
        @kit.Tab::new("文件"),
        @kit.Tab::new("设置"),
        @kit.Tab::new("归档").disabled(true),
      ])
      .selected_index(self.tabs[v])
      .on_click((index, _, app) => {
        entity.update(app, (this, cx) => {
          this.tabs[v] = index
          cx.notify()
        })
      }),
    )
    |> ignore
  }
  card
}

///|
fn KitGallery::disclosure(
  self : KitGallery,
  cx : @ui.Context[KitGallery],
) -> @ui.Div {
  let entity = cx.entity()
  let muted = @kit.Theme::global().colors.muted_foreground
  let popover = @kit.Popover::new("popover")
    .trigger(
      @kit.Button::new("popover-trigger")
      .label("打开弹出框")
      .dropdown_caret(true),
    )
    .content((_, _) => {
      @kit.v_flex()
      .w(240.0)
      .gap(8.0)
      .child(@ui.div().font_weight(600).child("弹出框"))
      .child(
        @ui.div()
        .text_color(muted)
        .child("画在所有元素上面，点外面或再点按钮关闭。"),
      )
      .child(
        @kit.h_flex()
        .flex_row_dir(cx.app())
        .gap(8.0)
        .child(@kit.Button::new("pop-ok").label("好的").primary().small())
        .child(@kit.Button::new("pop-later").label("稍后").small()),
      )
      .into_any()
    })
  // 单选：展开一项时别的项合上；标题带图标，鼠标放上去标题行变色
  let accordion = @kit.Accordion::new("faq")
    .item(item => {
      item
      .icon(Info)
      .title("组件库从哪里来？")
      .open(self.open.contains(0))
      .hover(style => style.text_color(@kit.Theme::global().colors.primary))
      .child(
        "移植自 gpui-kit（longbridge），外观和配色和它一致。",
      )
    })
    .item(item => {
      item
      .icon(Eye)
      .title("支持深色主题吗？")
      .open(self.open.contains(1))
      .hover(style => style.text_color(@kit.Theme::global().colors.primary))
      .child(
        "支持。右上角的开关切换浅色、深色，也可以跟随系统外观。",
      )
    })
    .item(item => {
      item
      .icon(Command)
      .title("能用键盘操作吗？")
      .open(self.open.contains(2))
      .hover(style => style.text_color(@kit.Theme::global().colors.primary))
      .child("Tab 切换焦点，回车、空格、方向键操作控件。")
    })
    .on_toggle_click((indices, _, app) => {
      entity.update(app, (this, cx) => {
        this.open = indices
        cx.notify()
      })
    })
  // 多选、小号、没有边框；第三项禁用
  let multi = @kit.Accordion::new("faq-multi")
    .multiple(true)
    .bordered(false)
    .small()
    .item(item => {
      item
      .title("可以同时展开")
      .open(self.open_multi.contains(0))
      .child("多选模式下点一项不会合上别的项。")
    })
    .item(item => {
      item
      .title("没有边框")
      .open(self.open_multi.contains(1))
      .child("各项之间只剩分隔线。")
    })
    .item(item => {
      item
      .title("禁用的项")
      .disabled(true)
      .open(self.open_multi.contains(2))
      .child("禁用的项点不动，也没有箭头。")
    })
    .on_toggle_click((indices, _, app) => {
      entity.update(app, (this, cx) => {
        this.open_multi = indices
        cx.notify()
      })
    })
  section("折叠面板和弹出框", "展开按主题的弹簧过渡")
  .child(row(cx.app()).child(popover))
  .child(accordion)
  .child(multi)
}

///|
pub impl @ui.Render for KitGallery with fn render(self, window, cx) {
  let theme = @kit.Theme::global()
  let c = theme.colors
  window.set_background(c.background)
  let entity = cx.entity()
  if self.reveal_tab {
    // 标签条的位置要画过一帧才知道：没画过就下一帧再滚
    if self.tab_scroll.item_count() > self.page {
      self.tab_scroll.scroll_to_item(self.page)
      self.reveal_tab = false
    } else {
      window.refresh()
    }
  }
  // 页签放不下时标签条横向滚动，末尾的菜单按钮列出全部页面
  let pages = @kit.TabBar::new("gallery-pages")
    .underline()
    .small()
    .w_full()
    .menu(true)
    .track_scroll(self.tab_scroll)
    .children(page_titles.map(title => @kit.Tab::new(title)))
    .selected_index(self.page)
    .on_click((index, _, app) => {
      entity.update(app, (this, cx) => this.set_page(index, cx))
    })
  // 顶栏一直占着位置，字号再大也给下面的演示留出大半屏
  let header = @kit.v_flex()
    .max_text_scale(chrome_text_cap)
    .gap(8.0)
    .px(20.0)
    .pt(12.0)
    .border_b(1.0)
    .border_color(c.border)
    .child(
      @kit.h_flex()
      .flex_row_dir(cx.app())
      .justify_between()
      .gap(16.0)
      .child(
        @kit.v_flex()
        .flex_1()
        .min_w(0.0)
        .child(
          @ui.div()
          .text_size(@kit.rem(1.25))
          .font_weight(700)
          .child("Moonbow 组件库"),
        )
        .child(
          @ui.div()
          .text_color(c.muted_foreground)
          .child("移植自 gpui-kit 的主题和组件"),
        ),
      )
      .child(
        @kit.Switch::new("dark")
        .label("深色主题")
        .label_side(Left)
        .checked(theme.is_dark())
        .on_click((dark, _, app) => {
          @kit.Theme::change(if dark { Dark } else { Light }, app)
        }),
      ),
    )
    .child(pages)
  let content : @ui.AnyElement = match self.page {
    1 => @ui.view(self.tabs_page)
    2 => @ui.view(self.overlay_page)
    3 => @ui.div().p(16.0).child(@ui.view(self.dialog_page)).into_any()
    4 => @ui.view(self.menu_page)
    5 => @ui.view(self.select_page)
    6 => @ui.view(self.combobox_page)
    7 => @ui.div().p(16.0).child(@ui.view(self.table_page)).into_any()
    8 => @ui.view(self.navigation_page)
    9 => @ui.view(self.data_page)
    10 => @ui.view(self.inputs_page)
    11 => @ui.view(self.carousel_page)
    12 => @ui.view(self.charts_page)
    13 => @ui.view(self.settings_page)
    14 => @ui.view(self.notifications_page)
    // 停靠面板铺满自己的根元素，要给定高度
    15 =>
      @ui.div().h(dock_demo_height).child(@ui.view(self.dock_page)).into_any()
    16 => @ui.view(self.scroll_page)
    17 => @ui.view(self.io_page)
    18 => @ui.view(self.windows_page)
    19 => @ui.view(self.websocket_page)
    LIFECYCLE_PAGE => @ui.view(self.lifecycle_page)
    21 => @ui.view(self.worker_page)
    _ => {
      let left = flow_block(@kit.v_flex(), 400.0)
        .gap(16.0)
        .child(self.buttons(cx))
        .child(self.form(cx))
        .child(self.tab_bars(cx))
      let right = flow_block(@kit.v_flex(), 400.0)
        .gap(16.0)
        .child(self.display(cx))
        .child(self.alerts(cx))
        .child(self.disclosure(cx))
      flow().flex_row_dir(cx.app()).p(16.0).child(left).child(right).into_any()
    }
  }
  let body = @ui.div().flex_1().min_h(0.0)
  if self.page is (13 | 14 | 16) {
    // 设置页、通知、手机滚动自己滚动，填满剩下的高度：放进整页滚动里侧栏会跟着滚走，贴着
    // 底边的通知会落在可见区外
    body.child(content) |> ignore
  } else {
    // 演示页的根元素多用 `size_full`：放进高度随内容的容器里，按内容算高
    body.overflow_y_scroll(self.scroll).child(@ui.div().w_full().child(content))
    |> ignore
  }
  @kit.v_flex()
  .size_full()
  .bg(c.background)
  .text_color(c.foreground)
  .text_size(@kit.rem(0.875))
  .line_height(@kit.rem(1.25))
  .child(header)
  .child(body)
  .into_any()
}
