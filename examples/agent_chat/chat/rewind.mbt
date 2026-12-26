// 编辑旧消息，回退后重发。
//
// ACP 没有截断会话的办法（`session/fork` 只能整份复制），所以回退分两步：
// 1. 文件：用那一轮发出前的快照把工作区还原（只动两次快照之间变了的文件，
//    新加的删掉，改过和删掉的从快照恢复），不碰仓库的 index 和 ref
// 2. 对话：重发的消息前面加一段说明（`rewind_note`），告诉 agent 从哪条消息
//    起的对话作废、文件已经撤销
// 作废的轮次在界面上折起来。哪些轮次作废由说明本身推出（`apply_rewinds`），
// 所以重启后 `session/load` 回放出来照样能折起来，不用另外存盘。

///|
/// 说明的开头，`rewind_marker` 靠它认出回退后重发的消息。
let rewind_prefix : String = "（回退）"

///|
/// 回退到第 `turn` 轮（从 0 数）之前重发时，加在消息前面的说明。`quote` 是那一
/// 轮的消息，取开头一段，让 agent 不靠轮次编号也能认出是哪条。
fn rewind_note(turn : Int32, quote : String) -> String {
  "\{rewind_prefix}用户把对话回退到了第 \{turn + 1} 轮（以“\{first_line(quote, 40)}”开头的那条消息）之前：" +
  "这条消息和之后的消息、回复都作废，这些轮次对文件的改动已经撤销，以现在的文件为准。" +
  "下面是用户改过后的消息。\n\n"
}

///|
/// 回退后重发的消息：回退到的轮次（从 0 数）和用户改过的消息；不是时返回 `None`。
fn rewind_marker(text : String) -> (Int32, String)? {
  guard text.has_prefix(rewind_prefix) else { return None }
  let rest = text.clamped_view(start=rewind_prefix.length())
  // “用户把对话回退到了第 N 轮”
  guard rest.find("第 ") is Some(at) else { return None }
  let mut n = 0
  let mut digits = 0
  for c in rest.clamped_view(start=at + 2) {
    if c >= '0' && c <= '9' {
      n = n * 10 + (c.to_int() - '0'.to_int())
      digits += 1
    } else {
      break
    }
  }
  guard digits > 0 && n > 0 else { return None }
  let body = match text.find("\n\n") {
    Some(i) => text.clamped_view(start=i + 2).to_owned()
    None => ""
  }
  Some((n - 1, body))
}

///|
/// 按各轮的用户消息（按轮次顺序）算出哪些轮次作废，从小到大：回退到第 n 轮
/// 的那一轮，把第 n 轮到它前一轮都作废。
fn rewound_turns(messages : Array[String]) -> Array[Int32] {
  let hidden = Array::make(messages.length(), false)
  for t, text in messages {
    if rewind_marker(text) is Some((from, _)) {
      for i in from.max(0)..<t {
        hidden[i] = true
      }
    }
  }
  let out = []
  for i, h in hidden {
    if h {
      out.push(i)
    }
  }
  out
}

///|
/// 按聊天记录重算作废的轮次，见 `rewound_turns`。
fn Chat::apply_rewinds(self : Chat) -> Unit {
  let entries = self.transcript.entries()
  let messages = self.transcript
    .turns()
    .iter()
    .map(turn => entries[turn.start].text)
    .to_array()
  self.hidden_turns.clear()
  for t in rewound_turns(messages) {
    self.hidden_turns.set(t, true)
  }
}

///|
/// 第 `turn` 轮作废了（回退掉了）。
fn Chat::is_hidden(self : Chat, turn : Int32) -> Bool {
  self.hidden_turns.contains(turn)
}

