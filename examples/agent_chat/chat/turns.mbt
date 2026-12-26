// 聊天记录按轮显示：回复结束后，工作过程（思考、工具调用、中间的回复）折成
// “工作了多久”一行，点开再看；最后一条回复下面是复制按钮和改动汇总。回复中
// 在末尾显示已经用了多久。

///|
/// 点了复制后“已复制”显示多久（毫秒）。
let copied_feedback : Double = 1500.0

///|
/// 时长：`不到 1 秒`、`12 秒`、`1 分 5 秒`、`2 小时 3 分`。
fn duration_text(ms : Double) -> String {
  let seconds = (ms / 1000.0).to_int()
  if seconds < 1 {
    "不到 1 秒"
  } else if seconds < 60 {
    "\{seconds} 秒"
  } else if seconds < 3600 {
    let minutes = seconds / 60
    let rest = seconds % 60
    if rest == 0 {
      "\{minutes} 分钟"
    } else {
      "\{minutes} 分 \{rest} 秒"
    }
  } else {
    let hours = seconds / 3600
    let minutes = seconds % 3600 / 60
    if minutes == 0 {
      "\{hours} 小时"
    } else {
      "\{hours} 小时 \{minutes} 分"
    }
  }
}

///|
/// 对话区里一项的内容列：居中、最宽 `content_width`。列表把每一项单独布局在一个
/// 块级的根里，`self_center` 对块级子元素不起作用，居中靠自动的左右外边距。
fn item_column() -> @ui.Div {
  @ui.div()
  .w_full()
  .max_w(content_width)
  .mx_auto()
  .flex_col()
  .gap(16.0)
  .px(24.0)
}

///|
/// 对话区的第 0 项：第一轮之前的记录（只会有界面的说明，比如启动失败），
/// 一条记录都没有时是空状态。
fn Chat::prelude_item(self : Chat, cx : @ui.Context[Chat]) -> @ui.Div {
  let entries = self.transcript.entries()
  let turns = self.transcript.turns()
  let column = item_column().pt(20.0)
  if self.side is Some(side) {
    column.child(side_notice(side)) |> ignore
  }
  if entries.is_empty() {
    // 旁聊还没有对话时只有开头的说明
    return if self.side is Some(_) {
      column
    } else {
      column.child(self.empty_state())
    }
  }
  let first = if turns.is_empty() { entries.length() } else { turns[0].start }
  for i in 0..<first {
    column.child(self.entry_view(i, entries[i], cx)) |> ignore
  }
  if first > 0 || self.side is Some(_) {
    column.pb(16.0) |> ignore
  }
  column
}

///|
/// 第 `t` 轮：用户的提示，回复结束后折起来的工作过程、最后的回复、复制按钮和
/// 改动卡；回复中是全部记录和“工作中”。
fn Chat::turn_item(
  self : Chat,
  t : Int32,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let transcript = self.transcript
  let entries = transcript.entries()
  let turns = transcript.turns()
  let turn = turns[t]
  // 回退掉的轮次：连续的几轮折成一行，只在第一轮显示
  if self.is_hidden(t) {
    if t > 0 && self.is_hidden(t - 1) {
      return @ui.div()
    }
    return item_column().pb(16.0).child(self.hidden_turns_row(t))
  }
  let column = item_column().pb(
    if t == turns.length() - 1 {
      20.0
    } else {
      16.0
    },
  )
  column.child(self.entry_view(turn.start, entries[turn.start], cx)) |> ignore
  let (start, end) = transcript.turn_range(t)
  guard turn.duration is Some(duration) else {
    for i in start..<end {
      column.child(self.entry_view(i, entries[i], cx)) |> ignore
    }
    if self.phase is Prompting {
      let subagents = self.subagent_counts()
      column.child(working_row(turn, subagents, window, cx.app().now()))
      |> ignore
    }
    return column
  }
  let answer = transcript.answer(t)
  let mut work = 0
  let mut tools = 0
  for i in start..<end {
    if transcript.is_work(i, answer) {
      work += 1
    }
    if entries[i].kind == Tool {
      tools += 1
    }
  }
  let expanded = self.expanded.contains(t)
  if work > 0 {
    column.child(worked_row(t, duration, tools, expanded, cx)) |> ignore
  }
  let (changes, from_git) = self.turn_changes(t, entries[start:end])
  let card_turn = if from_git { Some(t) } else { None }
  for i in start..<end {
    if !expanded && transcript.is_work(i, answer) {
      continue
    }
    if answer == Some(i) {
      column.child(
        @ui.div()
        .flex_col()
        .gap(6.0)
        .child(self.entry_view(i, entries[i], cx))
        .child(self.reply_actions(t, i, entries[i].text, window, cx)),
      )
      |> ignore
      if !changes.is_empty() {
        column.child(self.changes_card(changes, card_turn, cx)) |> ignore
      }
    } else {
      column.child(self.entry_view(i, entries[i], cx)) |> ignore
    }
  }
  if answer is None && !changes.is_empty() {
    column.child(self.changes_card(changes, card_turn, cx)) |> ignore
  }
  column
}

