// 原始触点入口：多指手势（捏合、旋转、双指平移、双指轻点）和单指平移由框架识别，
// 宿主只负责把系统给出的触点逐个转交。协议见 `docs/touch-and-platform-views.md`。

///|
/// 触点阶段的编码，和 `@ui.PointerPhase` 对应。
const POINTER_DOWN : Int32 = 0

///|
const POINTER_MOVE : Int32 = 1

///|
const POINTER_UP : Int32 = 2

///|
const POINTER_CANCEL : Int32 = 3

///|
/// 宿主在每个触摸回调里先调用本函数，再决定是否发出自己识别的轻点、长按、滚动
/// 和边缘返回。`phase` 是 0 按下、1 移动、2 抬起、3 取消；`id` 是触点编号；
/// `x`、`y` 是窗口逻辑像素（iOS 的 point、Android 的像素除以密度）；`time` 是事件
/// 时间（毫秒，单调递增，Android 用 `MotionEvent.getEventTime`，iOS 用
/// `UITouch.timestamp * 1000`）；同一次回调里有几个触点同时移动时，除最后一个外
/// `more` 填 true。
///
/// 返回 true 表示框架已接管这个触摸序列：宿主必须取消自己的单指识别，并丢弃
/// 这个序列里已经识别出的单指手势。序列结束后返回值仍保持 true，直到下一次按下；
/// 宿主迟到的轻点、长按和滚动事件也会被 `event` 丢弃。
pub fn pointer(
  phase : Int32,
  id : Int32,
  x : Float,
  y : Float,
  time : Double,
  more : Bool,
) -> Bool {
  dispatch_pointer(running.val.unwrap().window, phase, id, x, y, time, more)
}

///|
fn dispatch_pointer(
  window : @ui.Window,
  phase : Int32,
  id : Int32,
  x : Float,
  y : Float,
  time : Double,
  more : Bool,
) -> Bool {
  let phase : @ui.PointerPhase = match phase {
    POINTER_DOWN => Down
    POINTER_MOVE => Move
    POINTER_UP => Up
    POINTER_CANCEL => Cancel
    _ => abort("未知的触点阶段")
  }
  window.dispatch_pointer({ id, phase, position: { x, y, }, time, more, })
}

///|
/// 框架已经接管当前触摸序列时，宿主识别出的单指轻点、长按、滚动和横向触摸
/// 一律丢弃：这些事件来自宿主自己的识别器，到达时可能已经被多指手势取消。
fn single_finger_suppressed(window : @ui.Window, kind : Int32) -> Bool {
  match kind {
    // 轻点、滚动开始、移动、结束、长按，Android 手指滚动三个阶段，触摸按下、移动、抬起
    3 | 4 | 5 | 6 | 8 | 9 | 10 | 11 | 24 | 25 | 26 => window.pointer_claimed()
    _ => false
  }
}
