// 把整理好的树变成 AccessKit 的节点，和上一帧比较，只把变化的节点交给宿主。
//
// 先为每个发出的条目算出一份可比较的 `A11yNodeData`，和上一帧同编号的比较；
// 相同的沿用上一帧的 `Node` 对象，不同的才构建新的 `Node`（AccessKit 的节点
// 每个要分配一张属性索引表，所以没变化的不重建）。

///|
#derive(Eq)
priv struct A11yScrollRange {
  x : Double
  y : Double
  x_max : Double
  y_max : Double
}

///|
/// 一个节点要发给宿主的全部内容。
#derive(Eq)
priv struct A11yNodeData {
  role : Role
  props : SemanticsProps?
  label : String?
  value : String?
  description : String?
  required : Bool
  invalid : Bool
  rect : Rect
  children : Array[NodeId]
  /// 自己是被隐藏的最外层节点
  hidden : Bool
  actions : UInt32
  custom : Array[CustomAction]
  scroll : A11yScrollRange?
  clips : Bool
  labelled_by : Array[NodeId]
  described_by : Array[NodeId]
  controls : Array[NodeId]
  /// 文本框：放文字的 TextRun 子节点
  run : NodeId?
  /// 本节点是 TextRun：它的文字
  run_text : String?
}

///|
let no_custom_actions : Array[CustomAction] = []

///|
fn run_node_id(key : String) -> NodeId {
  NodeId::from_u64(a11y_hash(key + "\u{1}run"))
}

///|
/// 节点要通过 `label` 之外的名字展示文字的角色：静态文字的内容放在 `value`。
fn label_in_value(role : Role) -> Bool {
  role == Label
}

///|
fn A11yTree::resolve(
  self : A11yTree,
  from : Int32,
  refs : Array[String],
) -> Array[NodeId] {
  if refs.is_empty() {
    return no_node_ids
  }
  let ids = []
  let path = self.entries[from].path
  let locals = self.local_ids()
  for r in refs {
    guard locals.get(r) is Some(candidates) else { continue }
    let mut best = -1
    let mut best_score = -1
    for c in candidates {
      if c == from {
        continue
      }
      let score = common_prefix_len(path, self.entries[c].path)
      if score > best_score {
        best = c
        best_score = score
      }
    }
    if best >= 0 {
      ids.push(self.entries[best].id)
    }
  }
  ids
}

