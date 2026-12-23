///|
priv enum ScrollOwner {
  Container(ScrollHandle, String)
  Editor(Int32)
}

///|
fn ScrollOwner::same(self : ScrollOwner, other : ScrollOwner) -> Bool {
  match (self, other) {
    (Container(a, x), Container(b, y)) => physical_equal(a, b) && x == y
    (Editor(a), Editor(b)) => a == b
    _ => false
  }
}

///|
priv struct ScrollMotion {
  owner : ScrollOwner
  phase : DispatchPhase
  mut hitbox : HitboxId
  mut apply : (ScrollWheelEvent, Bool, Window, App) -> Unit
}

///|
/// 登记滚动内容的监听者。回调的第二个参数表示这次位移是抬手后的惯性。
/// 消费位移时调用 `stop_propagation`。普通手势请用 `Div::on_scroll_wheel`。
/// 同一滚动句柄在同一阶段有多个监听者时，用不同的 `id` 区分。
pub fn Window::on_content_scroll(
  self : Window,
  handle : ScrollHandle,
  hitbox : HitboxId,
  phase : DispatchPhase,
  apply : (ScrollWheelEvent, Bool, Window, App) -> Unit,
  id~ : String = "",
) -> Unit {
  self.register_content_scroll(Container(handle, id), hitbox, phase, apply)
}

///|
fn Window::register_content_scroll(
  self : Window,
  owner : ScrollOwner,
  hitbox : HitboxId,
  phase : DispatchPhase,
  apply : (ScrollWheelEvent, Bool, Window, App) -> Unit,
) -> Unit {
  if self.inert {
    return
  }
  // 重画会分配新命中编号。缓存重放则连同原监听者和命中编号一起沿用。
  if self.scroll_motion is Some(target) &&
    target.owner.same(owner) &&
    target.phase == phase {
    target.hitbox = hitbox
    target.apply = apply
  }
  self.on_mouse_event((event, pass, window, app) => {
    guard pass == phase && event is ScrollWheel(e) && window.is_hovered(hitbox) else {
      return
    }
    apply(e, false, window, app)
    if !window.propagate {
      if window.tracking_scroll {
        window.scroll_motion = Some({ owner, phase, hitbox, apply, })
      }
      // 抬手后的惯性也会记上，下一次触摸开始时清掉
      window.multi.scrolled = true
    }
  })
}

///|
/// 分发一次滚动，返回画面有没有因此要重画。自己推算惯性的宿主（iOS、鸿蒙）靠它停下来：
/// 内容到头、手指下没有能滚的东西时是 `false`，再推算下去画面不动，却会把接下来的点按
/// 当成“按停惯性”吞掉。
///
/// 不看 `stop_propagation`：菜单的背景层会拦下滚动但什么也没动，自己处理滚动的元素也可能
/// 不拦。之前已经有别的重画请求（比如在播动画）不影响结果。
pub fn Window::dispatch_scroll(self : Window, event : ScrollWheelEvent) -> Bool {
  let before = self.redraw_requests
  self.dispatch_mouse_event(ScrollWheel(event))
  self.redraw_requests != before
}

///|
/// 触屏宿主将手指和惯性分别交付。手指移动时记下实际消费位移的内容，
/// 抬手时返回它是否可接收惯性。惯性期间只调用该内容的监听者，返回是否消费。
/// 宿主在惯性结束或取消时再交付一次 `momentum=true` 的 `Ended`，释放目标。
pub fn Window::dispatch_touch_scroll(
  self : Window,
  event : ScrollWheelEvent,
  momentum~ : Bool = false,
) -> Bool {
  if !momentum {
    if event.touch_phase != Ended {
      self.scroll_motion = None
    }
    self.tracking_scroll = event.touch_phase == Moved
    self.dispatch_mouse_event(ScrollWheel(event))
    self.tracking_scroll = false
    if event.touch_phase == Ended {
      self.mouse_exited()
    }
    return self.scroll_motion is Some(_)
  }
  // 不产生悬停，也不把惯性转交给祖先、复用同一位置的新页面或覆盖层。
  self.input_reveal.track_scroll(event)
  if event.touch_phase == Moved && self.scroll_motion is Some(target) {
    for i = self.hitboxes.length() - 1; i >= 0; i = i - 1 {
      let box = self.hitboxes[i]
      if !box.contains(event.position) {
        continue
      }
      if box.id == target.hitbox.0 {
        let translated = match box.inverse {
          None => event
          Some(inverse) => {
            let (x, y) = inverse.apply(event.position.x, event.position.y)
            { ..event, position: { x, y, }, }
          }
        }
        let consumed = self.app.update(() => {
          self.propagate = true
          (target.apply)(translated, true, self, self.app)
          !self.propagate
        })
        if consumed {
          return true
        }
        break
      }
      if box.occlude {
        break
      }
    }
  }
  self.scroll_motion = None
  false
}
