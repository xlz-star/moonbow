// 自测用的基准图和输出放在 `_build/golden_selftest/` 下（`dir` 相对本包目录，
// `artifacts` 相对模块根目录），不污染仓库；每个用例一个子目录，互不干扰。

///|
fn sandbox(case_name : String) -> (String, String) {
  (
    "../../_build/golden_selftest/\{case_name}/baseline",
    "_build/golden_selftest/\{case_name}/out",
  )
}

///|
/// 本包的实际图、差异图路径（`artifacts` 下按包目录 `testing/golden` 归档）。
fn artifact(out : String, stem : String, kind : String) -> String {
  "\{out}/testing/golden/\{stem}.\{kind}.png"
}

///|
fn raised(f : () -> Unit raise) -> Error? {
  f() catch {
    e => return Some(e)
  }
  None
}

///|
fn describe(error : Error?) -> String {
  match error {
    None => "没有报错"
    Some(e) => e.to_string()
  }
}

///|
/// 渐变测试图：红随 x、绿随 y，蓝固定，不透明。
fn gradient(width : Int32, height : Int32) -> @golden.Pixels {
  let rgba = Bytes::makei(width * height * 4, i => {
    let p = i / 4
    let x = p % width
    let y = p / width
    match i % 4 {
      0 => (x * 255 / (width - 1)).to_byte()
      1 => (y * 255 / (height - 1)).to_byte()
      2 => (128).to_byte()
      _ => (255).to_byte()
    }
  })
  { width, height, rgba, }
}

///|
/// `pixels` 的 (x, y) 处第 `channel` 个通道加 `delta`。
fn with_delta(
  pixels : @golden.Pixels,
  x : Int32,
  y : Int32,
  channel : Int32,
  delta : Int32,
) -> @golden.Pixels {
  let at = (y * pixels.width + x) * 4 + channel
  let rgba = Bytes::makei(pixels.rgba.length(), i => {
    if i == at {
      (pixels.rgba[i].to_int() + delta).to_byte()
    } else {
      pixels.rgba[i]
    }
  })
  { ..pixels, rgba, }
}

///|
/// 读文件里的 PNG。
fn load(path : String) -> @golden.Pixels raise {
  @golden.Pixels::from_png(@fs.read_file_to_bytes(path))
}

///|
test "改一个像素必须失败：报路径、像素数和最大通道差，写出实际图和红色差异图；更新后通过" {
  let (dir, out) = sandbox("one_pixel")
  let base = gradient(16, 12)
  @golden.expect_pixels(base, "grad.png", update=true, dir~, artifacts=out)
  @golden.expect_pixels(base, "grad.png", update=false, dir~, artifacts=out)
  // 绿通道加 5，其余不变
  let changed = with_delta(base, 5, 7, 1, 5)
  let failure = raised(() => {
    @golden.expect_pixels(
      changed,
      "grad.png",
      update=false,
      dir~,
      artifacts=out,
    )
  })
  guard failure
    is Some(
      @golden.Mismatch(actual~, diff~, different~, max_channel~, region~, ..),
    ) else {
    fail("改了一个像素应当不一致：\{describe(failure)}")
  }
  assert_eq(different, 1)
  assert_eq(max_channel, 5)
  assert_eq(region, (5, 7, 1, 1))
  assert_eq(actual, artifact(out, "grad", "actual"))
  assert_eq(diff, artifact(out, "grad", "diff"))
  let message = describe(failure)
  assert_true(message.contains(actual))
  assert_true(message.contains(diff))
  assert_true(message.contains("1 个像素"))
  assert_true(message.contains("最大通道差 5"))
  // 实际图是这次渲染的内容；差异图只有那一个像素是纯红色
  assert_eq(load(actual).rgba, changed.rgba)
  let marked = load(diff)
  assert_eq((marked.width, marked.height), (16, 12))
  let reds = []
  for y in 0..<12 {
    for x in 0..<16 {
      let i = (y * 16 + x) * 4
      if marked.rgba[i] == b'\xFF' &&
        marked.rgba[i + 1] == b'\x00' &&
        marked.rgba[i + 2] == b'\x00' {
        reds.push((x, y))
      }
    }
  }
  assert_eq(reds, [(5, 7)])
  // 更新后通过，过时的实际图和差异图被清掉
  @golden.expect_pixels(changed, "grad.png", update=true, dir~, artifacts=out)
  @golden.expect_pixels(changed, "grad.png", update=false, dir~, artifacts=out)
  assert_false(@fs.path_exists(actual))
  assert_false(@fs.path_exists(diff))
  // 旧画面现在反过来失败
  let reverted = raised(() => {
    @golden.expect_pixels(base, "grad.png", update=false, dir~, artifacts=out)
  })
  assert_true(reverted is Some(@golden.Mismatch(different=1, ..)))
}

