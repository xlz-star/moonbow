// 图集里可回收的页：哪些还在用、什么时候清空重用，以及隔很多帧再重放的录制怎样找回
// 已经被清空的页。

///|
/// 把可回收的页放进图集，返回页号：顶替最久没用的旧页，没有能顶替的就加在末尾。上一帧
/// 和这一帧用到的页不能动，缓存视图会原样重放上一帧的图元。
fn Atlas::place_page(self : Atlas, page : AtlasPage) -> Int32 {
  let mut count = 0
  let mut oldest = -1
  for i, old in self.pages {
    guard old.transient else { continue }
    count += 1
    if old.used < self.frame - 1 &&
      (oldest < 0 || old.used < self.pages[oldest].used) {
      oldest = i
    }
  }
  if oldest < 0 || count < MIN_TRANSIENT_PAGES {
    self.pages.push(page)
    return self.pages.length() - 1
  }
  // 渲染器按版本号判断要不要重新上传，要比这个位置出现过的都大
  page.version = page.version.max(self.pages[oldest].version) + 1
  self.pages[oldest] = page
  oldest
}

///|
/// 图块还在编号为 `id`（见 `page_id`）的页里时记为这一帧用到，返回 `true`；那一页已经
/// 清空重用时返回 `false`，要重新放进图集。
pub fn Atlas::use_tile(self : Atlas, tile : AtlasTile, id : Int32) -> Bool {
  let page = self.pages[tile.page]
  guard page.id == id else { return false }
  page.used = self.frame
  true
}

///|
/// 图元所在的单通道页。
fn PrimitiveKind::mono_page(self : PrimitiveKind) -> Int32? {
  match self {
    MonochromeSprite(page) | PathSprite(page) | GradientSprite(page) =>
      Some(page)
    _ => None
  }
}

///|
/// 把 `scene` 里的图元所在的页记为这一帧用到。重放的录制不经过 `use_tile`，要靠它。
pub fn Atlas::use_scene(self : Atlas, scene : Scene) -> Unit {
  for batch in scene.batches() {
    if batch.kind.mono_page() is Some(page) {
      self.pages[page].used = self.frame
    }
  }
}

///|
/// 一帧画完了。窗口在每帧末尾对它的全部场景调用 `use_scene` 之后调用一次；从不调用时
/// 不回收任何页。
pub fn Atlas::finish_frame(self : Atlas) -> Unit {
  self.frame += 1
}

///|
/// 正在画第几帧，从 0 数起，`finish_frame` 加 1。
pub fn Atlas::frame(self : Atlas) -> Int32 {
  self.frame
}

///|
/// 一段录制用到的可回收的页，见 `Atlas::recorded_pages`。
struct RecordedPages {
  pages : Array[(Int32, AtlasPage)]
}

///|
pub fn RecordedPages::is_empty(self : RecordedPages) -> Bool {
  self.pages.is_empty()
}

///|
/// 取出 `recording` 用到的可回收的页。持有它就持有页里的像素：图集把那一页换成别的内容
/// 之后，还能用 `restore_pages` 找回来。
pub fn Atlas::recorded_pages(
  self : Atlas,
  recording : SceneRecording,
) -> RecordedPages {
  let pages : Array[(Int32, AtlasPage)] = []
  for run in recording.runs {
    if run.0.mono_page() is Some(index) {
      let page = self.pages[index]
      if page.transient && !pages.iter().any(p => p.0 == index) {
        pages.push((index, page))
      }
    }
  }
  { pages, }
}

///|
/// 隔了若干帧重放 `recording` 之前调用：把录制时的页放回图集，页号变了就改写录制里的
/// 图元。`recorded` 是录制时由 `recorded_pages` 取得的。
pub fn Atlas::restore_pages(
  self : Atlas,
  recorded : RecordedPages,
  recording : SceneRecording,
) -> Unit {
  let pages = recorded.pages
  // 先全部记为在用，放回其中一页时不会顶掉另一页
  for entry in pages {
    entry.1.used = self.frame
  }
  let moved = []
  for i, entry in pages {
    let (index, page) = entry
    if physical_equal(self.pages[index], page) {
      continue
    }
    // 别的录制可能已经把它放回来了
    let at = match self.pages.search_by(p => physical_equal(p, page)) {
      Some(at) => at
      None => self.place_page(page)
    }
    pages[i] = (at, page)
    moved.push((index, at))
  }
  if !moved.is_empty() {
    recording.move_pages(moved)
  }
}

///|
/// 按（旧页号，新页号）改写录下的图元。
fn SceneRecording::move_pages(
  self : SceneRecording,
  moved : Array[(Int32, Int32)],
) -> Unit {
  let to = (page : Int32) => {
    for entry in moved {
      if entry.0 == page {
        return entry.1
      }
    }
    page
  }
  let tile = (t : AtlasTile) => { ..t, page: to(t.page), }
  for i, sprite in self.sprites {
    self.sprites[i] = { ..sprite, tile: tile(sprite.tile), }
  }
  for sprites in [self.path_sprites, self.gradient_sprites] {
    for i, sprite in sprites {
      sprites[i] = { ..sprite, tile: tile(sprite.tile), }
    }
  }
  for i, run in self.runs {
    let kind : PrimitiveKind = match run.0 {
      MonochromeSprite(page) => MonochromeSprite(to(page))
      PathSprite(page) => PathSprite(to(page))
      GradientSprite(page) => GradientSprite(to(page))
      kind => kind
    }
    self.runs[i] = (kind, run.1)
  }
}
