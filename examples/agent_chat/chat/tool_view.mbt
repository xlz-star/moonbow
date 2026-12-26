// 工具调用的详情：点开一行看命令、参数、涉及的文件、改动、子 agent 和输出。
//
// 输出取 omp 私有的 `rawOutput.content`（命令的标准输出在这里，边跑边更新），
// 没有时取标准 ACP 的 `content` 里的文字（omp 只在这里放一行 `$ 命令`，跳过）。
// 子 agent 取 omp `task` 工具的 `rawOutput.details.progress`：派出后工具调用先
// 报一次“完成”，之后同一个工具调用继续发进度，所以子 agent 的状态以最新的
// `progress` 为准，不看工具调用本身的状态。

///|
/// `task` 工具派出的一个子 agent。
priv struct Subagent {
  /// 任务名（`ListFiles`）
  id : String
  /// 子 agent 的类型（`scout`、`task`）
  agent : String
  /// `pending`、`running`、`completed`、`failed`、`aborted` 等
  status : String
  tool_count : Int32
  duration_ms : Double
  /// 最近的工具调用（“read a.txt”），没有时是最近一行输出
  activity : String
  /// 任务说明的第一行（跳过 Markdown 标题）
  assignment : String
}

///|
fn parse_subagent(json : Json) -> Subagent {
  let activity = match get_array(json, "recentTools").last() {
    Some(tool) => {
      let name = get_string(tool, "tool").unwrap_or("")
      let args = get_string(tool, "args").unwrap_or("")
      if args.is_empty() {
        name
      } else {
        "\{name} \{args}"
      }
    }
    None =>
      match
        get_array(json, "recentOutput")
        .rev()
        .iter()
        .find_first(line => line is String(s) && !s.trim().is_empty()) {
        Some(String(line)) => line.trim().to_owned()
        _ => ""
      }
  }
  let assignment = match get_string(json, "assignment") {
    Some(text) => first_content_line(text)
    None => ""
  }
  {
    id: get_string(json, "id").unwrap_or("子 agent"),
    agent: get_string(json, "agent").unwrap_or(""),
    status: get_string(json, "status").unwrap_or("pending"),
    tool_count: get_number(json, "toolCount").unwrap_or(0.0).to_int(),
    duration_ms: get_number(json, "durationMs").unwrap_or(0.0),
    activity,
    assignment,
  }
}

///|
/// 第一行不是 Markdown 标题、也不是空行的文字。
fn first_content_line(text : String) -> String {
  for line in text.split("\n") {
    let line = line.trim()
    if !line.is_empty() && !line.has_prefix("#") {
      return line.to_owned()
    }
  }
  ""
}

///|
/// 子 agent 还没结束。
fn Subagent::running(self : Subagent) -> Bool {
  self.status is ("pending" | "running" | "queued")
}

///|
/// 参数显示时每个值最多这么多行、这么多个字符。
let param_max_lines : Int32 = 6

///|
let param_max_chars : Int32 = 300

///|
/// `rawInput` 里除 `command` 以外的参数，按原顺序；字符串截短，数字去掉多余
/// 的小数，对象和数组压成一行 JSON 再截短，`null` 不显示。
fn input_params(input : Map[String, Json]) -> Array[(String, String)] {
  let params = []
  for key, value in input {
    if key == "command" {
      continue
    }
    let text = match value {
      Null => continue
      String(s) => clip(s, param_max_lines, param_max_chars)
      Number(n, ..) =>
        if n == n.floor() && n.abs() < 1.0e15 {
          n.to_int64().to_string()
        } else {
          n.to_string()
        }
      True => "true"
      False => "false"
      _ => clip(value.stringify(), 1, param_max_chars)
    }
    params.push((key, text))
  }
  params
}

///|
/// 最多 `max_lines` 行、`max_chars` 个字符，截掉的部分用省略号表示。
fn clip(text : String, max_lines : Int32, max_chars : Int32) -> String {
  let out = StringBuilder()
  let mut lines = 1
  let mut chars = 0
  for c in text {
    if c == '\n' {
      if lines == max_lines {
        out.write_char('…')
        return out.to_string()
      }
      lines += 1
    }
    if chars == max_chars {
      out.write_char('…')
      return out.to_string()
    }
    out.write_char(c)
    chars += 1
  }
  out.to_string()
}

