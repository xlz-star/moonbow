// 输入框卡片：多行输入框，底部的设置胶囊（权限、模式、模型和思考强度）和它们
// 的弹出菜单，输入 `/`、`$`、`@` 时的补全菜单，以及回复中排队的消息。

///|
let menu_up : @ui.Action = @ui.action("chat::menu_up")

///|
let menu_down : @ui.Action = @ui.action("chat::menu_down")

///|
let menu_accept : @ui.Action = @ui.action("chat::menu_accept")

///|
let menu_close : @ui.Action = @ui.action("chat::menu_close")

///|
/// 菜单打开时，输入框挂上 `ChatMenu` 上下文；同一元素上后登记的绑定优先，所以
/// 上下键、回车、Tab、Esc 先给菜单，不给输入框。
fn menu_bindings() -> Array[@ui.KeyBinding] {
  [
    ("up", menu_up),
    ("down", menu_down),
    ("enter", menu_accept),
    ("tab", menu_accept),
    ("escape", menu_close),
  ].map(entry => @ui.KeyBinding::new(entry.0, entry.1, context="ChatMenu"))
}

///|
/// 输入框底部胶囊的弹出菜单。
#derive(Eq)
priv enum Popover {
  /// 某个设置项（模式等）的可选值，参数是设置项编号
  Config(String)
  Permission
  /// 模型列表和其余模型参数（思考强度等）
  Model
}

///|
#derive(Eq)
priv enum CompletionKind {
  /// `/`：agent 的命令（技能排在后面）
  Command
  /// `$`：技能
  Skill
  /// `@`：工作区的文件和目录
  File
}

///|
/// 正在补全的一段：输入框里 [`start`, `end`) 是触发字符加查询，`end` 是光标。
#derive(Eq)
priv struct Completion {
  kind : CompletionKind
  start : Int32
  end : Int32
  query : String
}

///|
/// 菜单里的一项。
priv struct MenuEntry {
  icon : @icons.IconName?
  label : String
  detail : String
  /// 当前选中的值，右边打勾
  checked : Bool
  /// 补全时插入的文字；设置项菜单里是值。空字符串表示不可选（提示行）
  value : String
}

///|
let menu_row_height : Float = 30.0

///|
let menu_tall_row_height : Float = 46.0

///|
let menu_max_height : Float = 300.0

///|
/// 补全菜单最多列多少个文件。
let max_file_entries : Int32 = 50

///|
/// 光标前的一段触发了哪种补全：`/`、`$` 只在整条消息开头（agent 只认开头的
/// 命令），`@` 的规则和消息里认引用一样（见 `mention_starts_at`）。光标在一个
/// 词中间时不触发。
fn find_completion(text : String, caret : Int32) -> Completion? {
  guard caret > 0 else { return None }
  let at_word_end = caret == text.length() ||
    is_space_unit(text.code_unit_at(caret))
  let first = text.code_unit_at(0)
  if at_word_end && (first == '/' || first == '$') {
    let mut i = 1
    while i < caret && !is_space_unit(text.code_unit_at(i)) {
      i += 1
    }
    if i == caret {
      return Some({
        kind: if first == '/' {
          Command
        } else {
          Skill
        },
        start: 0,
        end: caret,
        query: text.clamped_view(start=1, end=caret).to_owned(),
      })
    }
  }
  guard caret == text.length() || is_mention_stop(text.code_unit_at(caret)) else {
    return None
  }
  let mut start = caret
  while start > 0 && !is_mention_stop(text.code_unit_at(start - 1)) {
    start -= 1
  }
  for i = start; i < caret; i = i + 1 {
    if mention_starts_at(text, i) {
      return Some({
        kind: File,
        start: i,
        end: caret,
        query: text.clamped_view(start=i + 1, end=caret).to_owned(),
      })
    }
  }
  None
}

///|
/// 名字和查询的匹配程度：前缀 2，包含 1，不匹配 0（不分大小写）。
fn name_match(name : String, query : String) -> Int32 {
  let name = name.to_lower()
  let query = query.to_lower()
  if name.has_prefix(query) {
    2
  } else if name.contains(query) {
    1
  } else {
    0
  }
}

