///|
/// 根纹理保留最后一次滤镜或图层合成后的像素。Scene 下一帧会清空重建，
/// 这里只保留参与这段绘制的不可变图元和批次顺序，不持有 Scene 的切片。
priv struct BackdropCache {
  mut background : @scene.Rgba
  batches : Array[@scene.PrimitiveBatch]
  quads : Array[@scene.Quad]
  shadows : Array[@scene.Shadow]
  backdrops : Array[@scene.BackdropBlur]
  sprites : Array[@scene.MonochromeSprite]
  paths : Array[@scene.PathSprite]
  colors : Array[@scene.PolychromeSprite]
  images : Array[@scene.ImageSprite]
}

///|
fn BackdropCache::new(background : @scene.Rgba) -> BackdropCache {
  {
    background,
    batches: [],
    quads: [],
    shadows: [],
    backdrops: [],
    sprites: [],
    paths: [],
    colors: [],
    images: [],
  }
}

///|
fn[T : Eq] update_prefix(saved : Array[T], current : ArrayView[T]) -> Bool {
  if saved[:] == current {
    return true
  }
  saved.clear()
  saved.append(current)
  false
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
  let mut shadows = scene.shadows().length()
  let mut sprites = scene.sprites().length()
  let mut paths = scene.path_sprites().length()
  let mut colors = scene.polychrome_sprites().length()
  let mut images = scene.images().length()
  while end > 0 {
    let batch = batches[end - 1]
    match batch.kind {
      BeginLayer | EndLayer(_) | BackdropBlur => break
      Quad => quads = batch.start
      Shadow => shadows = batch.start
      MonochromeSprite(_) => sprites = batch.start
      PathSprite(_) => paths = batch.start
      PolychromeSprite(_) => colors = batch.start
      Image(_) => images = batch.start
    }
    end -= 1
  }
  // 每个数组都要更新，不可因前一项不相等而短路。
  let mut same = self.background == background
  self.background = background
  same = update_prefix(self.batches, batches[:end]) && same
  same = update_prefix(self.backdrops, scene.backdrops()) && same
  same = update_prefix(self.quads, scene.quads()[:quads]) && same
  same = update_prefix(self.shadows, scene.shadows()[:shadows]) && same
  same = update_prefix(self.sprites, scene.sprites()[:sprites]) && same
  same = update_prefix(self.paths, scene.path_sprites()[:paths]) && same
  same = update_prefix(self.colors, scene.polychrome_sprites()[:colors]) && same
  update_prefix(self.images, scene.images()[:images]) && same
}
