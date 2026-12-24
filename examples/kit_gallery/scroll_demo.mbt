// 手机滚动能力的演示：收件箱（下拉刷新、吸顶日期、侧滑操作）、通讯录（等高列表的吸顶
// 字母）、主页（可折叠标题栏加标签页，每页各自保留位置）、相册（一万格的虚拟网格）。
// 上面三个开关用来对照回弹、减少动态效果和从右往左布局。

///|
let scroll_demo_titles : Array[String] = [
  "收件箱", "通讯录", "主页", "相册",
]

///|
/// 一封信；`day` 是分组：0 今天、1 昨天、2 更早。
struct DemoMail {
  id : Int32
  day : Int32
  from : String
  title : String
  mut flagged : Bool
}

///|
/// 收件箱列表的一项。
priv enum MailRow {
  Day(Int32)
  Mail(DemoMail)
}

///|
let mail_days : Array[String] = ["今天", "昨天", "更早"]

///|
let mail_people : Array[String] = [
  "林小满", "周屿", "陈知行", "许安然", "顾北辰", "宋清和",
]

///|
let mail_titles : Array[String] = [
  "周五的评审改到下午三点", "合同第二版，请确认付款条款",
  "上周的数据报表", "新员工入职安排", "机房维护通知", "关于下季度预算的几点想法",
]

///|
fn demo_mail(id : Int32, day : Int32) -> DemoMail {
  {
    id,
    day,
    from: mail_people[id % mail_people.length()],
    title: mail_titles[id * 7 % mail_titles.length()],
    flagged: id % 9 == 4,
  }
}

///|
pub struct ScrollDemo {
  mut page : Int32
  mut bounce : Bool
  /// 演示切换条的滚动，字号很大时放不下四个标签
  tabs : @kit.TabScroll
  // 收件箱
  mails : Array[DemoMail]
  mut next_mail : Int32
  mail_list : @ui.ListState
  mail_refresh : @kit.PullRefreshState
  swipes : @kit.SwipeActionsState
  // 通讯录
  contacts : @ui.ScrollHandle
  contact_refresh : @kit.PullRefreshState
  // 主页
  nested : @kit.NestedScrollState
  home_refresh : @kit.PullRefreshState
  mut home_tab : Int32
  posts : @ui.ListState
  likes : @ui.ScrollHandle
  photos : @ui.GridState
  // 相册
  album : @ui.GridState
  album_refresh : @kit.PullRefreshState
}

///|
pub fn ScrollDemo::new(_cx : @ui.Context[ScrollDemo]) -> ScrollDemo {
  let mails = Array::makei(40, i => {
    demo_mail(i, if i < 6 { 0 } else if i < 16 { 1 } else { 2 })
  })
  {
    page: 0,
    bounce: true,
    tabs: @kit.TabScroll::new(),
    mails,
    next_mail: 40,
    mail_list: @ui.ListState::new(mails.length() + mail_days.length()),
    mail_refresh: @kit.PullRefreshState::new(),
    swipes: @kit.SwipeActionsState::new(),
    contacts: @ui.ScrollHandle::new(),
    contact_refresh: @kit.PullRefreshState::new(),
    nested: @kit.NestedScrollState::new(),
    home_refresh: @kit.PullRefreshState::new(),
    home_tab: 0,
    posts: @ui.ListState::new(60),
    likes: @ui.ScrollHandle::new(),
    photos: @ui.GridState::new(),
    album: @ui.GridState::new(),
    album_refresh: @kit.PullRefreshState::new(),
  }
}

///|
/// 切到第 `page` 个演示（从 0 起）。
pub fn ScrollDemo::set_page(
  self : ScrollDemo,
  page : Int32,
  cx : @ui.Context[ScrollDemo],
) -> Unit {
  self.page = page.clamp(min=0, max=scroll_demo_titles.length() - 1)
  cx.notify()
}

///|
/// 收件箱拍平成一列：每组一个日期，没有信的组不显示。
fn ScrollDemo::mail_rows(self : ScrollDemo) -> Array[MailRow] {
  let rows = []
  let mut day = -1
  for mail in self.mails {
    if mail.day != day {
      day = mail.day
      rows.push(Day(day))
    }
    rows.push(Mail(mail))
  }
  rows
}

