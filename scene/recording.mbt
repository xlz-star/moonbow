// 录制和重放一段图元：缓存视图没有变化时，沿用上一帧录下的图元。

///|
/// 场景在某一时刻已经插入的图元位置，见 `Scene::record_since`。
struct SceneMark {
  quads : Int32
  gradient_quads : Int32
  shadows : Int32
  backdrops : Int32
  sprites : Int32
  path_sprites : Int32
  gradient_sprites : Int32
  paths : Int32
  polychrome_sprites : Int32
  images : Int32
  batches : Int32
  /// 最后一批当时的长度：之后插入的同类图元会并进这一批
  last_len : Int32
}

///|
pub fn Scene::mark(self : Scene) -> SceneMark {
  self.flush_batch()
  {
    quads: self.quads.length(),
    gradient_quads: self.gradient_quads.length(),
    shadows: self.shadows.length(),
    backdrops: self.backdrops.length(),
    sprites: self.sprites.length(),
    path_sprites: self.path_sprites.length(),
    gradient_sprites: self.gradient_sprites.length(),
    paths: self.paths.length(),
    polychrome_sprites: self.polychrome_sprites.length(),
    images: self.images.length(),
    batches: self.batches.length(),
    last_len: match self.batches.last() {
      Some(batch) => batch.len
      None => 0
    },
  }
}

///|
/// 录下的一段图元，按插入顺序保存，见 `Scene::replay`。
struct SceneRecording {
  quads : Array[Quad]
  gradient_quads : Array[GradientQuad]
  shadows : Array[Shadow]
  backdrops : Array[BackdropBlur]
  sprites : Array[MonochromeSprite]
  path_sprites : Array[PathSprite]
  gradient_sprites : Array[PathSprite]
  paths : Array[PathPrimitive]
  polychrome_sprites : Array[PolychromeSprite]
  images : Array[ImageSprite]
  /// 插入顺序：（图元种类，连续几个）
  runs : Array[(PrimitiveKind, Int32)]
}

///|
/// 录下的图片图元。
pub fn SceneRecording::images(self : SceneRecording) -> ArrayView[ImageSprite] {
  self.images[:]
}

///|
/// 复制 `mark` 之后插入的图元。
pub fn Scene::record_since(self : Scene, mark : SceneMark) -> SceneRecording {
  self.flush_batch()
  let runs = []
  if mark.batches > 0 {
    let last = self.batches[mark.batches - 1]
    if last.len > mark.last_len {
      runs.push((last.kind, last.len - mark.last_len))
    }
  }
  for i in mark.batches..<self.batches.length() {
    let batch = self.batches[i]
    runs.push((batch.kind, batch.len))
  }
  {
    quads: self.quads[mark.quads:].to_owned(),
    gradient_quads: self.gradient_quads[mark.gradient_quads:].to_owned(),
    shadows: self.shadows[mark.shadows:].to_owned(),
    backdrops: self.backdrops[mark.backdrops:].to_owned(),
    sprites: self.sprites[mark.sprites:].to_owned(),
    path_sprites: self.path_sprites[mark.path_sprites:].to_owned(),
    gradient_sprites: self.gradient_sprites[mark.gradient_sprites:].to_owned(),
    paths: self.paths[mark.paths:].to_owned(),
    polychrome_sprites: self.polychrome_sprites[mark.polychrome_sprites:].to_owned(),
    images: self.images[mark.images:].to_owned(),
    runs,
  }
}