///|
/// 输出最多保留这么多个字符（保留末尾：命令输出的结尾最有用）。
let output_max_chars : Int32 = 64000

///|
/// 一次更新里的输出文字；没有文字时返回 `None`（不冲掉之前的输出）。
fn tool_output(tool : Json, command : String?) -> String? {
  let texts = []
  if field(tool, "rawOutput") is Some(raw) {
    // Claude 的适配器里 `rawOutput` 直接是输出文字
    if raw is String(text) {
      texts.push(text)
    }
    for item in get_array(raw, "content") {
      if get_string(item, "type") == Some("text") &&
        get_string(item, "text") is Some(text) {
        texts.push(text)
      }
    }
  }
  if texts.iter().all(text => text.is_empty()) {
    texts.clear()
    for item in get_array(tool, "content") {
      guard get_string(item, "type") == Some("content") &&
        field(item, "content") is Some(content) &&
        get_string(content, "type") == Some("text") &&
        get_string(content, "text") is Some(text) else {
        continue
      }
      // omp 的命令工具在这里放一行 `$ 命令`，和上面显示的命令重复
      if command is Some(command) && text == "$ \{command}" {
        continue
      }
      texts.push(strip_code_fence(text))
    }
  }
  let output = texts.join("\n").trim_end().to_owned()
  guard !output.is_empty() else { return None }
  if output.length() > output_max_chars {
    Some(
      "…\n" +
      output.clamped_view(start=output.length() - output_max_chars).to_owned(),
    )
  } else {
    Some(output)
  }
}

///|
/// 子 agent：还在跑的个数和总数。
fn ToolMeta::subagent_counts(self : ToolMeta) -> (Int32, Int32) {
  let mut running = 0
  for agent in self.subagents {
    if agent.running() {
      running += 1
    }
  }
  (running, self.subagents.length())
}

///|
/// 最后一轮里还在跑的子 agent 个数和总数。
fn Chat::subagent_counts(self : Chat) -> (Int32, Int32) {
  let turns = self.transcript.turns()
  guard !turns.is_empty() else { return (0, 0) }
  let (start, end) = self.transcript.turn_range(turns.length() - 1)
  let entries = self.transcript.entries()
  let mut running = 0
  let mut total = 0
  for i in start..<end {
    if entries[i].kind == Tool && self.tools.get(entries[i].key) is Some(meta) {
      let (r, t) = meta.subagent_counts()
      running += r
      total += t
    }
  }
  (running, total)
}

///|
/// 工具调用的图标：按工具名和类别。
fn tool_icon(meta : ToolMeta?) -> @icons.IconName {
  guard meta is Some(meta) else { return Wrench }
  match (meta.name, meta.kind) {
    ("task", _) => Bot
    ("wait", _) => Clock
    (_, "execute") => Terminal
    (_, "read") => FileText
    (_, "edit") => Pencil
    (_, "delete") => Trash
    (_, "move") => File
    (_, "search") => Search
    (_, "fetch") => ExternalLink
    (_, "think") => Brain
    _ => Wrench
  }
}

///|
/// 工具调用行显示的标题：`task`、`wait` 换成说明。
fn tool_title(entry : Entry, meta : ToolMeta?) -> String {
  match meta {
    Some({ name: "task", subagents, .. }) if !subagents.is_empty() =>
      "派出 \{subagents.length()} 个子 agent"
    Some({ name: "task", .. }) => "派出子 agent"
    Some({ name: "wait", .. }) => "等待子 agent"
    _ => entry.text
  }
}

///|
/// 有可以展开看的详情。
fn ToolMeta::has_details(self : ToolMeta) -> Bool {
  self.command is Some(_) ||
  !self.params.is_empty() ||
  !self.paths.is_empty() ||
  !self.diffs.is_empty() ||
  !self.output.is_empty() ||
  !self.subagents.is_empty()
}