///|
fn Chat::command_entries(
  self : Chat,
  query : String,
  skills_only : Bool,
) -> Array[MenuEntry] {
  let prefix : Array[MenuEntry] = []
  let rest : Array[MenuEntry] = []
  let skills : Array[MenuEntry] = []
  // 客户端自己的命令（分叉、旁聊）排在同一档的最前面
  if !skills_only {
    for item in self.client_entries() {
      let level = name_match(item.0, query)
      if level == 2 {
        prefix.push(item.1)
      } else if level == 1 {
        rest.push(item.1)
      }
    }
  }
  for command in self.commands {
    let skill = command.is_skill()
    guard !skills_only || skill else { continue }
    // 和客户端命令重名的 agent 命令不列：发送时先被客户端拦下
    if !skill && is_client_command_name(command.name) {
      continue
    }
    let name = if skill {
      command.name.clamped_view(start=6).to_owned()
    } else {
      command.name
    }
    let level = name_match(name, query)
    guard level > 0 else { continue }
    let entry = {
      icon: Some(if skill { @icons.IconName::Sparkles } else { Terminal }),
      label: if command.hint.is_empty() {
        if skill {
          name
        } else {
          "/\{name}"
        }
      } else if skill {
        "\{name} \{command.hint}"
      } else {
        "/\{name} \{command.hint}"
      },
      detail: command.description,
      checked: false,
      value: "/\{command.name} ",
    }
    if skill {
      skills.push(entry)
    } else if level == 2 {
      prefix.push(entry)
    } else {
      rest.push(entry)
    }
  }
  [..prefix, ..rest, ..skills]
}

///|
fn Chat::file_entries(self : Chat, query : String) -> Array[MenuEntry] {
  guard self.files.state is Loaded else {
    return [
      {
        icon: Some(LoaderCircle),
        label: "正在读取文件列表…",
        detail: "",
        checked: false,
        value: "",
      },
    ]
  }
  self.files
  .search(query, max_file_entries)
  .map(path => {
    let dir = path.has_suffix("/")
    let trimmed = path.trim_end(chars="/")
    let (name, parent) = match trimmed.rev_find("/") {
      Some(i) =>
        (
          trimmed.clamped_view(start=i + 1).to_owned(),
          trimmed.clamped_view(end=i).to_owned(),
        )
      None => (trimmed.to_owned(), "")
    }
    {
      icon: Some(if dir { @icons.IconName::Folder } else { File }),
      label: if dir {
        name + "/"
      } else {
        name
      },
      detail: parent,
      checked: false,
      // 选中目录后接着在里面找，不加空格
      value: if dir {
        "@\{path}"
      } else {
        "@\{path} "
      },
    }
  })
}

///|
fn Chat::completion_entries(
  self : Chat,
  completion : Completion,
) -> Array[MenuEntry] {
  match completion.kind {
    Command => self.command_entries(completion.query, false)
    Skill => self.command_entries(completion.query, true)
    File => self.file_entries(completion.query)
  }
}

///|
fn Chat::config_option(self : Chat, id : String) -> ConfigOption? {
  for option in self.config {
    if option.id == id {
      return Some(option)
    }
  }
  None
}

///|
fn Chat::model_option(self : Chat) -> ConfigOption? {
  for option in self.config {
    if option.category == "model" {
      return Some(option)
    }
  }
  None
}

///|
fn Chat::model_entries(self : Chat) -> Array[MenuEntry] {
  guard self.model_option() is Some(option) else { return [] }
  let query = self.model_query.trim().to_owned()
  let out = []
  for choice in option.choices {
    if query.is_empty() ||
      name_match(choice.name, query) > 0 ||
      name_match(choice.value, query) > 0 {
      let provider = match choice.value.find("/") {
        Some(i) => choice.value.clamped_view(end=i).to_owned()
        None => ""
      }
      out.push({
        icon: None,
        label: choice.name,
        detail: provider,
        checked: choice.value == option.current,
        value: choice.value,
      })
    }
  }
  out
}

