///|
/// 演示画面的逻辑尺寸（逻辑像素）。
pub let width : Float = 960.0

///|
pub let height : Float = 640.0

///|
/// 在窗口里打开演示画面，跟随系统的浅色、深色外观。
pub fn mount_showcase(window : @ui.Window, app : @ui.App) -> Unit {
  @kit.setup(app)
  @kit.Theme::follow_system(window) |> ignore
  window.set_root(app.new_entity(Showcase::new))
}

///|
/// 演示视图：侧栏 + 标题栏 + 统计卡片 + 可滚动的活动列表 + 文字卡片。
///
/// 侧栏、统计卡片、活动列表和文字卡片各是一个缓存视图（`cached_view`）：标题
/// 旁的呼吸点让根视图每帧重画，这几块沿用上一帧的绘制结果。
struct Showcase {
  sidebar : @ui.Entity[Sidebar]
  stats : @ui.Entity[Stats]
  activity : @ui.Entity[Activity]
  notes : @ui.Entity[Notes]
}

///|
pub fn Showcase::new(cx : @ui.Context[Showcase]) -> Showcase {
  let scroll = @ui.ScrollHandle::new()
  // 先滚下去一点，演示滚动后的裁剪
  scroll.scroll_to(36.0)
  {
    sidebar: cx.new_entity(_ => Sidebar::{ selected: 1, }),
    stats: cx.new_entity(_ => Stats::{ }),
    activity: cx.new_entity(_ => Activity::{ scroll, }),
    notes: cx.new_entity(_ => Notes::{ }),
  }
}

///|
/// 统计卡片那一行的高度：缓存视图的尺寸不能靠内容撑出来。
let stats_height : Float = 117.0

///|
pub impl @ui.Render for Showcase with fn render(self, window, _cx) {
  let colors = @kit.Theme::global().colors
  window.set_background(colors.sidebar)
  @ui.div()
  .size_full()
  .flex_row()
  .bg(colors.sidebar)
  .text_color(colors.foreground)
  .child(@ui.cached_view(self.sidebar, @ui.div().w(200.0).flex_none().style()))
  .child(
    @ui.div()
    .flex_1()
    // flex 子项的最小宽度默认是内容宽度：不清零的话窗口变窄时这一列不跟着变窄
    .min_w(0.0)
    .flex_col()
    .p(24.0)
    .gap(16.0)
    .child(header())
    .child(
      @ui.cached_view(self.stats, @ui.div().h(stats_height).flex_none().style()),
    )
    .child(
      @ui.div()
      .flex_1()
      // 最小高度同理：不清零的话会被列表撑出窗口
      .min_w(0.0)
      .min_h(0.0)
      .flex_row()
      .gap(16.0)
      .child(
        @ui.cached_view(self.activity, @ui.div().flex_1().min_w(0.0).style()),
      )
      .child(
        @ui.cached_view(self.notes, @ui.div().w(280.0).flex_none().style()),
      ),
    ),
  )
  .into_any()
}

///|
priv struct Sidebar {
  mut selected : Int32
}

///|
impl @ui.Render for Sidebar with fn render(self, _window, cx) {
  let theme = @kit.Theme::global()
  let colors = theme.colors
  let items = [
    ("概览 Overview", icon_overview),
    ("组件 Components", icon_components),
    ("布局 Layout", icon_layout),
    ("文字 Typography", icon_typography),
    ("设置 Settings", icon_settings),
  ]
  let nav = @kit.v_flex().gap(2.0).mt(16.0)
  for i, item in items {
    let (label, icon) = item
    let row = @kit.h_flex()
      .id("nav-\{i}")
      .items_center()
      .gap(10.0)
      .px(12.0)
      .py(8.0)
      .rounded(theme.radius)
      .cursor_pointer()
      .on_click(
        cx.listener((this, _, _, cx) => {
          this.selected = i
          cx.notify()
        }),
      )
      .child(@ui.svg(icon).size(16.0).flex_none())
      // 文字在 flex 行里不会自己变窄：包一层清零最小宽度的容器，放不下时折行
      .child(@ui.div().min_w(0.0).child(label))
    if i == self.selected {
      row
      .bg(colors.accent)
      .text_color(colors.accent_foreground)
      .font_weight(600)
      |> ignore
    } else {
      row
      .text_color(colors.muted_foreground)
      .hover(s => s.bg(colors.accent.opacity(0.5)))
      |> ignore
    }
    nav.child(row) |> ignore
  }
  @kit.v_flex()
  .size_full()
  .p(16.0)
  .bg(colors.background)
  .border_r(1.0)
  .border_color(colors.border)
  .child(@ui.div().text_size(18.0).font_weight(700).child("Moonbow"))
  .child(
    @ui.div()
    .text_size(12.0)
    .text_color(colors.muted_foreground)
    .child("MoonBit 上的 GPUI 风格 UI 框架"),
  )
  .child(nav)
  .into_any()
}

