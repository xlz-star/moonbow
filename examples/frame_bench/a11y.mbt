///|
/// 无障碍语义的开销：同一个演示视图，没人订阅和订阅后（宿主收到树更新）每帧的
/// 耗时。两种状态交替测若干轮、取各轮的中位数：机器频率和缓存状态随时间漂移，
/// 先测完一种再测另一种会把漂移算成差别。没人订阅时元素预绘制里只多一次布尔
/// 判断，应当和没有这个功能时一样快（对照没有该功能的版本跑同一个演示）。
fn a11y_cases(
  app : @ui.App,
  window : @ui.Window,
  showcase : @ui.Entity[@showcase.Showcase],
  width : Float,
  height : Float,
  scale : Float,
  frames : Int32,
) -> Unit {
  let render = () => window.render_root(width, height, scale) |> ignore
  let cases : Array[(String, () -> Unit)] = [
    ("全部重画", () => window.refresh()),
    ("只重画根视图", () => showcase.notify(app)),
  ]
  let rounds = 7
  let updates = Ref(0)
  let sent = Ref(0)
  let subscribe = () => {
    window.observe_accessibility(event => {
      if event is Tree(update) {
        updates.val += 1
        sent.val += update.nodes().length()
      }
    })
  }
  let median = (samples : Array[Double]) => {
    let sorted = samples.copy()
    sorted.sort()
    sorted[sorted.length() / 2]
  }
  for case in cases {
    let (label, invalidate) = case
    for paced in [false, true] {
      let off = []
      let on = []
      for _ in 0..<rounds {
        for subscribed in [false, true] {
          let subscription = if subscribed { Some(subscribe()) } else { None }
          // 订阅后第一帧要建完整的树，预热掉
          for _ in 0..<5 {
            invalidate()
            render()
          }
          let mut total = 0.0
          for _ in 0..<frames {
            if paced {
              sleep_us(8000)
            }
            invalidate()
            let t = @bench.monotonic_clock_start()
            render()
            total += @bench.monotonic_clock_end(t)
          }
          (if subscribed { on } else { off }).push(total / frames.to_double())
          if subscription is Some(s) {
            s.unsubscribe()
          }
        }
      }
      let mode = if paced { "每帧前睡 8 ms" } else { "连续重画" }
      let a = median(off)
      let b = median(on)
      println(
        "无障碍 \{label}，\{mode}：未订阅 \{us(a)}，已订阅 \{us(b)}（+\{us(b - a)}）",
      )
    }
  }
  let sub = subscribe()
  render()
  println("  语义树：\{window.accessibility_nodes().length()} 个节点")
  updates.val = 0
  sent.val = 0
  for _ in 0..<frames {
    window.refresh()
    render()
  }
  println(
    "  全部重画 \{frames} 帧：\{updates.val} 次树更新，共发出 \{sent.val} 个节点（内容没变，只含变化的）",
  )
  sub.unsubscribe()
}

///|
fn us(value : Double) -> String {
  "\{((value * 10.0).round() / 10.0).to_string()} us"
}
