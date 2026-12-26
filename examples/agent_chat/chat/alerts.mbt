// 系统通知：应用不在前台时，一轮回复结束、要审批、出错各发一条，并让 Dock 图标
// 跳一下。用户自己停止的回复不通知。

///|
/// 应用不在前台时发系统通知（标题是线程标题）并让 Dock 图标跳一下。点通知切到这个线程；
/// 同一个线程的新通知替换旧的。
fn Chat::alert(self : Chat, body : String, cx : @ui.Context[Chat]) -> Unit {
  let app = cx.app()
  guard app.active_window() is None else { return }
  let entity = cx.weak_entity()
  app.post_notification(
    @ui.Notification::new(self.title(), body, id=self.thread_id, on_click=app => {
      entity.update(app, (chat, cx) => cx.emit(chat.events, Reveal))
    }),
  )
  |> ignore
  app.request_attention()
}

///|
/// 一轮回复结束时通知的正文：回复的第一句；回复在问用户时是“等你回复：”加最后
/// 一句（问题一般在结尾）。
fn Chat::turn_summary(self : Chat) -> String {
  let turns = self.transcript.turns()
  guard !turns.is_empty() &&
    self.transcript.answer(turns.length() - 1) is Some(i) else {
    return "回复完成"
  }
  let text = self.transcript.entries()[i].text
  if asks_user(text) {
    return "等你回复：\{excerpt_line(text, last=true)}"
  }
  match excerpt_line(text) {
    "" => "回复完成"
    line => line
  }
}

///|
/// 通知正文用的一行：回复里第一行（`last` 为真时最后一行）有字的文字，去掉开头
/// 的 Markdown 标记（标题、引用、列表）和行内标记（见 `plain_inline`），跳过
/// 代码块；超过 80 个字时截断。
fn excerpt_line(text : String, last~ : Bool = false) -> String {
  let mut found = ""
  let mut in_code = false
  for raw in text.split("\n") {
    let trimmed = raw.trim()
    if trimmed.has_prefix("```") {
      in_code = !in_code
      continue
    }
    if in_code {
      continue
    }
    let line = plain_inline(trimmed.trim_start(chars="#>*-+ ").to_owned())
    if line.is_empty() {
      continue
    }
    found = line
    if !last {
      break
    }
  }
  first_line(found, 80)
}

///|
/// 去掉行内的 Markdown 标记：反引号、`**`、`__`；链接 `[文字](地址)` 只留文字。
fn plain_inline(line : String) -> String {
  let chars : Array[Char] = line.iter().collect()
  let out = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    let c = chars[i]
    if c == '`' {
      i += 1
      continue
    }
    if (c == '*' || c == '_') && i + 1 < chars.length() && chars[i + 1] == c {
      i += 2
      continue
    }
    if c == '[' && link_end(chars, i) is Some((close, end)) {
      for j in (i + 1)..<close {
        if chars[j] != '`' {
          out.write_char(chars[j])
        }
      }
      i = end + 1
      continue
    }
    out.write_char(c)
    i += 1
  }
  out.to_string()
}

///|
/// 从 `open` 处的 `[` 开始的链接 `[文字](地址)`：返回 `]` 和 `)` 的下标。
fn link_end(chars : Array[Char], open : Int32) -> (Int32, Int32)? {
  let mut close = open + 1
  while close < chars.length() && chars[close] != ']' {
    close += 1
  }
  guard close + 1 < chars.length() && chars[close + 1] == '(' else {
    return None
  }
  let mut end = close + 2
  while end < chars.length() && chars[end] != ')' {
    end += 1
  }
  if end < chars.length() {
    Some((close, end))
  } else {
    None
  }
}