///|
/// 折起来的工作过程：“工作了 1 分 5 秒 · 3 次工具调用”，点击展开或收起。
fn worked_row(
  turn : Int32,
  duration : Double,
  tools : Int32,
  expanded : Bool,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let label = if tools > 0 {
    "工作了 \{duration_text(duration)} · \{tools} 次工具调用"
  } else {
    "工作了 \{duration_text(duration)}"
  }
  @ui.div()
  .flex_row()
  .items_center()
  .gap(8.0)
  .child(
    @ui.div()
    .id("worked-\{turn}")
    .flex_none()
    .flex_row()
    .items_center()
    .gap(6.0)
    .px(6.0)
    .py(3.0)
    .rounded(6.0)
    .text_size(12.0)
    .text_color(text_subtle)
    .hover(s => s.bg(surface_hover))
    .cursor_pointer()
    .on_click(
      cx.listener((this, _, _, cx) => {
        if this.expanded.contains(turn) {
          this.expanded.remove(turn)
        } else {
          this.expanded.set(turn, true)
        }
        cx.notify()
      }),
    )
    .child(glyph(if expanded { ChevronDown } else { ChevronRight }).size(14.0))
    .child(label),
  )
  .child(@ui.div().flex_1().h(1.0).bg(border))
}

///|
/// 回复中：“工作中 · 12 秒”，派了子 agent 时加上“子 agent 1/2 完成”；每过一秒
/// 重画一次。`subagents` 是还在跑的个数和总数。
fn working_row(
  turn : Turn,
  subagents : (Int32, Int32),
  window : @ui.Window,
  now : Double,
) -> @ui.Div {
  let elapsed = now - turn.started_at
  window.request_frame_at(
    turn.started_at + ((elapsed / 1000.0).floor() + 1.0) * 1000.0,
  )
  let (running, total) = subagents
  let label = if total > 0 {
    "工作中 · \{duration_text(elapsed)} · 子 agent \{total - running}/\{total} 完成"
  } else {
    "工作中 · \{duration_text(elapsed)}"
  }
  @ui.div()
  .flex_row()
  .items_center()
  .gap(6.0)
  .px(6.0)
  .text_size(12.0)
  .text_color(text_subtle)
  .child(glyph(LoaderCircle).size(14.0))
  .child(label)
}

///|
/// 复制第 `index` 条回复的原文（Markdown）；点了之后短暂显示“已复制”。
fn Chat::copy_button(
  self : Chat,
  index : Int32,
  text : String,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let copied = match self.copied {
    Some((copied, at)) if copied == index &&
      cx.app().now() < at + copied_feedback => {
      window.request_frame_at(at + copied_feedback)
      true
    }
    _ => false
  }
  @ui.div()
  .flex_row()
  .child(
    @ui.div()
    .id("copy-\{index}")
    .flex_row()
    .items_center()
    .gap(4.0)
    .px(6.0)
    .py(3.0)
    .rounded(6.0)
    .text_size(12.0)
    .text_color(text_subtle)
    .hover(s => s.bg(surface_hover))
    .cursor_pointer()
    .on_click(
      cx.listener((this, _, _, cx) => {
        cx.app().write_clipboard(text)
        this.copied = Some((index, cx.app().now()))
        cx.notify()
      }),
    )
    .child(glyph(if copied { Check } else { Copy }).size(13.0))
    .child(if copied { "已复制" } else { "复制" }),
  )
}

///|
/// 最后一条回复下面的操作：复制，最新的一轮还有分叉（`session/fork` 总是复制整个
/// 会话，不能从旧的回复分叉）。
fn Chat::reply_actions(
  self : Chat,
  turn : Int32,
  index : Int32,
  text : String,
  window : @ui.Window,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let actions = @ui.div()
    .flex_row()
    .gap(2.0)
    .child(self.copy_button(index, text, window, cx))
  if turn == self.transcript.turns().length() - 1 && self.can_fork_latest() {
    actions.child(fork_button(cx)) |> ignore
  }
  actions
}

///|
/// “分叉”按钮：从这一轮（最新的）分叉出新线程，工作区接手（见 `Workspace::fork_thread`）。
fn fork_button(cx : @ui.Context[Chat]) -> @ui.Div {
  @ui.div()
  .flex_row()
  .child(
    @ui.div()
    .id("fork-latest")
    .flex_row()
    .items_center()
    .gap(4.0)
    .px(6.0)
    .py(3.0)
    .rounded(6.0)
    .text_size(12.0)
    .text_color(text_subtle)
    .hover(s => s.bg(surface_hover))
    .cursor_pointer()
    .on_click(cx.listener((this, _, _, cx) => cx.emit(this.events, Fork)))
    .child(glyph(GitFork).size(13.0))
    .child("分叉"),
  )
}