///|
fn A11yTree::node_data(self : A11yTree, i : Int32) -> A11yNodeData {
  let e = self.entries[i]
  let props = e.props
  let merged = match self.contrib[i] {
    Some(parts) => join_text(parts)
    None => None
  }
  let merge = props is Some({ merge: true, .. })
  let mut label : String? = match e.kind {
    Text => None
    Image => e.text
    Element =>
      match props {
        Some({ label: Some(l), .. }) => Some(l)
        _ =>
          if label_in_value(e.role) {
            None
          } else if merge || name_from_content(e.role) {
            merged
          } else {
            None
          }
      }
  }
  let value : String? = match e.kind {
    Text => e.text
    Image => None
    Element =>
      match props {
        Some({ value: Some(v), .. }) => Some(v)
        Some({ text: Some(t), .. }) => Some(t.text)
        _ => if label_in_value(e.role) { merged } else { None }
      }
  }
  // 动作
  let mut actions = 0U
  if e.has_click() || self.adopted[i] is Some(_) {
    actions = actions | AccessAction::Click.mask()
  }
  if self.focus_handle(i) is Some(_) {
    actions = actions | AccessAction::Focus.mask() | AccessAction::Blur.mask()
  }
  let mut custom = no_custom_actions
  if e.sem is Some(sem) {
    for entry in sem.actions {
      actions = actions | entry.0.mask()
    }
    if !sem.custom_actions.is_empty() {
      custom = sem.custom_actions
      actions = actions | AccessAction::CustomAction.mask()
    }
  }
  let scroll = match e.scroll {
    Some(handle) => {
      if handle.max_offset > 0.0 {
        if handle.offset < handle.max_offset {
          actions = actions | AccessAction::ScrollDown.mask()
        }
        if handle.offset > 0.0 {
          actions = actions | AccessAction::ScrollUp.mask()
        }
      }
      if handle.max_offset_x > 0.0 {
        if handle.offset_x < handle.max_offset_x {
          actions = actions | AccessAction::ScrollRight.mask()
        }
        if handle.offset_x > 0.0 {
          actions = actions | AccessAction::ScrollLeft.mask()
        }
      }
      if handle.max_offset > 0.0 || handle.max_offset_x > 0.0 {
        actions = actions | AccessAction::SetScrollOffset.mask()
      }
      Some({
        x: handle.offset_x.to_double(),
        y: handle.offset.to_double(),
        x_max: handle.max_offset_x.to_double(),
        y_max: handle.max_offset.to_double(),
      })
    }
    None => None
  }
  if self.in_scroll[i] {
    actions = actions | AccessAction::ScrollIntoView.mask()
  }
  let parent_hidden = e.parent >= 0 && self.hidden[e.parent]
  let mut labelled_by = no_node_ids
  let mut described_by = no_node_ids
  let mut controls = no_node_ids
  let mut description : String? = None
  let mut required = false
  let mut invalid = false
  if props is Some(p) {
    labelled_by = self.resolve(i, p.labelled_by)
    described_by = self.resolve(i, p.described_by)
    controls = self.resolve(i, p.controls)
    description = p.description
    required = p.required
    invalid = p.invalid
  }
  // 字段的名字和校验状态由里面的控件报，交出去的字段自己不再报（见 `Div::a11y_field`）
  let mut role = e.role
  if self.fields is Some(fields) {
    if fields.owner.get(i) is Some(owner) &&
      self.entries[owner].props is Some(field) {
      required = required || field.required
      invalid = invalid || field.invalid
      if description is None {
        description = field.description
      }
      let own = described_by
      let notes = self.resolve(owner, field.described_by)
      described_by = if own.is_empty() {
        notes
      } else {
        [..own, ..notes.filter(id => !own.contains(id))]
      }
      if takes_field_name(props, self.contrib[i], field) {
        label = field.label
        labelled_by = self.resolve(owner, field.labelled_by)
      }
    } else if fields.handed.get(i) is Some(name_taken) {
      required = false
      invalid = false
      description = None
      described_by = no_node_ids
      if name_taken {
        role = GenericContainer
        label = None
        labelled_by = no_node_ids
      }
    }
  }
  let has_run = props is Some({ text: Some(_), .. })
  let kids = self.kids[i]
  {
    role,
    props,
    label,
    value,
    description,
    required,
    invalid,
    rect: e.shown,
    children: if has_run {
      let all = [run_node_id(e.key)]
      all.append(kids)
      all
    } else {
      kids
    },
    hidden: self.hidden[i] && !parent_hidden,
    actions,
    custom,
    scroll,
    clips: e.clips,
    labelled_by,
    described_by,
    controls,
    run: if has_run {
      Some(run_node_id(e.key))
    } else {
      None
    },
    run_text: None,
  }
}

///|
/// 文本框里放文字的 TextRun 子节点。
fn A11yTree::run_data(
  self : A11yTree,
  i : Int32,
  text : String,
) -> A11yNodeData {
  let e = self.entries[i]
  {
    role: TextRun,
    props: None,
    label: None,
    value: None,
    description: None,
    required: false,
    invalid: false,
    rect: e.shown,
    children: [],
    hidden: false,
    actions: 0U,
    custom: [],
    scroll: None,
    clips: false,
    labelled_by: [],
    described_by: [],
    controls: [],
    run: None,
    run_text: Some(text),
  }
}

///|
fn utf8_len(text : String, from : Int32, to : Int32) -> Int32 {
  let mut n = 0
  let mut i = from
  while i < to {
    let c = text.code_unit_at(i).to_int()
    if c < 0x80 {
      n += 1
    } else if c < 0x800 {
      n += 2
    } else if c >= 0xD800 && c <= 0xDBFF && i + 1 < to {
      n += 4
      i += 1
    } else {
      n += 3
    }
    i += 1
  }
  n
}

///|
/// UTF-16 偏移对应第几个字形簇的位置（边界数组里的下标）。
fn boundary_index(boundaries : Array[Int32], offset : Int32) -> Int32 {
  match boundaries.binary_search(offset) {
    Ok(i) => i
    Err(i) => (i - 1).max(0)
  }
}

