// 读屏：语义树交给 `accessibility.c` 里 UIAccessibilityElement 容器。节点到 UIKit 属性的映射在
// `internal/mobile/accessibility_ios.mbt`（这里的包在桌面目标上链接不了，测试放在那边），
// 这里只接动作和开关。协议见 `docs/accessibility.md`，iOS 一侧的行为见 `docs/host-ios.md`。

///|
/// 动作编号，和 `accessibility.c` 里的 `GPUIA11yAction`、`@mobile` 的自定义动作一一对应。
const ACTION_CLICK : Int32 = 0

///|
const ACTION_FOCUS : Int32 = 1

///|
const ACTION_INCREMENT : Int32 = 2

///|
const ACTION_DECREMENT : Int32 = 3

///|
const ACTION_SCROLL_UP : Int32 = 4

///|
const ACTION_SCROLL_DOWN : Int32 = 5

///|
const ACTION_SCROLL_LEFT : Int32 = 6

///|
const ACTION_SCROLL_RIGHT : Int32 = 7

///|
const ACTION_CUSTOM : Int32 = 8

///|
const ACTION_SHOW_CONTEXT_MENU : Int32 = 9

///|
const ACTION_EXPAND : Int32 = 10

///|
const ACTION_COLLAPSE : Int32 = 11

///|
const ACTION_SCROLL_INTO_VIEW : Int32 = 12

///|
fn parse_node_id(text : String) -> @ui.NodeId? {
  if text.is_empty() {
    return None
  }
  let mut value : UInt64 = 0UL
  for c in text {
    if c < '0' || c > '9' {
      return None
    }
    value = value * 10UL + (c.to_int() - '0'.to_int()).to_uint64()
  }
  Some(@ui.NodeId::from_u64(value))
}

///|
/// 读屏要求执行节点上的动作：`code` 是上面的动作编号，`arg` 是自定义动作的编号。
/// `text` 保留给设值类动作，目前 iOS 没有用到。
fn accessibility_action(
  id : String,
  code : Int32,
  arg : Int32,
  _text : String,
) -> Bool {
  guard parse_node_id(id) is Some(node) else { return false }
  let (action, data) : (@ui.AccessAction, @ui.ActionData?) = match code {
    ACTION_CLICK => (Click, None)
    ACTION_FOCUS => (Focus, None)
    ACTION_INCREMENT => (Increment, None)
    ACTION_DECREMENT => (Decrement, None)
    // iOS 的滚动方向是手指（内容）移动的方向：向上扫动让内容上移，露出下面的内容。
    ACTION_SCROLL_UP => (ScrollUp, Some(ScrollUnit(Page)))
    ACTION_SCROLL_DOWN => (ScrollDown, Some(ScrollUnit(Page)))
    ACTION_SCROLL_LEFT => (ScrollLeft, Some(ScrollUnit(Page)))
    ACTION_SCROLL_RIGHT => (ScrollRight, Some(ScrollUnit(Page)))
    ACTION_CUSTOM => (CustomAction, Some(CustomAction(arg)))
    ACTION_SHOW_CONTEXT_MENU => (ShowContextMenu, None)
    ACTION_EXPAND => (Expand, None)
    ACTION_COLLAPSE => (Collapse, None)
    ACTION_SCROLL_INTO_VIEW => (ScrollIntoView, None)
    _ => return false
  }
  let request = @ui.ActionRequest::ActionRequest(
    action,
    @accesskit.TreeId::root(),
    node,
  )
  if data is Some(data) {
    request.set_data(data)
  }
  @mobile.accessibility_perform(request)
}

///|
/// 读屏（或其它无障碍服务）开关变化。iOS 没有实时区域，框架在内容变化时补发公告。
fn accessibility_active(active : Bool) -> Unit {
  @mobile.accessibility_set_active(active, announce_live_regions=true)
}

///|
fn accessibility_dismiss() -> Bool {
  @mobile.accessibility_dismiss()
}

///|
#borrow(json)
extern "C" fn accessibility_tree_native(json : String) -> Unit = "gpui_mobile_accessibility_tree"

///|
#borrow(text)
extern "C" fn accessibility_announce_native(
  text : String,
  assertive : Bool,
) -> Unit = "gpui_mobile_accessibility_announce"

///|
/// 登记读屏更新的出口：整棵树和增量更新交给 `accessibility.c`，公告交给 UIKit。
fn register_accessibility() -> Unit {
  @mobile.set_accessibility_sink(event => {
    match event {
      Tree(update) =>
        accessibility_tree_native(@mobile.ios_accessibility_json(update))
      Announcement(text, politeness) =>
        accessibility_announce_native(text, politeness is Assertive)
    }
  })
}
