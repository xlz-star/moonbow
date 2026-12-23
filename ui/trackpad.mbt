// 触控板手势：宿主把系统给的捏合、旋转增量（macOS 的 `NSEvent` magnify、rotate，SDL3 的
// pinch）交给 `TrackpadGestures`，框架分发给元素上登记的 `Div::on_pinch`、`on_rotate`。
//
// 触控板的手势没有触点，不走 `Window::dispatch_pointer`：焦点是鼠标指针所在的位置，从内
// 到外第一个登记了同类处理器的元素接受，之后的整个手势都交给它（和多指手势的竞争规则
// 一致：同一种手势只有一个胜出者，不同种类可以同时进行）。系统已经把手势识别好了，所以
// 没有触点手势的阈值：第一个 `Begin` 就开始，累计量从 1（缩放）和 0（旋转）起算。

///|
/// 触控板手势的阶段，对应系统事件的开始、变化、结束、取消。
#derive(Eq, Debug)
pub(all) enum TrackpadPhase {
  Begin
  Update
  End
  Cancel
}

///|
/// 一个窗口的触控板手势状态，由宿主持有（每个窗口一个）。
pub struct TrackpadGestures {
  priv mut pinch_target : String?
  priv mut rotate_target : String?
  priv mut scale : Float
  priv mut last_scale : Float
  priv mut angle : Float
  priv mut last_angle : Float
  priv scale_track : Track
  priv angle_track : Track
}

///|
pub fn TrackpadGestures::new() -> TrackpadGestures {
  {
    pinch_target: None,
    rotate_target: None,
    scale: 1.0,
    last_scale: 1.0,
    angle: 0.0,
    last_angle: 0.0,
    scale_track: Track::new(),
    angle_track: Track::new(),
  }
}

///|
/// 最新一帧里元素 `id` 登记的多指处理器；元素已经不在了返回 `None`。
fn Window::latest_multi_handlers(self : Window, id : String) -> MultiHandlers? {
  for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
    if self.hitboxes[i].multi is Some(target) && target.id == id {
      return Some(target.handlers)
    }
  }
  None
}

///|
/// 缩放比的下限和上限：系统给的增量连乘，防止极端的手势把累计值推到 0 或无穷。
let trackpad_scale_min : Float = 0.01

///|
let trackpad_scale_max : Float = 100.0

///|
/// 捏合。`magnification` 是这一次事件的增量（macOS 的 `NSEvent.magnification`：0.1
/// 表示比上一次放大 10%，负数缩小），`focal` 是手势的中心（鼠标指针的窗口逻辑坐标），
/// `time` 是毫秒。没有元素登记 `on_pinch` 时什么也不做。
pub fn TrackpadGestures::pinch(
  self : TrackpadGestures,
  window : Window,
  phase : TrackpadPhase,
  magnification : Double,
  focal : Point,
  time : Double,
) -> Unit {
  if phase is Begin {
    self.pinch_target = None
    self.scale = 1.0
    self.last_scale = 1.0
    self.scale_track.clear()
    for candidate in window.multi_candidates(focal) {
      if candidate.handlers.pinch is Some(_) {
        self.pinch_target = Some(candidate.id)
        break
      }
    }
    self.pinch_call(window, Begin(focal~))
  }
  guard self.pinch_target is Some(_) else { return }
  match phase {
    Cancel => {
      self.pinch_call(window, Cancel)
      self.pinch_target = None
    }
    _ => {
      if magnification != 0.0 {
        self.scale = (self.scale * Float::from_double(1.0 + magnification)).clamp(
          min=trackpad_scale_min,
          max=trackpad_scale_max,
        )
      }
      self.scale_track.add(time, self.scale)
      if phase is End {
        let velocity = self.scale_track.velocity()
        self.pinch_call(window, End(scale=self.scale, velocity~))
        self.pinch_target = None
      } else if magnification != 0.0 || phase is Begin {
        let step = self.scale / self.last_scale
        self.last_scale = self.scale
        self.pinch_call(window, Update(scale=self.scale, step~, focal~))
      }
    }
  }
}

///|
fn TrackpadGestures::pinch_call(
  self : TrackpadGestures,
  window : Window,
  event : PinchEvent,
) -> Unit {
  guard self.pinch_target is Some(id) else { return }
  match window.latest_multi_handlers(id) {
    Some({ pinch: Some(listener), .. }) =>
      window.app.update(() => listener(event, window, window.app))
    // 元素在重绘后消失了
    _ => self.pinch_target = None
  }
}

///|
/// 旋转。`radians` 是这一次事件的增量，顺时针（屏幕坐标里 y 向下）为正，和
/// `RotateEvent` 一致；macOS 的 `NSEvent.rotation` 是逆时针为正的角度，宿主要取反并
/// 换成弧度。其余同 `pinch`。
pub fn TrackpadGestures::rotate(
  self : TrackpadGestures,
  window : Window,
  phase : TrackpadPhase,
  radians : Double,
  focal : Point,
  time : Double,
) -> Unit {
  if phase is Begin {
    self.rotate_target = None
    self.angle = 0.0
    self.last_angle = 0.0
    self.angle_track.clear()
    for candidate in window.multi_candidates(focal) {
      if candidate.handlers.rotate is Some(_) {
        self.rotate_target = Some(candidate.id)
        break
      }
    }
    self.rotate_call(window, Begin(focal~))
  }
  guard self.rotate_target is Some(_) else { return }
  match phase {
    Cancel => {
      self.rotate_call(window, Cancel)
      self.rotate_target = None
    }
    _ => {
      if radians != 0.0 {
        self.angle += Float::from_double(radians)
      }
      self.angle_track.add(time, self.angle)
      if phase is End {
        let velocity = self.angle_track.velocity()
        self.rotate_call(window, End(angle=self.angle, velocity~))
        self.rotate_target = None
      } else if radians != 0.0 || phase is Begin {
        let step = self.angle - self.last_angle
        self.last_angle = self.angle
        self.rotate_call(window, Update(angle=self.angle, step~, focal~))
      }
    }
  }
}

///|
fn TrackpadGestures::rotate_call(
  self : TrackpadGestures,
  window : Window,
  event : RotateEvent,
) -> Unit {
  guard self.rotate_target is Some(id) else { return }
  match window.latest_multi_handlers(id) {
    Some({ rotate: Some(listener), .. }) =>
      window.app.update(() => listener(event, window, window.app))
    _ => self.rotate_target = None
  }
}
