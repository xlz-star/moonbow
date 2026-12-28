// 录下一段绘制结果，隔任意多帧再重放，见 `Window::record_paint`。

///|
/// 录制里连续的一段图元，连同用到的图片和矢量图形。
priv struct PaintPart {
  scene : @scene.SceneRecording
  images : Array[ImageTexture]
  pages : @scene.RecordedPages
  /// 画在哪些共享元素里面，从外到内
  tags : Array[String]
}

///|
/// 录制里的一个共享元素（`shared_element`）。
pub struct SharedMark {
  tag : String
  /// 录制时的位置（设备像素，窗口坐标）
  bounds : @scene.Bounds
  /// 圆角（设备像素）
  radius : Float
}

///|
/// 一段绘制结果，连同里面用到的图片和矢量图形，见 `Window::record_paint`。
struct PaintRecording {
  parts : Array[PaintPart]
  shared : Array[SharedMark]
}

///|
/// 录制里的共享元素，按绘制顺序。只有 `Window::capture_paint` 录下的才有。
pub fn PaintRecording::shared_elements(
  self : PaintRecording,
) -> ArrayView[SharedMark] {
  self.shared[:]
}

///|
/// 正在录制的一段：遇到共享元素就断开，单独成段。
priv struct PaintCapture {
  mut mark : @scene.SceneMark
  parts : Array[PaintPart]
  tags : Array[String]
  shared : Array[SharedMark]
}

///|
/// 把上次断开以来画的图元收成一段。
fn PaintCapture::cut(self : PaintCapture, window : Window) -> Unit {
  self.parts.push(window.record_part(self.mark, self.tags.copy()))
  self.mark = window.scene.mark()
}

///|
/// 录下共享元素 `tag`，`bounds` 是它的范围（局部坐标，逻辑像素）。
fn PaintCapture::element(
  self : PaintCapture,
  window : Window,
  tag : String,
  bounds : @scene.Bounds,
  radius : Float,
  paint : () -> Unit,
) -> Unit {
  self.cut(window)
  self.tags.push(tag)
  self.shared.push({
    tag,
    bounds: window.device(window.transform.map_bounds(bounds)),
    radius: radius * window.scale,
  })
  paint()
  self.cut(window)
  self.tags.pop() |> ignore
}

///|
fn Window::record_part(
  self : Window,
  mark : @scene.SceneMark,
  tags : Array[String],
) -> PaintPart {
  let scene = self.scene.record_since(mark)
  let images = []
  for sprite in scene.images() {
    if self.images.textures.get(sprite.image) is Some(texture) {
      images.push(texture)
    }
  }
  { scene, images, pages: self.atlas.recorded_pages(scene), tags, }
}

///|
/// 录下 `mark`（`Window::scene` 的 `Scene::mark`）之后画的图元，可以隔任意多帧再用
/// `Window::replay_recording` 重放。录制持有其中图片和矢量图形的像素：即使期间它们被
/// 淘汰，重放时也不会变成空白。只在同一个窗口里有效。
pub fn Window::record_paint(
  self : Window,
  mark : @scene.SceneMark,
) -> PaintRecording {
  { parts: [self.record_part(mark, [])], shared: [], }
}

///|
/// 执行 `paint` 并录下它画的图元，同 `Window::record_paint`；里面的共享元素
/// （`shared_element`）单独成段，之后可以用 `Window::replay_recording` 的 `without`
/// 跳过，用 `Window::replay_shared` 单独画。页面转场用它让共享元素离开页面飞行。
pub fn Window::capture_paint(
  self : Window,
  paint : () -> Unit,
) -> PaintRecording {
  let capture : PaintCapture = {
    mark: self.scene.mark(),
    parts: [],
    tags: [],
    shared: [],
  }
  let outer = self.shared.capture
  self.shared.capture = Some(capture)
  paint()
  self.shared.capture = outer
  capture.cut(self)
  { parts: capture.parts, shared: capture.shared, }
}

///|
/// 把 `Window::record_paint` 录下的图元画进当前场景，见 `@scene.Scene::replay`。
/// `without` 里的共享元素连同它们里面的内容不画。
pub fn Window::replay_recording(
  self : Window,
  recording : PaintRecording,
  without~ : Array[String] = [],
) -> Unit {
  for part in recording.parts {
    if !part.tags.iter().any(tag => without.contains(tag)) {
      self.replay_part(part)
    }
  }
}

///|
/// 只画录制里的共享元素 `tag`。`flying` 是这次单独画的全部标签：`tag` 里面嵌着的共享
/// 元素如果也在其中，就由它自己那次画。
pub fn Window::replay_shared(
  self : Window,
  recording : PaintRecording,
  tag : String,
  flying : Array[String],
) -> Unit {
  for part in recording.parts {
    let mut owner : String? = None
    for name in part.tags {
      if flying.contains(name) {
        owner = Some(name)
      }
    }
    if owner == Some(tag) {
      self.replay_part(part)
    }
  }
}

///|
fn Window::replay_part(self : Window, part : PaintPart) -> Unit {
  let images = self.images
  for texture in part.images {
    if images.textures.contains(texture.id) {
      continue
    }
    self.atlas.restore_image(texture.id, texture.data)
    images.textures.set(texture.id, texture)
    self.app.images.bytes += image_bytes(texture.data)
    // 页面重新显示时接着用，不必重新加载
    let entry = texture.entry
    if !entry.released &&
      entry.texture is None &&
      texture.version == entry.wanted {
      entry.texture = Some(texture)
      entry.error = None
      entry.waiting = None
    } else {
      images.retired.push(texture)
    }
  }
  self.atlas.restore_pages(part.pages, part.scene)
  self.scene.replay(part.scene)
}
