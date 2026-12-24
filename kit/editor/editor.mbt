// 可复用的 Moonbow 文本编辑器，交互参考 gpui-notepad 32d48947。
// Copyright (c) 2026 Ashutosh Swamy，MIT，见 LICENSE-notepad。

///|
pub struct Editor {
  priv doc : @editing.Document
  focus : @ui.FocusHandle
  scroll : @ui.ScrollHandle
  priv placeholder : String?
  priv mut page : Page?
  priv mut first : Int32
  priv mut inset : Float
  priv mut scroll_x : Float
  /// 上一帧横向最多能滚到哪里
  priv mut max_scroll_x : Float
  priv mut reveal : Bool
  priv mut dragging : Bool
  priv mut goal : Float?
  priv mut caret : @scene.Bounds?
  priv mut touched : Double
  priv mut query : String
  priv mut sensitive : Bool
  priv mut hits : Array[(Int32, Int32)]
  priv mut index_revision : Int32
  priv mut layout : Layout?
  /// 代码视图上一次布局时的文字倍数，见 `Editor::view`
  priv mut text_scale : Float
  priv mut bounds : @scene.Bounds
}

///|
/// 指定占位文本时使用单行输入模式。
pub fn Editor::new(
  app : @ui.App,
  text~ : String = "",
  placeholder? : String,
) -> Editor {
  {
    doc: @editing.Document::new(text~),
    focus: app.focus_handle(),
    scroll: @ui.ScrollHandle::new(),
    query: "",
    sensitive: false,
    hits: [],
    index_revision: 0,
    layout: None,
    text_scale: 1.0,
    bounds: @scene.Bounds::new(0, 0, 0, 0),
    placeholder,
    page: None,
    first: 1,
    inset: 0,
    scroll_x: 0,
    max_scroll_x: 0,
    reveal: true,
    dragging: false,
    goal: None,
    caret: None,
    touched: app.now(),
  }
}

///|
pub fn Editor::document(self : Editor) -> @editing.Document {
  self.doc
}

///|
pub fn Editor::focused(self : Editor, window : @ui.Window) -> Bool {
  self.focus.is_focused(window)
}

///|
pub fn Editor::activate(self : Editor, window : @ui.Window) -> Unit {
  self.focus.focus(window)
  self.reveal_cursor(window)
}

///|
pub fn Editor::reveal_cursor(self : Editor, window : @ui.Window) -> Unit {
  self.touched = window.app().now()
  self.reveal = true
  self.goal = None
  window.refresh()
}

///|
fn Editor::normalize(self : Editor, text : String) -> String {
  if !text.contains_char('\r') &&
    (self.placeholder is None || !text.contains_char('\n')) {
    return text
  }
  let lines = text
    .replace_all(old="\r\n", new="\n")
    .replace_all(old="\r", new="\n")
  if self.placeholder is Some(_) {
    lines.replace_all(old="\n", new=" ")
  } else {
    lines
  }
}

///|
fn Editor::key(self : Editor, k : @ui.Keystroke, w : @ui.Window) -> Bool {
  let d = self.doc
  let m = k.modifiers
  let primary = m.platform || m.control
  let selecting = m.shift
  let word = m.alt || (m.control && !m.platform)
  let back = k.key == "left" ||
    k.key == "backspace" ||
    k.key == "home" ||
    k.key == "up"
  let field = self.placeholder is Some(_)
  if d.marked() is Some(_) {
    if k.key == "escape" {
      d.cancel_composition()
      w.reset_ime()
      self.reveal_cursor(w)
      return true
    }
    return false
  }
  match k.key {
    "a" if primary => d.select(0, d.text().length())
    "c" | "x" if primary =>
      if !d.selected().is_empty() {
        w.app().write_clipboard(d.selected().to_owned())
        if k.key == "x" {
          d.insert("")
        }
      }
    "v" if primary =>
      if w.app().read_clipboard() is Some(text) {
        d.insert(self.normalize(text))
      }
    "z" if primary && !m.alt => if selecting { d.redo() } else { d.undo() }
    "y" if primary => d.redo()
    "backspace" | "delete" =>
      if m.platform && back && d.selected().is_empty() {
        d.insert("", target=(d.line_start(d.line_of(d.cursor())), d.cursor()))
      } else {
        d.delete(back, word~)
      }
    "up" | "down" | "home" | "end" if primary =>
      d.move_to(if back { 0 } else { d.text().length() }, selecting~)
    "left" | "right" if !m.platform => d.horizontal(back, word~, selecting~)
    "left" | "right" | "home" | "end" => {
      let line = d.line_of(d.cursor())
      d.move_to(
        if back {
          d.line_start(line)
        } else {
          d.line_end(line)
        },
        selecting~,
      )
    }
    "up" | "down" | "pageup" | "pagedown" if !field => {
      self.vertical(k.key, selecting)
      self.touched = w.app().now()
      self.reveal = true
      w.refresh()
      return true
    }
    "tab" if !primary && !field => d.insert("    ")
    "enter" if !field => d.insert("\n")
    _ => return false
  }
  self.reveal_cursor(w)
  true
}