///|
/// 去掉一封信，那一天空了时连日期一起去掉。列表按同样的位置增删，看着的内容不跳。
fn ScrollDemo::remove_mail(
  self : ScrollDemo,
  id : Int32,
  cx : @ui.Context[ScrollDemo],
) -> Unit {
  let before = self.mail_rows()
  self.mails.retain(m => m.id != id)
  let after = self.mail_rows()
  for row, item in before {
    if item is Mail(mail) && mail.id == id {
      // 只去掉了这一封，或者连同上面的日期
      let removed = before.length() - after.length()
      self.mail_list.splice(row + 1 - removed, removed, 0)
      break
    }
  }
  cx.notify()
}

///|
/// 假装去服务器取了一次：1.2 秒后收起指示器。收件箱多两封新的。
fn ScrollDemo::reload(
  self : ScrollDemo,
  refresh : @kit.PullRefreshState,
  inbox : Bool,
  cx : @ui.Context[ScrollDemo],
) -> Unit {
  ignore(self)
  cx.after(1200.0, (this, cx) => {
    if inbox {
      let rows = this.mail_rows().length()
      for _ in 0..<2 {
        this.mails.insert(0, demo_mail(this.next_mail, 0))
        this.next_mail += 1
      }
      this.mail_list.splice(0, 0, this.mail_rows().length() - rows)
    }
    refresh.finish(cx.app())
    cx.notify()
  })
  |> ignore
}

///|
/// 给滚动内容套上回弹和下拉刷新。
fn[T : @ui.ScrollTarget] ScrollDemo::refreshable(
  self : ScrollDemo,
  id : String,
  refresh : @kit.PullRefreshState,
  target : T,
  content : @ui.AnyElement,
  cx : @ui.Context[ScrollDemo],
) -> @kit.PullRefresh {
  let bounce = @kit.ScrollBounce::new(id, target, content)
    .enabled(self.bounce)
    .motion(
      if @host.MACOS {
        @kit.ScrollBounceMotion::new()
      } else {
        @kit.ScrollBounceMotion::touch()
      },
    )
  let entity = cx.entity()
  @kit.PullRefresh::new(refresh, target, bounce.into_any()).on_refresh((_, app) => {
    entity.update(app, (this, cx) => this.reload(refresh, id == "inbox", cx))
  })
}

///|
/// 占满剩余高度的滚动区域。
fn sd_fill() -> @ui.Div {
  @ui.div().flex_1().min_h(0.0).w_full()
}

///|
/// 吸顶的标题：不透明，盖住下面滚过去的行。高度由文字撑开，至少 32。
fn sd_header(title : String, app : @ui.App) -> @ui.Div {
  let c = @kit.Theme::global().colors
  @ui.div()
  .w_full()
  .min_h(32.0)
  .py(6.0)
  .flex_row_dir(app)
  .items_center()
  .px(16.0)
  .bg(c.secondary)
  .text_color(c.secondary_foreground)
  .text_size(@kit.rem(0.8125))
  .font_weight(600)
  .child(title)
}

///|
/// 一行：标题、说明，右边可以有标记。高度由文字撑开，字号大时折行，至少 `min_height`。
fn sd_row(
  title : String,
  detail : String,
  app : @ui.App,
  min_height : Float,
) -> @ui.Div {
  let c = @kit.Theme::global().colors
  @ui.div()
  .w_full()
  .min_h(min_height)
  .py(10.0)
  .flex_row_dir(app)
  .items_center()
  .gap(12.0)
  .px(16.0)
  .bg(c.background)
  .border_b(1.0)
  .border_color(c.border)
  .child(
    @kit.v_flex()
    .flex_1()
    .min_w(0.0)
    .gap(2.0)
    .child(@ui.div().font_weight(600).text_start(app).child(title))
    .child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(c.muted_foreground)
      .text_start(app)
      .child(detail),
    ),
  )
}