///|
fn A11yNodeData::to_node(self : A11yNodeData) -> Node {
  let node = Node(self.role)
  node.set_bounds(self.rect)
  if self.clips {
    node.set_clips_children()
  }
  if self.hidden {
    node.set_hidden()
  }
  if self.label is Some(label) {
    node.set_label(label)
  }
  if self.value is Some(value) {
    node.set_value(value)
  }
  if self.run_text is Some(text) {
    node.set_value(text)
    let lengths = []
    let boundaries = grapheme_boundaries(text)
    for k in 1..<boundaries.length() {
      lengths.push(utf8_len(text, boundaries[k - 1], boundaries[k]))
    }
    node.set_character_lengths(lengths)
    node.set_text_direction(LeftToRight)
  }
  if !self.children.is_empty() {
    node.set_children(self.children)
  }
  if self.actions != 0U {
    for action in @accesskit.action_mask_to_action_vec(self.actions) {
      node.add_action(action)
    }
  }
  if !self.custom.is_empty() {
    node.set_custom_actions(self.custom)
  }
  if self.scroll is Some(s) {
    if s.y_max > 0.0 {
      node.set_scroll_y(s.y)
      node.set_scroll_y_min(0.0)
      node.set_scroll_y_max(s.y_max)
    }
    if s.x_max > 0.0 {
      node.set_scroll_x(s.x)
      node.set_scroll_x_min(0.0)
      node.set_scroll_x_max(s.x_max)
    }
  }
  if !self.labelled_by.is_empty() {
    node.set_labelled_by(self.labelled_by)
  }
  if !self.described_by.is_empty() {
    node.set_described_by(self.described_by)
  }
  if !self.controls.is_empty() {
    node.set_controls(self.controls)
  }
  if self.description is Some(v) {
    node.set_description(v)
  }
  if self.required {
    node.set_required()
  }
  if self.invalid {
    node.set_invalid(True)
  }
  guard self.props is Some(p) else { return node }
  if p.hint is Some(v) {
    node.set_tooltip(v)
  }
  if p.placeholder is Some(v) {
    node.set_placeholder(v)
  }
  if p.url is Some(v) {
    node.set_url(v)
  }
  if p.toggled is Some(v) {
    node.set_toggled(v)
  }
  if p.selected is Some(v) {
    node.set_selected(v)
  }
  if p.expanded is Some(v) {
    node.set_expanded(v)
  }
  if p.disabled {
    node.set_disabled()
  }
  if p.read_only {
    node.set_read_only()
  }
  if p.multiselectable {
    node.set_multiselectable()
  }
  if p.busy {
    node.set_busy()
  }
  if p.modal {
    node.set_modal()
  }
  if p.has_popup is Some(v) {
    node.set_has_popup(v)
  }
  if p.current is Some(v) {
    node.set_aria_current(v)
  }
  if p.numeric_value is Some(v) {
    node.set_numeric_value(v)
  }
  if p.numeric_min is Some(v) {
    node.set_min_numeric_value(v)
  }
  if p.numeric_max is Some(v) {
    node.set_max_numeric_value(v)
  }
  if p.numeric_step is Some(v) {
    node.set_numeric_value_step(v)
  }
  if p.numeric_jump is Some(v) {
    node.set_numeric_value_jump(v)
  }
  if p.live is Some(v) {
    node.set_live(v)
  }
  if p.live_atomic {
    node.set_live_atomic()
  }
  if p.level is Some(v) {
    node.set_level(v)
  }
  if p.orientation is Some(v) {
    node.set_orientation(v)
  }
  if p.position_in_set is Some(v) {
    node.set_position_in_set(v)
  }
  if p.size_of_set is Some(v) {
    node.set_size_of_set(v)
  }
  if p.row_count is Some(v) {
    node.set_row_count(v)
  }
  if p.column_count is Some(v) {
    node.set_column_count(v)
  }
  if p.row_index is Some(v) {
    node.set_row_index(v)
  }
  if p.column_index is Some(v) {
    node.set_column_index(v)
  }
  if p.row_span is Some(v) {
    node.set_row_span(v)
  }
  if p.column_span is Some(v) {
    node.set_column_span(v)
  }
  if p.sort is Some(v) {
    node.set_sort_direction(v)
  }
  if p.text is Some(t) && self.run is Some(run) {
    let boundaries = grapheme_boundaries(t.text)
    node.set_text_selection(
      TextSelection(
        TextPosition(run, boundary_index(boundaries, t.anchor)),
        TextPosition(run, boundary_index(boundaries, t.focus)),
      ),
    )
  }
  node
}