///|
/// 输出默认最多显示这么多行。
let output_preview_lines : Int32 = 40

///|
/// 一条工具调用：图标、标题、子 agent 进度、状态，点击展开详情。
fn Chat::tool_view(
  self : Chat,
  index : Int32,
  entry : Entry,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let meta = self.tools.get(entry.key)
  let (color, label) = tool_status(entry.status)
  let open = self.tool_open.contains(entry.key)
  let expandable = meta is Some(meta) && meta.has_details()
  let header = @ui.div()
    .id("tool-\{index}")
    .flex_row()
    .items_center()
    .gap(8.0)
    .text_size(13.0)
    .text_color(text_muted)
    .child(glyph(tool_icon(meta)).size(14.0).text_color(color))
    .child(
      @ui.div().flex_1().min_w(0.0).truncate().child(tool_title(entry, meta)),
    )
  if meta is Some(meta) && !meta.subagents.is_empty() {
    let (running, total) = meta.subagent_counts()
    header.child(
      @ui.div()
      .flex_none()
      .flex_row()
      .items_center()
      .gap(4.0)
      .text_size(12.0)
      .text_color(if running > 0 { accent } else { text_subtle })
      .child(
        glyph(if running > 0 { LoaderCircle } else { CircleCheck }).size(12.0),
      )
      .child("\{total - running}/\{total} 完成"),
    )
    |> ignore
  }
  header.child(
    @ui.div().flex_none().text_size(12.0).text_color(text_subtle).child(label),
  )
  |> ignore
  if expandable {
    let key = entry.key
    header
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .rounded(6.0)
    .on_click(
      cx.listener((this, _, _, cx) => {
        if this.tool_open.contains(key) {
          this.tool_open.remove(key)
        } else {
          this.tool_open.set(key, true)
        }
        cx.notify()
      }),
    )
    .child(
      glyph(if open { ChevronDown } else { ChevronRight })
      .size(14.0)
      .text_color(text_subtle),
    )
    |> ignore
  }
  guard open && meta is Some(meta) && expandable else { return header }
  @ui.div()
  .flex_col()
  .gap(6.0)
  .child(header)
  .child(@ui.div().pl(22.0).child(self.tool_details(entry.key, meta, cx)))
}

