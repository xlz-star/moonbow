// 快捷键提示，移植自 gpui-kit 的 `kbd.rs`（Apache-2.0）：按平台的写法显示一个
// 按键组合（macOS、iOS 是 ⌃⌥⇧⌘ 加符号，其它平台是 `Ctrl+Alt+Shift+Super+A`），可以按动作
// 查出当前绑定的按键来显示。默认跟随系统，可用 `Kbd::set_default_platform` 覆盖。

///|
/// 快捷键按哪个平台的写法显示。iOS 用 `MacOS` 的写法；Windows 和 Linux 只有平台键的叫法
/// 不同：`Win` 和 `Super`（和原生菜单里的一致；gpui-kit 都叫 `Win`）。
#derive(Eq, Debug)
pub(all) enum KbdPlatform {
  MacOS
  Windows
  Linux
}

///|
let default_kbd_platform : Ref[KbdPlatform] = Ref(
  if @host.command_is_platform() {
    MacOS
  } else if @host.WINDOWS {
    Windows
  } else {
    Linux
  },
)

///|
/// 快捷键提示。
pub struct Kbd {
  priv stroke : @ui.Keystroke
  /// 不是单个按键组合的提示（`Esc`、`⌘1–9`、`↑↓`），原样显示
  priv label : String?
  priv mut appearance : Bool
  priv mut outline : Bool
  priv mut platform : KbdPlatform?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
}

///|
/// 显示一个按键组合。
pub fn Kbd::new(keystroke : @ui.Keystroke) -> Kbd {
  {
    stroke: keystroke,
    label: None,
    appearance: true,
    outline: false,
    platform: None,
    refine: None,
  }
}

///|
/// 按 `KeyBinding` 的写法解析（`cmd-shift-p`）后显示。
pub fn Kbd::parse(source : String) -> Kbd {
  Kbd::new(@ui.Keystroke::parse(source))
}

///|
/// 直接显示给定的文字，用于不是单个按键组合的提示：`Esc`、`⌘1–9`、
/// `↑↓`、`Enter / Tab`。
pub fn Kbd::label(text : String) -> Kbd {
  {
    ..Kbd::new({
      modifiers: @ui.Modifiers::none(),
      key: "",
      key_char: None,
      code: None,
    }),
    label: Some(text),
  }
}

///|
/// 显示的按键组合；`Kbd::label` 给的提示没有按键组合，是空的。
pub fn Kbd::keystroke(self : Kbd) -> @ui.Keystroke {
  self.stroke
}

///|
/// 是否带自己的外观（底色、内边距、圆角），默认带。不带时只是一段文字，放在
/// 别的元素里面用（提示气泡里的快捷键）。
pub fn Kbd::appearance(self : Kbd, appearance : Bool) -> Kbd {
  self.appearance = appearance
  self
}

///|
/// 描边样式：背景色底加边框。
pub fn Kbd::outline(self : Kbd) -> Kbd {
  self.outline = true
  self
}

///|
/// 这一个提示按哪个平台的写法显示，不给时用 `Kbd::default_platform`。
pub fn Kbd::platform(self : Kbd, platform : KbdPlatform) -> Kbd {
  self.platform = Some(platform)
  self
}

///|
/// 在提示自己的样式之后再追加样式。
pub fn Kbd::refine(self : Kbd, f : (@ui.Div) -> @ui.Div) -> Kbd {
  self.refine = Some(f)
  self
}

///|
/// 默认的平台写法，初始值跟随系统。
pub fn Kbd::default_platform() -> KbdPlatform {
  default_kbd_platform.val
}

///|
/// 改默认的平台写法：框架跑在别的平台上时，启动时调用一次。
pub fn Kbd::set_default_platform(platform : KbdPlatform) -> Unit {
  default_kbd_platform.val = platform
}

///|
/// 显示的文字：`Kbd::label` 给的原文，或者按键组合按平台格式化的结果。
pub fn Kbd::text(self : Kbd) -> String {
  match self.label {
    Some(label) => label
    None => {
      let platform = self.platform
      Kbd::format(self.stroke, platform?)
    }
  }
}

///|
/// 一个绑定的第一个按键。
pub fn Kbd::from_binding(binding : @ui.KeyBinding) -> Kbd {
  Kbd::new({ ..binding.keystroke, key_char: None, })
}

///|
/// 动作 `action` 现在绑定的按键里优先级最高的一个。给了 `context` 时按那个
/// 按键上下文里的绑定找（不看元素树），不给时按焦点现在的位置找（上一帧的
/// 元素树）。没有绑定时为 `None`。
pub fn Kbd::binding_for_action(
  action : @ui.Action,
  window : @ui.Window,
  context? : String,
) -> Kbd? {
  let binding = match context {
    Some(_) => window.app().binding_for_action_in_context(action, context)
    None => window.binding_for_action(action)
  }
  binding.map(Kbd::from_binding)
}