///|
test "一致时清掉上次失败留下的实际图和差异图" {
  let (dir, out) = sandbox("stale")
  let base = gradient(8, 8)
  @golden.expect_pixels(base, "a.png", update=true, dir~, artifacts=out)
  let changed = with_delta(base, 1, 1, 0, 9)
  let failure = raised(() => {
    @golden.expect_pixels(changed, "a.png", update=false, dir~, artifacts=out)
  })
  assert_true(failure is Some(@golden.Mismatch(..)))
  assert_true(@fs.path_exists(artifact(out, "a", "actual")))
  assert_true(@fs.path_exists(artifact(out, "a", "diff")))
  @golden.expect_pixels(base, "a.png", update=false, dir~, artifacts=out)
  assert_false(@fs.path_exists(artifact(out, "a", "actual")))
  assert_false(@fs.path_exists(artifact(out, "a", "diff")))
}

///|
test "容差按通道算：差不超过 tolerance 通过，超过的才计数；alpha 也算" {
  let (dir, out) = sandbox("tolerance")
  let base = gradient(8, 8)
  @golden.expect_pixels(base, "t.png", update=true, dir~, artifacts=out)
  // 一个像素红通道差 3，另一个像素蓝通道差 1
  let changed = with_delta(with_delta(base, 2, 2, 0, 3), 6, 5, 2, -1)
  @golden.expect_pixels(
    changed,
    "t.png",
    tolerance=3,
    update=false,
    dir~,
    artifacts=out,
  )
  let strict = raised(() => {
    @golden.expect_pixels(changed, "t.png", update=false, dir~, artifacts=out)
  })
  guard strict
    is Some(@golden.Mismatch(different~, max_channel~, region~, tolerance~, ..)) else {
    fail("默认容差 0 应当失败：\{describe(strict)}")
  }
  assert_eq(
    (different, max_channel, region, tolerance),
    (2, 3, (2, 2, 5, 4), 0),
  )
  let loose = raised(() => {
    @golden.expect_pixels(
      changed,
      "t.png",
      tolerance=2,
      update=false,
      dir~,
      artifacts=out,
    )
  })
  guard loose is Some(@golden.Mismatch(different~, max_channel~, region~, ..)) else {
    fail(
      "容差 2 时红通道差 3 的像素仍应报告：\{describe(loose)}",
    )
  }
  assert_eq((different, max_channel, region), (1, 3, (2, 2, 1, 1)))
  let alpha = with_delta(base, 0, 0, 3, -2)
  assert_true(
    raised(() => {
      @golden.expect_pixels(
        alpha,
        "t.png",
        tolerance=1,
        update=false,
        dir~,
        artifacts=out,
      )
    })
    is Some(@golden.Mismatch(different=1, max_channel=2, ..)),
  )
}

