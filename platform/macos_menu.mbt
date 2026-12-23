// 菜单栏和托盘：把 `ui` 解析后的菜单（`ResolvedMenuItem`、`ResolvedTray`）序列化成 JSON，交给
// `macos_menu.c` 建成 NSMenu、NSStatusItem。纯函数，有单元测试。

///|
/// 标准项在 C 一侧的名字，和 `macos_menu.c` 的 `mb_standards` 一致。
fn standard_name(item : @ui.StandardMenuItem) -> String {
  match item {
    About => "about"
    Services => "services"
    Hide => "hide"
    HideOthers => "hide_others"
    ShowAll => "show_all"
    Quit => "quit"
    Undo => "undo"
    Redo => "redo"
    Cut => "cut"
    Copy => "copy"
    Paste => "paste"
    SelectAll => "select_all"
    Minimize => "minimize"
    Zoom => "zoom"
    Fullscreen => "fullscreen"
    CloseWindow => "close_window"
    BringAllToFront => "bring_all_to_front"
  }
}

///|
/// 功能键的字符（NSF1FunctionKey 起，U+F704）。
fn function_key_char(n : Int32) -> String {
  (0xF703 + n).unsafe_to_char().to_string()
}

///|
/// `f1` 到 `f24` 的序号，不是功能键返回 0。
fn function_key_number(key : String) -> Int32 {
  guard key.length() >= 2 && key.has_prefix("f") else { return 0 }
  let mut n = 0
  for c in key[1:] {
    guard c is ('0'..<='9') else { return 0 }
    n = n * 10 + (c.to_int() - '0'.to_int())
  }
  if n >= 1 && n <= 24 {
    n
  } else {
    0
  }
}

///|
/// 快捷键换成 NSMenuItem 的 `keyEquivalent`（字符串）和 `keyEquivalentModifierMask`。
///
/// 没有命令、控制、选项修饰键的快捷键（`=`、`r`、方向键）不交给系统：系统菜单的快捷键
/// 优先于视图，会把输入文字时按的这些键吞掉。这种绑定仍然由框架自己的按键分发处理，只是
/// 菜单里不显示。功能键没有这个问题。
fn menu_key(stroke : @ui.Keystroke) -> (String, Int32)? {
  let m = stroke.modifiers
  let mut mods = 0
  if m.shift {
    mods = mods | 0x20000
  }
  if m.control {
    mods = mods | 0x40000
  }
  if m.alt {
    mods = mods | 0x80000
  }
  if m.platform {
    mods = mods | 0x100000
  }
  let guarded = m.control || m.alt || m.platform
  let mut function = false
  let key = match stroke.key {
    "enter" => "\r"
    "tab" => "\t"
    "escape" => "\u{1b}"
    "backspace" => "\u{8}"
    "delete" => "\u{f728}"
    "space" => " "
    "up" => "\u{f700}"
    "down" => "\u{f701}"
    "left" => "\u{f702}"
    "right" => "\u{f703}"
    "home" => "\u{f729}"
    "end" => "\u{f72b}"
    "pageup" => "\u{f72c}"
    "pagedown" => "\u{f72d}"
    key => {
      let n = function_key_number(key)
      if n > 0 {
        function = true
        function_key_char(n)
      } else if key.length() == 1 {
        key
      } else {
        return None
      }
    }
  }
  if !guarded && !function {
    return None
  }
  Some((key, mods))
}

///|
fn menu_item_json(item : @ui.ResolvedMenuItem) -> Json {
  let obj : Map[String, Json] = {
    "id": Json::string(item.id),
    "kind": Json::string(
      match item.kind {
        Normal => "normal"
        Separator => "separator"
        Submenu => "submenu"
      },
    ),
    "label": Json::string(item.label),
    "enabled": Json::boolean(item.enabled),
    "checked": Json::boolean(item.checked),
    "native": Json::boolean(item.native),
  }
  if item.standard is Some(standard) {
    obj["standard"] = Json::string(standard_name(standard))
  }
  if item.shortcut is Some(stroke) && menu_key(stroke) is Some((key, mods)) {
    obj["key"] = Json::string(key)
    obj["mods"] = Json::number(mods.to_double())
  }
  obj["children"] = Json::array(item.children.map(menu_item_json))
  Json::object(obj)
}

///|
fn menu_bar_json(menus : Array[@ui.ResolvedMenuItem]) -> String {
  Json::array(menus.map(menu_item_json)).stringify()
}

///|
fn tray_json(tray : @ui.ResolvedTray) -> String {
  let icon : Map[String, Json] = match tray.icon {
    Image(_, template~) =>
      { "kind": Json::string("image"), "template": Json::boolean(template) }
    Symbol(name) =>
      { "kind": Json::string("symbol"), "name": Json::string(name) }
    Text(text) => { "kind": Json::string("text"), "text": Json::string(text) }
  }
  Json::object({
    "id": Json::string(tray.id),
    "icon": Json::object(icon),
    "tooltip": Json::string(tray.tooltip),
    "title": Json::string(tray.title),
    "clickable": Json::boolean(tray.clickable),
    "menu": Json::array(tray.menu.map(menu_item_json)),
  }).stringify()
}