// ---- 帧开始和帧末 ----

///|
fn Window::a11y_begin_frame(self : Window) -> Unit {
  let st = self.a11y
  self.a11y_on = st.requested
  guard st.requested else { return }
  st.entries = []
  st.occluders = []
  st.stack.clear()
  st.excluded = 0
  st.clip = None
  st.counts.clear()
  st.claimed.clear()
}

///|
fn Window::a11y_end_frame(self : Window) -> Unit {
  guard self.a11y_on else { return }
  self.a11y_on = false
  guard self.a11y.requested else { return }
  self.a11y_publish()
}

///|
/// 实时区域的内容（读屏要读的文字）。
fn a11y_live_text(data : A11yNodeData) -> String? {
  match data.label {
    Some(_) as label => label
    None => data.value
  }
}

///|
fn Window::a11y_publish(self : Window) -> Unit {
  let st = self.a11y
  st.stats.frames += 1
  let tree = self.a11y_build_tree()
  st.last = Some(tree)
  let published = st.published
  st.generation += 1
  let generation = st.generation
  let first = !st.sent
  let update = TreeUpdate(@accesskit.TreeId::root(), tree.focus)
  let mut changed = 0
  let announcements : Array[(String, Politeness)] = []
  fn visit(id : NodeId, data : A11yNodeData) -> Unit {
    let key = id.to_u64()
    match published.get(key) {
      Some(p) if p.data == data => p.generation = generation
      old => {
        let node = data.to_node()
        st.stats.nodes_built += 1
        update.push_node(id, node)
        published.set(key, { data, node, generation, })
        changed += 1
        if st.announce_live &&
          !first &&
          data.props is Some({ live: Some(live), .. }) {
          let politeness = match live {
            Assertive => Some(Assertive)
            Polite => Some(Polite)
            Off => None
          }
          let text = a11y_live_text(data)
          if politeness is Some(politeness) &&
            text is Some(text) &&
            !text.is_empty() &&
            old.map(o => a11y_live_text(o.data)).unwrap_or(None) != Some(text) {
            announcements.push((text, politeness))
          }
        }
      }
    }
  }

  let root_data : A11yNodeData = {
    role: Window,
    props: None,
    label: if st.title.is_empty() {
      None
    } else {
      Some(st.title)
    },
    value: None,
    description: None,
    required: false,
    invalid: false,
    rect: tree.viewport,
    children: tree.top,
    hidden: false,
    actions: 0U,
    custom: [],
    scroll: None,
    clips: false,
    labelled_by: [],
    described_by: [],
    controls: [],
    run: None,
    run_text: None,
  }
  visit(NodeId::root(), root_data)
  for i in tree.order {
    let data = tree.node_data(i)
    visit(tree.entries[i].id, data)
    if data.run is Some(run) && data.props is Some({ text: Some(t), .. }) {
      visit(run, tree.run_data(i, t.text))
    }
  }
  if first {
    update.set_tree({
      root: NodeId::root(),
      toolkit_name: Some("Moonbow"),
      toolkit_version: None,
    })
  }
  // 这一帧没出现的节点已经不在树里
  let stale = []
  for key, p in published {
    if p.generation != generation {
      stale.push(key)
    }
  }
  for key in stale {
    published.remove(key)
  }
  let focus_changed = tree.focus != st.published_focus
  st.published_focus = tree.focus
  st.sent = true
  if first || changed > 0 || focus_changed {
    st.stats.updates += 1
    for entry in st.observers.copy() {
      (entry.1)(Tree(update))
    }
  }
  for a in announcements {
    self.a11y_deliver_announcement(a.0, a.1)
  }
}
