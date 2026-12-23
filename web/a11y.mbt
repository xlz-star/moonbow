// 无障碍：读屏镜像启用时订阅窗口的语义树，把更新（AccessKit 的 `TreeUpdate` JSON）交给
// JS 生成隐藏的 DOM 语义镜像（`runtime/a11y.js`）；读屏对镜像元素的操作以
// `ActionRequest` JSON 回到这里，交给 `Window::perform_accessibility`。协议见
// `docs/accessibility.md`。

///|
fn Host::set_accessibility(self : Host, active : Bool) -> Unit {
  if active {
    guard self.a11y is None else { return }
    self.a11y = Some(
      self.window.observe_accessibility(event => {
        match event {
          Tree(update) => js_a11y_update(update.to_json().stringify())
          Announcement(text, politeness) =>
            js_a11y_announce(text, if politeness is Assertive { 1 } else { 0 })
        }
      }),
    )
  } else if self.a11y is Some(subscription) {
    subscription.unsubscribe()
    self.a11y = None
  }
}

///|
/// 执行读屏发来的动作，返回有没有元素处理。请求是 `{"action": "click", "node": "<十进制编号>",
/// "data": ...}`：节点编号是 64 位整数，超出 JSON 数字（双精度）的范围，所以编号用字符串传，
/// 动作名和数据沿用 AccessKit 的 JSON 写法。
fn Host::a11y_perform(self : Host, json : String) -> Bool {
  let value : Json = @json.parse(json) catch { _ => return false }
  guard value is Object(fields) else { return false }
  guard fields.get("action") is Some(Json::String(name)) else { return false }
  guard fields.get("node") is Some(Json::String(node)) else { return false }
  let action : @accesskit.Action = @json.from_json(Json::string(name)) catch {
    _ => return false
  }
  guard parse_node_id(node) is Some(id) else { return false }
  let data : @accesskit.ActionData? = match fields.get("data") {
    Some(value) => Some(@json.from_json(value) catch { _ => return false })
    None => None
  }
  match data {
    Some(data) => self.window.perform_accessibility_action(id, action, data~)
    None => self.window.perform_accessibility_action(id, action)
  }
}

///|
/// 十进制字符串转节点编号（64 位无符号整数）。
fn parse_node_id(text : String) -> @accesskit.NodeId? {
  guard !text.is_empty() else { return None }
  let mut value = 0UL
  for c in text {
    guard c >= '0' && c <= '9' else { return None }
    value = value * 10UL + (c.to_int() - '0'.to_int()).to_uint64()
  }
  Some(@accesskit.NodeId::from_u64(value))
}
