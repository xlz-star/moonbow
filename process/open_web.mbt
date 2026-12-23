///|
/// 在新标签页打开网址（`window.open(url, "_blank", "noopener")`）。
extern "wasm" fn js_open(target : String) = "moonbow" "open_url"

///|
/// 用浏览器打开网址或邮件地址（`mailto:`）。页面里没有子进程，也没有可打开的本地
/// 文件，只有这一种打开方式。浏览器可能拦截没有用户手势的弹窗，被拦截时静默忽略。
pub fn open(target : String) -> Unit {
  js_open(target)
}