///|
priv struct Stats {}

///|
impl @ui.Render for Stats with fn render(_self, _window, _cx) {
  @ui.div()
  .size_full()
  .flex_row()
  .gap(16.0)
  .child(
    @ui.component(StatCard::{
      label: "活跃用户",
      value: "12,480",
      delta: "+8.2%",
      up: true,
      trend: [9.8, 10.4, 10.1, 11.2, 11.0, 11.9, 12.5],
    }),
  )
  .child(
    @ui.component(StatCard::{
      label: "渲染帧数 FPS",
      value: "120",
      delta: "持平",
      up: true,
      trend: [118.0, 120.0, 119.0, 120.0, 120.0, 117.0, 120.0],
    }),
  )
  .child(
    @ui.component(StatCard::{
      label: "崩溃率",
      value: "0.03%",
      delta: "-0.01%",
      up: false,
      trend: [0.06, 0.05, 0.05, 0.04, 0.045, 0.035, 0.03],
    }),
  )
  .into_any()
}

///|
priv struct Activity {
  scroll : @ui.ScrollHandle
}

///|
impl @ui.Render for Activity with fn render(self, _window, _cx) {
  activity_card(self.scroll).into_any()
}

///|
priv struct Notes {}

///|
impl @ui.Render for Notes with fn render(_self, _window, _cx) {
  notes_card().into_any()
}

///|
fn header() -> @ui.Div {
  @ui.div()
  .flex_row()
  .items_center()
  .justify_between()
  .child(
    @ui.div()
    .flex_row()
    .min_w(0.0)
    .items_center()
    .gap(12.0)
    .child(
      @ui.div()
      .min_w(0.0)
      .text_size(22.0)
      .font_weight(700)
      .child("组件演示 Components"),
    )
    .child(sync_badge()),
  )
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(8.0)
    .child(@kit.Button::new("export").label("导出").outline())
    .child(@kit.Button::new("create").label("新建项目").primary())
    .child(@ui.img(avatar).size(36.0).object_fit(Cover).rounded(18.0)),
  )
}

///|
/// 标题旁的“实时同步”标记：绿点按呼吸节奏明暗变化（循环动画 + 不透明度）。
fn sync_badge() -> @ui.Div {
  let success = @kit.Theme::global().colors.success
  @ui.div()
  .min_w(0.0)
  .flex_row()
  .items_center()
  .gap(6.0)
  .px(10.0)
  .py(4.0)
  .rounded(12.0)
  .bg(success.opacity(0.15))
  .text_size(12.0)
  .text_color(success)
  .child(
    @ui.div().size(8.0).rounded(4.0).bg(success)
    |> @ui.with_animation(
      "sync-pulse",
      @ui.Animation::new(1600.0)
      .repeat()
      .with_easing(@ui.pulsating_between(0.3, 1.0)),
      (dot, t) => dot.opacity(t),
    ),
  )
  .child(@ui.div().min_w(0.0).child("实时同步"))
}

