// 用链接打开应用：自定义协议（`reader://book/3`）和关联的网址（`https://reader.example.com/book/3`）。
// 各平台收到链接后都交给 `App::open_link`。声明协议和域名、各平台的行为见 `docs/links.md`。

///|
priv struct LinkState {
  /// 收到了、还没交给应用的链接，按到达的顺序
  mut pending : Array[String]
  mut handler : ((String, App) -> Unit)?
  /// 已经安排了交付
  mut scheduled : Bool
  /// 浏览器地址栏的读写，别的平台没有
  mut address : (() -> String, (String, Bool) -> Bool)?
}

///|
fn LinkState::new() -> LinkState {
  { pending: [], handler: None, scheduled: false, address: None, }
}

///|
/// 登记处理链接的函数，整个应用只有一个，再次登记换掉旧的。启动应用的链接和运行中收到的都走
/// 它：登记之前收到的先存着，登记之后按顺序交付，每次打开交付一次，连续两次打开同一个链接就调用
/// 两次。
///
/// 总是在当前更新结束以后、下一轮事件里调用，所以可以在 `init` 里先登记再创建根视图；启动应用的
/// 链接在画出第一帧之前交付。
///
/// 参数是系统给的完整地址，非 ASCII 字符通常已经按百分号编码。链接可以由任何网页和应用发出，
/// 里面的内容要当作不可信的输入。
pub fn App::on_open_link(self : App, handler : (String, App) -> Unit) -> Unit {
  self.host.links.handler = Some(handler)
  self.schedule_links()
}

///|
/// 平台层收到链接时调用。
pub fn App::open_link(self : App, url : String) -> Unit {
  guard !url.is_empty() else { return }
  self.host.links.pending.push(url)
  self.schedule_links()
}

///|
fn App::schedule_links(self : App) -> Unit {
  let links = self.host.links
  if links.handler is Some(_) && !links.pending.is_empty() && !links.scheduled {
    links.scheduled = true
    self.after(0.0, app => app.deliver_links()) |> ignore
  }
}

///|
fn App::deliver_links(self : App) -> Unit {
  let links = self.host.links
  links.scheduled = false
  let pending = links.pending
  links.pending = []
  for url in pending {
    if links.handler is Some(handler) {
      self.update(() => handler(url, self))
    }
  }
}

///|
/// 浏览器地址栏里的完整地址。只有 Web 有，别的平台返回 `None`。
pub fn App::location(self : App) -> String? {
  self.host.links.address.map(address => (address.0)())
}

///|
/// 改写浏览器地址栏，不重新加载页面。`url` 可以是相对地址（`#/book/3`、`?tab=2`）。默认加一条
/// 历史记录，用户能用后退键回来；`replace` 为真时换掉当前这条。自己改写的地址不会再交给
/// `App::on_open_link`，用户前进、后退到的地址会。
///
/// 返回有没有写进去：别的平台、别的网站的地址都是 `false`。
pub fn App::set_location(
  self : App,
  url : String,
  replace~ : Bool = false,
) -> Bool {
  match self.host.links.address {
    Some(address) => (address.1)(url, replace)
    None => false
  }
}

///|
/// 平台层接入地址栏：`read` 返回完整地址，`write` 的第二个参数是 `replace`。
pub fn App::set_address_bar(
  self : App,
  read : () -> String,
  write : (String, Bool) -> Bool,
) -> Unit {
  self.host.links.address = Some((read, write))
}
