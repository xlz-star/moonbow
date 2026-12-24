///|
/// 保留窗口句柄，直到交换链释放。
#cfg(platform="windows")
struct Renderer {
  _window_handle : @windowing.WindowHandle
  native : @native_gpu.Renderer
}

///|
/// 直接使用 Win32 窗口创建 D3D11 设备和 DXGI 交换链。`transparent` 为真时画面带透明度，窗口自己
/// 也要设成透明的。
#cfg(platform="windows")
pub fn[W : @windowing.HasWindowHandle + @windowing.HasDisplayHandle] Renderer::new(
  window : W,
  width : UInt32,
  height : UInt32,
  transparent~ : Bool = false,
) -> Renderer raise {
  let window_handle = @windowing.HasWindowHandle::window_handle(window)
  let display = @windowing.HasDisplayHandle::display_handle(window)
  guard window_handle.as_raw() is Win32(handle) &&
    display.as_raw() is Windows(_) else {
    raise @windowing.Unavailable
  }
  {
    _window_handle: window_handle,
    native: @native_gpu.Renderer::new(
      handle.hwnd(),
      width,
      height,
      transparent~,
    ),
  }
}

///|
/// 画面的透明度有没有交给系统混合，见 `Renderer::new`。
#cfg(platform="windows")
pub fn Renderer::is_transparent(self : Renderer) -> Bool {
  self.native.is_transparent()
}

///|
#cfg(platform="windows")
pub fn Renderer::format(_self : Renderer) -> @wgpu.TextureFormat {
  @wgpu.TextureFormat::from_u32(@wgpu.TEXTURE_FORMAT_BGRA8_UNORM)
}

///|
#cfg(platform="windows")
pub fn Renderer::resize(
  self : Renderer,
  width : UInt32,
  height : UInt32,
) -> Unit raise {
  self.native.resize(width, height)
}

///|
#cfg(platform="windows")
pub fn Renderer::draw(
  self : Renderer,
  scene : @scene.Scene,
  atlas : @scene.Atlas,
  background : @scene.Rgba,
) -> Unit raise {
  draw_native(self.native, scene, atlas, background)
}

///|
/// 设备有没有被移除，移除时抛出错误，这时要释放渲染器重建。窗口静止时设备被移除会唤醒主线程，
/// 醒来后要查一次。
#cfg(platform="windows")
pub fn Renderer::check_frames(self : Renderer, wait~ : Bool) -> Unit raise {
  check_native(self.native, wait)
}

///|
#cfg(platform="windows")
pub fn Renderer::release(self : Renderer) -> Unit {
  self.native.release()
}