///|
fn ScrollDemo::inbox(
  self : ScrollDemo,
  cx : @ui.Context[ScrollDemo],
) -> @ui.AnyElement {
  let app = cx.app()
  let c = @kit.Theme::global().colors
  let entity = cx.entity()
  let rows = self.mail_rows()
  let headers = []
  for i, row in rows {
    if row is Day(_) {
      headers.push(i)
    }
  }
  // 操作按信的编号找，动画期间收到新信也不会弄错
  let on_mail = (
    id : String,
    app : @ui.App,
    f : (ScrollDemo, Int32, @ui.Context[ScrollDemo]) -> Unit,
  ) => {
    let id = @string.parse_int(id) catch { _ => return }
    entity.update(app, (this, cx) => f(this, id, cx))
  }
  let toggle = (this : ScrollDemo, id : Int32, cx : @ui.Context[ScrollDemo]) => {
    for mail in this.mails {
      if mail.id == id {
        mail.flagged = !mail.flagged
      }
    }
    cx.notify()
  }
  let list = @ui.list(
    self.mail_list,
    sd_fill().style(),
    i => {
      match rows[i] {
        Day(day) => sd_header(mail_days[day], app).into_any()
        Mail(mail) => {
          let row = sd_row(mail.from, mail.title, app, 64.0)
          if mail.flagged {
            row.child(
              @icons.icon(Pin).size(16.0).text_color(c.warning).alt("已标记"),
            )
            |> ignore
          }
          @kit.SwipeActions::new(self.swipes, "\{mail.id}", row)
          .trailing([
            @kit.SwipeAction::new("delete", "删除", (id, _, app) => {
              on_mail(id, app, (this, id, cx) => this.remove_mail(id, cx))
            })
            .icon(Trash)
            .dismisses(),
            @kit.SwipeAction::new(
              "flag",
              if mail.flagged {
                "取消标记"
              } else {
                "标记"
              },
              (id, _, app) => on_mail(id, app, toggle),
            )
            .icon(Pin)
            .color(@scene.rgb(0xD97706U)),
          ])
          .leading([
            @kit.SwipeAction::new("archive", "归档", (id, _, app) => {
              on_mail(id, app, (this, id, cx) => this.remove_mail(id, cx))
            })
            .icon(Archive)
            .color(@scene.rgb(0x2563EBU))
            .dismisses(),
          ])
          .into_any()
        }
      }
    },
    sticky_headers=headers,
  )
  self
  .refreshable("inbox", self.mail_refresh, self.mail_list, list, cx)
  .into_any()
}

///|
/// 通讯录：每个字母一个标题加 12 个人，行都一样高。
let contacts_per_letter : Int32 = 12

///|
fn ScrollDemo::contact_book(
  self : ScrollDemo,
  window : @ui.Window,
  cx : @ui.Context[ScrollDemo],
) -> @ui.AnyElement {
  let app = cx.app()
  let c = @kit.Theme::global().colors
  let group = contacts_per_letter + 1
  // 等高的行按文字放大后的高度算，标题也占这么高；放不下的名字省略
  let row_height = @kit.fit_text_height(window, 44.0, 20.0)
  let list = @ui.uniform_list(
    sd_fill(),
    self.contacts,
    26 * group,
    row_height,
    (start, end) => {
      Array::makei(end - start, k => {
        let i = start + k
        let letter = "\{(65 + i / group).unsafe_to_char()}"
        if i % group == 0 {
          sd_header(letter, app).h(row_height)
        } else {
          @ui.div()
          .w_full()
          .h(row_height)
          .flex_row_dir(app)
          .items_center()
          .gap(12.0)
          .px(16.0)
          .bg(c.background)
          .border_b(1.0)
          .border_color(c.border)
          .child(
            @ui.div()
            .flex_1()
            .min_w(0.0)
            .truncate()
            .text_start(app)
            .child("\{letter} 组的第 \{i % group} 位"),
          )
          .child(
            @ui.div()
            .flex_none()
            .text_size(@kit.rem(0.8125))
            .text_color(c.muted_foreground)
            .child("\{8000 + i}"),
          )
        }
      })
    },
    sticky_headers=Array::makei(26, i => i * group),
  )
  self
  .refreshable("contacts", self.contact_refresh, self.contacts, list, cx)
  .into_any()
}

///|
/// 两个颜色之间按 `t` 取。
fn sd_mix(a : @scene.Rgba, b : @scene.Rgba, t : Float) -> @scene.Rgba {
  @ui.interpolate(a, b, t)
}

///|
/// 主页标题栏里的文字最多放大几倍：再大，收起后的标题栏就占掉小半个屏幕了。
let home_text_cap : Float = 2.0