///|
/// 展开后的详情卡片。
fn Chat::tool_details(
  self : Chat,
  key : String,
  meta : ToolMeta,
  cx : @ui.Context[Chat],
) -> @ui.Div {
  let card = @ui.div()
    .flex_col()
    .gap(8.0)
    .p(10.0)
    .rounded(8.0)
    .bg(surface)
    .border(1.0)
    .border_color(border)
    .text_size(12.0)
    .line_height(18.0)
    .text_color(text_muted)
  if meta.command is Some(command) {
    card.child(mono_block("$ \{command}").text_color(text_primary)) |> ignore
  }
  if !meta.params.is_empty() {
    let rows = @ui.div().flex_col().gap(2.0)
    for param in meta.params {
      rows.child(
        @ui.div()
        .flex_row()
        .gap(8.0)
        .child(
          @ui.div()
          .flex_none()
          .w(96.0)
          .truncate()
          .text_color(text_subtle)
          .child(param.0),
        )
        .child(@ui.div().flex_1().min_w(0.0).child(param.1)),
      )
      |> ignore
    }
    card.child(rows) |> ignore
  }
  // 参数里已经有路径时不重复列
  let paths = meta.paths.filter(path => {
    !meta.params.iter().any(param => param.1 == path)
  })
  if !paths.is_empty() {
    let rows = @ui.div().flex_col().gap(2.0)
    for path in paths {
      rows.child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .child(glyph(File).size(12.0).text_color(text_subtle))
        .child(
          @ui.div()
          .flex_1()
          .min_w(0.0)
          .truncate()
          .child(display_path(self.cwd, path)),
        ),
      )
      |> ignore
    }
    card.child(rows) |> ignore
  }
  if !meta.diffs.is_empty() {
    let rows = @ui.div().flex_col().gap(2.0)
    for diff in meta.diffs {
      rows.child(
        @ui.div()
        .flex_row()
        .items_center()
        .gap(6.0)
        .child(glyph(FileDiff).size(12.0).text_color(text_subtle))
        .child(
          @ui.div()
          .flex_1()
          .min_w(0.0)
          .truncate()
          .child(display_path(self.cwd, diff.path)),
        )
        .child(line_stats(diff.added, diff.removed)),
      )
      |> ignore
    }
    card.child(rows) |> ignore
  }
  if !meta.subagents.is_empty() {
    let rows = @ui.div().flex_col().gap(6.0)
    for agent in meta.subagents {
      rows.child(subagent_row(agent)) |> ignore
    }
    card.child(rows) |> ignore
  }
  if !meta.output.is_empty() {
    let lines = meta.output.split("\n").to_array()
    let full = self.tool_full_output.contains(key)
    let shown = if full || lines.length() <= output_preview_lines {
      meta.output
    } else {
      lines[:output_preview_lines]
      .iter()
      .map(line => line.to_owned())
      .join("\n")
    }
    let output = @ui.div()
      .flex_col()
      .gap(4.0)
      .pt(if meta.has_input() { 6.0 } else { 0.0 })
      .border_t(if meta.has_input() { 1.0 } else { 0.0 })
      .border_color(border)
      .child(mono_block(shown))
    if lines.length() > output_preview_lines {
      output.child(
        @ui.div()
        .id("tool-output-\{key}")
        .text_color(accent)
        .cursor_pointer()
        .hover(s => s.bg(surface_hover))
        .on_click(
          cx.listener((this, _, _, cx) => {
            if this.tool_full_output.contains(key) {
              this.tool_full_output.remove(key)
            } else {
              this.tool_full_output.set(key, true)
            }
            cx.notify()
          }),
        )
        .child(
          if full {
            "收起"
          } else {
            "显示全部 \{lines.length()} 行"
          },
        ),
      )
      |> ignore
    }
    card.child(output) |> ignore
  }
  card
}

///|
/// 输出上面有命令或参数，两部分之间画一条分隔线。
fn ToolMeta::has_input(self : ToolMeta) -> Bool {
  self.command is Some(_) ||
  !self.params.is_empty() ||
  !self.paths.is_empty() ||
  !self.diffs.is_empty() ||
  !self.subagents.is_empty()
}

///|
/// 等宽字体的一段文字（命令、输出）。
fn mono_block(text : String) -> @ui.Div {
  @ui.div().font_family("monospace").text_size(12.0).child(text)
}

///|
/// 一个子 agent：状态图标、任务名、类型、工具次数、用时，下面是最近的动作。
fn subagent_row(agent : Subagent) -> @ui.Div {
  let (icon, color) = match agent.status {
    "completed" => (@icons.CircleCheck, success)
    "failed" | "error" => (CircleExclamationPoint, danger)
    "aborted" | "cancelled" => (OctagonX, text_subtle)
    "running" => (LoaderCircle, accent)
    _ => (Circle, text_subtle)
  }
  let facts = []
  if !agent.agent.is_empty() {
    facts.push(agent.agent)
  }
  if agent.tool_count > 0 {
    facts.push("\{agent.tool_count} 次工具调用")
  }
  if agent.duration_ms >= 1000.0 {
    facts.push(duration_text(agent.duration_ms))
  }
  let detail = if agent.running() && !agent.activity.is_empty() {
    agent.activity
  } else {
    agent.assignment
  }
  let row = @ui.div()
    .flex_col()
    .gap(2.0)
    .child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(6.0)
      .child(glyph(icon).size(13.0).text_color(color))
      .child(
        @ui.div()
        .flex_none()
        .font_weight(600)
        .text_color(text_primary)
        .child(agent.id),
      )
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .truncate()
        .text_color(text_subtle)
        .child(facts.join(" · ")),
      ),
    )
  if !detail.is_empty() {
    row.child(
      @ui.div().pl(19.0).truncate().text_color(text_subtle).child(detail),
    )
    |> ignore
  }
  row
}
