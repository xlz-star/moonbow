// 读屏接入的宿主接口。协议见 `docs/accessibility.md`。
//
// 出口：宿主平台包在启动时用 `set_accessibility_sink` 登记回调，读屏激活期间收到
// `@ui.AccessibilityEvent`（整棵树、增量更新、公告）。回调在 `Window::draw` 末尾同步
// 执行，不能在里面再画帧；平台的无障碍查询不在 UI 线程时，回调里把更新拷成自己的数据。
// 入口：都在主线程调用。宿主在系统读屏（无障碍服务）开关变化时调用
// `accessibility_set_active`，把读屏发来的动作交给 `accessibility_perform` 和
// `accessibility_dismiss`。没有登记出口时什么都不做，不生成任何语义数据。

///|
priv struct AccessibilityHost {
  mut sink : ((@ui.AccessibilityEvent) -> Unit)?
  mut subscription : @ui.Subscription?
}

///|
let accessibility_host : AccessibilityHost = { sink: None, subscription: None, }

///|
/// 登记读屏更新的出口。登记本身不开始生成，要等 `accessibility_set_active(true)`。
pub fn set_accessibility_sink(sink : (@ui.AccessibilityEvent) -> Unit) -> Unit {
  accessibility_host.sink = Some(sink)
}

///|
/// 系统读屏（无障碍服务）开启或关闭。开启时订阅窗口的语义更新，窗口整体重绘一帧并开始
/// 生成，宿主要让这一帧画出来；关闭时取消订阅，语义数据全部释放。
/// `announce_live_regions` 给没有原生实时区域的平台：实时区域的内容变化时框架额外发一条公告。
pub fn accessibility_set_active(
  active : Bool,
  announce_live_regions~ : Bool = false,
) -> Unit {
  guard running.val is Some(host) else { return }
  let window = host.window
  if active {
    guard accessibility_host.subscription is None else { return }
    guard accessibility_host.sink is Some(sink) else { return }
    window.set_announce_live_regions(announce_live_regions)
    accessibility_host.subscription = Some(window.observe_accessibility(sink))
  } else if accessibility_host.subscription is Some(subscription) {
    subscription.unsubscribe()
    accessibility_host.subscription = None
    window.set_announce_live_regions(false)
  }
}

///|
/// 读屏要求执行节点上的动作。返回有没有元素处理；`false` 时宿主向读屏报告动作失败。
pub fn accessibility_perform(request : @ui.ActionRequest) -> Bool {
  guard running.val is Some(host) else { return false }
  host.window.perform_accessibility(request)
}

///|
/// 平台的关闭手势（返回、Escape、双指搓擦）：找到读屏够得着的、最上层的可关闭节点并关闭。
pub fn accessibility_dismiss() -> Bool {
  guard running.val is Some(host) else { return false }
  host.window.dismiss_accessibility()
}

///|
/// 按编号取当前语义树里的节点，宿主翻译读屏动作时用来看节点支持什么。
pub fn accessibility_node(id : @ui.NodeId) -> @ui.Node? {
  guard running.val is Some(host) else { return None }
  host.window.accessibility_node(id)
}

///|
/// 当前窗口语言的读屏状态词，各移动宿主翻译节点时用。
pub fn accessibility_words() -> @a11y.Words {
  match running.val {
    Some(host) => @a11y.Words::of(host.window.locale())
    None => @a11y.Words::of(@i18n.Locale::of("en"))
  }
}
