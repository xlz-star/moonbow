// 可以由外层拨动的滚动内容：下拉刷新、回弹、嵌套滚动都要知道“这段位移内容用掉了
// 多少”，剩下的才归自己。普通滚动容器和 `uniform_list` 的位置在 `ScrollHandle` 里，
// 行高不一的 `list` 在 `ListState` 里，网格在 `GridState` 里，它们都实现这个接口。

///|
/// 能被外层拨动的滚动内容。位移都是正的往末尾、负的往开头。
pub(open) trait ScrollTarget {
  /// 滚 `delta` 能用掉多少，符号和 `delta` 相同，只算不滚。
  fn scroll_room(Self, Float) -> Float
  /// 滚 `delta`，返回实际用掉的，和 `scroll_room` 给出的相同；剩下的由调用方处理。
  fn scroll_content(Self, Float) -> Float
  /// 能滚的总距离（内容比可视区域长出多少），按最近一帧的布局。
  fn scroll_range(Self) -> Float
  /// 登记滚动监听用的句柄，认出“还是同一个滚动内容”，见 `Window::on_content_scroll`。
  fn scroll_key(Self) -> ScrollHandle
}

///|
pub impl ScrollTarget for ScrollHandle with fn scroll_room(self, delta) {
  let requested = self.offset + delta
  let next = requested.clamp(min=0.0, max=self.max_offset)
  // 只有夹紧会剩下没用完的位移；一律相减会留下舍入的零头
  if next == requested {
    delta
  } else {
    next - self.offset
  }
}

///|
pub impl ScrollTarget for ScrollHandle with fn scroll_content(self, delta) {
  let used = ScrollTarget::scroll_room(self, delta)
  self.offset = (self.offset + delta).clamp(min=0.0, max=self.max_offset)
  used
}

///|
pub impl ScrollTarget for ScrollHandle with fn scroll_range(self) {
  self.max_offset
}

///|
pub impl ScrollTarget for ScrollHandle with fn scroll_key(self) {
  self
}

///|
/// 只看测得的高度；碰到没测过的项时当它够滚，下一帧量出来再收回。
pub impl ScrollTarget for ListState with fn scroll_room(self, delta) {
  if self.count == 0 || delta == 0.0 {
    return 0.0
  }
  if delta < 0.0 {
    let wanted = -delta
    let mut room = self.offset
    let mut i = self.top.min(self.count) - 1
    while room < wanted && i >= 0 {
      let h = self.heights[i]
      if h < 0.0 {
        return delta
      }
      room += h
      i -= 1
    }
    return -room.clamp(min=0.0, max=wanted)
  }
  if self.follow_tail || self.at_end {
    return 0.0
  }
  let mut room = -self.offset - self.viewport
  let mut i = self.top.max(0)
  while room < delta && i < self.count {
    let h = self.heights[i]
    if h < 0.0 {
      return delta
    }
    room += h
    i += 1
  }
  room.clamp(min=0.0, max=delta)
}

///|
pub impl ScrollTarget for ListState with fn scroll_content(self, delta) {
  let used = ScrollTarget::scroll_room(self, delta)
  if used < 0.0 {
    self.at_end = false
    self.follow_tail = false
    self.offset += used
  } else if used > 0.0 {
    // 到末尾时把多出来的也加上：下一帧排到末尾后贴齐，`Bottom` 对齐时接着跟随
    self.offset += delta
  }
  used
}

///|
pub impl ScrollTarget for ListState with fn scroll_range(self) {
  self.scroll.max_offset
}

///|
pub impl ScrollTarget for ListState with fn scroll_key(self) {
  self.scroll
}

///|
pub impl ScrollTarget for GridState with fn scroll_room(self, delta) {
  ScrollTarget::scroll_room(self.scroll, delta)
}

///|
pub impl ScrollTarget for GridState with fn scroll_content(self, delta) {
  ScrollTarget::scroll_content(self.scroll, delta)
}

///|
pub impl ScrollTarget for GridState with fn scroll_range(self) {
  self.scroll.max_offset
}

///|
pub impl ScrollTarget for GridState with fn scroll_key(self) {
  self.scroll
}
