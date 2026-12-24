///|
/// 登记路由栈，应用在后台被系统回收、再次打开时取回原来的页面，返回恢复的栈（从底到顶）。没有可
/// 恢复的，或者保存的内容和现在的路由类型对不上时返回 `None`。在持有路由栈的实体的构造函数里调用
/// 一次：
///
/// ```moonbit nocheck
/// app.new_entity(cx => {
///   let nav = @kit.Navigation::new("main")
///   Root::{ nav, stack: nav.restorable(cx).unwrap_or([Home]) }
/// })
/// ```
///
/// 路由类型加上 `#derive(ToJson, FromJson)` 就能保存。只保存路由本身，页面里的滚动位置和输入内容
/// 各自用 `restorable` 登记。
pub fn[T : ToJson + @json.FromJson, V] Navigation::restorable(
  self : Navigation[T],
  cx : @ui.Context[V],
) -> Array[T]? {
  let key = "navigation/\{self.id}"
  let restored : Array[T] = match cx.app().take_restored(key) {
    Some(saved) => @json.from_json(saved) catch { _ => [] }
    None => []
  }
  cx.restorable(key, _ => {
    // 还没画出来就又退到后台时，留着上次的
    let routes = if self.pages.is_empty() {
      restored
    } else {
      self.pages.map(page => page.route)
    }
    if routes.is_empty() {
      None
    } else {
      Some(ToJson::to_json(routes))
    }
  })
  |> ignore
  if restored.is_empty() {
    None
  } else {
    Some(restored.copy())
  }
}
