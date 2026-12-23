// 第三批组件的演示（一）：图表。折线、面积、分组柱状、堆叠柱状、饼图、环图。

///|
pub let charts_demo_width : Float = 1080.0

///|
pub let charts_demo_height : Float = 1060.0

///|
let cs_months : Array[String] = [
  "一月", "二月", "三月", "四月", "五月", "六月",
]

///|
let cs_desktop : Array[Double] = [186.0, 305.0, 237.0, 73.0, 209.0, 214.0]

///|
let cs_mobile : Array[Double] = [80.0, 200.0, 120.0, 190.0, 130.0, 140.0]

///|
pub struct ChartsDemo {
  mut selected : String
}

///|
pub fn ChartsDemo::new(_cx : @ui.Context[ChartsDemo]) -> ChartsDemo {
  { selected: "悬停、轻点图表或用方向键查看数据", }
}

///|
pub impl @ui.Render for ChartsDemo with fn render(self, _window, cx) {
  let c = @kit.Theme::global().colors
  let entity = cx.entity()
  let select = (name : String) => {
    (index : Int32, _ : @ui.Window, app : @ui.App) => {
      entity.update(app, (this, cx) => {
        this.selected = "\{name}：第 \{index + 1} 项"
        cx.notify()
      })
    }
  }
  let block = (title : String, description : String) => {
    flow_block(bd_section(title, description), 340.0)
  }
  @kit.v_flex()
  .size_full()
  .gap(16.0)
  .p(20.0)
  .bg(c.background)
  .text_color(c.foreground)
  .child(
    flow()
    .child(
      block(
        "折线图", "平滑曲线加数据点；悬停显示提示气泡，点图例切换系列",
      ).child(
        @kit.Chart::line("cs-line")
        .categories(cs_months)
        .series(@kit.ChartSeries::new("桌面端", cs_desktop))
        .series(@kit.ChartSeries::new("移动端", cs_mobile))
        .legend(Bottom)
        .height(220.0)
        .on_select(select("折线图")),
      ),
    )
    .child(
      block("面积图", "渐变填充，堆叠后两层叠在一起").child(
        @kit.Chart::area("cs-area")
        .categories(cs_months)
        .series(@kit.ChartSeries::new("桌面端", cs_desktop))
        .series(@kit.ChartSeries::new("移动端", cs_mobile))
        .stacked(true)
        .legend(Bottom)
        .height(220.0),
      ),
    ),
  )
  .child(
    flow()
    .child(
      block("分组柱状图", "每个类别里各系列的柱子并排").child(
        @kit.Chart::bar("cs-bar")
        .categories(cs_months)
        .series(@kit.ChartSeries::new("桌面端", cs_desktop))
        .series(@kit.ChartSeries::new("移动端", cs_mobile))
        .legend(Top)
        .height(220.0),
      ),
    )
    .child(
      block("堆叠柱状图", "正值向上累加，负值向下").child(
        @kit.Chart::bar("cs-stack")
        .categories(cs_months)
        .series(
          @kit.ChartSeries::new("收入", [
            120.0, 160.0, 140.0, 90.0, 180.0, 150.0,
          ]),
        )
        .series(
          @kit.ChartSeries::new("税费", [30.0, 40.0, 35.0, 20.0, 45.0, 38.0]),
        )
        .series(
          @kit.ChartSeries::new("退款", [
            -20.0, -35.0, -10.0, -40.0, -15.0, -25.0,
          ]),
        )
        .stacked(true)
        .legend(Top)
        .height(220.0),
      ),
    ),
  )
  .child(
    flow()
    .child(
      block("饼图", "悬停的一块鼓出来，提示气泡显示百分比").child(
        @kit.PieChart::new("cs-pie")
        .slice(@kit.PieSlice::new("Chrome", 275.0))
        .slice(@kit.PieSlice::new("Safari", 200.0))
        .slice(@kit.PieSlice::new("Firefox", 187.0))
        .slice(@kit.PieSlice::new("Edge", 173.0))
        .slice(@kit.PieSlice::new("其他", 90.0))
        .legend(Bottom)
        .height(220.0)
        .on_select(select("饼图")),
      ),
    )
    .child(
      block("环图", "中间显示标题和合计").child(
        @kit.PieChart::new("cs-donut")
        .slice(@kit.PieSlice::new("已完成", 64.0))
        .slice(@kit.PieSlice::new("进行中", 21.0))
        .slice(@kit.PieSlice::new("待办", 15.0))
        .donut(true)
        .pad_angle(0.03)
        .center_label("任务")
        .legend(Bottom)
        .height(220.0),
      ),
    ),
  )
  .child(
    @ui.div()
    .text_size(@kit.rem(0.75))
    .text_color(c.muted_foreground)
    .child(self.selected),
  )
  .into_any()
}
