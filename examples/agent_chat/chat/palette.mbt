// Cmd+K 命令面板：顶部居中的浮层，搜索框加结果列表。结果有线程（标题、项目、
// 状态、相对时间；模糊匹配标题和项目名）和命令（见 `shortcuts.mbt`）。上下键移动、
// 回车执行、Esc 关闭，也可以用鼠标点。

///|
priv struct Palette {
  input : @ui.Entity[@ui.TextInput]
  mut open : Bool
  /// 高亮的一项（结果里的下标）
  mut selected : Int32
  /// 上一次搜索框里的文字：变了才把高亮挪回第一项
  mut query : String
  scroll : @ui.ScrollHandle
}

///|
/// 结果列表里一行的高度。
let palette_row_height : Float = 40.0

///|
/// 列表最多同时显示几行，再多的滚动。
let palette_visible_rows : Int32 = 9

///|
/// 查询为空时最多列几个线程（最近活动的）。
let palette_recent_threads : Int32 = 8

///|
/// 参与排序的一项：线程或命令。
priv struct Candidate {
  /// 是线程（不是命令）
  thread : Bool
  title : String
  /// 线程所在的项目名；命令没有
  subtitle : String
  /// 线程最后活动的时间，用来排先后
  recency : Double
}

///|
/// 候选项按查询排好的下标，最多 `limit` 个。查询为空时先列最近活动的线程（至多
/// `palette_recent_threads` 个），再按原顺序列命令；否则按模糊匹配得分从高到低
/// （标题得分，项目名匹配的扣一点），得分相同时线程在前、最近活动的在前。不匹配
/// 的不列。
fn rank_candidates(
  items : Array[Candidate],
  query : String,
  limit : Int32,
) -> Array[Int32] {
  let ranked : Array[(Int32, Int32)] = []
  for i, item in items {
    if query.is_empty() {
      ranked.push((0, i))
      continue
    }
    let by_title = fuzzy_score(item.title, query)
    let by_project = match fuzzy_score(item.subtitle, query) {
      Some(score) if !item.subtitle.is_empty() => Some(score - 20)
      _ => None
    }
    match (by_title, by_project) {
      (Some(a), Some(b)) => ranked.push((a.max(b), i))
      (Some(a), None) => ranked.push((a, i))
      (None, Some(b)) => ranked.push((b, i))
      (None, None) => ()
    }
  }
  if query.is_empty() {
    let threads = ranked.filter(entry => items[entry.1].thread)
    threads.sort_by((a, b) => {
      let order = items[b.1].recency.compare(items[a.1].recency)
      if order != 0 {
        order
      } else {
        a.1.compare(b.1)
      }
    })
    let commands = ranked.filter(entry => !items[entry.1].thread)
    return [
        ..threads[:palette_recent_threads.min(threads.length())],
        ..commands,
      ]
      .map(entry => entry.1)
      .iter()
      .take(limit)
      .to_array()
  }
  ranked.sort_by((a, b) => {
    if a.0 != b.0 {
      b.0.compare(a.0)
    } else if items[a.1].thread != items[b.1].thread {
      if items[a.1].thread {
        -1
      } else {
        1
      }
    } else {
      let order = items[b.1].recency.compare(items[a.1].recency)
      if order != 0 {
        order
      } else {
        a.1.compare(b.1)
      }
    }
  })
  ranked.map(entry => entry.1).iter().take(limit).to_array()
}

///|
priv enum PaletteTarget {
  /// 线程（在 `Workspace::threads` 里的下标）
  Thread(Int32)
  Command(Command)
}

///|
priv struct PaletteEntry {
  target : PaletteTarget
  candidate : Candidate
}

///|
/// 面板里所有可选的项：线程（归档的也有）和命令。
fn Workspace::palette_entries(
  self : Workspace,
  app : @ui.App,
) -> Array[PaletteEntry] {
  let entries = []
  for i, thread in self.threads {
    // 旁聊不在线程列表里
    if thread.chat.read(app).side is Some(_) {
      continue
    }
    entries.push({
      target: Thread(i),
      candidate: {
        thread: true,
        title: thread.display_title(app),
        subtitle: basename(self.projects[thread.project].path),
        recency: thread.last_active,
      },
    })
  }
  for command in all_commands {
    entries.push({
      target: Command(command),
      candidate: {
        thread: false,
        title: command.label(),
        subtitle: "",
        recency: 0.0,
      },
    })
  }
  entries
}

///|
/// 按搜索框里的文字排好的结果。
fn Workspace::palette_results(
  self : Workspace,
  app : @ui.App,
) -> Array[PaletteEntry] {
  let entries = self.palette_entries(app)
  let query = self.palette.input.read(app).text().trim().to_owned()
  rank_candidates(entries.map(entry => entry.candidate), query, 50).map(i => {
    entries[i]
  })
}

///|
fn Workspace::open_palette(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.menu = None
  self.confirm = None
  self.renaming = None
  self.palette.open = true
  self.palette.selected = 0
  self.palette.scroll.scroll_to(0.0)
  self.palette.input.update(cx.app(), (input, cx) => input.set_text("", cx))
  self.focus_palette = true
  cx.notify()
}

