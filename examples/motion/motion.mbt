///|
/// 动画演示窗口的逻辑尺寸和底色。
pub let width : Float = 1240.0

///|
pub let height : Float = 850.0

///|
/// 在窗口里打开动画演示，跟随系统的浅色、深色外观。
pub fn mount_motion(window : @ui.Window, app : @ui.App) -> Unit {
  @kit.setup(app)
  @kit.Theme::follow_system(window) |> ignore
  window.set_root(app.new_entity(MotionDemo::new))
}

///|
fn colors() -> @kit.ThemeColor {
  @kit.Theme::global().colors
}

///|
let pi : Float = 3.14159265

///|
/// 动画演示：十二个面板各演示一种动画，状态都是普通字段，动画只负责把状态的
/// 变化画得连贯。
pub struct MotionDemo {
  mut segment : Int32
  mut switch_on : Bool
  mut notice : Bool
  /// Toast 播放的代数：换代数就重播
  mut toast : Int32
  /// 列表进场的代数
  mut list : Int32
  mut reveal : Bool
  /// 卡片的目标姿态：0 复位、1 旋转、2 放大
  mut card : Int32
  mut card_hits : Int32
  /// 增删列表里的标签
  mut tags : Array[Int32]
  mut next_tag : Int32
  mut details : Bool
  mut open : Bool
}

///|
pub fn MotionDemo::new(_cx : @ui.Context[MotionDemo]) -> MotionDemo {
  {
    segment: 0,
    switch_on: false,
    notice: true,
    toast: 1,
    list: 1,
    reveal: false,
    card: 0,
    card_hits: 0,
    tags: [1, 2, 3, 4],
    next_tag: 5,
    details: false,
    open: false,
  }
}

///|
/// 一次改动所有面板的状态，所有动画同时开始（“全部演示”按钮）。
pub fn MotionDemo::trigger_all(
  self : MotionDemo,
  cx : @ui.Context[MotionDemo],
) -> Unit {
  self.segment = (self.segment + 2) % 3
  self.switch_on = !self.switch_on
  self.notice = !self.notice
  self.toast += 1
  self.list += 1
  self.reveal = !self.reveal
  self.card = (self.card + 1) % 3
  self.shuffle()
  self.details = !self.details
  self.open = !self.open
  cx.notify()
}

///|
/// 演示面板。`top` 为真时内容贴顶（展开类的内容往下长），否则竖直居中。
fn panel(
  title : String,
  note : String,
  body : @ui.Div,
  top~ : Bool = false,
) -> @ui.Div {
  let content = @ui.div().flex_1().flex_row()
  @ui.div()
  .flex_1()
  .min_w(0.0)
  .h(176.0)
  .flex_col()
  .gap(4.0)
  .p(16.0)
  .rounded(14.0)
  .bg(colors().background)
  .border(1.0)
  .border_color(colors().border)
  .overflow_hidden()
  .child(@ui.div().text_size(15.0).font_weight(600).child(title))
  .child(
    @ui.div().text_size(12.0).text_color(colors().muted_foreground).child(note),
  )
  .child(
    (if top { content.items_start().pt(8.0) } else { content.items_center() }).child(
      body,
    ),
  )
}

///|
fn button(
  id : String,
  label : String,
  on_click : (@ui.Window, @ui.App) -> Unit,
) -> @kit.Button {
  @kit.Button::new(id).label(label).outline().small().on_click(on_click)
}

///|
/// 平移、透明度组合的姿态。
fn pose(dx : Float, dy : Float, opacity : Float) -> @ui.MotionTransform {
  {
    ..@ui.MotionTransform::identity(),
    translate_x: dx,
    translate_y: dy,
    opacity,
  }
}

///|
fn track(frames : Array[@ui.Keyframe[Float]]) -> @ui.Keyframes[Float] {
  @ui.Keyframes::new(frames) catch {
    _ => abort("关键帧不合法")
  }
}

// ---- 各面板 ----

