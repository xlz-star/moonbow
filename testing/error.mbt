///|
/// 测试工具报告的失败。都带着足够定位问题的说明，测试想验证“这里应该点不到”
/// 时可以用 `try?` 取出来再做模式匹配。
#derive(Debug)
pub(all) suberror TesterError {
  /// 没找到。`near` 列出界面上带编号或文字的元素（最多 12 个）
  NotFound(finder~ : String, near~ : Array[String])
  /// 要一个，找到了多个
  Ambiguous(finder~ : String, found~ : Array[String])
  /// 找到了，但完全被裁掉，没有可以点的位置
  NotVisible(finder~ : String)
  /// 点下去会落在别的元素上（例如被弹层挡住）
  WouldNotHit(finder~ : String, blocked_by~ : String)
  /// 到了时限，动画、定时器或后台任务还没停
  Unsettled(pending~ : String)
  /// 测试结束时还有没完成的工作
  PendingAtEnd(pending~ : String)
  /// 有异步任务出错，没有任务在等它，测试也没有用 `Tester::take_task_errors` 取走
  TaskFailed(errors~ : Array[String])
  /// `run` 的某一轮失败：带上重现用的种子
  SeedFailed(seed~ : UInt64, message~ : String)
  /// 变体运行时某个组合失败
  VariantFailed(variant~ : String, message~ : String)
  /// 无障碍检查不通过
  GuidelineFailed(guideline~ : String, violations~ : Array[String])
}

///|
pub impl Show for TesterError with fn output(self, logger) {
  let text = match self {
    NotFound(finder~, near~) =>
      if near.is_empty() {
        "没有找到 \{finder}"
      } else {
        "没有找到 \{finder}。界面上有：\n  " + near.join("\n  ")
      }
    Ambiguous(finder~, found~) =>
      "\{finder} 找到 \{found.length()} 个，只能有一个：\n  " +
      found.join("\n  ")
    NotVisible(finder~) => "\{finder} 被完全裁掉了，看不见"
    WouldNotHit(finder~, blocked_by~) =>
      "点 \{finder} 会落在 \{blocked_by} 上，它挡住了目标"
    Unsettled(pending~) => "界面一直没有停下来：\{pending}"
    PendingAtEnd(pending~) =>
      "测试结束时还有没完成的工作：\{pending}。确实需要时调用 Tester::allow_pending"
    TaskFailed(errors~) =>
      "异步任务出错，没有接住：\n  " + errors.join("\n  ")
    SeedFailed(seed~, message~) =>
      "种子 \{seed} 失败（设置环境变量 SEED=\{seed} 重现）：\{message}"
    VariantFailed(variant~, message~) => "变体 \{variant} 失败：\{message}"
    GuidelineFailed(guideline~, violations~) =>
      "不符合 \{guideline}：\n  " + violations.join("\n  ")
  }
  logger.write_string(text)
}
