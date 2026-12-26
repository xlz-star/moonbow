// 在 diff 上批注再发给 agent（参考 Orca）：悬停 diff 行时行号旁出现“+”，点了在
// 这一行下面插入输入框，保存后显示成批注条（可编辑、删除）；面板底部显示批注的
// 数量，“发送给 agent”把它们组成一条提示交给线程发送（回复中就排队），发完清空。
//
// 批注属于某一份 diff（本轮的第几轮、未提交、分支、相对主分支），换来源、换轮次
// 时各自留着，只显示和发送当前这一份的。未提交、分支这类现取的 diff 重新读到
// 之后，批注按行的内容重新对齐到现在的位置，找不到那一行的（改动已经没了）丢掉。

///|
let note_save : @ui.Action = @ui.action("chat::note_save")

///|
let note_cancel : @ui.Action = @ui.action("chat::note_cancel")

///|
let commit_submit : @ui.Action = @ui.action("chat::commit_submit")

///|
let commit_close : @ui.Action = @ui.action("chat::commit_close")

///|
/// 改动页里两个输入框的按键：批注框里回车保存、Esc 取消（Shift+回车换行由输入框
/// 处理）；提交信息框里 ⌘回车提交、Esc 收起表单。
fn git_bindings() -> Array[@ui.KeyBinding] {
  [
    @ui.KeyBinding::new("enter", note_save, context="NoteInput"),
    @ui.KeyBinding::new("escape", note_cancel, context="NoteInput"),
    @ui.KeyBinding::new(
      "\{command_modifier}-enter",
      commit_submit,
      context="CommitInput",
    ),
    @ui.KeyBinding::new("escape", commit_close, context="CommitInput"),
  ]
}

///|
/// 挂在 diff 一行上的批注。
priv struct Annotation {
  /// 属于哪份 diff，见 `Chat::diff_source_key`
  source : String
  path : String
  kind : LineKind
  /// 这一行在旧、新文件里的行号；这一侧没有这行时是 0
  mut old_no : Int32
  mut new_no : Int32
  /// 那一行的内容，发给 agent 时让它能认出是哪一行
  text : String
  mut note : String
}

///|
priv enum Draft {
  /// 给这一行写新批注
  Adding(Annotation)
  /// 改第几条批注
  Editing(Int32)
}

///|
/// 批注挂在 diff 行上的键，和 `line_key` 一致。
fn Annotation::key(self : Annotation) -> String {
  "\{self.path}:\{self.old_no}:\{self.new_no}"
}

///|
/// 一条批注在提示里的位置说明：新文件的行号；删除的行只有旧文件的行号。
fn Annotation::location(self : Annotation) -> String {
  if self.kind is Removed {
    "\{self.path} 旧文件第 \{self.old_no} 行（这一行被删除了）"
  } else {
    "\{self.path} 第 \{self.new_no} 行"
  }
}

///|
/// 发给 agent 的提示：每条写明文件、行号、那一行的内容和批注。`scope` 说明批注
/// 是在哪份 diff 上写的（“未提交”、“第 2 轮”）。
fn annotation_prompt(notes : ArrayView[Annotation], scope : String) -> String {
  let out = StringBuilder()
  out.write_string(
    "我在 diff（\{scope}）上批注了 \{notes.length()} 处，请逐条处理：\n",
  )
  for i, note in notes {
    out.write_string("\n\{i + 1}. \{note.location()}\n")
    out.write_string("   这一行：\{note.text.trim_end()}\n")
    let lines = note.note.trim().split("\n").to_array()
    for j, line in lines {
      out.write_string(if j == 0 { "   批注：" } else { "         " })
      out.write_string(line.trim_end().to_owned())
      out.write_string("\n")
    }
  }
  out.to_string().trim_end().to_owned()
}