///|
test "尺寸不同：多出来或缺少的像素都算不同，信息里说明两边的尺寸" {
  let (dir, out) = sandbox("size")
  let base = gradient(16, 12)
  @golden.expect_pixels(base, "s.png", update=true, dir~, artifacts=out)
  // 前 12 行相同，多出 2 行
  let taller : @golden.Pixels = {
    width: 16,
    height: 14,
    rgba: Bytes::makei(16 * 14 * 4, i => {
      if i < 16 * 12 * 4 {
        base.rgba[i]
      } else {
        b'\x00'
      }
    }),
  }
  let failure = raised(() => {
    @golden.expect_pixels(taller, "s.png", update=false, dir~, artifacts=out)
  })
  guard failure
    is Some(
      @golden.Mismatch(
        different~,
        max_channel~,
        region~,
        expected_size~,
        actual_size~,
        diff~,
        ..
      ),
    ) else {
    fail("尺寸不同应当不一致：\{describe(failure)}")
  }
  assert_eq(different, 32)
  assert_eq(max_channel, 0)
  assert_eq(region, (0, 12, 16, 2))
  assert_eq(expected_size, (16, 12))
  assert_eq(actual_size, (16, 14))
  assert_true(
    describe(failure).contains("尺寸不同：基准图 16x12，实际 16x14"),
  )
  let marked = load(diff)
  assert_eq((marked.width, marked.height), (16, 14))
  // 缺少的像素同样算不同
  @golden.expect_pixels(taller, "s.png", update=true, dir~, artifacts=out)
  let shorter = raised(() => {
    @golden.expect_pixels(base, "s.png", update=false, dir~, artifacts=out)
  })
  assert_true(shorter is Some(@golden.Mismatch(different=32, ..)))
}

///|
test "没有基准图：报 Missing 并写出这次的画面，update 时生成；损坏的基准图报 BadImage" {
  let (dir, out) = sandbox("missing")
  let base = gradient(8, 8)
  let path = "\{dir}/m.png"
  // 上一次运行留下的基准图要先清掉
  if @fs.path_exists("testing/golden/\{path}") {
    @fs.remove_file("testing/golden/\{path}")
  }
  let failure = raised(() => {
    @golden.expect_pixels(base, "m.png", dir~, artifacts=out, update=false)
  })
  guard failure is Some(@golden.Missing(baseline~, actual~)) else {
    fail("没有基准图应当报 Missing：\{describe(failure)}")
  }
  assert_eq(baseline, "testing/golden/\{dir}/m.png")
  assert_eq(load(actual).rgba, base.rgba)
  assert_true(describe(failure).contains("UPDATE_GOLDENS=1"))
  @golden.expect_pixels(base, "m.png", dir~, artifacts=out, update=true)
  assert_eq(load("testing/golden/\{path}").rgba, base.rgba)
  assert_false(@fs.path_exists(actual))
  // 基准图不是 PNG
  @fs.write_bytes_to_file("testing/golden/\{path}", b"not a png")
  let broken = raised(() => {
    @golden.expect_pixels(base, "m.png", dir~, artifacts=out, update=false)
  })
  assert_true(broken is Some(@golden.BadImage(..)))
  // 更新时覆盖损坏的基准图
  @golden.expect_pixels(base, "m.png", dir~, artifacts=out, update=true)
  @golden.expect_pixels(base, "m.png", dir~, artifacts=out, update=false)
}

///|
test "基准图名要以 .png 结尾，不能是绝对路径、含 .. 或空段；子目录自动创建" {
  let (dir, out) = sandbox("names")
  let base = gradient(4, 4)
  for
    name in [
      "a", "a.jpg", ".png", "/tmp/a.png", "../a.png", "x/../a.png", "x//a.png",
    ] {
    let failure = raised(() => {
      @golden.expect_pixels(base, name, update=true, dir~, artifacts=out)
    })
    assert_true(failure is Some(@golden.BadName(..)))
  }
  @golden.expect_pixels(
    base,
    "dark/home/a.png",
    update=true,
    dir~,
    artifacts=out,
  )
  @golden.expect_pixels(
    base,
    "dark/home/a.png",
    update=false,
    dir~,
    artifacts=out,
  )
  assert_true(@fs.path_exists("testing/golden/\{dir}/dark/home/a.png"))
}

///|
test "渲染是确定的：同一个画面连续渲染两次逐字节相同（默认容差 0 才靠得住）" {
  @testing.run(
    setup=@showcase.bind_counter_keys,
    width=@showcase.counter_width,
    height=@showcase.counter_height,
    t => {
      t.mount(@showcase.Counter::new) |> ignore
      let first = @golden.render(t)
      let second = @golden.render(t)
      assert_eq((first.width, first.height), (420, 300))
      assert_eq(first.rgba, second.rgba)
      // 逻辑尺寸乘缩放系数
      t.resize(100.0, 60.0)
      let small = @golden.render(t)
      assert_eq((small.width, small.height), (100, 60))
    },
  )
  @testing.run(scale=2.0, width=40.0, height=30.0, t => {
    t.mount_element(() => @ui.div().size_full().into_any())
    let hidpi = @golden.render(t)
    assert_eq((hidpi.width, hidpi.height), (80, 60))
  })
}

