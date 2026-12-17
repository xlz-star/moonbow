///|
pub fn Editor::text(self : Editor) -> String {
  self.doc.text()
}

///|
pub fn Editor::selection(self : Editor) -> (Int32, Int32) {
  self.doc.selection()
}

///|
pub fn Editor::selected_text(self : Editor) -> String {
  self.doc.selected().to_owned()
}

///|
fn Editor::select(self : Editor, from : Int32, to : Int32) -> Unit {
  self.doc.select(from, to)
  self.goal = None
  self.reveal = true
}

///|
fn Editor::edit(
  self : Editor,
  range : (Int32, Int32)?,
  value : String,
  preedit : Bool,
  selected : (Int32, Int32)?,
) -> Unit {
  if preedit {
    self.doc.preedit(range, value, selected)
  } else {
    self.doc.insert(self.normalize(value), target?=range)
  }
  self.changed()
}

///|
pub fn Editor::replace(self : Editor, value : String) -> Unit {
  self.edit(None, value, false, None)
}

///|
pub fn Editor::undo(self : Editor) -> Unit {
  self.doc.undo()
  self.changed()
}

///|
pub fn Editor::redo(self : Editor) -> Unit {
  self.doc.redo()
  self.changed()
}

///|
fn Editor::changed(self : Editor) -> Unit {
  self.goal = None
  self.reveal = true
  self.index_hits()
}

///|
fn Editor::index_hits(self : Editor) -> Unit {
  self.index_revision = self.doc.revision()
  self.hits = @editing.find(
    self.doc.text(),
    self.query,
    sensitive=self.sensitive,
  )
}

///|
fn lower_bound(values : Array[Int32], key : Int32) -> Int32 {
  let mut lo = 0
  let mut hi = values.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if values[mid] < key {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
pub fn Editor::find(
  self : Editor,
  query : String,
  sensitive~ : Bool = false,
) -> Unit {
  if self.query == query && self.sensitive == sensitive {
    if self.index_revision != self.doc.revision() {
      self.index_hits()
    }
    return
  }
  self.doc.cancel_composition()
  self.query = query
  self.sensitive = sensitive
  self.index_hits()
  if !self.hits.is_empty() {
    self.doc.step(self.hits, include_selection=true)
    self.reveal = true
  }
}

///|
pub fn Editor::match_count(self : Editor) -> (Int32, Int32) {
  if self.index_revision != self.doc.revision() {
    self.index_hits()
  }
  let index = match self.hits.binary_search(self.selection()) {
    Ok(i) => i + 1
    Err(_) => 0
  }
  (index, self.hits.length())
}

///|
pub fn Editor::next(self : Editor, backwards~ : Bool = false) -> Unit {
  if self.index_revision != self.doc.revision() {
    self.index_hits()
  }
  self.doc.step(self.hits, backward=backwards)
  self.reveal = true
}

///|
pub fn Editor::replace_match(
  self : Editor,
  replacement : String,
  all~ : Bool = false,
) -> Unit {
  if self.index_revision != self.doc.revision() {
    self.index_hits()
  }
  guard !self.hits.is_empty() else { return }
  if all {
    self.doc.replace_all(self.query, replacement, sensitive=self.sensitive)
    |> ignore
    self.changed()
  } else if self.match_count().0 == 0 {
    self.next()
  } else {
    self.replace(replacement)
    self.next()
  }
}

///|
fn Editor::step(self : Editor, forward : Bool, word : Bool) -> Int32 {
  self.doc.boundary(!forward, word~)
}