///|
/// diff 重新读到之后，批注挂到现在的行上：同一行（行号和内容都没变）原地不动；
/// 行号变了就找同一个文件里内容一样、离原来最近的那一行；找不到的是 `None`。
fn reanchor_note(note : Annotation, files : ArrayView[DiffFile]) -> Annotation? {
  let mut best : DiffLine? = None
  let mut distance = 0
  let original = if note.kind is Removed { note.old_no } else { note.new_no }
  for file in files {
    guard file.path == note.path else { continue }
    for line in file.lines {
      guard line.kind == note.kind && line.text == note.text else { continue }
      if line.old_no == note.old_no && line.new_no == note.new_no {
        return Some(note)
      }
      let number = if line.kind is Removed { line.old_no } else { line.new_no }
      let gap = (number - original).abs()
      if best is None || gap < distance {
        best = Some(line)
        distance = gap
      }
    }
  }
  match best {
    Some(line) => {
      note.old_no = line.old_no
      note.new_no = line.new_no
      Some(note)
    }
    None => None
  }
}

// ---- 状态 ----

///|
/// 当前看的这份 diff 的名字，批注按它归属。
fn Chat::diff_source_key(self : Chat) -> String {
  match self.diff.source {
    Turn =>
      match self.diff_turn() {
        Some(t) => "turn:\{t}"
        None => "turn"
      }
    Uncommitted => "uncommitted"
    Branch => "branch"
    MainBranch => "main"
  }
}

///|
/// 当前这份 diff 的批注在 `notes` 里的下标。
fn Chat::current_notes(self : Chat) -> Array[Int32] {
  let key = self.diff_source_key()
  let out = []
  for i, note in self.diff.notes {
    if note.source == key {
      out.push(i)
    }
  }
  out
}

///|
/// 当前这份 diff 里各行的键对应的批注下标。
fn Chat::note_map(self : Chat) -> Map[String, Array[Int32]] {
  let map : Map[String, Array[Int32]] = Map([])
  for i in self.current_notes() {
    let key = self.diff.notes[i].key()
    match map.get(key) {
      Some(list) => list.push(i)
      None => map.set(key, [i])
    }
  }
  map
}

///|
/// 正在给哪一行写新批注（那一行的键）。
fn Chat::draft_key(self : Chat) -> String? {
  match self.diff.draft {
    Some(Adding(note)) => Some(note.key())
    _ => None
  }
}

///|
/// 批注输入框，第一次用时建。
fn Chat::note_input(
  self : Chat,
  cx : @ui.Context[Chat],
) -> @ui.Entity[@ui.TextInput] {
  match self.diff.note_input {
    Some(input) => input
    None => {
      let input = cx.new_entity(cx => {
        @ui.TextInput::new(
          cx,
          placeholder="写批注",
          style=bare_input_style(),
          multiline=true,
          max_lines=6,
        )
      })
      input.update(cx.app(), (input, cx) => {
        input.set_key_context("NoteInput", cx)
      })
      self.diff.note_input = Some(input)
      input
    }
  }
}

///|
/// 开始写批注的输入框：先放好文字，光标进去。
fn Chat::open_note_editor(
  self : Chat,
  draft : Draft,
  text : String,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  let input = self.note_input(cx)
  input.update(cx.app(), (input, cx) => input.set_text(text, cx))
  input.read(cx.app()).focus_handle().focus(window)
  self.diff.draft = Some(draft)
  self.diff.notes_message = None
  self.diff.version += 1
  cx.notify()
}

///|
/// 给 `path` 里的这一行写批注。
fn Chat::start_note(
  self : Chat,
  path : String,
  line : DiffLine,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  guard line.kind is (Context | Added | Removed) else { return }
  let note = {
    source: self.diff_source_key(),
    path,
    kind: line.kind,
    old_no: line.old_no,
    new_no: line.new_no,
    text: line.text,
    note: "",
  }
  self.open_note_editor(Adding(note), "", window, cx)
}

///|
/// 改第 `index` 条批注。
fn Chat::edit_note(
  self : Chat,
  index : Int32,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  guard index < self.diff.notes.length() else { return }
  self.open_note_editor(Editing(index), self.diff.notes[index].note, window, cx)
}