///|
/// 标题栏的头像：程序生成的 160x160 渐变图（蓝紫底、偏上的暖色圆斑），像素
/// 直接交给 `ImageSource::Rgba`，不用往仓库里放图片文件。
let avatar : @ui.ImageSource = {
  let size = 160
  let pixels = Bytes::makei(size * size * 4, i => {
    let x = (i / 4 % size).to_double() / size.to_double()
    let y = (i / 4 / size).to_double() / size.to_double()
    let dx = x - 0.5
    let dy = y - 0.38
    let glow = (1.0 - (dx * dx + dy * dy).sqrt() * 3.2).clamp(min=0.0, max=1.0)
    let channel = match i % 4 {
      0 => 60.0 + 120.0 * y + 150.0 * glow
      1 => 70.0 + 40.0 * x + 120.0 * glow
      2 => 230.0 - 60.0 * y - 40.0 * glow
      _ => 255.0
    }
    channel.clamp(min=0.0, max=255.0).to_int().to_byte()
  })
  Rgba(key="showcase/avatar", width=size, height=size, pixels~)
}

///|
/// 圆角卡片。
fn card() -> @ui.Div {
  let colors = @kit.Theme::global().colors
  @ui.div()
  .bg(colors.background)
  .rounded(12.0)
  .border(1.0)
  .border_color(colors.border)
  .shadow_sm()
  .p(16.0)
}

///|
/// 统计卡片组件。`trend` 是最近几天的数值，画成数值右边的折线。
priv struct StatCard {
  label : String
  value : String
  delta : String
  up : Bool
  trend : Array[Float]
}

///|
impl @ui.RenderOnce for StatCard with fn render(self, _window, _app) {
  let colors = @kit.Theme::global().colors
  let accent = if self.up { colors.success } else { colors.danger }
  card()
  // 卡片在横排里：不清零最小宽度的话，放不下时里面的文字不折行，伸到卡片外
  .flex_1()
  .min_w(0.0)
  .flex_col()
  .gap(6.0)
  .child(
    @ui.div()
    .text_size(13.0)
    .text_color(colors.muted_foreground)
    .child(self.label),
  )
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .justify_between()
    .child(
      @ui.div().min_w(0.0).text_size(26.0).font_weight(700).child(self.value),
    )
    .child(sparkline(self.trend, accent)),
  )
  .child(
    @ui.div()
    .text_size(12.0)
    .text_color(accent)
    .child(self.delta + " 较上周"),
  )
  .into_any()
}

///|
/// 折线：把 `values` 按最小值到最大值铺满 72x28 的画布，2 px 描边。
fn sparkline(values : Array[Float], color : @scene.Rgba) -> @ui.Canvas {
  @ui.canvas((bounds, window) => {
    guard values.length() >= 2 else { return }
    let mut low = values[0]
    let mut high = values[0]
    for v in values {
      low = low.min(v)
      high = high.max(v)
    }
    let range = if high > low { high - low } else { 1.0 }
    // 留出描边宽度的一半，线不会被画布边缘切掉
    let inset : Float = 2.0
    let step = (bounds.width - 2.0 * inset) /
      Float::from_int(values.length() - 1)
    let height = bounds.height - 2.0 * inset
    let path = @vector.Path::new()
    for i, v in values {
      let x = inset + step * Float::from_int(i)
      let y = inset + height * (1.0 - (v - low) / range)
      if i == 0 {
        path.move_to(x, y) |> ignore
      } else {
        path.line_to(x, y) |> ignore
      }
    }
    window.paint_path(
      path,
      bounds.x,
      bounds.y,
      color,
      style=@vector.PathStyle::stroke(2.0),
    )
  })
  .w(72.0)
  .h(28.0)
}

///|
/// 活动列表的条数：虚拟列表只构建滚到可见范围里的几行。
let activity_count : Int32 = 200

///|
/// 活动列表的作者：头像底色、头像上的字和名字，按行号轮流用。
let activity_authors : Array[(UInt32, String, String)] = [
  (0x2563EBU, "林", "林晓"),
  (0x16A34AU, "陈", "陈一"),
  (0xF59E0BU, "王", "王悦"),
  (0xDB2777U, "张", "张弛"),
  (0x7C3AEDU, "李", "李想"),
]

