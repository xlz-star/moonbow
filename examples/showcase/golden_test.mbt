// 计数器的截图对比。自测用的基准图和输出放在 `_build/golden_selftest/` 下，不污染仓库。

///|
fn sandbox(case_name : String) -> (String, String) {
  (
    "../../_build/golden_selftest/\{case_name}/baseline",
    "_build/golden_selftest/\{case_name}/out",
  )
}

///|
fn describe(error : Error?) -> String {
  match error {
    None => "没有报错"
    Some(e) => e.to_string()
  }
}

///|
test "界面真的改了会被抓住：计数减成负数后和基准图不一致，差异区域盖住变红的数字" {
  let (dir, out) = sandbox("counter_change")
  @testing.run(
    setup=@showcase.setup_counter,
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
/// 计数器点两下，鼠标移开：主题跟着系统外观走，浅色和深色各一张基准图。
test "计数器：浅色和深色外观下的画面和基准图一致" {
  for
    pair in [
      (@ui.WindowAppearance::Light, "counter_light.png"),
      (Dark, "counter_dark.png"),
    ] {
    let (appearance, name) = pair
    @testing.run(
      appearance~,
      width=@showcase.counter_width,
      height=@showcase.counter_height,
      t => {
        @showcase.mount_counter(t.window(), t.app())
        t.pump()
        t.tap(@testing.by_id("increment"))
        t.tap(@testing.by_id("increment"))
        t.mouse_exit()
        // 容差 1：不同 GPU 的抗锯齿可能差一个色阶
        @golden.expect_matches(t, name, tolerance=1)
      },
    )
  }
}