///|
/// 搜索框里的文字变了：高亮回到第一项，列表滚回顶部。
fn Workspace::palette_input_changed(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> Unit {
  let query = self.palette.input.read(cx.app()).text()
  guard query != self.palette.query else { return }
  self.palette.query = query
  self.palette.selected = 0
  self.palette.scroll.scroll_to(0.0)
  cx.notify()
}

///|
fn Workspace::close_palette(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> Unit {
  guard self.palette.open else { return }
  self.palette.open = false
  self.focus_active = true
  cx.notify()
}

///|
/// Esc：关掉最上面的浮层（命令面板、删除确认、右键菜单，或者取消重命名）。
fn Workspace::close_overlays(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> Unit {
  if self.palette.open {
    self.close_palette(cx)
  } else if self.confirm is Some(_) {
    self.confirm = None
    cx.notify()
  } else if self.menu is Some(_) {
    self.menu = None
    cx.notify()
  } else {
    self.cancel_rename(cx)
  }
}

///|
/// 高亮项移动 `delta` 行，到头不绕回；滚动到看得见。
fn Workspace::palette_move(
  self : Workspace,
  delta : Int32,
  cx : @ui.Context[Workspace],
) -> Unit {
  let count = self.palette_results(cx.app()).length()
  guard count > 0 else { return }
  let selected = (self.palette.selected + delta).max(0).min(count - 1)
  self.palette.selected = selected
  let top = Float::from_int(selected) * palette_row_height
  let view = Float::from_int(palette_visible_rows.min(count)) *
    palette_row_height
  let offset = self.palette.scroll.offset()
  if top < offset {
    self.palette.scroll.scroll_to(top)
  } else if top + palette_row_height > offset + view {
    self.palette.scroll.scroll_to(top + palette_row_height - view)
  }
  cx.notify()
}

///|
/// 执行第 `index` 个结果：切到线程，或者执行命令。
fn Workspace::palette_accept(
  self : Workspace,
  index : Int32,
  window : @ui.Window,
  cx : @ui.Context[Workspace],
) -> Unit {
  let results = self.palette_results(cx.app())
  guard index >= 0 && index < results.length() else { return }
  self.close_palette(cx)
  match results[index].target {
    Thread(i) => self.select(i, window, cx)
    Command(command) => self.perform(command, window, cx)
  }
}

///|
/// 面板浮层：压暗背景，顶部居中的卡片。
fn Workspace::palette_overlay(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> @ui.Deferred {
  let app = cx.app()
  let results = self.palette_results(app)
  let selected = self.palette.selected.min(results.length() - 1).max(0)
  let now = wall_clock()
  let list = @ui.div()
    .max_h(Float::from_int(palette_visible_rows) * palette_row_height)
    .flex_col()
    .p(4.0)
  let card = menu_card()
    .w(560.0)
    .p(0.0)
    .occlude()
    .child(
      @ui.div()
      .flex_none()
      .flex_row()
      .items_center()
      .gap(10.0)
      .h(48.0)
      .px(14.0)
      .border_b(1.0)
      .border_color(border)
      .text_size(15.0)
      .child(glyph(Search).size(16.0).text_color(text_subtle))
      .child(@ui.div().flex_1().min_w(0.0).child(self.palette.input)),
    )
  if results.is_empty() {
    card.child(hint_text("没有匹配的线程或命令")) |> ignore
  } else {
    card.child(
      list
      |> @ui.uniform_list(
        self.palette.scroll,
        results.length(),
        palette_row_height,
        (start, end) => {
          Array::makei(end - start, k => {
            self.palette_row(
              results[start + k],
              start + k,
              start + k == selected,
              now,
              cx,
            )
          })
        },
      ),
    )
    |> ignore
  }
  @ui.deferred(
    @ui.div()
    .id("palette-backdrop")
    .a11y_ignore_click()
    .absolute()
    .top(0.0)
    .left(0.0)
    .size_full()
    .occlude()
    .bg(@scene.rgba(0x00000066U))
    .on_click(cx.listener((this, _, _, cx) => this.close_palette(cx)))
    .flex_col()
    .items_center()
    .pt(90.0)
    .child(card),
  )
}

///|
fn Workspace::palette_row(
  self : Workspace,
  entry : PaletteEntry,
  index : Int32,
  selected : Bool,
  now : Double,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let row = @ui.div()
    .id("palette-row-\{index}")
    .flex_row()
    .items_center()
    .gap(10.0)
    .h_full()
    .px(10.0)
    .rounded(6.0)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(
      cx.listener((this, _, window, cx) => {
        this.palette_accept(index, window, cx)
      }),
    )
  if selected {
    row.bg(surface_hover) |> ignore
  }
  match entry.target {
    Thread(i) => {
      let thread = self.threads[i]
      let chat = thread.chat.read(cx.app())
      let (icon, color, label) = chat.thread_state()
      let (icon, color) = if thread.archived {
        (@icons.IconName::Archive, text_subtle)
      } else {
        (icon, color)
      }
      let parts = [entry.candidate.subtitle]
      if thread.archived {
        parts.push("已归档")
      } else if !label.is_empty() {
        parts.push(label)
      }
      let time = relative_time(now, thread.last_active, tz=self.tz_offset)
      if !time.is_empty() {
        parts.push(time)
      }
      row
      .child(glyph(icon).size(14.0).text_color(color))
      .child(
        @ui.div().flex_1().min_w(0.0).truncate().child(entry.candidate.title),
      )
      .child(
        @ui.div()
        .flex_none()
        .max_w(260.0)
        .truncate()
        .text_size(12.0)
        .text_color(text_subtle)
        .child(parts.join(" · ")),
      )
    }
    Command(command) =>
      row
      .child(glyph(command.icon()).size(14.0).text_color(text_muted))
      .child(@ui.div().flex_1().min_w(0.0).truncate().child(command.label()))
      .child(
        @ui.div()
        .flex_none()
        .text_size(12.0)
        .text_color(text_subtle)
        .child(command.shortcut()),
      )
  }
}