///|
/// 弹簧：分段选择器的指示条。连续点不同的选项，指示条带着速度拐弯。
fn MotionDemo::segments(
  self : MotionDemo,
  window : @ui.Window,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let seg : Float = 80.0
  let x : Float = window.spring(
    Float::from_int(self.segment) * seg,
    @ui.Spring::new(420.0).with_damping(0.68).with_epsilon(0.1),
  )
  let labels = @ui.div().flex_row()
  for i, label in ["日", "周", "月"] {
    labels.child(
      @ui.div()
      .id("segment-\{i}")
      .w(seg)
      .h(28.0)
      .flex_row()
      .items_center()
      .justify_center()
      .text_size(13.0)
      .font_weight(if self.segment == i { 600 } else { 400 })
      .text_color(
        if self.segment == i {
          colors().foreground
        } else {
          colors().muted_foreground
        },
      )
      .cursor_pointer()
      .on_click(
        cx.listener((this, _, _, cx) => {
          this.segment = i
          cx.notify()
        }),
      )
      .child(label),
    )
    |> ignore
  }
  @ui.div()
  .w(seg * 3.0 + 8.0)
  .h(36.0)
  .p(4.0)
  .rounded(10.0)
  .bg(colors().muted)
  .child(
    @ui.div()
    .absolute()
    .top(4.0)
    .left(4.0 + x)
    .w(seg)
    .h(28.0)
    .rounded(8.0)
    .bg(colors().background)
    .shadow_sm(),
  )
  .child(labels)
}

///|
/// 过渡：开关的滑块位置和轨道颜色。中途再点一次，从当前位置反向，用时缩短。
fn MotionDemo::switch(
  self : MotionDemo,
  window : @ui.Window,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let on = self.switch_on
  let knob : Float = window.transition(
    if on {
      22.0
    } else {
      2.0
    },
    @ui.Transition::new(220.0),
  )
  let color : @scene.Rgba = window.transition(
    if on {
      colors().primary
    } else {
      colors().input
    },
    @ui.Transition::new(220.0).with_easing(EaseInOut),
  )
  @ui.div()
  .flex_row()
  .items_center()
  .gap(12.0)
  .child(
    @ui.div()
    .id("switch")
    .w(48.0)
    .h(28.0)
    .rounded(14.0)
    .bg(color)
    .cursor_pointer()
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.switch_on = !this.switch_on
        cx.notify()
      }),
    )
    .child(
      @ui.div()
      .absolute()
      .top(2.0)
      .left(knob)
      .size(24.0)
      .rounded(12.0)
      .bg(colors().background)
      .shadow_sm(),
    ),
  )
  .child(
    @ui.div().text_size(13.0).child(if on { "已开启" } else { "已关闭" }),
  )
}

///|
/// 进出场：通知卡片淡入、退场播完才卸载。退场途中再点，从当前进度反向。
fn MotionDemo::notice(
  self : MotionDemo,
  window : @ui.Window,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let sample = @ui.Presence::new(self.notice)
    .with_transition(@ui.Transition::new(260.0))
    .sample(window)
  let row = @ui.div()
    .flex_row()
    .items_center()
    .gap(12.0)
    .child(
      button(
        "notice-toggle",
        if self.notice {
          "隐藏"
        } else {
          "显示"
        },
        cx.handler((this, _, cx) => {
          this.notice = !this.notice
          cx.notify()
        }),
      ),
    )
  if sample.should_render() {
    let p = sample.progress
    row.child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(8.0)
      .px(12.0)
      .py(8.0)
      .rounded(10.0)
      .bg(colors().info.opacity(0.12))
      .border(1.0)
      .border_color(colors().info.opacity(0.4))
      .opacity(p)
      .translate(0.0, (1.0 - p) * 8.0)
      .scale(0.96 + 0.04 * p)
      .child(@icons.icon(Bell).size(16.0).text_color(colors().info))
      .child(@ui.div().text_size(13.0).child("后台任务已完成")),
    )
    |> ignore
  }
  row
}