///|
/// 当前打开的菜单里的各项：补全菜单优先。
fn Chat::menu_entries(self : Chat) -> Array[MenuEntry] {
  match (self.completion, self.popover) {
    (Some(completion), _) => self.completion_entries(completion)
    (None, Some(Config(id))) =>
      match self.config_option(id) {
        Some(option) =>
          option.choices.map(choice => {
            icon: None,
            label: choice.name,
            detail: choice.description,
            checked: choice.value == option.current,
            value: choice.value,
          })
        None => []
      }
    (None, Some(Permission)) =>
      permission_modes.map(mode => {
        icon: Some(mode.icon()),
        label: mode.label(),
        detail: mode.description(),
        checked: mode == self.permission_mode,
        value: "",
      })
    (None, Some(Model)) => self.model_entries()
    (None, None) => []
  }
}

///|
fn Chat::menu_row_height(self : Chat) -> Float {
  if self.completion is None && self.popover is Some(Permission) {
    menu_tall_row_height
  } else {
    menu_row_height
  }
}

///|
/// 键盘选中的一项滚进菜单的可见范围。
fn Chat::reveal_menu_item(self : Chat, count : Int32) -> Unit {
  let row = self.menu_row_height()
  let top = Float::from_int(self.menu_index) * row
  let visible = menu_max_height.min(Float::from_int(count) * row)
  let offset = self.menu_scroll.offset()
  if top < offset {
    self.menu_scroll.scroll_to(top)
  } else if top + row > offset + visible {
    self.menu_scroll.scroll_to(top + row - visible)
  }
}

///|
/// 输入框的按键上下文跟着菜单走：有菜单时挂上 `ChatMenu`，编辑旧消息时挂上
/// `ChatEdit`（Esc 取消编辑）。模型列表的搜索框一直挂着（它只在模型菜单里出现）。
fn Chat::sync_menu_context(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let open = self.completion is Some(_) ||
    (self.popover is Some(popover) && popover != Model)
  let context = if open {
    "ChatMenu"
  } else if self.editing is Some(_) {
    "ChatEdit"
  } else {
    ""
  }
  self.input.update(cx.app(), (input, cx) => input.set_key_context(context, cx))
}

///|
/// 输入框的文字或光标变了：看光标前的一段要不要打开、更新或关掉补全菜单。
fn Chat::update_completion(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let input = self.input.read(cx.app())
  let text = input.text()
  // Esc 关掉后，文字没变就不再打开
  if self.dismissed is Some(dismissed) && dismissed == text {
    return
  }
  self.dismissed = None
  let (start, end) = input.selected_range()
  let found = if start == end && input.marked_range() is None {
    find_completion(text, end)
  } else {
    None
  }
  if found is Some({ kind: File, .. }) {
    self.load_files(cx)
  }
  let next = match found {
    Some(completion) if !self.completion_entries(completion).is_empty() =>
      Some(completion)
    _ => None
  }
  guard next != self.completion else { return }
  let same_query = match (next, self.completion) {
    (Some(a), Some(b)) => a.kind == b.kind && a.query == b.query
    _ => false
  }
  if !same_query {
    self.menu_index = 0
    self.menu_scroll.scroll_to(0.0)
  }
  self.completion = next
  if next is Some(_) {
    self.popover = None
  }
  self.sync_menu_context(cx)
  cx.notify()
}

///|
/// 模型搜索框的文字变了：从第一项重新选。
fn Chat::update_model_query(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let query = self.model_search.read(cx.app()).text()
  guard query != self.model_query else { return }
  self.model_query = query
  self.menu_index = 0
  self.menu_scroll.scroll_to(0.0)
  cx.notify()
}

///|
/// 打开胶囊的弹出菜单，已经开着时关掉。高亮当前选中的值。
fn Chat::toggle_popover(
  self : Chat,
  popover : Popover,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  if self.popover == Some(popover) {
    self.close_menus(window, cx)
    return
  }
  self.popover = Some(popover)
  self.completion = None
  if popover == Model {
    let app = cx.app()
    self.model_search.update(app, (search, cx) => search.set_text("", cx))
    self.model_query = ""
    self.model_search.read(app).focus_handle().focus(window)
  }
  let entries = self.menu_entries()
  self.menu_index = 0
  for i, entry in entries {
    if entry.checked {
      self.menu_index = i
    }
  }
  self.menu_scroll.scroll_to(0.0)
  self.reveal_menu_item(entries.length())
  self.sync_menu_context(cx)
  cx.notify()
}

