///|
/// 根纹理保留最后一次滤镜或图层合成后的像素。Scene 下一帧会清空重建，
/// 这里只保留参与这段绘制的不可变图元和批次顺序，不持有 Scene 的切片。
priv struct BackdropCache {
  mut background : @scene.Rgba
  batches : Array[@scene.PrimitiveBatch]
  quads : Array[@scene.Quad]
  gradient_quads : Array[@scene.GradientQuad]
  shadows : Array[@scene.Shadow]
  backdrops : Array[@scene.BackdropBlur]
  sprites : Array[@scene.MonochromeSprite]
  path_sprites : Array[@scene.PathSprite]
  gradient_sprites : Array[@scene.PathSprite]
  paths : Array[@scene.PathPrimitive]
  colors : Array[@scene.PolychromeSprite]
  images : Array[@scene.ImageSprite]
  samples : Array[GlassSample]
  mut damage : @scene.Bounds
}

///|
fn BackdropCache::new(background : @scene.Rgba) -> BackdropCache {
  {
    background,
    batches: [],
    quads: [],
    gradient_quads: [],
    shadows: [],
    backdrops: [],
    sprites: [],
    path_sprites: [],
    gradient_sprites: [],
    paths: [],
    colors: [],
    images: [],
    samples: [],
    damage: @scene.Bounds::new(0, 0, 0, 0),
  }
}

///|
fn join_area(a : @scene.Bounds, b : @scene.Bounds) -> @scene.Bounds {
  if a.is_empty() {
    return b
  }
  let x = a.x.min(b.x)
  let y = a.y.min(b.y)
  @scene.Bounds::new(
    x,
    y,
    a.right().max(b.right()) - x,
    a.bottom().max(b.bottom()) - y,
  )
}

///|
// 与着色器的 edge_margin 一致。在局部坐标扩展后再映射，保留抗锯齿边缘。
fn damage_bounds(b : @scene.Bounds, t : @scene.Transform) -> @scene.Bounds {
  let r = if t.is_identity() {
    b
  } else {
    let scale = (t.a * t.d - t.b * t.c).abs().sqrt().max(0.001)
    t.map_bounds(b.dilate(0.5 + 1.0 / scale))
  }
  @scene.Bounds::new(
    r.x.floor() - 2,
    r.y.floor() - 2,
    r.width.ceil() + 5,
    r.height.ceil() + 5,
  )
}

///|
fn[T : Eq] BackdropCache::update_items(
  self : BackdropCache,
  saved : Array[T],
  current : ArrayView[T],
  bounds : (T) -> @scene.Bounds,
) -> Bool {
  if saved.length() != current.length() {
    // 数量变化时已按绘制顺序计算失效范围，不能再按错位的数组下标比较。
    let mut first = 0
    let common = saved.length().min(current.length())
    while first < common && saved[first] == current[first] {
      first += 1
    }
    saved.truncate(first)
    saved.append(current[first:])
    return false
  }
  let mut same = true
  for i, item in current {
    if item != saved[i] {
      if self.damage != @scene.unbounded {
        self.damage = join_area(
          self.damage,
          join_area(bounds(saved[i]), bounds(item)),
        )
      }
      saved[i] = item
      same = false
    }
  }
  same
}