///|
/// 主页的标题栏：标准字号下展开 200、收起 56。头像和名字随进度变小、移到一行里。
/// `scale` 是文字倍数，头部的高度已经按它加高。
fn home_header(progress : Float, scale : Float, app : @ui.App) -> @ui.Div {
  let c = @kit.Theme::global().colors
  let avatar = 72.0F - 40.0F * progress
  let names = @kit.v_flex()
    .flex_1()
    .min_w(0.0)
    .child(
      @ui.div()
      .a11y_heading(1)
      .font_weight(700)
      .text_size(24.0 - 8.0 * progress)
      .line_height(32.0 - 8.0 * progress)
      .truncate()
      .text_start(app)
      .child("林小满"),
    )
  // 前半程淡出并让出高度，收起一半时已经没有了
  let hint = 1.0F - 2.0 * progress
  if hint > 0.0 {
    names.child(
      @ui.div()
      .h(24.0 * scale * hint)
      .line_height(24.0)
      .truncate()
      .opacity(hint)
      .text_color(c.muted_foreground)
      .text_start(app)
      .child("往上滚收起"),
    )
    |> ignore
  }
  @ui.div()
  .max_text_scale(home_text_cap)
  .size_full()
  .overflow_hidden()
  .flex_row_dir(app)
  .items_center()
  .gap(12.0)
  .px(16.0)
  .bg(sd_mix(c.secondary, c.background, progress))
  .border_b(1.0)
  .border_color(c.border)
  .child(
    @ui.div()
    .size(avatar)
    .flex_none()
    .rounded(avatar)
    .bg(c.primary)
    .text_color(c.primary_foreground)
    .flex_row()
    .items_center()
    .justify_center()
    .font_weight(700)
    .text_size(28.0 - 14.0 * progress)
    .line_height(32.0)
    .max_text_scale(1.0)
    .child("满"),
  )
  .child(names)
  .child(
    @ui.div()
    .flex_none()
    .max_text_scale(1.3)
    .text_size(@kit.rem(0.75))
    .text_color(c.muted_foreground)
    .child("收起 \{(progress * 100.0).round().to_int()}%"),
  )
}

///|
/// 第 `i` 格的底色。
fn sd_swatch(i : Int32) -> @scene.Rgba {
  let palette : Array[UInt32] = [
    0x2563EBU, 0x059669U, 0xD97706U, 0xDB2777U, 0x7C3AEDU, 0x0891B2U, 0x4D7C0FU,
  ]
  @scene.rgb(palette[i * 5 % palette.length()])
}

///|
/// 相册的一格，格子的大小按列宽定，里面的编号最多放大到 1.6 倍。
fn sd_photo(i : Int32) -> @ui.Div {
  @ui.div()
  .size_full()
  .rounded(8.0)
  .bg(sd_swatch(i))
  .max_text_scale(1.6)
  .text_color(@scene.rgb(0xFFFFFFU))
  .flex_row()
  .items_center()
  .justify_center()
  .child("\{i + 1}")
}

///|
fn ScrollDemo::home(
  self : ScrollDemo,
  window : @ui.Window,
  cx : @ui.Context[ScrollDemo],
) -> @ui.AnyElement {
  let app = cx.app()
  let entity = cx.entity()
  let page = match self.home_tab {
    0 =>
      @kit.NestedScroll::new(
        self.nested,
        self.posts,
        @ui.list(self.posts, sd_fill().style(), i => {
          sd_row(
            "动态 \{i + 1}",
            "这一页有 60 条，行高不一",
            app,
            64.0 + Float::from_int(i % 3) * 20.0,
          )
        }),
      )
    1 =>
      @kit.NestedScroll::new(
        self.nested,
        self.photos,
        @ui.uniform_grid(
          sd_fill().p(8.0),
          self.photos,
          200,
          MinWidth(100.0),
          Aspect(1.0),
          sd_photo,
          gap_x=8.0,
          gap_y=8.0,
        ),
      )
    // 不满一屏的内容：头部照样收得起
    _ =>
      @kit.NestedScroll::new(
        self.nested,
        self.likes,
        sd_fill()
        .overflow_y_scroll(self.likes)
        .child(sd_row("赞过 1", "只有两条，不满一屏", app, 64.0))
        .child(sd_row("赞过 2", "标题栏照样收得起来", app, 64.0))
        .into_any(),
      )
  }
  let bar = @ui.div()
    .w_full()
    .px(16.0)
    .bg(@kit.Theme::global().colors.background)
    .child(
      @kit.TabBar::new("home-tabs")
      .underline()
      .w_full()
      .children(["动态", "照片", "赞过"].map(t => @kit.Tab::new(t)))
      .selected_index(self.home_tab)
      .on_click((index, _, app) => {
        entity.update(app, (this, cx) => {
          this.home_tab = index
          cx.notify()
        })
      }),
    )
  let scale = window.text_scale().clamp(min=1.0, max=home_text_cap)
  let page = page
    .header(
      200.0 + 56.0 * (scale - 1.0),
      collapsed=56.0 + 24.0 * (scale - 1.0),
      progress => home_header(progress, scale, app),
    )
    .bar(bar)
  self
  .refreshable("home", self.home_refresh, self.nested, page.into_any(), cx)
  .into_any()
}