///|
/// 按录下的顺序把图元插回场景，同类图元照常和前面的批次合并。录下的图元已经
/// 乘过当时的不透明度、和当时的遮罩求过交集，重放时原样插入，不再乘当前的
/// 不透明度。
pub fn Scene::replay(self : Scene, recording : SceneRecording) -> Unit {
  let mut quad = 0
  let mut gradient_quad = 0
  let mut shadow = 0
  let mut backdrop = 0
  let mut sprite = 0
  let mut path_sprite = 0
  let mut gradient_sprite = 0
  let mut path = 0
  let mut polychrome = 0
  let mut image = 0
  for run in recording.runs {
    let (kind, n) = run
    match kind {
      BeginLayer | EndLayer(_) => {
        self.has_layers = true
        self.push_run(kind, 0, n)
      }
      Quad => {
        self.push_run(kind, self.quads.length(), n)
        for i in quad..<(quad + n) {
          self.quads.push(recording.quads[i])
        }
        quad += n
      }
      GradientQuad => {
        self.push_run(kind, self.gradient_quads.length(), n)
        for i in gradient_quad..<(gradient_quad + n) {
          self.gradient_quads.push(recording.gradient_quads[i])
        }
        gradient_quad += n
      }
      Shadow => {
        self.push_run(kind, self.shadows.length(), n)
        for i in shadow..<(shadow + n) {
          self.shadows.push(recording.shadows[i])
        }
        shadow += n
      }
      BackdropBlur => {
        self.push_run(kind, self.backdrops.length(), n)
        for i in backdrop..<(backdrop + n) {
          self.backdrops.push(recording.backdrops[i])
        }
        backdrop += n
      }
      MonochromeSprite(_) => {
        self.push_run(kind, self.sprites.length(), n)
        for i in sprite..<(sprite + n) {
          self.sprites.push(recording.sprites[i])
        }
        sprite += n
      }
      PathSprite(_) => {
        self.push_run(kind, self.path_sprites.length(), n)
        for i in path_sprite..<(path_sprite + n) {
          self.path_sprites.push(recording.path_sprites[i])
        }
        path_sprite += n
      }
      Path => {
        self.push_run(kind, self.paths.length(), n)
        for i in path..<(path + n) {
          self.paths.push(recording.paths[i])
        }
        path += n
      }
      GradientSprite(_) => {
        self.push_run(kind, self.gradient_sprites.length(), n)
        for i in gradient_sprite..<(gradient_sprite + n) {
          self.gradient_sprites.push(recording.gradient_sprites[i])
        }
        gradient_sprite += n
      }
      PolychromeSprite(_) => {
        self.push_run(kind, self.polychrome_sprites.length(), n)
        for i in polychrome..<(polychrome + n) {
          self.polychrome_sprites.push(recording.polychrome_sprites[i])
        }
        polychrome += n
      }
      Image(_) => {
        self.push_run(kind, self.images.length(), n)
        for i in image..<(image + n) {
          self.images.push(recording.images[i])
        }
        image += n
      }
    }
  }
}