///|
/// 关掉菜单。补全菜单记下当时的文字，文字不变就不再自动打开。
fn Chat::close_menus(
  self : Chat,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  let app = cx.app()
  if self.completion is Some(_) {
    self.dismissed = Some(self.input.read(app).text())
    self.completion = None
  }
  if self.popover is Some(Model) {
    self.input.read(app).focus_handle().focus(window)
  }
  self.popover = None
  self.sync_menu_context(cx)
  cx.notify()
}

///|
fn Chat::move_menu(self : Chat, delta : Int32, cx : @ui.Context[Chat]) -> Unit {
  let count = self.menu_entries().length()
  guard count > 0 else { return }
  self.menu_index = (self.menu_index + delta + count) % count
  self.reveal_menu_item(count)
  cx.notify()
}

///|
/// 回车 / Tab：选中高亮的一项；菜单是空的时照常发送。
fn Chat::accept_menu(
  self : Chat,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  let entries = self.menu_entries()
  if entries.is_empty() {
    self.close_menus(window, cx)
    self.send(cx)
    return
  }
  self.pick(self.menu_index.clamp(min=0, max=entries.length() - 1), window, cx)
}

///|
/// 选中菜单里的第 `index` 项。
fn Chat::pick(
  self : Chat,
  index : Int32,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  let entries = self.menu_entries()
  guard index >= 0 && index < entries.length() else { return }
  let entry = entries[index]
  match (self.completion, self.popover) {
    (Some(completion), _) => {
      self.completion = None
      if !entry.value.is_empty() {
        self.input.update(cx.app(), (input, cx) => {
          input.replace_text_in_range(
            Some((completion.start, completion.end)),
            entry.value,
            cx,
          )
        })
      }
      self.sync_menu_context(cx)
      cx.notify()
    }
    (None, Some(Config(id))) => {
      self.choose_config(id, entry.value, cx)
      self.close_menus(window, cx)
    }
    (None, Some(Permission)) => {
      self.choose_permission(permission_modes[index], cx)
      self.close_menus(window, cx)
    }
    (None, Some(Model)) => {
      if self.model_option() is Some(option) {
        self.choose_config(option.id, entry.value, cx)
      }
      self.close_menus(window, cx)
    }
    (None, None) => ()
  }
}

// ---- 界面 ----

///|
fn menu_card() -> @ui.Div {
  @ui.div()
  .flex_col()
  .p(4.0)
  .rounded(10.0)
  .bg(surface)
  .border(1.0)
  .border_color(border_strong)
  .shadow_lg()
  .text_size(13.0)
  .text_color(text_primary)
}

///|
/// 菜单的各行：高亮的一行加底色，选中的值打勾；行高固定，超过最大高度时滚动。
fn Chat::menu_rows(
  self : Chat,
  entries : Array[MenuEntry],
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let row_height = self.menu_row_height()
  let tall = row_height > menu_row_height
  let rows = @ui.div()
    .flex_col()
    .max_h(menu_max_height)
    .overflow_y_scroll(self.menu_scroll)
  for i, entry in entries {
    let row = @ui.div()
      .id("menu-\{i}")
      .flex_none()
      .flex_row()
      .items_center()
      .gap(8.0)
      .h(row_height)
      .px(8.0)
      .rounded(6.0)
      .on_click(cx.listener((this, _, window, cx) => this.pick(i, window, cx)))
    if !entry.value.is_empty() || self.popover is Some(Permission) {
      row.cursor_pointer().hover(s => s.bg(surface_hover)) |> ignore
    }
    if i == self.menu_index {
      row.bg(surface_hover) |> ignore
    }
    if entry.icon is Some(icon) {
      row.child(glyph(icon).size(14.0).text_color(text_subtle)) |> ignore
    }
    let label = @ui.div().line_height(18.0).truncate().child(entry.label)
    let detail = @ui.div()
      .line_height(16.0)
      .truncate()
      .text_size(12.0)
      .text_color(text_subtle)
      .child(entry.detail)
    if tall {
      row.child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .flex_col()
        .gap(2.0)
        .child(label.font_weight(600))
        .child(detail),
      )
      |> ignore
    } else {
      row
      .child(label.flex_none().max_w(260.0))
      .child(detail.flex_1().min_w(0.0))
      |> ignore
    }
    if entry.checked {
      row.child(@icons.icon(Check).size(14.0).text_color(accent).alt("已选"))
      |> ignore
    }
    rows.child(row) |> ignore
  }
  rows
}

