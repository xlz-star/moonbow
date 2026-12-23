# 测试框架补充：截图对比、通道替身、输入法光标框、点击区域合并

基础用法见 README 的[测试与离屏渲染](../README.md#14-测试与离屏渲染)，这里说明四项补充。

## 1. 截图对比（golden）：`testing/golden`

截图对比要离屏渲染，依赖 `gpu` 包，而 `gpu` 只支持桌面。为了不让移动端的测试丢掉 `testing`，它放在独立的子包 `xlz-star/moonbow/testing/golden` 里，只有桌面上的测试才导入。

```moonbit
import {
  "xlz-star/moonbow/testing",
  "xlz-star/moonbow/testing/golden",
} for "test"
```

```moonbit
///|
test "计数器：深色外观下的画面" {
  @testing.run(appearance=Dark, width=420.0, height=300.0, t => {
    t.mount(Counter::new) |> ignore
    @golden.expect_matches(t, "counter_dark.png")
  })
}
```

`expect_matches(t, name, tolerance?, background?, update?, dir?, artifacts?)`：

- 先 `run_until_parked`（图片解码等后台任务完成、画出最新一帧），再把窗口离屏渲染成 `逻辑尺寸 x 缩放系数` 个设备像素的 RGBA 图。测试环境默认用方块测试字体，文字排版和本机字体无关。
- 基准图是 `<调用测试的包目录>/<dir>/<name>`，`dir` 默认 `__golden__`。包目录取自调用处的 `SourceLoc`，只要在模块根目录运行 `moon test`（默认如此）就不受工作目录影响。`name` 要以 `.png` 结尾，可以带子目录（`dark/home.png`），不能是绝对路径或含 `..`。
- `tolerance` 是每个通道（R、G、B、A）允许的差，默认 0，必须逐像素完全一致。不同 GPU 的抗锯齿可能差一两个色阶，换机器比对（例如 CI 和开发机不同）时放宽，仓库里的演示测试用 1。
- 不一致时抛出 `GoldenError::Mismatch`，同时在 `_build/golden/<包目录>/` 下写出 `<名字>.actual.png`（这次的画面）和 `<名字>.diff.png`（不同的像素是纯红色，其余是淡化的实际图）。错误信息带路径、超出容差的像素个数、最大通道差、差异区域；尺寸不同时也说明两边的尺寸（多出来或缺少的像素都算不同）。一致时会清掉上次留下的这两个文件。
- 还没有基准图时抛 `Missing`，并把这次的画面写到 `actual` 路径，确认无误后生成基准图。基准图不是 PNG 时抛 `BadImage`。

更新基准图：

```
UPDATE_GOLDENS=1 moon test --target native testing/golden
```

设置了 `UPDATE_GOLDENS` 且不是空串、`0`、`false` 时，不一致（或还没有基准图）就重写基准图，不报错；已经一致的不动。`expect_matches` 的 `update` 参数可以强制开关（`update=false` 永远只比较）。`moon test --update` 不能用来更新基准图：已经确认 moon 不会把这个开关交给测试进程（环境变量和命令行参数都和不加 `--update` 时完全一样），所以单独用环境变量。

其他接口：

| 接口 | 说明 |
|---|---|
| `render(t, background?)` | 只渲染，返回 `Pixels`（RGBA8，非预乘，行从上到下）。没有元素盖住的地方用 `background` 填，默认浅色外观是白色、深色外观是黑色 |
| `expect_pixels(pixels, name, ...)` | 和 `expect_matches` 相同，比较现成的图片（自己渲染的场景） |
| `compare(expected, actual, tolerance?)` | 纯函数：返回 `Difference?`（不同的像素数、最大通道差、外接矩形、差异图） |
| `Pixels::to_png`、`Pixels::from_png` | PNG 编解码（moonimage，任何颜色类型都转成 RGBA8） |
| `GoldenError` | `Missing`、`Mismatch`、`BadImage`、`BadName`、`Io`、`Render`，都带 `Show` |

`Tester` 为此新增 `size()`（逻辑尺寸，`resize` 之后是新的）和 `scale()`。

仓库里的例子见 `testing/golden/golden_test.mbt`：计数器和组件库表单在浅色、深色外观下各一张基准图（`testing/golden/__golden__/`）。计数器用固定配色，浅色和深色两张图相同；组件库表单随主题换色，两张不同。

## 2. 方法通道测试替身

桌面上没有原生宿主，`MethodChannel::invoke` 原本一律返回 `unavailable`。在 `@testing.run` / `@testing.variants`（或手动创建的 `Tester`）里，按通道名登记替身，页面代码照常调用：

| 通道 | 登记 | 说明 |
|---|---|---|
| `MethodChannel` | `@channel.mock_method(name, (action, arguments) => Ok(...))` | 处理函数收到方法名和参数，返回结果或 `Err({ code, message })` |
| `MessageChannel` | `mock_message`、`mock_binary` | 结构化消息、原始二进制 |
| `EventChannel`（脚本式） | `mock_stream(name, (arguments, emit, end) => stop)` | 每次订阅自己决定怎么应答，返回取消订阅时调用的函数 |
| `EventChannel`（由测试推送） | `let source = @channel.mock_events(name)` | 见下 |

约定（和真机一致）：

- **回复延后**：不论成功、失败还是未登记，回复都在下一轮事件里交付，调用后马上断言读不到。`t.pump()` 交付一轮，`t.run_until_parked()` 交付到没有新的工作为止（回复里再发起的调用也交付）。
- **未登记的通道** 返回 `Err({ code: "unavailable" })`，同样延后交付。
- 取消（`ChannelTask::cancel`）立即生效，在路上的回复和事件被丢弃，事件源的取消函数被调用。
- 事件和回复经过和真机相同的编码，编不进通道的值按 `invalid_message` 报给调用方。
- **测试结束时清理**：`run`、`variants` 无论成功或失败都会移除全部替身、取消还没交付的请求和订阅（事件源会收到取消通知，`subscriptions()` 变空）。下一个测试从没有替身开始，上一个测试的回复和事件不会交付进来。

由测试推送事件（`MockEvents`）：

```moonbit
///|
test "页面订阅行情，收到推送后刷新" {
  @testing.run(t => {
    let ticks = @channel.mock_events("demo/ticks")
    let page = t.mount(Quotes::new)          // 页面在构造时 listen("demo/ticks")
    assert_eq(ticks.subscriptions(), [Null]) // 订阅时给的参数，长度就是订阅者个数
    ticks.push(Int(42L))                     // 推给所有订阅者，下一轮交付
    t.pump()
    assert_eq(t.read(page).last(), 42L)
    ticks.push_error("lost", message="连接断开")  // 错误结束订阅，订阅者收到 Err，没有结束通知
    ticks.finish()                                // 正常结束：订阅者的 on_end 被调用
  })
}
```

`push` 给当前所有订阅者推事件；没有订阅者时丢弃。`subscriptions()` 返回现在还在订阅的每个订阅者订阅时给的参数，页面离开后应当取消订阅，用它断言。

## 3. `FakeTextInput`：光标框

框架每画一帧同步给原生编辑器的 `@ui.EditorSync` 本来就有 `caret`（逻辑像素的光标矩形，输入法据此摆放候选框），两处补全：

- `t.text_input().caret_bounds()`：最近一次同步的光标框；没有输入框拥有焦点（编辑器已关闭）时是 `None`。测“光标留在视口里”时和输入框的可见区域比较，不必再读 `window.ime_cursor_bounds()`。
- 光标框变了也记一条 `log()`。以前只有文字、选区、键盘选项、焦点变化才记，所以内容滚动（光标移动，文字和选区不变）在记录里看不到。每条记录的 `caret` 是那次同步时的光标框。

## 4. `tap_target`：按合并后的点击区域检查

`tap_target(min?, merge_ancestors?)`：元素自己小于 `min`，但某个可点的祖先已经达标（≥ `min` x `min`，按可见区域算）并且完整盖住它——例如整行可点、里面是输入框或小图标——手指落在整块里都能触发，不再单独报这个元素。祖先没有盖住的（伸到祖先外面的元素）、祖先自己不达标的（祖先和里面的元素都报）照常报。里面的小元素有自己独立的动作（整行可点、行内还有一个小的删除按钮）、需要逐个检查时，传 `merge_ancestors=false`。