///|
/// 从末尾跳过不再被采样的前景。最后一个特效必定已回到根层，嵌套组内的
/// 模糊以及相邻的多次模糊都必须把此前的完整绘制顺序算在内。
fn BackdropCache::update(
  self : BackdropCache,
  scene : @scene.Scene,
  background : @scene.Rgba,
) -> Bool {
  let batches = scene.batches()
  let mut end = batches.length()
  let mut quads = scene.quads().length()
  let mut gradient_quads = scene.gradient_quads().length()
  let mut shadows = scene.shadows().length()
  let mut sprites = scene.sprites().length()
  let mut path_sprites = scene.path_sprites().length()
  let mut gradient_sprites = scene.gradient_sprites().length()
  let mut paths = scene.paths().length()
  let mut colors = scene.polychrome_sprites().length()
  let mut images = scene.images().length()
  while end > 0 {
    let batch = batches[end - 1]
    match batch.kind {
      BeginLayer | EndLayer(_) | BackdropBlur => break
      Quad => quads = batch.start
      GradientQuad => gradient_quads = batch.start
      Shadow => shadows = batch.start
      MonochromeSprite(_) => sprites = batch.start
      PathSprite(_) => path_sprites = batch.start
      GradientSprite(_) => gradient_sprites = batch.start
      Path => paths = batch.start
      PolychromeSprite(_) => colors = batch.start
      Image(_) => images = batch.start
    }
    end -= 1
  }
  let runs = batches[:end]
  let reordered = self.batches[:] != runs
  let mut same = self.background == background && !reordered
  self.damage = if self.background == background &&
    !scene.has_layers() &&
    self.backdrops.length() == scene.backdrops().length() {
    @scene.Bounds::new(0, 0, 0, 0)
  } else {
    @scene.unbounded
  }
  self.background = background
  let (head, limit) = if reordered && self.damage != @scene.unbounded {
    // 只比较同一绘制位置上的图元。插入一位数字时，后续各批的 start
    // 都会改变，但这些文字、底栏和图表本身仍可以复用。
    let head = self.common_items(scene, runs, reverse=false)
    // 连续重复的半透明图元不能同时计入公共首尾，否则会漏掉增删的一次混合。
    let old_len = item_count(self.batches[:])
    let new_len = item_count(runs)
    let tail = self
      .common_items(scene, runs, reverse=true)
      .min(old_len.min(new_len) - head)
    self.damage_runs(self.batches[:], head, old_len - tail)
    (head, new_len - tail)
  } else {
    (0, 0)
  }
  // 每个数组都要更新，不可因前一项不相等而短路。
  same = self.update_items(self.backdrops, scene.backdrops(), b => {
      damage_bounds(b.bounds, b.transform)
    }) &&
    same
  same = self.update_items(self.quads, scene.quads()[:quads], q => {
      damage_bounds(q.bounds, q.transform)
    }) &&
    same
  same = self.update_items(
      self.gradient_quads,
      scene.gradient_quads()[:gradient_quads],
      g => damage_bounds(g.quad.bounds, g.quad.transform),
    ) &&
    same
  same = self.update_items(self.shadows, scene.shadows()[:shadows], s => {
      damage_bounds(s.visible_bounds(), s.transform)
    }) &&
    same
  same = self.update_items(self.sprites, scene.sprites()[:sprites], s => {
      damage_bounds(s.bounds, s.transform)
    }) &&
    same
  same = self.update_items(
      self.path_sprites,
      scene.path_sprites()[:path_sprites],
      p => damage_bounds(p.bounds, p.transform),
    ) &&
    same
  same = self.update_items(
      self.gradient_sprites,
      scene.gradient_sprites()[:gradient_sprites],
      p => damage_bounds(p.bounds, p.transform),
    ) &&
    same
  same = self.update_items(self.paths, scene.paths()[:paths], p => {
      damage_bounds(p.bounds(), p.transform)
    }) &&
    same
  same = self.update_items(self.colors, scene.polychrome_sprites()[:colors], s => {
      damage_bounds(s.bounds, s.transform)
    }) &&
    same
  same = self.update_items(self.images, scene.images()[:images], s => {
      damage_bounds(s.bounds, s.transform)
    }) &&
    same
  if reordered {
    self.damage_runs(runs, head, limit)
    self.batches.clear()
    self.batches.append(runs)
  }
  same
}

///|
fn item_count(runs : ArrayView[@scene.PrimitiveBatch]) -> Int32 {
  let mut count = 0
  for batch in runs {
    count += batch.len
  }
  count
}