///|
/// 开始编辑第 `turn` 轮的消息：文字放进输入框，输入框上面出现“回退并重发”。
fn Chat::start_edit(
  self : Chat,
  turn : Int32,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> Unit {
  guard self.phase is Ready else { return }
  let entries = self.transcript.entries()
  let text = entries[self.transcript.turns()[turn].start].text
  let body = match rewind_marker(text) {
    Some((_, body)) => body
    None => text
  }
  self.editing = Some(turn)
  let app = cx.app()
  self.input.update(app, (input, cx) => input.set_text(body, cx))
  self.input.read(app).focus_handle().focus(window)
  self.sync_menu_context(cx)
  cx.notify()
}

///|
fn Chat::cancel_edit(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.editing is Some(_) else { return }
  self.editing = None
  self.input.update(cx.app(), (input, cx) => input.set_text("", cx))
  self.sync_menu_context(cx)
  cx.notify()
}

///|
/// 回退文件的脚本：`sh -c 脚本 sh <临时 index> <快照>`。先把当前工作区快照
/// 一次，列出和那次快照之间变了的文件（`git diff --name-status`），再把它们
/// 还原：新加的删掉，改过、删掉的从快照恢复。只写工作区，不碰仓库的 index。
let rewind_script : String =
  #|set -e
  #|export GIT_INDEX_FILE="$1"
  #|before="$2"
  #|g() { git -c core.quotePath=false -c core.splitIndex=false "$@"; }
  #|if [ ! -f "$GIT_INDEX_FILE" ]; then
  #|  mkdir -p "$(dirname "$GIT_INDEX_FILE")"
  #|  g read-tree HEAD 2>/dev/null || g read-tree --empty
  #|fi
  #|g add -A
  #|now=$(g write-tree)
  #|g diff --name-status --no-renames "$before" "$now"
  #|if [ -n "$(g diff --name-only --no-renames --diff-filter=A "$before" "$now")" ]; then
  #|  g diff -z --name-only --no-renames --diff-filter=A "$before" "$now" | xargs -0 rm -f --
  #|fi
  #|if [ -n "$(g diff --name-only --no-renames --diff-filter=MDT "$before" "$now")" ]; then
  #|  g diff -z --name-only --no-renames --diff-filter=MDT "$before" "$now" | xargs -0 git restore --source="$before" --worktree --
  #|fi

///|
/// 回退到第 `turn` 轮之前，把 `text` 作为改过的消息重发：先还原文件（有那一轮
/// 发出前的快照时），再发出带说明的消息。
fn Chat::rewind_and_send(
  self : Chat,
  turn : Int32,
  text : String,
  cx : @ui.Context[Chat],
) -> Unit {
  guard self.phase is Ready && self.session is Some(_) else { return }
  let entries = self.transcript.entries()
  let original = entries[self.transcript.turns()[turn].start].text
  let quote = match rewind_marker(original) {
    Some((_, body)) => body
    None => original
  }
  let message = rewind_note(turn, quote) + text
  let snapshot = if turn < self.turn_git.length() {
    self.turn_git[turn].before
  } else {
    None
  }
  self.editing = None
  self.input.update(cx.app(), (input, cx) => input.set_text("", cx))
  self.sync_menu_context(cx)
  guard self.repo is Repo(info) && snapshot is Some(before) else {
    self.send_rewound(message, None, cx)
    return
  }
  self.git_queue(
    GitJob((this, app) => {
      let result = run_command(
        app,
        "/bin/sh",
        ["-c", rewind_script, "sh", info.index, before],
        info.root,
      )
      this.update(app, (this, cx) => {
        let files = if result.code == 0 {
          Some(result.out.filter(line => !line.trim().is_empty()))
        } else {
          this.transcript.push(
            Notice,
            "撤销文件失败：\{result.message()}",
          )
          None
        }
        this.send_rewound(message, files, cx)
      })
    }),
    cx,
  )
  cx.notify()
}

///|
/// 文件已经还原（`files` 是撤销了的文件，`git diff --name-status` 的行；没有
/// 撤销文件时是 `None`），发出回退后重发的消息。
fn Chat::send_rewound(
  self : Chat,
  message : String,
  files : Array[String]?,
  cx : @ui.Context[Chat],
) -> Unit {
  guard self.phase is Ready else { return }
  self.queue_paused = false
  self.prompt(message, cx)
  let turn = self.transcript.turns().length() - 1
  self.rewound_files.set(turn, files)
  self.apply_rewinds()
  cx.notify()
}

///|
/// 回退后重发的消息上面的说明：回退到第几轮，撤销了几个文件。
fn Chat::rewind_chip(self : Chat, turn : Int32, from : Int32) -> @ui.Div {
  let detail = match self.rewound_files.get(turn) {
    Some(Some(files)) if files.is_empty() => " · 文件没有变化"
    Some(Some(files)) => " · 撤销了 \{files.length()} 个文件的改动"
    Some(None) => " · 文件没有撤销"
    None => ""
  }
  @ui.div()
  .flex_row()
  .justify_end()
  .child(
    @ui.div()
    .flex_row()
    .items_center()
    .gap(6.0)
    .text_size(12.0)
    .text_color(text_subtle)
    .child(glyph(Undo2).size(12.0))
    .child("回退到第 \{from + 1} 轮之前重发\{detail}"),
  )
}

///|
/// 作废的轮次折成一行：“已回退的 2 轮”。连续作废的几轮只在第一轮显示。
fn Chat::hidden_turns_row(self : Chat, turn : Int32) -> @ui.Div {
  let mut count = 0
  let mut t = turn
  while self.is_hidden(t) {
    count += 1
    t += 1
  }
  @ui.div()
  .flex_row()
  .items_center()
  .gap(8.0)
  .text_size(12.0)
  .text_color(text_subtle)
  .child(glyph(Undo2).size(12.0))
  .child("已回退的 \{count} 轮")
  .child(@ui.div().flex_1().h(1.0).bg(border))
}

///|
/// 编辑旧消息时输入框上面的一行：说明和“回退并重发”“取消”。
fn Chat::edit_banner(
  self : Chat,
  turn : Int32,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let can_restore = self.repo is Repo(_) &&
    turn < self.turn_git.length() &&
    self.turn_git[turn].before is Some(_)
  let note = if can_restore {
    "编辑第 \{turn + 1} 轮的消息：重发时这一轮和之后的对话作废，文件改动撤销"
  } else {
    "编辑第 \{turn + 1} 轮的消息：重发时这一轮和之后的对话作废（文件不会撤销）"
  }
  @ui.div()
  .flex_row()
  .items_center()
  .gap(8.0)
  .text_size(12.0)
  .text_color(text_muted)
  .child(glyph(Pencil).size(12.0).text_color(warning))
  .child(@ui.div().flex_1().min_w(0.0).truncate().child(note))
  .child(
    @ui.div()
    .id("edit-cancel")
    .flex_none()
    .px(8.0)
    .py(2.0)
    .rounded(6.0)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(cx.listener((this, _, _, cx) => this.cancel_edit(cx)))
    .child("取消"),
  )
  .child(
    @ui.div()
    .id("edit-rewind")
    .flex_none()
    .px(8.0)
    .py(2.0)
    .rounded(6.0)
    .bg(accent)
    .text_color(on_accent)
    .cursor_pointer()
    .hover(s => s.bg(accent_hover))
    .on_click(cx.listener((this, _, _, cx) => this.submit_edit(cx)))
    .child("回退并重发"),
  )
}

///|
/// 编辑中按回车或点“回退并重发”。
fn Chat::submit_edit(self : Chat, cx : @ui.Context[Chat]) -> Unit {
  guard self.editing is Some(turn) else { return }
  let text = self.input.read(cx.app()).text().trim().to_owned()
  guard !text.is_empty() else { return }
  self.rewind_and_send(turn, text, cx)
}

///|
/// 聊天记录第 `index` 条是第几轮的用户消息。
fn Chat::turn_of_entry(self : Chat, index : Int32) -> Int32? {
  for t, turn in self.transcript.turns() {
    if turn.start == index {
      return Some(t)
    }
  }
  None
}

///|
/// 用户消息：右对齐的气泡；回退后重发的消息只显示改过的部分，上面一行说明；
/// 回复结束后气泡左边有“编辑”。
fn Chat::user_message(
  self : Chat,
  index : Int32,
  entry : Entry,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let turn = self.turn_of_entry(index)
  let (text, from) = match rewind_marker(entry.text) {
    Some((from, body)) => (body, Some(from))
    None => (entry.text, None)
  }
  let editing = turn is Some(t) && self.editing == Some(t)
  let row = @ui.div().flex_row().justify_end().items_start().gap(6.0)
  if self.phase is Ready && turn is Some(t) && !editing {
    row.child(
      @ui.div()
      .id("edit-\{t}")
      .a11y_label("编辑第 \{t + 1} 轮的消息")
      .flex_none()
      .mt(8.0)
      .p(4.0)
      .rounded(6.0)
      .text_color(text_subtle)
      .cursor_pointer()
      .hover(s => s.bg(surface_hover))
      .on_click(
        cx.listener((this, _, window, cx) => this.start_edit(t, window, cx)),
      )
      .child(glyph(Pencil).size(13.0)),
    )
    |> ignore
  }
  row.child(
    // 对话区比最大宽度还窄时气泡跟着变窄（文字在 flex 行里不会自己缩窄），在里面折行
    @ui.div()
    .max_w(600.0)
    .min_w(0.0)
    .px(14.0)
    .py(10.0)
    .rounded(16.0)
    .bg(surface_hover)
    .border(1.0)
    .border_color(if editing { warning } else { surface_hover })
    .line_height(22.0)
    .child(message_text(text)),
  )
  |> ignore
  let attachments = self.transcript.attachments(index)
  if from is None && attachments.is_empty() {
    return row
  }
  let column = @ui.div().flex_col().gap(6.0)
  if from is Some(from) && turn is Some(t) {
    column.child(self.rewind_chip(t, from)) |> ignore
  }
  column.child(row) |> ignore
  if !attachments.is_empty() {
    column.child(attachment_strip(attachments)) |> ignore
  }
  column
}