///|
/// 保存输入框里的批注；改旧批注时清空等于删掉它。
fn Chat::save_note(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.diff.draft is Some(draft) else { return }
  let text = match self.diff.note_input {
    Some(input) => input.read(cx.app()).text().trim().to_owned()
    None => ""
  }
  self.diff.draft = None
  match draft {
    Adding(note) =>
      if !text.is_empty() {
        note.note = text
        self.diff.notes.push(note)
      }
    Editing(index) =>
      if index < self.diff.notes.length() {
        if text.is_empty() {
          self.diff.notes.remove(index) |> ignore
        } else {
          self.diff.notes[index].note = text
        }
      }
  }
  self.diff.version += 1
  cx.notify()
}

///|
fn Chat::cancel_note(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.diff.draft is Some(_) else { return }
  self.diff.draft = None
  self.diff.version += 1
  cx.notify()
}

///|
fn Chat::delete_note(
  self : Chat,
  index : Int32,
  cx : @ui.Context[Chat],
) -> Unit {
  guard index < self.diff.notes.length() else { return }
  self.diff.notes.remove(index) |> ignore
  self.diff.draft = None
  self.diff.version += 1
  cx.notify()
}

///|
/// 清掉当前这份 diff 的批注。
fn Chat::clear_notes(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let key = self.diff_source_key()
  let keep = self.diff.notes.filter(note => note.source != key)
  self.diff.notes.clear()
  self.diff.notes.push_iter(keep.iter())
  self.diff.draft = None
  self.diff.notes_message = None
  self.diff.version += 1
  cx.notify()
}

///|
/// 把当前这份 diff 的批注组成一条提示发给 agent；发出后清掉它们。agent 还没就绪
/// 时留着，说明原因。
fn Chat::send_notes(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  let indexes = self.current_notes()
  guard !indexes.is_empty() else { return }
  let notes = indexes.map(i => self.diff.notes[i])
  let text = annotation_prompt(notes[:], self.diff_scope_label())
  if self.submit_text(text, cx) {
    self.clear_notes(cx)
  } else {
    self.diff.notes_message = Some("agent 还没有就绪，稍后再发")
    cx.notify()
  }
}

///|
/// 现取的 diff 重新读到了：当前看的这份的批注重新对齐。
fn Chat::reanchor_notes(
  self : Chat,
  key : String,
  files : Array[DiffFile],
) -> Unit {
  let mut changed = false
  let kept = []
  for note in self.diff.notes {
    if note.source != key {
      kept.push(note)
    } else if reanchor_note(note, files[:]) is Some(note) {
      kept.push(note)
    } else {
      changed = true
    }
  }
  guard changed else { return }
  self.diff.notes.clear()
  self.diff.notes.push_iter(kept.iter())
  if self.diff.draft is Some(Editing(_)) {
    self.diff.draft = None
  }
  self.diff.version += 1
}

// ---- 界面 ----

///|
/// 批注条、输入框左边留的空：和代码文字对齐。
fn note_indent(gutter : Float) -> Float {
  gutter * 2.0 + 16.0 + 16.0
}

///|
/// 一条批注：批注文字，右边是编辑和删除。
fn note_bar(
  entity : @ui.Entity[Chat],
  index : Int32,
  note : Annotation,
  gutter : Float,
) -> @ui.Div {
  @ui.div()
  .id("note-\{index}")
  .flex_row()
  .items_start()
  .gap(8.0)
  .pl(note_indent(gutter))
  .pr(8.0)
  .py(4.0)
  .bg(accent.opacity(0.10))
  .font_family("")
  .text_size(12.0)
  .line_height(18.0)
  .child(
    @ui.div()
    .flex_none()
    .pt(2.0)
    .text_color(accent)
    .child(glyph(MessageSquare).size(13.0)),
  )
  .child(
    @ui.div().flex_1().min_w(0.0).text_color(text_primary).child(note.note),
  )
  .child(
    small_button("note-edit-\{index}", Pencil, "编辑批注").on_click((
      _,
      window,
      app,
    ) => entity.update(app, (c, cx) => c.edit_note(index, window, cx))),
  )
  .child(
    small_button("note-delete-\{index}", Trash, "删除批注").on_click((
      _,
      _,
      app,
    ) => entity.update(app, (c, cx) => c.delete_note(index, cx))),
  )
}