///|
// 批次种类包含图集页、图片编号和透明度。只在批次结构改变时走这里。
fn BackdropCache::common_items(
  self : BackdropCache,
  scene : @scene.Scene,
  runs : ArrayView[@scene.PrimitiveBatch],
  reverse~ : Bool,
) -> Int32 {
  let mut count = 0
  for i in 0..<self.batches.length().min(runs.length()) {
    let a = self.batches[if reverse {
        self.batches.length() - 1 - i
      } else {
        i
      }]
    let b = runs[if reverse { runs.length() - 1 - i } else { i }]
    if a.kind != b.kind {
      break
    }
    for j in 0..<a.len.min(b.len) {
      let x = a.start + (if reverse { a.len - 1 - j } else { j })
      let y = b.start + (if reverse { b.len - 1 - j } else { j })
      let same = match a.kind {
        Quad => self.quads[x] == scene.quads()[y]
        GradientQuad => self.gradient_quads[x] == scene.gradient_quads()[y]
        Shadow => self.shadows[x] == scene.shadows()[y]
        BackdropBlur => self.backdrops[x] == scene.backdrops()[y]
        MonochromeSprite(_) => self.sprites[x] == scene.sprites()[y]
        PolychromeSprite(_) => self.colors[x] == scene.polychrome_sprites()[y]
        PathSprite(_) => self.path_sprites[x] == scene.path_sprites()[y]
        GradientSprite(_) =>
          self.gradient_sprites[x] == scene.gradient_sprites()[y]
        Path => self.paths[x] == scene.paths()[y]
        Image(_) => self.images[x] == scene.images()[y]
        BeginLayer | EndLayer(_) => false
      }
      if !same {
        return count
      }
      count += 1
    }
    if a.len != b.len {
      break
    }
  }
  count
}

///|
// 图元有可能完全相同但跨越了其他批次。新旧顺序中间的部分都要重画。
fn BackdropCache::damage_runs(
  self : BackdropCache,
  runs : ArrayView[@scene.PrimitiveBatch],
  head : Int32,
  limit : Int32,
) -> Unit {
  if self.damage == @scene.unbounded {
    return
  }
  let mut start = 0
  for batch in runs {
    let first = (head - start).max(0)
    let last = (limit - start).min(batch.len)
    for j in first..<last {
      self.damage = join_area(
        self.damage,
        self.item_area(batch.kind, batch.start + j),
      )
    }
    start += batch.len
    if start >= limit {
      break
    }
  }
}

///|
fn BackdropCache::item_area(
  self : BackdropCache,
  kind : @scene.PrimitiveKind,
  j : Int32,
) -> @scene.Bounds {
  match kind {
    Quad => {
      let q = self.quads[j]
      damage_bounds(q.bounds, q.transform)
    }
    GradientQuad => {
      let q = self.gradient_quads[j].quad
      damage_bounds(q.bounds, q.transform)
    }
    BackdropBlur => {
      let b = self.backdrops[j]
      damage_bounds(b.bounds, b.transform)
    }
    Shadow => {
      let s = self.shadows[j]
      damage_bounds(s.visible_bounds(), s.transform)
    }
    MonochromeSprite(_) => {
      let s = self.sprites[j]
      damage_bounds(s.bounds, s.transform)
    }
    PolychromeSprite(_) => {
      let s = self.colors[j]
      damage_bounds(s.bounds, s.transform)
    }
    PathSprite(_) => {
      let s = self.path_sprites[j]
      damage_bounds(s.bounds, s.transform)
    }
    GradientSprite(_) => {
      let s = self.gradient_sprites[j]
      damage_bounds(s.bounds, s.transform)
    }
    Path => {
      let p = self.paths[j]
      damage_bounds(p.bounds(), p.transform)
    }
    Image(_) => {
      let s = self.images[j]
      damage_bounds(s.bounds, s.transform)
    }
    BeginLayer | EndLayer(_) => @scene.unbounded
  }
}

///|
priv struct GlassSample {
  // 该滤镜的输入和输出都在此范围内。copy 是代替片元复制的局部 blit 区域。
  area : @scene.Bounds
  copy : @scene.Bounds?
  uniform : Bool
}

///|
fn BackdropCache::copy_batch(
  self : BackdropCache,
  plan : @encode.BlurPlan,
  index : Int32,
  end : Int32,
) -> Int32 {
  // 相邻且同时只读清屏色，才可共用第一块玻璃的纹素。遇到已复用的
  // 区域或不同背景即停止，不能跨越中间的图元。
  let mut next = index + 1
  while next < end &&
        plan.offsets[next] < plan.offsets[next + 1] &&
        self.samples[next].uniform {
    next += 1
  }
  next - index
}

