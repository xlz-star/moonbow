// 放不进图集一页的路径：切成小块之后，画出来的像素和一个矩形完全一样。

///|
fn render_large(
  paint : (@scene.Scene, @scene.Atlas) -> Unit,
  transform : @scene.Transform,
) -> Bytes raise {
  let scene = @scene.Scene::new()
  let atlas = @scene.Atlas::new()
  scene.set_transform(transform, @scene.unmasked)
  paint(scene, atlas)
  @gpu.render_offscreen(scene, atlas, @scene.rgb(0x000000U), 1600U, 64U)
}

///|
test "超过一页宽的路径画得出来，变换后块与块之间没有细缝" {
  let path = @vector.Path::from_svg("M0 0H1500V40H0Z")
  for
    transform in [
      @scene.Transform::identity(),
      @scene.Transform::scale(0.83, 0.83),
    ] {
    let rgba = render_large(
      (scene, atlas) => {
        @vector.VectorCache::new().paint_path(
          path,
          @vector.PathStyle::fill(),
          scene,
          atlas,
          10.0,
          10.0,
          1.0,
          Solid(@scene.rgb(0xFFFFFFU)),
        )
      },
      transform,
    )
    // 矩形内部逐列检查，边缘的抗锯齿不算
    for x in 14..<1240 {
      assert_eq(rgba[(30 * 1600 + x) * 4], b'\xFF')
    }
    assert_eq(rgba[(30 * 1600 + 4) * 4], b'\x00')
  }
}