///|
fn Editor::register(self : Editor, w : @ui.Window, change : () -> Unit) -> Unit {
  let doc = self.doc
  w.handle_input(
    self.focus,
    {
      replace_text: (target, text) => {
        doc.insert(self.normalize(text), target?, typing=text.char_length_eq(1))
        self.reveal_cursor(w)
        change()
      },
      replace_and_mark_text: (target, text, selection) => {
        doc.preedit(target, self.normalize(text), selection)
        self.reveal_cursor(w)
        change()
      },
      text: () => doc.text(),
      selected_range: () => doc.selection(),
      cursor_bounds: () => self.caret,
    },
    set_selection=range => {
      if range != doc.selection() {
        doc.select(range.0, range.1)
        self.reveal_cursor(w)
      }
    },
  )
  w.on_mouse_event((event, phase, win, _) => {
    guard phase is Capture && self.dragging else { return }
    match event {
      Up(e) if e.button is Left => self.dragging = false
      Move(e) =>
        if self.page is Some(page) {
          doc.move_to(self.index(page, e.position), selecting=true)
          self.reveal_cursor(win)
        }
      _ => ()
    }
  })
}

///|
/// 读屏语义：文本框的值、选区和占位文字，读屏设值、替换选中文字、改选区走和键盘、
/// 输入法同一份编辑逻辑（`Document`）。只在读屏订阅时调用。
fn Editor::describe(
  self : Editor,
  root : @ui.Div,
  label : String?,
  placeholder : String?,
  multiline : Bool,
  on_change : () -> Unit,
) -> Unit {
  let doc = self.doc
  let edited = (change : () -> Unit, w : @ui.Window) => {
    let old = doc.revision()
    change()
    self.changed()
    w.refresh()
    if old != doc.revision() {
      on_change()
    }
  }
  root.a11y_text_area(
    doc.text(),
    doc.anchor(),
    doc.cursor(),
    multiline~,
    placeholder?,
    on_set_value=(value, w, _) => {
      edited(
        () => doc.insert(self.normalize(value), target=(0, doc.text().length())),
        w,
      )
    },
    on_replace_selection=(value, w, _) => {
      edited(() => doc.insert(self.normalize(value)), w)
    },
    on_select=(anchor, focus, w, _) => {
      edited(() => doc.select(anchor, focus), w)
    },
  )
  |> ignore
  if label is Some(name) {
    root.a11y_label(name) |> ignore
  }
}

///|
/// 读屏里编辑器是文本框：有占位文字时是单行，否则是多行，带值、选区，以及设值、替换
/// 选中、改选区的动作。`a11y_label` 是读屏读出的名字，没设时单行输入取占位文字，多行
/// 没有名字。
pub fn Editor::element(
  self : Editor,
  style : Style,
  hits~ : Array[(Int32, Int32)] = [],
  on_change~ : () -> Unit = () => (),
  window~ : @ui.Window,
  a11y_label? : String,
) -> @ui.Div {
  let doc = self.doc
  let root = @ui.div()
    .flex_row()
    .items_stretch()
    .min_h(0)
    .min_w(0)
    .flex_1()
    .cursor(Text)
    .track_focus(self.focus)
    .on_key_down((e, w, _) => {
      let old = doc.revision()
      if self.key(e.keystroke, w) {
        w.stop_propagation()
      }
      if old != doc.revision() {
        on_change()
      }
    })
    .on_blur((_, w, _) => {
      self.dragging = false
      doc.break_group()
      if doc.marked() is Some(_) {
        doc.cancel_composition()
        w.reset_ime()
        on_change()
      }
    })
    .on_mouse_down(Left, (e, w, _) => {
      guard self.page is Some(p) else { return }
      self.activate(w)
      if doc.marked() is Some(_) {
        doc.cancel_composition()
        w.reset_ime()
        on_change()
      }
      let at = self.index(p, e.position)
      let clicks = w.click_count()
      if clicks >= 3 ||
        (
          self.placeholder is None &&
          style.numbers &&
          e.position.x < p.bounds.x - 4
        ) {
        doc.select_line(at)
      } else if clicks == 2 {
        doc.select_word(at)
      } else {
        doc.move_to(at, selecting=e.modifiers.shift)
        self.dragging = true
      }
      w.stop_propagation()
    })
    .on_scroll_wheel((e, w, _) => {
      if self.placeholder is None {
        let (dx, dy) = if e.modifiers.shift && !style.wrap {
          (e.delta_x + e.delta_y, 0.0F)
        } else {
          (e.delta_x, e.delta_y)
        }
        if self.scroll_by(dx, dy) {
          w.refresh()
        }
        w.stop_propagation()
      }
    })
    .child(
      @ui.canvas((bounds, w) => {
        self.paint(w, bounds, style, hits)
        self.register(w, on_change)
      }).flex_1(),
    )
  if window.accessibility_recording() {
    self.describe(
      root,
      a11y_label,
      self.placeholder,
      self.placeholder is None,
      on_change,
    )
  }
  root
}