///|
// 只在读到的所有像素都仍是根层清屏色时折叠采样。最多回溯 64 个图元，
// 复杂场景和任何可能重叠的前景都按原顺序读取实际内容。
fn BackdropCache::on_clear_color(
  self : BackdropCache,
  batch_index : Int32,
  index : Int32,
  region : @scene.Bounds,
  skip_fill : Bool,
) -> Bool {
  let mut remaining = 64
  for i = batch_index; i >= 0; i = i - 1 {
    let batch = self.batches[i]
    let end = if i == batch_index { index } else { batch.start + batch.len }
    for j = end - 1; j >= batch.start; j = j - 1 {
      if remaining == 0 {
        return false
      }
      remaining -= 1
      if i == 0 && j == 0 && skip_fill {
        return true
      }
      let area = self.item_area(batch.kind, j)
      if !area.intersect(region).is_empty() {
        return false
      }
    }
  }
  true
}

///|
// 重画区域必须包含整条采样依赖。否则读取区域里可能还留着上一帧较晚画的
// 前景。交叠滤镜反向传播时可能需要多轮，长链直接重画整帧。
fn BackdropCache::expand_damage(
  self : BackdropCache,
  screen : @scene.Bounds,
) -> Unit {
  let mut damage = self.damage.intersect(screen)
  if damage.is_empty() {
    self.damage = screen
    return
  }
  for _ in 0..<4 {
    let before = damage
    for sample in self.samples {
      if !sample.uniform && !damage.intersect(sample.area).is_empty() {
        damage = join_area(damage, sample.area)
      }
    }
    if before == damage {
      self.damage = damage
      return
    }
  }
  self.damage = screen
}

///|
// 仅对不透明、无隔离图层的 Android 场景调用。原地压紧 pass，保留每个
// 特效的 offsets，最后一个独立 pass 仍负责呈现整张根纹理。
fn BackdropCache::prepare(
  self : BackdropCache,
  plan : @encode.BlurPlan,
  skip_fill : Bool,
) -> (Int32, Int32) {
  let present = plan.passes.last().unwrap()
  let screen = present.region
  self.samples.truncate(self.backdrops.length())
  for i, batch in self.batches {
    guard batch.kind is BackdropBlur else { continue }
    for j in batch.start..<(batch.start + batch.len) {
      let start = plan.offsets[j]
      let end = plan.offsets[j + 1]
      let sample : GlassSample = if start == end {
        { area: @scene.Bounds::new(0, 0, 0, 0), copy: None, uniform: false, }
      } else {
        let pass = plan.passes[start]
        let region = pass.region.intersect(screen)
        let b = self.backdrops[j]
        let area = join_area(
          region,
          damage_bounds(b.bounds, b.transform).intersect(screen),
        )
        let uniform = b.color_matrix is None &&
          self.on_clear_color(i, j, area, skip_fill)
        let copy = if !uniform && end == start + 2 && pass.is_copy() {
          Some(region)
        } else {
          None
        }
        { area, copy, uniform, }
      }
      if j == self.samples.length() {
        self.samples.push(sample)
      } else {
        // 背景物体移出采样范围后，旧的模糊和折射可能仍在物体原位置之外。
        if sample.uniform && !self.samples[j].uniform {
          self.damage = join_area(self.damage, sample.area)
        }
        self.samples[j] = sample
      }
    }
  }
  self.expand_damage(screen)
  // 维持工作区至少 1×1，使纯局部更新也能沿用根附件。
  let mut w = 1
  let mut h = 1
  let mut n = 0
  for j, sample in self.samples {
    let start = plan.offsets[j]
    let end = plan.offsets[j + 1]
    plan.offsets[j] = n
    let source = sample.area.intersect(self.damage)
    if source.is_empty() {
      continue
    }
    if sample.uniform {
      // 只从本帧确实清过的像素取样，不能读到脏区外上一帧的合成结果。
      self.samples[j] = {
        ..sample,
        copy: Some(@scene.Bounds::new(source.x, source.y, 1, 1)),
      }
      plan.passes[n] = plan.passes[end - 1].uniform_sample()
      n += 1
    } else if sample.copy is Some(rect) {
      w = w.max(rect.width.to_int())
      h = h.max(rect.height.to_int())
      plan.passes[n] = plan.passes[end - 1]
      n += 1
    } else {
      for k in start..<end {
        let p = plan.passes[k]
        if p.target != 0 {
          w = w.max(p.width)
          h = h.max(p.height)
        }
        plan.passes[n] = p
        n += 1
      }
    }
  }
  plan.offsets[self.samples.length()] = n
  plan.passes[n] = present
  plan.passes.truncate(n + 1)
  (w, h)
}
