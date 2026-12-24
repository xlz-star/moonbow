// 生命周期、链接和状态恢复的演示。上机验收时看这一页：切到后台、来电时“经过的状态”多出几行；用
// 链接打开应用时“收到的链接”多一行；在后台被系统回收后再打开，页面、草稿、滚动位置都还在。

///|
/// 演示用的路由。
#derive(Eq, ToJson, FromJson)
enum BookRoute {
  Shelf
  Chapter(Int32)
}

///|
pub struct LifecycleDemo {
  states : Array[String]
  links : Array[String]
  /// 上一次改写地址栏的结果
  mut location : String
  mut visits : Int32
  nav : @kit.Navigation[BookRoute]
  stack : Array[BookRoute]
  draft : @ui.Entity[@ui.TextInput]
  list : @ui.ListState
}

///|
fn lifecycle_name(state : @ui.Lifecycle) -> String {
  match state {
    Active => "在前台"
    Inactive => "不能操作"
    Background => "在后台"
    Terminating => "即将结束"
  }
}

///|
/// 加一行，只留最近的几行。
fn remember(lines : Array[String], line : String) -> Unit {
  lines.push(line)
  if lines.length() > 6 {
    lines.remove(0) |> ignore
  }
}

///|
pub fn LifecycleDemo::new(cx : @ui.Context[LifecycleDemo]) -> LifecycleDemo {
  cx.observe_lifecycle((this, state, cx) => {
    remember(this.states, lifecycle_name(state))
    cx.notify()
  })
  |> ignore
  let nav = @kit.Navigation::new("gallery-books")
  let list = @ui.ListState::new(60)
  list.restorable("gallery/chapters", cx)
  {
    states: [lifecycle_name(cx.app().lifecycle())],
    links: [],
    location: "",
    visits: 0,
    nav,
    stack: nav.restorable(cx).unwrap_or([Shelf]),
    draft: cx.new_entity(cx => {
      let input = @ui.TextInput::new(
        cx,
        placeholder="写点什么，再让系统回收应用…",
        multiline=true,
        style_fn=() => @kit.input_style(),
      )
      input.set_a11y_label(Some("草稿"), cx)
      input.restorable("gallery/draft", cx)
      input
    }),
    list,
  }
}

///|
/// 收到一个链接。
fn LifecycleDemo::receive(
  self : LifecycleDemo,
  url : String,
  cx : @ui.Context[LifecycleDemo],
) -> Unit {
  remember(self.links, url)
  cx.notify()
}

///|
fn log_lines(lines : Array[String], empty : String) -> @ui.Div {
  let c = @kit.Theme::global().colors
  let shown = if lines.is_empty() { [empty] } else { lines }
  @kit.v_flex()
  .gap(4.0)
  .p(12.0)
  .rounded(8.0)
  .bg(c.muted)
  .text_size(@kit.rem(0.8125))
  .children(shown.map(line => @ui.div().w_full().child(line)))
}

///|
fn LifecycleDemo::links_card(
  self : LifecycleDemo,
  cx : @ui.Context[LifecycleDemo],
) -> @ui.Div {
  let write = (id : String, label : String, replace : Bool) => {
    @kit.Button::new(id)
    .label(label)
    .small()
    .outline()
    .on_click(
      cx.handler((this, _, cx) => {
        let target = "#/visit/\{this.visits + 1}"
        this.location = if cx.app().set_location(target, replace~) {
          this.visits += 1
          cx.app().location().unwrap_or("")
        } else {
          "这个平台没有地址栏"
        }
        cx.notify()
      }),
    )
  }
  section(
    "收到的链接", "启动应用的和运行中收到的都在这里；网页上是打开时的地址，以及前进、后退到的地址。",
  )
  .child(log_lines(self.links, "还没有收到链接"))
  .child(
    row(cx.app())
    .child(write("location-push", "写入地址栏", false))
    .child(write("location-replace", "替换当前地址", true)),
  )
  .child(
    @ui.div()
    .w_full()
    .text_size(@kit.rem(0.8125))
    .child(
      if self.location.is_empty() {
        "还没有改写过地址"
      } else {
        self.location
      },
    ),
  )
}

///|
fn LifecycleDemo::books(
  self : LifecycleDemo,
  window : @ui.Window,
  cx : @ui.Context[LifecycleDemo],
) -> @ui.Div {
  let page = (route : BookRoute) => {
    let (title, next) = match route {
      Shelf => ("书架", 1)
      Chapter(n) => ("第 \{n} 章", n + 1)
    }
    let buttons = row(cx.app()).child(
      @kit.Button::new("open-chapter")
      .label("打开第 \{next} 章")
      .small()
      .on_click(
        cx.handler((this, _, cx) => {
          this.stack.push(Chapter(next))
          cx.notify()
        }),
      ),
    )
    if route != Shelf {
      buttons.child(
        @kit.Button::new("close-chapter")
        .label("返回")
        .small()
        .outline()
        .on_click(
          cx.handler((this, _, cx) => {
            this.stack.pop() |> ignore
            cx.notify()
          }),
        ),
      )
      |> ignore
    }
    @kit.v_flex()
    .size_full()
    .p(12.0)
    .gap(12.0)
    .bg(@kit.Theme::global().colors.background)
    .child(@ui.div().font_weight(600).child(title))
    .child(buttons)
    .into_any()
  }
  @ui.div()
  .h(120.0)
  .child(
    self.nav.render(
      window,
      self.stack,
      page,
      (_, app) => {
        cx
        .entity()
        .update(app, (this, cx) => {
          cx.notify()
          this.stack.length() > 1 && this.stack.pop() is Some(_)
        })
      },
      interactive=false,
    ),
  )
}

///|
pub impl @ui.Render for LifecycleDemo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  let left = flow_block(@kit.v_flex(), 400.0)
    .gap(16.0)
    .child(
      section(
        "经过的状态", "最近的六次变化，最下面是现在的状态。",
      ).child(log_lines(self.states, "")),
    )
    .child(self.links_card(cx))
  let right = flow_block(@kit.v_flex(), 400.0)
    .gap(16.0)
    .child(
      section(
        "状态恢复", "应用在后台被系统回收后再打开，打开的章节、草稿的文字和光标、目录的位置都还在。桌面和网页没有这个机制。",
      )
      .child(self.books(window, cx))
      .child(@ui.view(self.draft))
      .child(
        @ui.div()
        .h(160.0)
        .flex_col()
        .border(1.0)
        .border_color(c.border)
        .rounded(8.0)
        .overflow_hidden()
        .child(
          @ui.list(self.list, @ui.div().flex_1().min_h(0.0).style(), i => {
            @ui.div().px(12.0).py(8.0).child("目录 \{i + 1}")
          }),
        ),
      ),
    )
  flow().p(16.0).child(left).child(right).into_any()
}
