// 按键绑定的上下文谓词在键位表里的行为：移植自 GPUI `keymap.rs` 里用到谓词的测试
// （`binding_enabled`、深度优先级、`NoAction` 禁用）。GPUI 的 `Keymap::bindings_for_input`
// 对应 `resolve_input`，`Keymap::binding_enabled` 对应 `binding_depth`（这里没有
// 它的 `Option`，不生效是 -1）。多键序列、来源优先级和 `Unbind` 的测试在
// `key_sequence_test.mbt`、`keymap_source_test.mbt`。

///|
fn kp_ctx(source : String) -> KeyContext {
  KeyContext::parse(source) catch {
    InvalidSyntax(message) =>
      abort("上下文 \{source} 解析失败：\{message}")
  }
}

///|
/// `Keymap::bindings_for_input`：按键 `keys` 在上下文栈 `stack`（从外到内）下依次
/// 触发的绑定，优先的在前。
fn kp_input(
  bindings : Array[KeyBinding],
  keys : String,
  stack : Array[String],
) -> Array[KeyBinding] {
  let contexts = stack.map(kp_ctx)
  resolve_input(bindings, [Keystroke::parse(keys)], binding => {
    binding_depth(binding, contexts)
  }).bindings
}

///|
let kp_alpha : Action = action("test_only::ActionAlpha")

///|
let kp_beta : Action = action("test_only::ActionBeta")

///|
let kp_gamma : Action = action("test_only::ActionGamma")

///|
test "键位表：全局绑定任何地方生效，深度是栈的层数；有上下文的绑定按谓词生效（移植自 GPUI test_keymap）" {
  let bindings = [
    KeyBinding::new("ctrl-a", kp_alpha),
    KeyBinding::new("ctrl-a", kp_beta, context="pane"),
    KeyBinding::new("ctrl-a", kp_gamma, context="editor && mode==full"),
  ]
  let depth = (binding : KeyBinding, stack : Array[String]) => {
    binding_depth(binding, stack.map(kp_ctx))
  }
  // 全局绑定在所有上下文里生效
  assert_eq(depth(bindings[0], []), 0)
  assert_eq(depth(bindings[0], ["terminal"]), 1)
  // 有上下文的绑定在满足谓词的上下文里生效
  assert_eq(depth(bindings[1], ["barf x=y"]), -1)
  assert_eq(depth(bindings[1], ["pane x=y"]), 1)
  assert_eq(depth(bindings[2], ["editor"]), -1)
  assert_eq(depth(bindings[2], ["editor mode=full"]), 1)
  // 谓词生效的最深层数：外层 pane、内层 other
  assert_eq(depth(bindings[1], ["pane", "other"]), 1)
  assert_eq(depth(bindings[1], ["pane", "pane", "other"]), 2)
}

///|
test "键位表：谓词生效的层数越深越优先，和登记的先后无关（移植自 GPUI test_depth_precedence）" {
  let bindings = [
    KeyBinding::new("ctrl-a", kp_beta, context="pane"),
    KeyBinding::new("ctrl-a", kp_gamma, context="editor"),
  ]
  let result = kp_input(bindings, "ctrl-a", ["pane", "editor"])
  assert_eq(result.length(), 2)
  assert_eq(result[0].action, kp_gamma)
  assert_eq(result[1].action, kp_beta)
}

///|
test "键位表：同一层不同来源的上下文，里面的绑定在前（移植自 GPUI test_context_precedence_with_same_source）" {
  let bindings = [
    KeyBinding::new("cmd-r", kp_alpha, context="Workspace"),
    KeyBinding::new("cmd-r", kp_beta, context="Editor"),
  ]
  let result = kp_input(bindings, "cmd-r", ["Workspace", "Editor"])
  assert_eq(result.length(), 2)
  assert_eq(result[0].action, kp_beta)
  assert_eq(result[1].action, kp_alpha)
}

///|
test "键位表：谓词里用 `||`，取满足的最深层，压过更浅的单一上下文" {
  let bindings = [
    KeyBinding::new("ctrl-a", kp_alpha, context="pane || editor"),
    KeyBinding::new("ctrl-a", kp_beta, context="pane"),
  ]
  // alpha 在 editor 层（2）生效，beta 只在 pane 层（1）
  let result = kp_input(bindings, "ctrl-a", ["pane", "editor"])
  assert_eq(result.map(binding => binding.action), [kp_alpha, kp_beta])
  // 栈里只有 pane：两个都在第 1 层生效，后登记的优先
  let result = kp_input(bindings, "ctrl-a", ["pane"])
  assert_eq(result.map(binding => binding.action), [kp_beta, kp_alpha])
}

///|
test "键位表：NoAction 按谓词禁用绑定（移植自 GPUI test_keymap_disabled）" {
  let bindings = [
    KeyBinding::new("ctrl-a", kp_alpha, context="editor"),
    KeyBinding::new("ctrl-b", kp_alpha, context="editor"),
    KeyBinding::new("ctrl-a", no_action(), context="editor && mode==full"),
    KeyBinding::new("ctrl-b", no_action()),
  ]
  // 绑定只在指定的上下文里生效
  assert_true(kp_input(bindings, "ctrl-a", ["barf"]).is_empty())
  assert_false(kp_input(bindings, "ctrl-a", ["editor"]).is_empty())
  // 在更具体的上下文里被禁用
  assert_true(kp_input(bindings, "ctrl-a", ["editor mode=full"]).is_empty())
  // 全局禁用
  assert_true(kp_input(bindings, "ctrl-b", ["barf"]).is_empty())
}

///|
test "键位表：同上下文的 NoAction 禁用在后登记的绑定（移植自 GPUI test_simple_disable）" {
  let bindings = [
    KeyBinding::new("ctrl-x", kp_alpha, context="editor"),
    KeyBinding::new("ctrl-x", no_action(), context="editor"),
  ]
  assert_true(kp_input(bindings, "ctrl-x", ["editor"]).is_empty())
}

///|
test "键位表：NoAction 在外层的上下文里禁用不了里层的绑定（移植自 GPUI test_fail_to_disable）" {
  let bindings = [
    KeyBinding::new("ctrl-x", kp_alpha, context="editor"),
    KeyBinding::new("ctrl-x", no_action(), context="workspace"),
  ]
  let result = kp_input(bindings, "ctrl-x", ["workspace", "editor"])
  assert_eq(result.length(), 1)
}

///|
test "键位表：NoAction 在里层的上下文里禁用外层的绑定（移植自 GPUI test_disable_deeper）" {
  let bindings = [
    KeyBinding::new("ctrl-x", kp_alpha, context="workspace"),
    KeyBinding::new("ctrl-x", no_action(), context="editor"),
  ]
  let result = kp_input(bindings, "ctrl-x", ["workspace", "editor"])
  assert_eq(result.length(), 0)
}

///|
test "键位表：NoAction 的谓词用键值对和取反" {
  let bindings = [
    KeyBinding::new("ctrl-x", kp_alpha, context="Select"),
    KeyBinding::new("ctrl-x", no_action(), context="Select && !Input"),
  ]
  // 栈里没有 Input：NoAction 生效，把外层的绑定盖住
  assert_true(kp_input(bindings, "ctrl-x", ["Select"]).is_empty())
  // 栈里有 Input：NoAction 不生效，绑定照常触发
  let result = kp_input(bindings, "ctrl-x", ["Select", "Input"])
  assert_eq(result.map(binding => binding.action), [kp_alpha])
}