///|
/// 关键帧：呼吸的状态点和旋转的加载图标，无限循环。
fn MotionDemo::pulse(window : @ui.Window) -> @ui.Div {
  let breath = window.animate_keyframes(
      track([
        @ui.Keyframe::new(0.0, (0.3 : Float)),
        @ui.Keyframe::new(0.45, (1.0 : Float)).with_easing(EaseInOut),
        @ui.Keyframe::new(1.0, (0.3 : Float)),
      ]),
      @ui.Timing::new(1400.0).with_iterations(Infinite).with_easing(EaseInOut),
    ).value
  let angle = window.animate_keyframes(
      track([
        @ui.Keyframe::new(0.0, (0.0 : Float)),
        @ui.Keyframe::new(1.0, 2.0 * pi),
      ]),
      @ui.Timing::new(900.0).with_iterations(Infinite),
    ).value
  @ui.div()
  .flex_row()
  .items_center()
  .gap(20.0)
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(8.0)
    .child(
      @ui.div()
      .size(14.0)
      .rounded(7.0)
      .bg(colors().success)
      .opacity(breath)
      .scale(0.8 + 0.4 * breath),
    )
    .child(@ui.div().text_size(13.0).child("在线")),
  )
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(8.0)
    .child(
      @ui.div()
      .size(20.0)
      .rotate(angle)
      .child(@icons.icon(LoaderCircle).size(20.0).text_color(colors().info)),
    )
    .child(@ui.div().text_size(13.0).child("同步中…")),
  )
}

///|
/// 依次播放：Toast 滑入、停留、淡出，每一步在上一步结束时开始。
fn MotionDemo::toast(
  self : MotionDemo,
  window : @ui.Window,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let shown = @ui.MotionTransform::identity()
  let value = @ui.Sequence::new(pose(0.0, 16.0, 0.0), id="toast-\{self.toast}")
    .with_step(shown, @ui.Transition::new(240.0))
    .with_step(shown, @ui.Transition::new(0.0).with_delay(1600.0))
    .with_step(pose(0.0, -8.0, 0.0), @ui.Transition::new(220.0))
    .sample(window).value
  @ui.div()
  .flex_row()
  .items_center()
  .gap(12.0)
  .child(
    button(
      "toast-replay",
      "再来一次",
      cx.handler((this, _, cx) => {
        this.toast += 1
        cx.notify()
      }),
    ),
  )
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(8.0)
    .px(12.0)
    .py(8.0)
    .rounded(10.0)
    .bg(colors().foreground)
    .shadow_md()
    .motion_transform(value)
    .child(@icons.icon(Check).size(16.0).text_color(colors().success))
    .child(
      @ui.div()
      .text_size(13.0)
      .text_color(colors().background)
      .child("已保存"),
    ),
  )
}

///|
/// 错开延迟：五个标签依次从左侧滑入。
fn MotionDemo::stagger(
  self : MotionDemo,
  window : @ui.Window,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let stagger = @ui.Stagger::new(70.0, First)
  let chips = @ui.div().flex_row().gap(8.0)
  let names = ["设计", "前端", "后端", "测试", "发布"]
  for i, name in names {
    let value = @ui.Sequence::new(
        pose(-20.0, 0.0, 0.0),
        id="chip-\{self.list}-\{i}",
      )
      .with_step(
        @ui.MotionTransform::identity(),
        @ui.Transition::new(320.0).with_delay(stagger.delay(i, names.length())),
      )
      .sample(window).value
    chips.child(
      @ui.div()
      .min_w(0.0)
      .px(10.0)
      .py(5.0)
      .rounded(12.0)
      .bg(colors().accent)
      .text_size(12.0)
      .text_color(colors().accent_foreground)
      .motion_transform(value)
      .child(@ui.div().min_w(0.0).child(name)),
    )
    |> ignore
  }
  @ui.div()
  .flex_col()
  .min_w(0.0)
  .items_start()
  .gap(10.0)
  .child(chips)
  .child(
    button(
      "stagger-replay",
      "重播",
      cx.handler((this, _, cx) => {
        this.list += 1
        cx.notify()
      }),
    ),
  )
}

