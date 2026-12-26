// 覆盖式滚动条的淡入淡出（macOS 风格）：平时不显示；内容滚动时淡入，停止滚动后保持
// 1 秒再淡出；鼠标停在滚动条区域里、或者正在拖动滑块时一直显示，离开 / 松开后重新
// 计这 1 秒。系统“减少动态效果”（`App::reduce_motion`）时不做渐变：滚动时直接显示，
// 停止 1 秒后直接消失。
//
// 滚动条不是靠事件驱动的：每次绘制时拿 `ScrollHandle` 的偏移和上一次绘制比，变了就算
// 滚动过，所以滚轮、拖动滑块、触摸、`scroll_to` 之类任何改偏移的途径都会让它出现。
// 不透明度是时间的函数（`ScrollbarFade::opacity_at`），只有在渐变中才请求下一帧，停留
// 期间只在 1 秒到点时请求一次，淡出结束后不再请求任何帧，空闲时窗口不会被它唤醒。
//
// 一个 `ScrollHandle` 的纵向和横向滑块共用一个不透明度。
//
// `App::set_scrollbar_visibility(Always)` 切到常显：滑块一直完全显示，不渐变、不请求帧
// （macOS 系统设置里“显示滚动条：总是”，界面测试用它避免动画一直挂着）。

///|
/// 滚动条的显示方式。
#derive(Eq, Debug)
pub(all) enum ScrollbarVisibility {
  /// 平时隐藏，滚动时淡入，停止后淡出（macOS 的“滚动时显示”），默认
  WhenScrolling
  /// 一直完全显示，不渐变，也不请求帧（macOS 的“总是”）
  Always
}

///|
/// 滚动条的显示方式，默认 `WhenScrolling`。
pub fn App::scrollbar_visibility(self : App) -> ScrollbarVisibility {
  self.scrollbar_visibility
}

///|
/// 设置滚动条的显示方式，所有窗口重绘。平台层可以按系统的“显示滚动条”设置调用它；
/// 界面测试设成 `Always`，滚动之后没有淡出的动画挂着。
pub fn App::set_scrollbar_visibility(
  self : App,
  visibility : ScrollbarVisibility,
) -> Unit {
  if self.scrollbar_visibility != visibility {
    self.scrollbar_visibility = visibility
    self.refresh_windows()
  }
}

///|
/// 淡入用的时间（毫秒）。
let scrollbar_fade_in_ms : Double = 120.0

///|
/// 最后一次活动（滚动、悬停、拖动）之后滑块保持完全显示的时间（毫秒）。
let scrollbar_hold_ms : Double = 1000.0

///|
/// 淡出用的时间（毫秒）。
let scrollbar_fade_out_ms : Double = 250.0

///|
/// 鼠标进入滚动条区域（沿容器边缘的一条）算悬停的宽度（逻辑像素）。
let scrollbar_hover_width : Float = 16.0

///|
/// 一个 `ScrollHandle` 上滚动条的显隐状态。
priv struct ScrollbarFade {
  /// 绘制过了：第一次绘制只记下偏移，不算滚动
  mut seen : Bool
  mut last_offset : Float
  mut last_offset_x : Float
  /// 鼠标在滚动条区域里，由鼠标移动监听者维护（`register_scrollbar_hover`）
  mut hovered : Bool
  /// 上次绘制时悬停或拖动着：这期间一直显示，不计停留时间
  mut pinned : Bool
  /// 当前这一轮显示开始的时间和那一刻的不透明度（从淡出一半的状态重新显示时接着往上长）
  mut episode_start : Double
  mut episode_opacity : Double
  /// 最近一次活动的时间；还没出现过为 `None`
  mut last_active : Double?
}

///|
/// 只记下 `scroll` 现在的偏移，不算活动：常显模式下用，之后切回自动隐藏时不会把这期间
/// 的滚动当成刚发生的。
fn ScrollbarFade::sync_offsets(
  self : ScrollbarFade,
  scroll : ScrollHandle,
) -> Unit {
  self.seen = true
  self.last_offset = scroll.offset
  self.last_offset_x = scroll.offset_x
}

