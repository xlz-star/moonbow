// 第二批组件的演示（二）：轮播。横向的带按钮和指示点，竖向的循环，自动播放的
// （系统开了“减少动态效果”时不播）。

///|
pub let carousel_demo_width : Float = 700.0

///|
pub let carousel_demo_height : Float = 700.0

///|
/// 轮播里的一页：彩色底加一行大字。
fn cd_slide(title : String, color : UInt32) -> @ui.AnyElement {
  @ui.div()
  .size_full()
  .flex()
  .items_center()
  .justify_center()
  .bg(@scene.rgb(color))
  .text_color(@scene.rgb(0xFFFFFFU))
  .text_size(@kit.rem(1.5))
  .font_weight(600)
  .child(title)
  .into_any()
}

///|
pub struct CarouselDemo {
  mut selected : Int32
}

///|
pub fn CarouselDemo::new(_cx : @ui.Context[CarouselDemo]) -> CarouselDemo {
  { selected: 1, }
}

///|
pub impl @ui.Render for CarouselDemo with fn render(self, _window, cx) {
  let c = @kit.Theme::global().colors
  let entity = cx.entity()
  @kit.v_flex()
  .size_full()
  .gap(16.0)
  .p(20.0)
  .bg(c.background)
  .text_color(c.foreground)
  .child(
    bd_section(
      "轮播", "按钮、指示点、方向键、鼠标拖动、触屏滑动都能换页；拖过 1/4 页宽或速度够快就翻页",
    )
    .child(
      @kit.Carousel::new("carousel")
      .items([
        cd_slide("第一页", 0x2563EBU),
        cd_slide("第二页", 0x16A34AU),
        cd_slide("第三页", 0xDB2777U),
      ])
      .selected_index(self.selected)
      .h(180.0)
      .on_change((index, _, app) => {
        entity.update(app, (this, cx) => {
          this.selected = index
          cx.notify()
        })
      }),
    )
    .child(
      @ui.div()
      .text_size(@kit.rem(0.75))
      .child("当前第 \{self.selected + 1} 页"),
    ),
  )
  .child(
    flow()
    .child(
      @ui.div()
      .w(320.0)
      .min_w(0.0)
      .child(
        bd_section(
          "循环 · 自动播放", "每 3 秒翻一页，鼠标停上去暂停，一直往同一个方向滑",
        ).child(
          @kit.Carousel::new("carousel-loop")
          .items([
            cd_slide("A", 0xF59E0BU),
            cd_slide("B", 0x0EA5E9U),
            cd_slide("C", 0x8B5CF6U),
          ])
          .looping(true)
          .autoplay(3000.0)
          .h(140.0),
        ),
      ),
    )
    .child(
      @ui.div()
      .w(220.0)
      .child(
        bd_section("竖向", "上下键、竖向拖动").child(
          @kit.Carousel::new("carousel-v")
          .items([
            cd_slide("上", 0xEF4444U),
            cd_slide("中", 0x14B8A6U),
            cd_slide("下", 0x6366F1U),
          ])
          .vertical()
          .h(140.0),
        ),
      ),
    ),
  )
  .into_any()
}