///|
/// 展开：量出内容高度后按进度展开，箭头跟着旋转。
fn MotionDemo::reveal(
  self : MotionDemo,
  window : @ui.Window,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let progress : Float = window.transition(
    if self.reveal {
      1.0
    } else {
      0.0
    },
    @ui.Transition::new(280.0).with_easing(EaseInOut),
  )
  let body = @ui.div()
    .flex_col()
    .gap(4.0)
    .pt(6.0)
    .text_size(12.0)
    .text_color(colors().muted_foreground)
    .child("自动保存：每 30 秒")
    .child("保留历史版本：20 个")
    .child("同步到云端：仅 Wi-Fi")
  @ui.div()
  .w_full()
  .flex_col()
  .child(
    @ui.div()
    .id("reveal-header")
    .flex_row()
    .items_center()
    .gap(6.0)
    .cursor_pointer()
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.reveal = !this.reveal
        cx.notify()
      }),
    )
    .child(
      @ui.div()
      .size(16.0)
      .rotate(progress * pi / 2.0)
      .child(@icons.icon(ChevronRight).size(16.0)),
    )
    .child(@ui.div().text_size(13.0).font_weight(600).child("高级设置")),
  )
  .child(@ui.motion_reveal(progress, body))
}

///|
/// 变换：用弹簧驱动整套平移、旋转、缩放。旋转后的卡片按实际形状命中。
fn MotionDemo::card(
  self : MotionDemo,
  window : @ui.Window,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let identity = @ui.MotionTransform::identity()
  let target : @ui.MotionTransform = match self.card {
    1 => { ..identity, rotation: pi / 8.0, translate_x: 8.0, }
    2 => { ..identity, scale_x: 1.25, scale_y: 1.25, }
    _ => identity
  }
  let value = window.spring(target, @ui.Spring::new(520.0).with_damping(0.6))
  let pick = (id : String, label : String, card : Int32) => {
    button(
      id,
      label,
      cx.handler((this, _, cx) => {
        this.card = card
        cx.notify()
      }),
    )
  }
  @ui.div()
  .w_full()
  .flex_row()
  .items_center()
  .justify_between()
  .pr(24.0)
  .child(
    @ui.div()
    .flex_row()
    .gap(6.0)
    .child(pick("card-rotate", "旋转", 1))
    .child(pick("card-scale", "放大", 2))
    .child(pick("card-reset", "复位", 0)),
  )
  .child(
    @ui.div()
    .id("card")
    .w(112.0)
    .h(52.0)
    .flex_row()
    .items_center()
    .justify_center()
    .rounded(12.0)
    .bg(colors().primary)
    .shadow_md()
    .text_size(14.0)
    .font_weight(600)
    .text_color(colors().primary_foreground)
    .cursor_pointer()
    .motion_transform(value)
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.card_hits += 1
        cx.notify()
      }),
    )
    .child("点我 · \{self.card_hits}"),
  )
}

///|
/// 悬停过渡：颜色逐渐变化，不用自己记悬停状态。
fn MotionDemo::hover_rows() -> @ui.Div {
  let rows = @ui.div().w_full().flex_col().gap(4.0)
  for i, name in ["收件箱", "已加星标", "已发送"] {
    rows.child(
      @ui.div()
      .id("hover-\{i}")
      .px(10.0)
      .py(5.0)
      .rounded(8.0)
      .text_size(13.0)
      .text_color(colors().muted_foreground)
      .hover(h => h.bg(colors().primary).text_color(colors().primary_foreground))
      .transition(@ui.Transition::new(200.0).with_reduced_motion(Continue))
      .child(name),
    )
    |> ignore
  }
  rows
}