///|
/// 输入框底部的胶囊按钮：`label` 太长时截短，`suffix` 跟在后面、不截短。
fn pill(
  id : String,
  icon : @icons.IconName,
  icon_color : @scene.Rgba,
  label : String,
  open : Bool,
  suffix? : String,
) -> @ui.Div {
  let pill = @ui.div()
    .id(id)
    .min_w(0.0)
    .flex_row()
    .items_center()
    .gap(5.0)
    .h(26.0)
    .px(8.0)
    .rounded(7.0)
    .text_size(12.0)
    .text_color(text_muted)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .child(glyph(icon).size(14.0).text_color(icon_color))
    .child(
      @ui.div()
      .min_w(0.0)
      .max_w(240.0)
      .line_height(16.0)
      .truncate()
      .child(label),
    )
  if suffix is Some(suffix) {
    pill.child(@ui.div().flex_none().line_height(16.0).child(suffix)) |> ignore
  }
  pill.child(glyph(ChevronDown).size(12.0).text_color(text_subtle)) |> ignore
  if open {
    pill.bg(surface_hover) |> ignore
  }
  pill
}

///|
/// 胶囊和它的弹出菜单：菜单置顶绘制，底边贴着胶囊上方 6 px，点外面关闭（这次
/// 按下不再传下去，点胶囊本身就是关掉）。`shrink` 为真时一行放不下就先缩这个
/// 胶囊（文字截短）。
fn Chat::with_popover(
  self : Chat,
  button : @ui.Div,
  popover : Popover,
  menu : () -> @ui.Div,
  align_right~ : Bool = false,
  shrink~ : Bool = false,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let wrapper = @ui.div().flex_row()
  if shrink {
    wrapper.min_w(0.0) |> ignore
  } else {
    wrapper.flex_none() |> ignore
  }
  wrapper.child(
    button.on_click(
      cx.listener((this, _, window, cx) => {
        this.toggle_popover(popover, window, cx)
      }),
    ),
  )
  |> ignore
  if self.popover == Some(popover) {
    let anchor = @ui.div().absolute().bottom_full().pb(6.0)
    if align_right {
      anchor.right(0.0) |> ignore
    } else {
      anchor.left(0.0) |> ignore
    }
    wrapper.child(
      @ui.deferred(
        anchor.child(
          menu()
          .occlude()
          .on_mouse_down_out(
            cx.listener((this, _, window, cx) => {
              this.close_menus(window, cx)
              window.stop_propagation()
            }),
          ),
        ),
      ),
    )
    |> ignore
  }
  wrapper
}

///|
/// 模型菜单：搜索框、模型列表，下面是其余模型参数（思考强度等）的选项。
fn Chat::model_menu(self : Chat, cx : @ui.Context[Chat]) -> @ui.Div {
  let card = menu_card()
    .w(380.0)
    .child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(6.0)
      .px(8.0)
      .pb(4.0)
      .border_b(1.0)
      .border_color(border)
      .text_color(text_subtle)
      .child(glyph(Search).size(14.0))
      .child(
        @ui.div().flex_1().text_color(text_primary).child(self.model_search),
      ),
    )
  let entries = self.model_entries()
  if entries.is_empty() {
    card.child(
      @ui.div()
      .px(8.0)
      .py(8.0)
      .text_size(12.0)
      .text_color(text_subtle)
      .child("没有匹配的模型"),
    )
    |> ignore
  } else {
    card.child(self.menu_rows(entries, cx).pt(4.0)) |> ignore
  }
  for option in self.config {
    guard option.category != "model" && option.category != "mode" else {
      continue
    }
    let chips = @ui.div().flex_row().flex_wrap().gap(4.0)
    for i, choice in option.choices {
      let selected = choice.value == option.current
      let id = option.id
      let value = choice.value
      let chip = @ui.div()
        .id("option-\{id}-\{i}")
        .px(8.0)
        .py(3.0)
        .rounded(6.0)
        .text_size(12.0)
        .cursor_pointer()
        .on_click(
          cx.listener((this, _, _, cx) => this.choose_config(id, value, cx)),
        )
        .child(choice.name)
      if selected {
        chip.bg(accent).text_color(on_accent) |> ignore
      } else {
        chip
        .bg(surface_hover)
        .text_color(text_muted)
        .hover(s => s.bg(border_strong))
        |> ignore
      }
      chips.child(chip) |> ignore
    }
    card.child(
      @ui.div()
      .flex_col()
      .gap(6.0)
      .px(8.0)
      .pt(8.0)
      .pb(4.0)
      .border_t(1.0)
      .border_color(border)
      .child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .text_size(12.0)
        .text_color(text_subtle)
        .child(
          glyph(
            if option.category == "thought_level" {
              @icons.IconName::Brain
            } else {
              Settings
            },
          ).size(13.0),
        )
        .child(option.name),
      )
      .child(chips),
    )
    |> ignore
  }
  card.child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(6.0)
    .px(8.0)
    .pt(6.0)
    .text_size(11.0)
    .text_color(text_subtle)
    .child(glyph(Cpu).size(12.0))
    .child(self.agent),
  )
}

