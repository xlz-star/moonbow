///|
/// 页面运行在苹果系统上（`navigator.platform`）。
extern "wasm" fn js_is_apple() -> Bool = "moonbow" "is_apple"

///|
let apple : Bool = js_is_apple()

///|
/// 快捷键的主修饰键是不是 Cmd（`Modifiers::platform`）：苹果系统上的浏览器用 Cmd，
/// 其他系统用 Ctrl，和对应的桌面应用一致。
pub fn command_is_platform() -> Bool {
  apple
}