///|
/// 删掉第二个、把第一个挪到末尾、再加一个新的。
fn MotionDemo::shuffle(self : MotionDemo) -> Unit {
  let next = self.tags.copy()
  if next.length() > 1 {
    next.remove(1) |> ignore
  }
  if !next.is_empty() {
    next.push(next.remove(0))
  }
  next.insert(next.length() / 2, self.next_tag)
  self.next_tag += 1
  self.tags = next
}

///|
/// 增删列表：点标签删掉它，其余的滑过去补位。
fn MotionDemo::tags(self : MotionDemo, cx : @ui.Context[MotionDemo]) -> @ui.Div {
  @ui.div()
  .w_full()
  .flex_col()
  .items_start()
  .gap(10.0)
  .child(
    @ui.div()
    .flex_row()
    .gap(6.0)
    .child(
      button(
        "tags-add",
        "添加",
        cx.handler((this, _, cx) => {
          this.tags = [this.next_tag, ..this.tags]
          this.next_tag += 1
          cx.notify()
        }),
      ),
    )
    .child(
      button(
        "tags-shuffle",
        "打乱",
        cx.handler((this, _, cx) => {
          this.shuffle()
          cx.notify()
        }),
      ),
    ),
  )
  .child(
    @ui.animated_list(
      self.tags,
      tag => "\{tag}",
      tag => {
        @ui.div()
        .id("tag")
        .px(10.0)
        .py(5.0)
        .rounded(12.0)
        .bg(colors().accent)
        .text_size(12.0)
        .text_color(colors().accent_foreground)
        .cursor_pointer()
        .on_click(
          cx.listener((this, _, _, cx) => {
            this.tags = this.tags.filter(other => other != tag)
            cx.notify()
          }),
        )
        .child("标签 \{tag}")
        .into_any()
      },
      container=@ui.div().flex_row().flex_wrap().gap(6.0),
      effect=(item, t) => item.opacity(t).scale(0.8 + 0.2 * t),
    ),
  )
}

///|
/// 尺寸：内容变多变少，卡片的高度跟着平滑变化。
fn MotionDemo::sized(
  self : MotionDemo,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let content = @ui.div()
    .flex_col()
    .gap(2.0)
    .text_size(12.0)
    .text_color(colors().muted_foreground)
    .child("预计今天送达")
  if self.details {
    content.child("10:20 已到达配送站").child("08:05 离开分拣中心")
    |> ignore
  }
  @ui.div()
  .w_full()
  .rounded(10.0)
  .border(1.0)
  .border_color(colors().border)
  .px(12.0)
  .py(6.0)
  .flex_col()
  .gap(2.0)
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .justify_between()
    .child(@ui.div().text_size(13.0).font_weight(600).child("包裹"))
    .child(
      button(
        "details",
        if self.details {
          "收起"
        } else {
          "详情"
        },
        cx.handler((this, _, cx) => {
          this.details = !this.details
          cx.notify()
        }),
      ),
    ),
  )
  .child(content |> @ui.animate_size(@ui.Transition::new(240.0)))
}

///|
/// 共享元素：封面在小图和大图之间飞。
fn MotionDemo::shared(
  self : MotionDemo,
  cx : @ui.Context[MotionDemo],
) -> @ui.Div {
  let cover = (width : Float, height : Float, radius : Float) => {
    @ui.shared_element(
      "cover",
      @ui.div()
      .w(width)
      .h(height)
      .rounded(radius)
      .bg(colors().info)
      .flex_row()
      .items_center()
      .justify_center()
      .child(
        @icons.icon(Image).size(height * 0.4).text_color(colors().background),
      ),
      radius~,
    )
  }
  let toggle = cx.listener((this : MotionDemo, _, _, cx) => {
    this.open = !this.open
    cx.notify()
  })
  let caption = @ui.div()
    .text_size(12.0)
    .text_color(colors().muted_foreground)
    .child("点封面切换")
  let body = @ui.div()
    .id("shared")
    .w_full()
    .flex_row()
    .items_center()
    .gap(12.0)
    .cursor_pointer()
    .on_click(toggle)
  if self.open {
    body
    .child(caption)
    .child(@ui.div().flex_1())
    .child(cover(180.0, 90.0, 12.0))
  } else {
    body.child(cover(44.0, 44.0, 8.0)).child(caption)
  }
}