///|
test "界面真的改了会被抓住：计数减成负数后和基准图不一致，差异区域盖住变红的数字" {
  let (dir, out) = sandbox("counter_change")
  @testing.run(
    setup=@showcase.bind_counter_keys,
    width=@showcase.counter_width,
    height=@showcase.counter_height,
    t => {
      t.mount(@showcase.Counter::new) |> ignore
      @golden.expect_matches(t, "c.png", update=true, dir~, artifacts=out)
      @golden.expect_matches(t, "c.png", update=false, dir~, artifacts=out)
      t.tap(@testing.by_id("decrement"))
      let failure = raised(() => {
        @golden.expect_matches(t, "c.png", update=false, dir~, artifacts=out)
      })
      guard failure is Some(@golden.Mismatch(different~, region~, diff~, ..)) else {
        fail("计数变了应当和基准图不一致：\{describe(failure)}")
      }
      assert_true(different > 100)
      // 方块字体里每个字都是实心方块，“-1” 比 “0” 多一个方块并且变红：差异区域
      // 和数字的位置重叠
      let digit = t.one(@testing.by_text("-1")).node.bounds
      let (x, y, w, h) = region
      assert_true(
        Float::from_int(x) < digit.x + digit.width &&
        Float::from_int(x + w) > digit.x &&
        Float::from_int(y) < digit.y + digit.height &&
        Float::from_int(y + h) > digit.y,
      )
      assert_true(@fs.path_exists(diff))
    },
  )
}

// ---- 仓库里的基准图：`__golden__/` ----

///|
/// 计数器点两下，鼠标移开：浅色和深色外观下的画面。计数器用的是固定配色，两张
/// 基准图相同，深色那张守住“外观切换不会弄坏它”。
test "计数器：浅色和深色外观下的画面和基准图一致" {
  for
    pair in [
      (@ui.WindowAppearance::Light, "counter_light.png"),
      (Dark, "counter_dark.png"),
    ] {
    let (appearance, name) = pair
    @testing.run(
      setup=@showcase.bind_counter_keys,
      appearance~,
      width=@showcase.counter_width,
      height=@showcase.counter_height,
      t => {
        t.mount(@showcase.Counter::new) |> ignore
        t.tap(@testing.by_id("increment"))
        t.tap(@testing.by_id("increment"))
        t.mouse_exit()
        // 容差 1：不同 GPU 的抗锯齿可能差一个色阶
        @golden.expect_matches(t, name, tolerance=1)
      },
    )
  }
}

///|
/// 组件库随主题换色：同一个界面浅色、深色各一张基准图。
fn kit_form() -> @ui.AnyElement {
  let colors = @kit.Theme::global().colors
  @ui.div()
  .size_full()
  .flex_col()
  .gap(12.0)
  .p(16.0)
  .bg(colors.background)
  .text_color(colors.foreground)
  .child(@kit.Button::new("save").label("保存").primary())
  .child(@kit.Button::new("cancel").label("取消").outline())
  .child(@kit.Switch::new("notify").label("通知").checked(true))
  .child(@kit.Switch::new("sync").label("同步"))
  .into_any()
}

///|
test "组件库：浅色和深色主题下的画面和基准图一致" {
  for
    pair in [
      (@kit.ThemeMode::Light, "kit_form_light.png"),
      (Dark, "kit_form_dark.png"),
    ] {
    let (mode, name) = pair
    @testing.run(
      setup=app => {
        @kit.setup(app)
        @kit.Theme::change(mode, app)
        app.set_reduce_motion(true)
      },
      appearance=if mode.is_dark() { Dark } else { Light },
      width=240.0,
      height=200.0,
      t => {
        t.mount_element(kit_form)
        @golden.expect_matches(t, name, tolerance=1)
      },
    )
  }
}
