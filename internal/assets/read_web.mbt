// 浏览器：页面在启动 wasm 之前已经取回声明的全部资源，见 web/runtime/moonbow.js 的 loadAssets。

///|
/// 清单的内容，没有时是空串。
extern "wasm" fn js_asset_manifest() -> String = "moonbow" "asset_manifest"

///|
/// 资源的字节数，没有时是 -1。
extern "wasm" fn js_asset_length(path : String) -> Int32 = "moonbow" "asset_length"

///|
extern "wasm" fn js_asset_data(path : String) -> String = "moonbow" "asset_data"

///|
fn read_packaged(path : String) -> Bytes? {
  let length = js_asset_length(path)
  guard length >= 0 else { return None }
  Some(@jsbridge.unpack_bytes(js_asset_data(path), length))
}

///|
fn packaged_manifest() -> String? {
  let text = js_asset_manifest()
  if text.is_empty() {
    None
  } else {
    Some(text)
  }
}
