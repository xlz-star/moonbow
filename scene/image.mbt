///|
/// 登记在图集里的一张图片。`levels` 是 mipmap 链：第 0 层为原尺寸，之后每层
/// 宽高各减半（向下取整，至少 1），每层是逐行紧密排列的 RGBA（sRGB 编码、
/// 预乘 alpha）。预乘是为了让 GPU 双线性采样时透明像素的颜色不渗进边缘。
#derive(Eq, Debug)
pub(all) struct ImageData {
  width : Int32
  height : Int32
  levels : Array[Bytes]
}

///|
/// 第 `level` 层 mipmap 的尺寸。
pub fn mip_size(width : Int32, height : Int32, level : Int32) -> (Int32, Int32) {
  ((width >> level).max(1), (height >> level).max(1))
}

///|
/// 登记一张图片，返回它的编号（绘制时放进 `ImageSprite`）。编号不复用。
pub fn Atlas::insert_image(self : Atlas, image : ImageData) -> Int32 {
  let id = self.next_image
  self.next_image += 1
  self.images.set(id, image)
  id
}

///|
/// 按原来的编号重新登记移除过的图片：之前录下的图元（`Scene::record_since`）引用着
/// 这个编号。内容必须和移除前相同。
pub fn Atlas::restore_image(
  self : Atlas,
  id : Int32,
  image : ImageData,
) -> Unit {
  self.images.set(id, image)
}

///|
/// 移除图片；渲染器在下一次同步时释放它的纹理。
pub fn Atlas::remove_image(self : Atlas, id : Int32) -> Unit {
  self.images.remove(id)
}

///|
pub fn Atlas::image(self : Atlas, id : Int32) -> ImageData? {
  self.images.get(id)
}

///|
/// 当前登记的图片编号（无序）。
pub fn Atlas::image_ids(self : Atlas) -> Array[Int32] {
  self.images.keys().to_array()
}

///|
/// 图片：把整张图片缩放到 `bounds` 画出来，GPU 按三线性过滤采样。
#derive(Eq, Debug)
pub(all) struct ImageSprite {
  bounds : Bounds
  content_mask : ContentMask
  /// `Atlas::insert_image` 返回的编号。
  image : Int32
  /// 不透明度（0 到 1），乘在图片的 alpha 上
  opacity : Float
  /// 同 `Quad::transform`
  transform : Transform
  /// 同 `Quad::clip`
  clip : ContentMask
}

///|
pub fn ImageSprite::new(
  bounds : Bounds,
  image : Int32,
  opacity~ : Float = 1.0,
  content_mask~ : ContentMask = unmasked,
) -> ImageSprite {
  {
    bounds,
    content_mask,
    image,
    opacity,
    transform: Transform::identity(),
    clip: unmasked,
  }
}
