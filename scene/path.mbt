// 用 GPU 画的矢量路径。CPU 把轮廓拆成线段，按方格分好（`@vector`）；着色器对每个像素算它
// 那一格里的线段盖住多少面积。放大时按屏幕像素重新算，边缘一直清晰，也不占图集。

///|
/// 线段数据的一个槽是 8 个 vec4，和 `shaders.mbt` 的 `struct PathSlot` 一致。
pub const PATH_SLOT_FLOATS : Int32 = 32

///|
/// 一格和它的图元头要放进同一块，一块这么多个槽：OpenGL ES 每次只绑得到这么多。
pub const PATH_BLOCK_SLOTS : Int32 = 64

///|
/// 格子槽里线段数和交点数合在一个数里：线段数 + 交点的 vec4 数 * 它。一格放不下这么多线段。
pub const PATH_CUTS_UNIT : Int32 = 512

///|
/// 分好格的路径轮廓。坐标是相对路径原点的设备像素。由 `@vector.VectorCache` 生成并缓存，
/// 用它的图元共用同一份，所以相等就是同一个对象。
pub struct PathMesh {
  /// 每格一个格子槽，线段多时后面跟几个溢出槽：
  ///
  /// - 格子槽：v[0] 是矩形，v[1..7] 是前 6 条，v[7] 是（留给图元头的位置, 条数, 格子左上角的
  ///   绕数, 1）；
  /// - 溢出槽：v[0..7] 是接下来的 7 条，v[7] 是 0。
  ///
  /// 先是线段（起点, 终点），再是轮廓穿过格子左边界的交点，一条两个：（y, 从这里往下绕数变
  /// 多少），条数见 `PATH_CUTS_UNIT`。什么都没有的格子整格都在路径里，相邻的合并成一个
  /// 矩形，边长是 `cell` 的整数倍。
  slots : FixedArray[Float]
  /// 第 i 格占第 `offsets[i]` 到 `offsets[i + 1]`（不含）个槽
  offsets : FixedArray[Int32]
  /// 槽数最多的一格有几个槽
  max_slots : Int32
  even_odd : Bool
  /// 格子的边长
  cell : Float
  /// 每格的线段取到格子外多远。一个屏幕像素超过它的两倍时按两倍算
  reach : Float
  /// 轮廓的包围盒
  bounds : Bounds
  /// 路径的原文，画布渲染器用浏览器自己的路径画
  outline : PathOutline
}

///|
pub(all) struct PathOutline {
  /// SVG 路径语法，逻辑像素
  data : String
  scale : Float
  /// 描边宽度（逻辑像素），`None` 是填充
  stroke : Float?
  /// 画布 `lineCap`、`lineJoin` 的取值
  cap : String
  join : String
}

///|
pub fn PathMesh::new(
  slots~ : FixedArray[Float],
  offsets~ : FixedArray[Int32],
  max_slots~ : Int32,
  even_odd~ : Bool,
  cell~ : Float,
  reach~ : Float,
  bounds~ : Bounds,
  outline~ : PathOutline,
) -> PathMesh {
  { slots, offsets, max_slots, even_odd, cell, reach, bounds, outline, }
}

///|
pub impl Eq for PathMesh with fn equal(self, other) {
  physical_equal(self, other)
}

///|
pub impl Debug for PathMesh with fn to_repr(self) {
  Debug::to_repr({
    "cells": Debug::to_repr(self.offsets.length() - 1),
    "bounds": Debug::to_repr(self.bounds),
  })
}

///|
/// 用 `background` 填充时图元头占几个槽：纯色 1 个；渐变再加几何 1 个和色标，8 个色标
/// 2 个槽。
pub fn path_header_slots(background : Background) -> Int32 {
  match background {
    Solid(_) => 1
    LinearGradient(..) => 4
    Gradient(g) => 2 + (g.stops.length() + 7) / 8 * 2
  }
}

///|
/// 用 `background` 填充时放得进实例缓冲。线段挤在一格里或色标太多时放不下，要另外画。
pub fn PathMesh::fits(self : PathMesh, background : Background) -> Bool {
  self.max_slots + path_header_slots(background) <= PATH_BLOCK_SLOTS
}

///|
/// 矢量路径图元，路径原点在 (`x`, `y`)，可以是小数。
#derive(Eq, Debug)
pub(all) struct PathPrimitive {
  mesh : PathMesh
  x : Float
  y : Float
  background : Background
  /// 渐变相对它计算：路径几何（含描边）的精确包围盒，对应 GPUI 里路径的包围盒
  gradient_bounds : Bounds
  content_mask : ContentMask
  /// 同 `Quad::transform`
  transform : Transform
  /// 同 `Quad::clip`
  clip : ContentMask
}

///|
pub fn PathPrimitive::new(
  mesh : PathMesh,
  x : Float,
  y : Float,
  background : Background,
  gradient_bounds : Bounds,
  content_mask~ : ContentMask = unmasked,
) -> PathPrimitive {
  {
    mesh,
    x,
    y,
    background,
    gradient_bounds,
    content_mask,
    transform: Transform::identity(),
    clip: unmasked,
  }
}

///|
/// 轮廓的包围盒（局部坐标）。
pub fn PathPrimitive::bounds(self : PathPrimitive) -> Bounds {
  let b = self.mesh.bounds
  { ..b, x: b.x + self.x, y: b.y + self.y, }
}

///|
/// 追加一条路径，背景的不透明度乘上当前不透明度、记下当前变换；完全看不见的直接丢弃。
pub fn Scene::insert_path(self : Scene, path : PathPrimitive) -> Unit {
  if self.culled(path.bounds(), path.content_mask) {
    return
  }
  self.push_batch(Path, self.paths.length())
  self.paths.push(
    if self.opacity < 1.0 || !self.stamped(path.transform, path.clip) {
      {
        ..path,
        background: path.background.opacity(self.opacity),
        transform: self.transform,
        clip: self.clip,
      }
    } else {
      path
    },
  )
}

///|
pub fn Scene::paths(self : Scene) -> ArrayView[PathPrimitive] {
  self.paths[:]
}