///|
fn ScrollDemo::album_grid(
  self : ScrollDemo,
  cx : @ui.Context[ScrollDemo],
) -> @ui.AnyElement {
  let entity = cx.entity()
  let jump = (label : String, index : Int32) => {
    @kit.Button::new("album-\{index}")
    .label(label)
    .small()
    .on_click((_, app) => {
      entity.update(app, (this, cx) => {
        this.album.scroll_to_item(index)
        cx.notify()
      })
    })
  }
  let grid = @ui.uniform_grid(
    sd_fill().p(12.0),
    self.album,
    10000,
    MinWidth(96.0),
    Aspect(1.0),
    sd_photo,
    gap_x=8.0,
    gap_y=8.0,
  )
  @kit.v_flex()
  .size_full()
  .child(
    @kit.h_flex()
    .flex_none()
    .flex_row_dir(cx.app())
    .flex_wrap()
    .gap(8.0)
    .px(12.0)
    .pt(12.0)
    .child(jump("第一张", 0))
    .child(jump("第 5000 张", 4999))
    .child(jump("最后一张", 9999)),
  )
  .child(self.refreshable("album", self.album_refresh, self.album, grid, cx))
  .into_any()
}

///|
/// 一个对照用的开关。
fn sd_switch(
  id : String,
  label : String,
  on : Bool,
  change : (Bool, @ui.App) -> Unit,
) -> @kit.Switch {
  @kit.Switch::new(id)
  .label(label)
  .small()
  .checked(on)
  .on_click((on, _, app) => change(on, app))
}

///|
pub impl @ui.Render for ScrollDemo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  let app = cx.app()
  let entity = cx.entity()
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let options = @kit.h_flex()
    .flex_row_dir(app)
    .flex_wrap()
    .gap(16.0)
    .child(
      sd_switch("scroll-bounce", "回弹", self.bounce, (on, app) => {
        entity.update(app, (this, cx) => {
          this.bounce = on
          cx.notify()
        })
      }),
    )
    .child(
      sd_switch("scroll-reduce", "减少动态效果", app.reduce_motion(), (
        on,
        app,
      ) => {
        app.set_reduce_motion(on)
        app.refresh_windows()
      }),
    )
    .child(
      sd_switch("scroll-rtl", "从右往左", rtl, (on, app) => {
        (if on { @ui.LayoutDirection::Rtl } else { Ltr }).set_global(app)
      }),
    )
  let tabs = @kit.TabBar::new("scroll-pages")
    .segmented()
    .w_full()
    .track_scroll(self.tabs)
    .children(scroll_demo_titles.map(title => @kit.Tab::new(title)))
    .selected_index(self.page)
    .on_click((index, _, app) => {
      entity.update(app, (this, cx) => this.set_page(index, cx))
    })
  let content = match self.page {
    1 => self.contact_book(window, cx)
    2 => self.home(window, cx)
    3 => self.album_grid(cx)
    _ => self.inbox(cx)
  }
  @kit.v_flex()
  .size_full()
  .bg(c.background)
  .text_color(c.foreground)
  .child(
    @kit.v_flex()
    .flex_none()
    .max_text_scale(chrome_text_cap)
    .gap(10.0)
    .p(12.0)
    .child(options)
    .child(tabs),
  )
  .child(
    @kit.v_flex()
    .flex_1()
    .min_h(0.0)
    .border_t(1.0)
    .border_color(c.border)
    .child(content),
  )
  .into_any()
}