///|
fn ScrollbarFade::new() -> ScrollbarFade {
  {
    seen: false,
    last_offset: 0.0,
    last_offset_x: 0.0,
    hovered: false,
    pinned: false,
    episode_start: 0.0,
    episode_opacity: 0.0,
    last_active: None,
  }
}

///|
/// 时刻 `now` 的不透明度（0 到 1）。`reduce` 为真时只有 0 和 1。
fn ScrollbarFade::opacity_at(
  self : ScrollbarFade,
  now : Double,
  reduce : Bool,
) -> Double {
  guard self.last_active is Some(last) else { return 0.0 }
  let deadline = last + scrollbar_hold_ms
  if self.pinned || now < deadline {
    if reduce {
      return 1.0
    }
    let risen = (now - self.episode_start).max(0.0) / scrollbar_fade_in_ms
    return (self.episode_opacity + risen).min(1.0)
  }
  if reduce {
    return 0.0
  }
  let risen = (deadline - self.episode_start).max(0.0) / scrollbar_fade_in_ms
  let at_deadline = (self.episode_opacity + risen).min(1.0)
  (at_deadline - (now - deadline) / scrollbar_fade_out_ms).max(0.0)
}

///|
/// 时刻 `now` 有活动：`pinned` 表示悬停或拖动着（持续显示）。已经在显示（淡入或停留
/// 中）时延长这一轮；已经在淡出或消失了就从当前的不透明度开始新的一轮淡入。
fn ScrollbarFade::activate(
  self : ScrollbarFade,
  now : Double,
  pinned : Bool,
  reduce : Bool,
) -> Unit {
  let continuing = match self.last_active {
    Some(last) => self.pinned || now < last + scrollbar_hold_ms
    None => false
  }
  if !continuing {
    self.episode_opacity = self.opacity_at(now, reduce)
    self.episode_start = now
  }
  self.last_active = Some(now)
  self.pinned = pinned
}

///|
/// 绘制时更新状态，返回这一帧滑块的不透明度，并在还需要重绘的时候请求下一帧。
fn ScrollbarFade::update(
  self : ScrollbarFade,
  scroll : ScrollHandle,
  hovered : Bool,
  window : Window,
) -> Double {
  let now = window.app.now()
  let reduce = window.app.reduce_motion()
  let moved = self.seen &&
    (scroll.offset != self.last_offset || scroll.offset_x != self.last_offset_x)
  self.seen = true
  self.last_offset = scroll.offset
  self.last_offset_x = scroll.offset_x
  let pinned = hovered || scroll.drag is Some(_) || scroll.drag_x is Some(_)
  // 刚结束悬停或拖动也算一次活动：停留时间从这一刻起算
  if moved || pinned || self.pinned {
    self.activate(now, pinned, reduce)
  }
  let opacity = self.opacity_at(now, reduce)
  let deadline = match self.last_active {
    Some(last) => last + scrollbar_hold_ms
    None => now
  }
  if self.pinned {
    if opacity < 1.0 && !reduce {
      window.request_animation_frame()
    }
  } else if now < deadline {
    if opacity < 1.0 && !reduce {
      window.request_animation_frame()
    } else {
      window.request_frame_at(deadline)
    }
  } else if opacity > 0.0 && !reduce {
    window.request_animation_frame()
  }
  opacity
}

///|
/// 滑块的颜色，叠在内容上：继承到的文字颜色 `text` 是深色时用半透明的黑，是浅色（说明底色
/// 是深的）时用半透明的白，拖动时更浓。`opacity` 是淡入淡出的不透明度。
fn scrollbar_color(
  text : @scene.Rgba,
  dragging : Bool,
  opacity : Double,
) -> @scene.Rgba {
  let light_text = text.r * 0.299 + text.g * 0.587 + text.b * 0.114 > 0.5
  let base = @scene.rgb(if light_text { 0xFFFFFFU } else { 0x000000U })
  let alpha : Float = if dragging { 122.0 / 255.0 } else { 71.0 / 255.0 }
  { ..base, a: alpha * Float::from_double(opacity), }
}