///|
/// 批注输入框：回车保存，Shift+回车换行，Esc 取消。
fn Chat::note_editor(
  self : Chat,
  entity : @ui.Entity[Chat],
  gutter : Float,
) -> @ui.Div {
  let hint = @ui.div()
    .flex_1()
    .text_size(11.0)
    .text_color(text_subtle)
    .child("回车保存 · Shift+回车换行 · Esc 取消")
  let text_button = (id : String, label : String, primary : Bool) => {
    let button = @ui.div()
      .id(id)
      .flex_none()
      .px(10.0)
      .h(24.0)
      .line_height(24.0)
      .rounded(6.0)
      .text_size(12.0)
      .cursor_pointer()
      .child(label)
    if primary {
      button.bg(accent).text_color(on_accent).hover(s => s.bg(accent_hover))
    } else {
      button.text_color(text_muted).hover(s => s.bg(surface_hover))
    }
  }
  let boxed = @ui.div()
    .flex_none()
    .px(8.0)
    .py(2.0)
    .rounded(6.0)
    .border(1.0)
    .border_color(border_strong)
    .bg(surface)
    .text_color(text_primary)
  match self.diff.note_input {
    Some(input) => boxed.child(input) |> ignore
    None => ()
  }
  @ui.div()
  .flex_col()
  .gap(6.0)
  .pl(note_indent(gutter))
  .pr(8.0)
  .py(6.0)
  .bg(accent.opacity(0.06))
  .font_family("")
  .text_size(12.0)
  .line_height(18.0)
  .child(boxed)
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(6.0)
    .child(hint)
    .child(
      text_button("note-cancel", "取消", false).on_click((_, _, app) => {
        entity.update(app, (c, cx) => c.cancel_note(cx))
      }),
    )
    .child(
      text_button("note-save", "保存", true).on_click((_, _, app) => {
        entity.update(app, (c, cx) => c.save_note(cx))
      }),
    ),
  )
}

///|
/// 面板底部：“N 条批注 · 发送给 agent · 清空”；没有批注时不显示。
fn Chat::notes_footer(self : Chat, entity : @ui.Entity[Chat]) -> @ui.Div? {
  let count = self.current_notes().length()
  guard count > 0 else { return None }
  let action = (id : String, label : String, color : @scene.Rgba) => {
    @ui.div()
    .id(id)
    .flex_none()
    .px(8.0)
    .h(24.0)
    .line_height(24.0)
    .rounded(6.0)
    .text_color(color)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .child(label)
  }
  let dot = () => {
    @ui.div().flex_none().px(2.0).text_color(text_subtle).child("·")
  }
  let footer = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(2.0)
    .h(36.0)
    .px(12.0)
    .border_t(1.0)
    .border_color(border)
    .bg(panel_bg)
    .text_size(12.0)
    .text_color(text_muted)
    .child(
      @ui.div()
      .flex_none()
      .pr(6.0)
      .text_color(accent)
      .child(glyph(MessageSquare).size(13.0)),
    )
    .child(@ui.div().flex_none().child("\{count} 条批注"))
    .child(dot())
    .child(
      action("notes-send", "发送给 agent", accent).on_click((_, _, app) => {
        entity.update(app, (c, cx) => c.send_notes(cx))
      }),
    )
    .child(dot())
    .child(
      action("notes-clear", "清空", text_muted).on_click((_, _, app) => {
        entity.update(app, (c, cx) => c.clear_notes(cx))
      }),
    )
  if self.diff.notes_message is Some(message) {
    footer
    .child(@ui.div().flex_1())
    .child(@ui.div().flex_none().text_color(warning).child(message))
    |> ignore
  }
  Some(footer)
}