///|
pub impl @ui.Render for MotionDemo with fn render(self, window, cx) {
  window.set_background(colors().sidebar)
  let reduce = window.app().reduce_motion()
  let header = @ui.div()
    .flex_row()
    .items_center()
    .justify_between()
    .child(
      // 标题和说明在横排里：不清零最小宽度的话，窗口变窄时说明不折行，伸到按钮下面
      @ui.div()
      .min_w(0.0)
      .flex_col()
      .gap(2.0)
      .child(@ui.div().text_size(22.0).font_weight(700).child("动画"))
      .child(
        @ui.div()
        .text_size(13.0)
        .text_color(colors().muted_foreground)
        .child("状态改了，动画负责把变化画连贯"),
      ),
    )
    .child(
      @ui.div()
      .flex_row()
      .min_w(0.0)
      .gap(8.0)
      .child(
        button(
          "reduce-motion",
          if reduce {
            "减少动态效果：开"
          } else {
            "减少动态效果：关"
          },
          (_, app) => app.set_reduce_motion(!app.reduce_motion()),
        ),
      )
      .child(
        button(
          "trigger-all",
          "全部演示",
          cx.handler((this, _, cx) => this.trigger_all(cx)),
        ),
      ),
    )
  let row = (a : @ui.Div, b : @ui.Div, c : @ui.Div) => {
    @ui.div().flex_row().gap(12.0).child(a).child(b).child(c)
  }
  @ui.div()
  .size_full()
  .flex_col()
  .gap(12.0)
  .p(20.0)
  .bg(colors().sidebar)
  .text_color(colors().foreground)
  .child(header)
  .child(
    row(
      panel(
        "弹簧 spring",
        "换目标时保留速度，连点几次会拐弯",
        self.segments(window, cx),
      ),
      panel(
        "过渡 transition",
        "中途反向从当前值折返，用时按已走的比例缩短",
        self.switch(window, cx),
      ),
      panel(
        "悬停过渡 Div::transition",
        "悬停、按下时颜色逐渐变化",
        MotionDemo::hover_rows(),
        top=true,
      ),
    ),
  )
  .child(
    row(
      panel(
        "进出场 Presence",
        "退场动画播完才卸载",
        self.notice(window, cx),
      ),
      panel(
        "关键帧 Keyframes",
        "多段关键帧，无限循环",
        MotionDemo::pulse(window),
      ),
      panel(
        "增删换位 animated_list",
        "点标签删掉它，其余的滑过去补位",
        self.tags(cx),
        top=true,
      ),
    ),
  )
  .child(
    row(
      panel(
        "依次播放 Sequence",
        "滑入、停留、淡出，每步在上一步结束时开始",
        self.toast(window, cx),
      ),
      panel(
        "错开延迟 Stagger",
        "按下标错开开始时间",
        self.stagger(window, cx),
      ),
      panel(
        "尺寸 animate_size",
        "内容变多变少，高度跟着变",
        self.sized(cx),
        top=true,
      ),
    ),
  )
  .child(
    row(
      panel(
        "展开 motion_reveal",
        "量出内容高度，按进度展开并裁剪",
        self.reveal(window, cx),
        top=true,
      ),
      panel(
        "变换 transform",
        "平移、旋转、缩放；命中区域跟着变换",
        self.card(window, cx),
      ),
      panel(
        "共享元素 shared_element",
        "从一处飞到另一处，长宽比不同也不变形",
        self.shared(cx),
      ),
    ),
  )
  .into_any()
}
