// 跑测试：多个种子、多个变体，测试结束时检查遗留的工作。

///|
fn[T] Tester::execute(self : Tester, body : (Tester) -> T raise) -> T raise {
  let result = {
    errdefer self.dispose()
    body(self)
  }
  self.finish()
  result
}

///|
/// 用 `iterations` 个种子各跑一次 `body`（种子影响后台任务的完成顺序，用来暴露
/// 竞态）。每一轮结束时调用 `Tester::finish` 检查遗留的工作。失败时报出种子；
/// 设置环境变量 `SEED` 时只跑那一个种子。其余参数同 `Tester::new`。
pub fn run(
  body : (Tester) -> Unit raise,
  iterations~ : Int32 = 1,
  width~ : Float = 800.0,
  height~ : Float = 600.0,
  scale~ : Float = 1.0,
  fonts~ : Fonts = Block,
  input~ : InputMode = Mouse,
  appearance~ : @ui.WindowAppearance = Light,
  direction~ : @ui.LayoutDirection = Ltr,
  text_scale~ : Float = 1.0,
  setup? : (@ui.App) -> Unit,
) -> Unit raise {
  let seeds : Array[UInt64] = match @env.get_env_var("SEED") {
    Some(text) =>
      [
        @string.parse_uint64(text) catch {
          _ => abort("SEED 不是整数：\{text}")
        },
      ]
    None => Array::makei(iterations.max(1), i => i.to_uint64())
  }
  for seed in seeds {
    let tester = Tester::new(
      width~,
      height~,
      scale~,
      seed~,
      fonts~,
      input~,
      appearance~,
      direction~,
      text_scale~,
      setup?,
    )
    tester.execute(body) catch {
      error =>
        if seeds.length() > 1 || seed != 0UL {
          raise SeedFailed(seed~, message=error.to_string())
        } else {
          raise error
        }
    }
  }
}

///|
/// 变体：同一个测试在几种环境下各跑一次。
#derive(Eq, Debug)
pub(all) struct Variant {
  appearance : @ui.WindowAppearance
  direction : @ui.LayoutDirection
  input : InputMode
}

///|
pub impl Show for Variant with fn output(self, logger) {
  let parts = [
    match self.appearance {
      Light => "浅色"
      Dark => "深色"
    },
    match self.direction {
      Ltr => "从左到右"
      Rtl => "从右到左"
    },
    match self.input {
      Mouse => "鼠标"
      Touch => "触屏"
    },
  ]
  logger.write_string(parts.join("/"))
}

///|
/// 在外观、布局方向、输入方式的每种组合下各跑一次 `body`，返回每次的结果，
/// 方便一次性做快照（`debug_inspect`）。某个组合失败时报出是哪个组合。
pub fn[T] variants(
  body : (Tester) -> T raise,
  appearance~ : Array[@ui.WindowAppearance] = [Light],
  direction~ : Array[@ui.LayoutDirection] = [Ltr],
  input~ : Array[InputMode] = [Mouse],
  width~ : Float = 800.0,
  height~ : Float = 600.0,
  scale~ : Float = 1.0,
  fonts~ : Fonts = Block,
  text_scale~ : Float = 1.0,
  setup? : (@ui.App) -> Unit,
) -> Array[(Variant, T)] raise {
  let results = []
  for a in appearance {
    for d in direction {
      for i in input {
        let variant : Variant = { appearance: a, direction: d, input: i, }
        let tester = Tester::new(
          width~,
          height~,
          scale~,
          fonts~,
          input=i,
          appearance=a,
          direction=d,
          text_scale~,
          setup?,
        )
        try {
          let value = tester.execute(body)
          results.push((variant, value))
        } catch {
          error =>
            raise VariantFailed(variant="\{variant}", message=error.to_string())
        }
      }
    }
  }
  results
}