///|
/// 将 mark 之后的图元整体变换，再裁到窗口坐标的 clip。原始录制保持不变。
/// 图元自己的遮罩仍在局部坐标里，只有窗口裁剪随页面一起移动。
pub fn Scene::transform_since(
  self : Scene,
  mark : SceneMark,
  transform : Transform,
  clip : ContentMask,
) -> Unit {
  let placed = (t : Transform) => {
    if t.is_identity() {
      transform
    } else {
      t.then(transform)
    }
  }
  let clipped = (m : ContentMask) => {
    if physical_equal(m, unmasked) {
      clip
    } else {
      transform.map_mask(m).intersect(clip)
    }
  }
  for i in mark.quads..<self.quads.length() {
    let p = self.quads[i]
    self.quads[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.gradient_quads..<self.gradient_quads.length() {
    let p = self.gradient_quads[i]
    self.gradient_quads[i] = {
      ..p,
      quad: {
        ..p.quad,
        transform: placed(p.quad.transform),
        clip: clipped(p.quad.clip),
      },
    }
  }
  for i in mark.shadows..<self.shadows.length() {
    let p = self.shadows[i]
    self.shadows[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.backdrops..<self.backdrops.length() {
    let p = self.backdrops[i]
    self.backdrops[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.sprites..<self.sprites.length() {
    let p = self.sprites[i]
    self.sprites[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.path_sprites..<self.path_sprites.length() {
    let p = self.path_sprites[i]
    self.path_sprites[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.gradient_sprites..<self.gradient_sprites.length() {
    let p = self.gradient_sprites[i]
    self.gradient_sprites[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.paths..<self.paths.length() {
    let p = self.paths[i]
    self.paths[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.polychrome_sprites..<self.polychrome_sprites.length() {
    let p = self.polychrome_sprites[i]
    self.polychrome_sprites[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
  for i in mark.images..<self.images.length() {
    let p = self.images[i]
    self.images[i] = {
      ..p,
      transform: placed(p.transform),
      clip: clipped(p.clip),
    }
  }
}

///|
/// 将 mark 之后的图元整体平移 (`dx`, `dy`) 设备像素。没有变换的图元直接改位置，整数平移后仍按
/// 1:1 纹素采样，文字不会变糊。
fn Scene::translate_since(
  self : Scene,
  mark : SceneMark,
  dx : Float,
  dy : Float,
) -> Unit {
  let shift = (b : Bounds) => { ..b, x: b.x + dx, y: b.y + dy, }
  let shift_mask = (m : ContentMask) => {
    if physical_equal(m, unmasked) {
      m
    } else {
      { ..m, bounds: shift(m.bounds), }
    }
  }
  let move_ = Transform::translate(dx, dy)
  // 有变换的图元位置和遮罩在局部坐标里，只改变换；没有变换的反过来
  let bounds = (t : Transform, b : Bounds) => {
    if t.is_identity() {
      shift(b)
    } else {
      b
    }
  }
  let mask = (t : Transform, m : ContentMask) => {
    if t.is_identity() {
      shift_mask(m)
    } else {
      m
    }
  }
  let transform = (t : Transform) => {
    if t.is_identity() {
      t
    } else {
      t.then(move_)
    }
  }
  for i in mark.quads..<self.quads.length() {
    let p = self.quads[i]
    self.quads[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.gradient_quads..<self.gradient_quads.length() {
    let { quad: p, gradient_bounds, } = self.gradient_quads[i]
    self.gradient_quads[i] = {
      quad: {
        ..p,
        bounds: bounds(p.transform, p.bounds),
        content_mask: mask(p.transform, p.content_mask),
        transform: transform(p.transform),
        clip: shift_mask(p.clip),
      },
      gradient_bounds: bounds(p.transform, gradient_bounds),
    }
  }
  for i in mark.shadows..<self.shadows.length() {
    let p = self.shadows[i]
    self.shadows[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.backdrops..<self.backdrops.length() {
    let p = self.backdrops[i]
    self.backdrops[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.sprites..<self.sprites.length() {
    let p = self.sprites[i]
    self.sprites[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.path_sprites..<self.path_sprites.length() {
    let p = self.path_sprites[i]
    self.path_sprites[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      gradient_bounds: bounds(p.transform, p.gradient_bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.gradient_sprites..<self.gradient_sprites.length() {
    let p = self.gradient_sprites[i]
    self.gradient_sprites[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      gradient_bounds: bounds(p.transform, p.gradient_bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.paths..<self.paths.length() {
    let p = self.paths[i]
    let moves = p.transform.is_identity()
    self.paths[i] = {
      ..p,
      x: if moves {
        p.x + dx
      } else {
        p.x
      },
      y: if moves {
        p.y + dy
      } else {
        p.y
      },
      gradient_bounds: bounds(p.transform, p.gradient_bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.polychrome_sprites..<self.polychrome_sprites.length() {
    let p = self.polychrome_sprites[i]
    self.polychrome_sprites[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
  for i in mark.images..<self.images.length() {
    let p = self.images[i]
    self.images[i] = {
      ..p,
      bounds: bounds(p.transform, p.bounds),
      content_mask: mask(p.transform, p.content_mask),
      transform: transform(p.transform),
      clip: shift_mask(p.clip),
    }
  }
}

///|
/// 把 mark 之后插入的图元搬到 `target` 末尾，并整体平移 (`dx`, `dy`) 设备像素；本场景恢复到
/// mark 时的样子。超出窗口的弹层照常画进窗口的场景，再用它分到弹层窗口自己的场景里。
pub fn Scene::move_since(
  self : Scene,
  mark : SceneMark,
  target : Scene,
  dx : Float,
  dy : Float,
) -> Unit {
  let recording = self.record_since(mark)
  self.quads.truncate(mark.quads)
  self.gradient_quads.truncate(mark.gradient_quads)
  self.shadows.truncate(mark.shadows)
  self.backdrops.truncate(mark.backdrops)
  self.sprites.truncate(mark.sprites)
  self.path_sprites.truncate(mark.path_sprites)
  self.gradient_sprites.truncate(mark.gradient_sprites)
  self.paths.truncate(mark.paths)
  self.polychrome_sprites.truncate(mark.polychrome_sprites)
  self.images.truncate(mark.images)
  self.batches.truncate(mark.batches)
  if mark.batches > 0 {
    let last = self.batches[mark.batches - 1]
    self.batches[mark.batches - 1] = { ..last, len: mark.last_len, }
  }
  if self.has_layers {
    self.has_layers = self.batches
      .iter()
      .any(batch => batch.kind is (BeginLayer | EndLayer(_)))
  }
  let start = target.mark()
  target.replay(recording)
  target.translate_since(start, dx, dy)
}
