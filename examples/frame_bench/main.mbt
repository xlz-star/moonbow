///|
/// 每帧重建元素树的开销：反复绘制演示视图（200 行的虚拟列表只构建可见的几行），
/// 分别测全部重画（整窗刷新，构建元素树 + 布局 + 预绘制 + 绘制）、只重画根视图
/// （侧栏、卡片等缓存视图沿用上一帧）、每帧改窗口宽度（整树重新布局）和没有
/// 变化时跳过的情况。
///
/// 连续重画时缓存一直是热的，CPU 也跑在高频；真实窗口每画一帧要等到下一次
/// 刷新，醒来时缓存和频率都是冷的，同样的一帧要慢好几倍。所以另测一项每帧前
/// 先睡 8 ms（120 帧/秒的节奏）的耗时，它更接近窗口里的实际开销。
///
/// 用法：`moon run examples/frame_bench --target native --release`
fn main {
  let app = @ui.App::new()
  app.text_system().load_system_fonts() |> ignore
  let window = @ui.Window::new(app)
  let showcase = app.new_entity(_ => @showcase.Showcase::new(app))
  window.set_root(showcase)
  let width = @showcase.width
  let height = @showcase.height
  let scale : Float = 2.0
  // 第一帧：排版所有文字、把字形放进图集
  let t = @bench.monotonic_clock_start()
  window.render_root(width, height, scale) |> ignore
  report(
    "第一帧（含文字排版和光栅化）",
    @bench.monotonic_clock_end(t),
  )
  let scene = window.scene()
  println(
    "  场景：\{scene.quads().length()} 个矩形，\{scene.shadows().length()} 个阴影，\{scene.sprites().length()} 个字形",
  )
  let frames = 200
  let render = () => window.render_root(width, height, scale) |> ignore
  let cases : Array[(String, () -> Unit)] = [
    ("全部重画（refresh）", () => window.refresh()),
    ("只重画根视图（缓存视图沿用）", () => showcase.notify(app)),
  ]
  for case in cases {
    let (label, invalidate) = case
    let t = @bench.monotonic_clock_start()
    for _ in 0..<frames {
      invalidate()
      render()
    }
    report(
      "\{label}，连续重画",
      @bench.monotonic_clock_end(t) / frames.to_double(),
    )
    let mut paced = 0.0
    for _ in 0..<frames {
      // 睡眠要让出 CPU，忙等会让缓存和频率一直保持热
      sleep_us(8000)
      invalidate()
      let t = @bench.monotonic_clock_start()
      render()
      paced += @bench.monotonic_clock_end(t)
    }
    report(
      "\{label}，按 120 帧/秒的节奏（每帧前睡 8 ms）",
      paced / frames.to_double(),
    )
  }
  let t = @bench.monotonic_clock_start()
  for i in 0..<frames {
    // 每帧宽度都不同，尺寸缓存无法命中
    let w = width - Float::from_int(i) * 0.5
    window.render_root(w, height, scale) |> ignore
  }
  report(
    "每帧改窗口宽度（整树重新布局）",
    @bench.monotonic_clock_end(t) / frames.to_double(),
  )
  let t = @bench.monotonic_clock_start()
  for _ in 0..<frames {
    window.render_root(width, height, scale) |> ignore
  }
  report(
    "没有变化的帧（跳过重建）",
    @bench.monotonic_clock_end(t) / frames.to_double(),
  )
  a11y_cases(app, window, showcase, width, height, scale, frames)
}

///|
fn report(label : String, us : Double) -> Unit {
  println("\{label}: \{((us / 10.0).round() / 100.0).to_string()} ms")
}

///|
extern "C" fn sleep_us(us : Int32) = "gpui_frame_bench_sleep_us"
