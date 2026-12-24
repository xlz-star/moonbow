///|
/// 使用 CAMetalLayer 的 AppKit 窗口渲染器。
struct MetalRenderer {
  native : @native_gpu.Renderer
}

///|
/// 创建呈现到 `window` 的渲染器，尺寸为物理像素。须在主线程调用。`transparent` 为真时画面带
/// 透明度，窗口自己也要设成透明的。
pub fn[W : @windowing.HasWindowHandle + @windowing.HasDisplayHandle] MetalRenderer::new(
  window : W,
  width : UInt32,
  height : UInt32,
  transparent~ : Bool = false,
) -> MetalRenderer raise {
  guard @host.MACOS else { raise @windowing.Unavailable }
  let handle = @windowing.HasWindowHandle::window_handle(window)
  let display = @windowing.HasDisplayHandle::display_handle(window)
  guard handle.as_raw() is AppKit(view) && display.as_raw() is AppKit(_) else {
    raise @windowing.Unavailable
  }
  {
    native: @native_gpu.Renderer::new(
      view.ns_view(),
      width,
      height,
      transparent~,
    ),
  }
}

///|
/// 零尺寸时暂停绘制，恢复时重新同步图层的尺寸和缩放。
pub fn MetalRenderer::resize(
  self : MetalRenderer,
  width : UInt32,
  height : UInt32,
) -> Unit raise {
  self.native.resize(width, height)
}

///|
/// 清屏、按场景顺序绘制并提交到窗口。
pub fn MetalRenderer::draw(
  self : MetalRenderer,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  background : @scene.Rgba,
) -> Unit raise {
  draw_native(self.native, scene, atlas, background)
}

///|
/// 提交过的画面有没有失败，失败时抛出错误，这时要释放渲染器重建。`wait` 为真时等 GPU 执行完再查。
/// 窗口静止时出错会唤醒主线程，醒来后要查一次。
pub fn MetalRenderer::check_frames(
  self : MetalRenderer,
  wait~ : Bool,
) -> Unit raise {
  check_native(self.native, wait)
}

///|
/// 释放渲染器和图层，之后不能再使用该渲染器。
pub fn MetalRenderer::release(self : MetalRenderer) -> Unit {
  self.native.release()
}