///|
/// 思考强度：模型胶囊里跟在模型名后面。
fn Chat::model_effort(self : Chat) -> String? {
  for option in self.config {
    if option.category == "thought_level" {
      return Some(option.current_name())
    }
  }
  None
}

///|
/// 输入框底部一行：权限、模式胶囊在左，模型胶囊和发送 / 停止按钮在右。
fn Chat::composer_toolbar(self : Chat, cx : @ui.Context[Chat]) -> @ui.Div {
  let row = @ui.div().flex_row().items_center().gap(2.0)
  row.child(attach_button(cx)) |> ignore
  let mode = self.permission_mode
  row.child(
    self.with_popover(
      pill(
        "pill-permission",
        mode.icon(),
        mode.color(),
        mode.label(),
        self.popover == Some(Permission),
      ),
      Permission,
      () => menu_card().w(320.0).child(self.menu_rows(self.menu_entries(), cx)),
      cx,
    ),
  )
  |> ignore
  for option in self.config {
    guard option.category == "mode" else { continue }
    let popover = Config(option.id)
    row.child(
      self.with_popover(
        pill(
          "pill-\{option.id}",
          ListTodo,
          text_subtle,
          option.current_name(),
          self.popover == Some(popover),
        ),
        popover,
        () => {
          menu_card().w(320.0).child(self.menu_rows(self.menu_entries(), cx))
        },
        cx,
      ),
    )
    |> ignore
  }
  row.child(@ui.div().flex_1()) |> ignore
  match self.model_option() {
    Some(model) =>
      row.child(
        self.with_popover(
          pill(
            "pill-model",
            Cpu,
            text_subtle,
            model.current_name(),
            self.popover == Some(Model),
            suffix?=self.model_effort().map(effort => "· \{effort}"),
          ),
          Model,
          () => self.model_menu(cx),
          align_right=true,
          shrink=true,
          cx,
        ),
      )
      |> ignore
    None =>
      row.child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .px(8.0)
        .text_size(12.0)
        .text_color(text_subtle)
        .child(glyph(Cpu).size(14.0))
        .child(self.agent),
      )
      |> ignore
  }
  row.child(@ui.div().flex_none().w(6.0)).child(self.send_button(cx))
}

///|
fn Chat::send_button(self : Chat, cx : @ui.Context[Chat]) -> @ui.Div {
  let button = @ui.div()
    .id("send")
    .flex_none()
    .flex_row()
    .items_center()
    .justify_center()
    .size(30.0)
    .rounded(15.0)
    .text_color(on_accent)
  match self.phase {
    Prompting =>
      button
      .a11y_label("停止回复")
      .bg(danger)
      .hover(s => s.bg(danger_hover))
      .cursor_pointer()
      .on_click(cx.listener((this, _, _, cx) => this.cancel(cx)))
      .child(glyph(Square).size(12.0))
    Ready =>
      button
      .a11y_label("发送")
      .bg(accent)
      .hover(s => s.bg(accent_hover))
      .cursor_pointer()
      .on_click(cx.listener((this, _, _, cx) => this.send(cx)))
      .child(glyph(ArrowUp))
    _ =>
      button
      .a11y_label("发送")
      .bg(surface_hover)
      .text_color(text_subtle)
      .child(glyph(ArrowUp))
  }
}

