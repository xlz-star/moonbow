///|
fn Editor::code_key(
  self : Editor,
  key : @ui.Keystroke,
  w : @ui.Window,
  layout : Layout,
) -> Bool {
  let m = key.modifiers
  let cmd = m.control || m.platform
  let (a, b) = self.selection()
  let app = w.app()
  if self.doc.marked() is Some(_) {
    if key.key != "escape" {
      return false
    }
    self.doc.cancel_composition()
    self.changed()
    w.reset_ime()
    return true
  }
  match key.key {
    "a" if cmd => self.select(0, self.text().length())
    "c" | "x" if cmd =>
      if a < b {
        app.write_clipboard(self.selected_text())
        if key.key == "x" {
          self.replace("")
        }
      }
    "v" if cmd =>
      if app.read_clipboard() is Some(text) {
        self.replace(
          text.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n"),
        )
      }
    "z" if cmd => if m.shift { self.redo() } else { self.undo() }
    "y" if cmd => self.redo()
    "enter" if !cmd => self.replace("\n")
    "tab" if !cmd => {
      let row = layout.row(a)
      if m.shift {
        let prefix = self.text()[row.start:row.end]
        let spaces = prefix.length() - prefix.trim_start(chars=" ").length()
        let count = if prefix.has_prefix("\t") {
          1
        } else {
          spaces.min(layout.style.tab)
        }
        if count > 0 {
          self.edit(Some((row.start, row.start + count)), "", false, None)
          self.select((a - count).max(row.start), (b - count).max(row.start))
        }
      } else {
        self.replace(String::make(layout.style.tab, ' '))
      }
    }
    "backspace" | "delete" => {
      if a == b {
        let forward = key.key == "delete"
        let row = layout.row(a)
        let next = if m.platform {
          if forward {
            row.end
          } else {
            row.start
          }
        } else {
          self.step(forward, m.alt || m.control)
        }
        self.select(a, next)
      }
      if self.doc.anchor() != self.doc.cursor() {
        self.replace("")
      }
    }
    "left" | "right" | "home" | "end" => {
      let right = key.key == "right" || key.key == "end"
      let row = layout.row(self.doc.cursor())
      let dest = if key.key == "home" || key.key == "end" {
        if cmd {
          if right {
            self.text().length()
          } else {
            0
          }
        } else if right {
          row.end
        } else {
          row.start
        }
      } else if m.platform {
        if right {
          row.end
        } else {
          row.start
        }
      } else if a < b && !m.shift && !m.alt && !cmd {
        if right {
          b
        } else {
          a
        }
      } else {
        self.step(right, m.alt || m.control)
      }
      self.select(if m.shift { self.doc.anchor() } else { dest }, dest)
    }
    "up" | "down" | "pageup" | "pagedown" => {
      let caret = layout.caret(self.doc.cursor())
      let column = self.goal.unwrap_or(caret.x)
      let down = key.key == "down" || key.key == "pagedown"
      let page = if key.key.has_prefix("page") {
        (w.viewport_size().1 - 100).max(caret.height)
      } else {
        caret.height
      }
      let y = caret.y + caret.height * 0.5 + (if down { page } else { -page })
      let dest = if cmd {
        if down {
          self.text().length()
        } else {
          0
        }
      } else if y < 16 {
        0
      } else if y >= layout.height - 16 {
        self.text().length()
      } else {
        layout.index(column, y)
      }
      self.select(if m.shift { self.doc.anchor() } else { dest }, dest)
      self.goal = Some(column)
    }
    _ => return false
  }
  true
}