///|
/// 假设焦点在 `handle` 上时，动作 `action` 绑定的按键。按上一帧的元素树找：
/// 这一帧才第一次画出来的句柄找不到上下文，只看不带上下文的绑定。
pub fn Kbd::binding_for_action_in(
  action : @ui.Action,
  handle : @ui.FocusHandle,
  window : @ui.Window,
) -> Kbd? {
  window.binding_for_action_in(action, handle).map(Kbd::from_binding)
}

///|
/// 动作 `action` 绑定的、不带按键上下文（焦点在哪里都生效）的按键。
pub fn Kbd::global_binding_for_action(
  action : @ui.Action,
  window : @ui.Window,
) -> Kbd? {
  window
  .app()
  .binding_for_action_in_context(action, None)
  .map(Kbd::from_binding)
}

///|
/// 每个词的第一个字母大写。
fn capitalize(text : String) -> String {
  let out = StringBuilder()
  let mut first = true
  for c in text {
    if first {
      out.write_string(c.to_string().to_upper())
      first = false
    } else {
      out.write_char(c)
    }
  }
  out.to_string()
}

///|
/// 按键组合的平台写法。
///
/// macOS（<https://support.apple.com/en-us/HT201236>）：修饰键按 ⌃⌥⇧⌘ 的顺序
/// 用符号，紧挨着按键，`cmd-shift-p` 是 `⇧⌘P`。Windows、Linux：
/// `Ctrl+Alt+Shift+Win` 的顺序（Linux 上 `Win` 写成 `Super`），用 `+` 连接，
/// `ctrl-shift-p` 是 `Ctrl+Shift+P`。
/// 字母大写，其它按键首字母大写（`f12` 是 `F12`），特殊键 macOS 用符号。
/// 不给 `platform` 时用 `Kbd::default_platform`。
pub fn Kbd::format(key : @ui.Keystroke, platform? : KbdPlatform) -> String {
  let platform = platform.unwrap_or(default_kbd_platform.val)
  let mac = platform is MacOS
  let platform_key = match platform {
    MacOS => "⌘"
    Windows => "Win"
    Linux => "Super"
  }
  let parts : Array[String] = []
  if key.modifiers.control {
    parts.push(if mac { "⌃" } else { "Ctrl" })
  }
  if key.modifiers.alt {
    parts.push(if mac { "⌥" } else { "Alt" })
  }
  if key.modifiers.shift {
    parts.push(if mac { "⇧" } else { "Shift" })
  }
  if key.modifiers.platform {
    parts.push(platform_key)
  }
  let name = match key.key {
    "ctrl" => if mac { "⌃" } else { "Ctrl" }
    "alt" => if mac { "⌥" } else { "Alt" }
    "shift" => if mac { "⇧" } else { "Shift" }
    "cmd" => platform_key
    "space" => "Space"
    "backspace" => if mac { "⌫" } else { "Backspace" }
    "delete" => if mac { "⌫" } else { "Delete" }
    "escape" => if mac { "⎋" } else { "Esc" }
    "enter" => if mac { "⏎" } else { "Enter" }
    "pagedown" => "Page Down"
    "pageup" => "Page Up"
    "left" => if mac { "←" } else { "Left" }
    "right" => if mac { "→" } else { "Right" }
    "up" => if mac { "↑" } else { "Up" }
    "down" => if mac { "↓" } else { "Down" }
    other => capitalize(other)
  }
  parts.push(name)
  parts.join(if mac { "" } else { "+" })
}

///|
pub impl @ui.IntoElement for Kbd with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Kbd with fn render(self, _window, _app) {
  let text = self.text()
  if !self.appearance {
    return @ui.text(text).into_any()
  }
  let theme = Theme::global()
  let c = theme.colors
  let text_size = rem(0.75)
  let kbd = h_flex()
    .flex_none()
    .justify_center()
    .text_color(text_tint(c.muted_foreground))
    .bg(if self.outline { theme.tokens.background } else { theme.tokens.muted })
    .py(rem(0.125))
    .px(rem(0.25))
    .min_w(rem(1.25))
    .rounded(theme.radius / 2.0)
    .text_size(text_size)
    .line_height(text_size)
    .child(text)
  if self.outline {
    kbd.border(1.0).border_color(c.border) |> ignore
  }
  match self.refine {
    Some(f) => f(kbd).into_any()
    None => kbd.into_any()
  }
}