///|
/// 排队的消息：等这一轮回复结束后依次发出；停止回复后暂停，可以手动发。
fn Chat::queue_view(self : Chat, cx : @ui.Context[Chat]) -> @ui.Div {
  let list = @ui.div().flex_col().gap(4.0)
  for i, item in self.queue {
    let text = if item.attachments.is_empty() {
      item.text
    } else {
      "\{item.text}（\{item.attachments.length()} 个附件）"
    }
    let row = @ui.div()
      .flex_row()
      .items_center()
      .gap(8.0)
      .px(12.0)
      .py(6.0)
      .rounded(10.0)
      .bg(surface)
      .border(1.0)
      .border_color(border)
      .text_size(13.0)
      .child(glyph(Clock).size(14.0).text_color(text_subtle))
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .line_height(18.0)
        .truncate()
        .text_color(text_muted)
        .child(text),
      )
    // 回复结束后可以立即发；回复中可以插话，不等这一轮结束
    let action = match self.phase {
      Ready =>
        Some(
          ("发送", cx.listener((this, _, _, cx) => this.send_queued(i, cx))),
        )
      Prompting =>
        Some(
          ("插话", cx.listener((this, _, _, cx) => this.steer_queued(i, cx))),
        )
      _ => None
    }
    if action is Some((label, handler)) {
      let button = @ui.div()
        .id("queue-send-\{i}")
        .flex_row()
        .items_center()
        .gap(4.0)
        .px(8.0)
        .py(2.0)
        .rounded(6.0)
        .text_size(12.0)
        .text_color(accent)
        .cursor_pointer()
        .hover(s => s.bg(surface_hover))
        .on_click(handler)
      if self.phase is Prompting {
        button.child(glyph(CornerDownRight).size(12.0)) |> ignore
      }
      row.child(button.child(label)) |> ignore
    }
    row.child(
      @ui.div()
      .id("queue-remove-\{i}")
      .a11y_label("移除排队的消息")
      .flex_row()
      .items_center()
      .justify_center()
      .size(20.0)
      .rounded(5.0)
      .text_color(text_subtle)
      .cursor_pointer()
      .hover(s => s.bg(surface_hover))
      .on_click(
        cx.listener((this, _, _, cx) => {
          if i < this.queue.length() {
            this.queue.remove(i) |> ignore
          }
          cx.notify()
        }),
      )
      .child(glyph(X).size(12.0)),
    )
    |> ignore
    list.child(row) |> ignore
  }
  list
}

///|
/// 输入框卡片和上面排队的消息。补全菜单置顶绘制在卡片上方，和卡片一样宽。
fn Chat::composer(self : Chat, cx : @ui.Context[Chat]) -> @ui.Div {
  let card = @ui.div()
    .flex_col()
    .gap(8.0)
    .px(14.0)
    .pt(12.0)
    .pb(8.0)
    .rounded(16.0)
    .bg(surface)
    .border(1.0)
    .border_color(border_strong)
  if self.completion is Some(_) {
    card.child(
      @ui.deferred(
        @ui.div()
        .absolute()
        .left(0.0)
        .right(0.0)
        .bottom_full()
        .pb(8.0)
        .child(
          menu_card()
          .occlude()
          .on_mouse_down_out(
            cx.listener((this, _, window, cx) => this.close_menus(window, cx)),
          )
          .child(self.menu_rows(self.menu_entries(), cx)),
        ),
      ),
    )
    |> ignore
  }
  if self.editing is Some(turn) {
    card.child(self.edit_banner(turn, cx)) |> ignore
  }
  if !self.attachments.is_empty() {
    card.child(self.attachment_bar(cx)) |> ignore
  }
  card.child(self.input).child(self.composer_toolbar(cx)) |> ignore
  @ui.div()
  .flex_none()
  .w_full()
  .max_w(content_width)
  .self_center()
  .flex_col()
  .gap(8.0)
  .px(24.0)
  .pt(4.0)
  .pb(20.0)
  .child(self.queue_view(cx))
  .child(card)
}