///|
fn activity_card(scroll : @ui.ScrollHandle) -> @ui.Div {
  let colors = @kit.Theme::global().colors
  card()
  .size_full()
  .flex_col()
  .child(
    @ui.div()
    .flex_row()
    .min_w(0.0)
    .items_center()
    .justify_between()
    .mb(4.0)
    .child(
      @ui.div()
      .min_w(0.0)
      .text_size(16.0)
      .font_weight(700)
      .child("最近活动"),
    )
    .child(
      @ui.div()
      .min_w(0.0)
      .text_size(12.0)
      .text_color(colors.muted_foreground)
      .child("共 \{activity_count} 条"),
    ),
  )
  .child(
    @ui.div().flex_1()
    |> @ui.uniform_list(scroll, activity_count, 58.0, (start, end) => {
      Array::makei(end - start, i => activity_row(start + i))
    }),
  )
}

///|
/// 活动列表的第 `i` 行。
fn activity_row(i : Int32) -> @ui.Div {
  let colors = @kit.Theme::global().colors
  let (avatar, initial, name) = activity_authors[i % activity_authors.length()]
  @ui.div()
  .h_full()
  .flex_row()
  .items_center()
  .gap(12.0)
  .border_b(1.0)
  .border_color(colors.border)
  .child(
    @ui.div()
    .size(32.0)
    .flex_none()
    .rounded(16.0)
    .bg(@scene.rgb(avatar))
    .flex_row()
    .items_center()
    .justify_center()
    .text_color(@scene.rgb(0xFFFFFFU))
    .text_size(13.0)
    .font_weight(700)
    .child(initial),
  )
  .child(
    @ui.div()
    .flex_1()
    .min_w(0.0)
    .flex_col()
    .child(
      @ui.div()
      .font_weight(600)
      .child("\{name} 提交了第 \{i + 1} 个变更"),
    )
    .child(
      @ui.div()
      .text_size(12.0)
      .text_color(colors.muted_foreground)
      .child("feat: 元素树、flex 布局与滚动 · \{i + 2} 分钟前"),
    ),
  )
}

///|
fn notes_card() -> @ui.Div {
  let colors = @kit.Theme::global().colors
  card()
  .size_full()
  .flex_col()
  .gap(12.0)
  .child(@ui.div().text_size(16.0).font_weight(700).child("说明 Notes"))
  .child(
    @ui.div()
    .line_height(22.0)
    .child(
      "整个画面是一棵元素树：div 负责 flex 布局、背景、边框、圆角和阴影，文字元素按容器宽度自动换行。Layout is computed by chicle, then every element paints itself into the scene.",
    ),
  )
  .child(
    @ui.div()
    .h(56.0)
    .p(10.0)
    .rounded(8.0)
    .bg(colors.warning.opacity(0.15))
    .border(1.0)
    .border_color(colors.warning)
    .overflow_hidden()
    .text_size(13.0)
    .child(
      "overflow_hidden：这段文字超出了容器高度，超出部分被裁剪掉，不会画到容器外面去。",
    ),
  )
  .child(
    @ui.div()
    .flex_col()
    .gap(6.0)
    .text_size(13.0)
    .line_height(20.0)
    .child(
      "混排方向：中文里嵌一段希伯来文 שלום עולם，这一段从右往左读。",
    )
    .child(
      "مرحبا بالعالم، هذا نص عربي يُكتب من اليمين إلى اليسار ويلتف حسب العرض.",
    ),
  )
  .child(
    @ui.div()
    .flex_row()
    .flex_wrap()
    .items_start()
    .gap(12.0)
    .text_size(13.0)
    .child(@ui.div().underline().child("下划线 underline"))
    .child(@ui.div().line_through().child("删除线 strike"))
    .child(
      // 波浪线画在文字下方，宽度随文字（纵向容器把画布拉到文字宽度）
      @ui.div()
      .flex_col()
      .child("拼写检查 speling")
      .child(
        @ui.canvas((bounds, window) => {
          window.paint_underline(
            bounds.x,
            bounds.y,
            bounds.width,
            colors.danger,
            wavy=true,
          )
        }).h(4.0),
      ),
    ),
  )
}