///|
/// 鼠标在 `zones`（滚动条所在的边缘区域）里移动时记录悬停，进出时让所在的视图重画：
/// 悬停期间滚动条一直显示。鼠标离开容器或窗口由 `Window::is_hovered` 在绘制时判断。
fn register_scrollbar_hover(
  scroll : ScrollHandle,
  zones : Array[@scene.Bounds],
  hitbox : HitboxId,
  window : Window,
) -> Unit {
  let view = window.painting_view
  window.on_mouse_event((event, phase, window, _) => {
    guard phase is Capture else { return }
    if event is Move(e) {
      let inside = window.is_hovered(hitbox) &&
        zones.iter().any(zone => zone.contains(e.position.x, e.position.y))
      if inside != scroll.fade.hovered {
        scroll.fade.hovered = inside
        window.redraw_view(view)
      }
    }
  })
}

///|
/// 画滚动容器的滚动条：内容超出可视区域的方向各画一个滑块（纵向在 `clip` 右侧，横向
/// 在底部），不透明度按显隐状态淡入淡出，并登记拖动和悬停的监听。`bounds` 是容器
/// 自己的矩形（滑块长度按它换算），`clip` 是滑块沿着走的区域；`horizontal` 为假时
/// 不画横向的。滑块隐藏时仍然可以按住拖动。
fn paint_scrollbars(
  scroll : ScrollHandle,
  clip : @scene.Bounds,
  bounds : @scene.Bounds,
  hitbox : HitboxId,
  window : Window,
  horizontal~ : Bool = true,
) -> Unit {
  let vertical : (@scene.Bounds, @scene.Bounds)? = match scrollbar_track(clip) {
    Some(track) =>
      match scrollbar_thumb(track, bounds.height, scroll) {
        Some(thumb) => Some((track, thumb))
        None => None
      }
    None => None
  }
  let across : (@scene.Bounds, @scene.Bounds)? = if horizontal {
    match scrollbar_track_x(clip) {
      Some(track) =>
        match scrollbar_thumb_x(track, bounds.width, scroll) {
          Some(thumb) => Some((track, thumb))
          None => None
        }
      None => None
    }
  } else {
    None
  }
  if vertical is None && across is None {
    return
  }
  let zones = []
  if vertical is Some(_) {
    zones.push(
      @scene.Bounds::new(
        clip.right() - scrollbar_hover_width,
        clip.y,
        scrollbar_hover_width,
        clip.height,
      ),
    )
  }
  if across is Some(_) {
    zones.push(
      @scene.Bounds::new(
        clip.x,
        clip.bottom() - scrollbar_hover_width,
        clip.width,
        scrollbar_hover_width,
      ),
    )
  }
  let always = window.app.scrollbar_visibility is Always
  let opacity = if always {
    // 常显：不渐变、不请求帧；记下偏移，切回自动隐藏时不会误当成刚滚动过
    scroll.fade.sync_offsets(scroll)
    1.0
  } else {
    let hovered = scroll.fade.hovered && window.is_hovered(hitbox)
    scroll.fade.update(scroll, hovered, window)
  }
  let text = window.inherited_text_color(window.text_style().color)
  if vertical is Some((track, thumb)) {
    if opacity > 0.0 {
      window.paint_quad(
        thumb,
        background=scrollbar_color(text, scroll.is_dragging(), opacity),
        corner_radii=@scene.Corners::all(scrollbar_width / 2.0),
      )
    }
    register_scrollbar_drag(scroll, track, thumb, hitbox, window)
  }
  if across is Some((track, thumb)) {
    if opacity > 0.0 {
      window.paint_quad(
        thumb,
        background=scrollbar_color(text, scroll.is_dragging_x(), opacity),
        corner_radii=@scene.Corners::all(scrollbar_width / 2.0),
      )
    }
    register_scrollbar_drag_x(scroll, track, thumb, hitbox, window)
  }
  if !always {
    register_scrollbar_hover(scroll, zones, hitbox, window)
  }
}
