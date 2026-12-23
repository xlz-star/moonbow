// 每帧的语义树：预绘制时登记条目，帧末整理、和上一帧比较、发给宿主。
//
// 条目按预绘制的顺序存在平铺的数组里，`parent` 是它所在的条目（没有时是 -1，
// 挂在窗口根节点下）。推迟绘制的弹层在整棵树预绘制完才登记，所以排在最后、
// 直接挂在根节点下，顺序和画出来的上下层一致。
//
// 登记时只收集原始信息（文字元素就是一个“文字”条目）；合并文字成名字、遮挡、
// 模态这些要看整棵树的处理都放在 `a11y_build_tree`，所以缓存视图重放一段录下的
// 条目就够了，不用重放处理结果。

///|
priv enum A11yKind {
  /// 有语义的元素（`Div`）
  Element
  /// 文字元素：内容作为外层节点的名字，没人要时自己是静态文字
  Text
  /// 图片、图标：描述作为外层节点的名字，没人要时自己是图片
  Image
}

///|
priv struct A11yEntry {
  id : NodeId
  kind : A11yKind
  /// 所在的条目，没有时是 -1
  parent : Int32
  /// 节点编号的来源：元素编号路径加种类，加上同一路径同一种类里的序号。
  /// 重放缓存视图时靠 `count_key` 和 `count_n` 把序号续上
  count_key : String
  count_n : Int32
  key : String
  /// 元素编号路径，`labelled_by` 找最近的同名元素时比较
  path : String
  role : Role
  props : SemanticsProps?
  sem : Semantics?
  ia : Interactivity?
  /// 文字条目的内容、图片条目的描述
  text : String?
  /// 窗口逻辑坐标里的边界（含变换，不按裁剪收缩）
  rect : Rect
  /// 发给宿主的边界：`rect` 按没有进树的裁剪容器收缩，整个被裁掉时是贴着裁剪边的空矩形
  shown : Rect
  /// 点击动作落在这里：可见部分的中心
  click_x : Double
  click_y : Double
  scroll : ScrollHandle?
  clips : Bool
  /// 登记时所在的视图，滚动状态变了让它重画
  view : Int32
}

///|
fn A11yEntry::local_id(self : A11yEntry) -> String {
  match self.ia {
    Some({ id: Some(id), .. }) => id
    _ => ""
  }
}

///|
fn A11yEntry::has_click(self : A11yEntry) -> Bool {
  match self.ia {
    Some(ia) =>
      !ia.click.is_empty() && !(self.props is Some({ ignore_click: true, .. }))
    None => false
  }
}

// ---- 编号 ----

///|
/// FNV-1a，按 UTF-16 单元。
fn a11y_hash(text : String) -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  for i in 0..<text.length() {
    h = (h ^ text.code_unit_at(i).to_int().to_uint64()) * 0x100000001b3UL
  }
  if h == 0UL {
    1UL
  } else {
    h
  }
}

///|
/// 给 `key` 分配本帧唯一的节点编号：哈希冲突时加盐重来。
fn Window::a11y_claim(self : Window, key : String) -> NodeId {
  let claimed = self.a11y.claimed
  let mut salt = 0
  while true {
    let h = if salt == 0 {
      a11y_hash(key)
    } else {
      a11y_hash(key + "\u{2}" + salt.to_string())
    }
    if !claimed.contains(h) {
      claimed.set(h, key)
      return NodeId::from_u64(h)
    }
    salt += 1
  }
  NodeId::root()
}

///|
/// 这一类元素在当前编号路径上的第几个：同一路径、同一种类按出现顺序数。
fn Window::a11y_key(
  self : Window,
  kind : String,
) -> (String, String, String, Int32) {
  let path = self.element_ids.join("/")
  let count_key = path + "\u{1}" + kind
  let n = self.a11y.counts.get(count_key).unwrap_or(0)
  self.a11y.counts.set(count_key, n + 1)
  (path, count_key, count_key + "\u{1}" + n.to_string(), n)
}

// ---- 几何 ----

///|
fn rect_of(b : @scene.Bounds) -> Rect {
  Rect(
    b.x.to_double(),
    b.y.to_double(),
    b.right().to_double(),
    b.bottom().to_double(),
  )
}

///|
/// 元素边界在窗口逻辑坐标里的包围盒。
fn Window::a11y_window_bounds(self : Window, bounds : @scene.Bounds) -> Rect {
  if self.transform.is_identity() {
    rect_of(bounds)
  } else {
    rect_of(self.transform.map_bounds(bounds))
  }
}

///|
/// 把 `rect` 收缩到 `clip` 里；不相交时收成贴着 `clip` 边的空矩形。
fn a11y_shrink(rect : Rect, clip : Rect?) -> Rect {
  guard clip is Some(c) else { return rect }
  Rect(
    rect.x0.clamp(min=c.x0, max=c.x1),
    rect.y0.clamp(min=c.y0, max=c.y1),
    rect.x1.clamp(min=c.x0, max=c.x1),
    rect.y1.clamp(min=c.y0, max=c.y1),
  )
}

///|
/// 进入裁剪范围为 `mask` 的子树，返回原来的可见范围，结束时放回 `a11y.clip`。
/// `listed` 是这个裁剪容器自己在树上：由宿主按它裁剪，里面重新开始。
fn Window::a11y_clip(
  self : Window,
  mask : @scene.Bounds,
  listed : Bool,
) -> Rect? {
  let outer = self.a11y.clip
  self.a11y.clip = if listed {
    None
  } else {
    // 边框比元素还宽时范围是负的
    let mask = @scene.Bounds::new(
      mask.x,
      mask.y,
      mask.width.max(0.0),
      mask.height.max(0.0),
    )
    Some(a11y_shrink(self.a11y_window_bounds(mask), outer))
  }
  outer
}

///|
/// 点击落点：元素在裁剪区域里可见的部分的中心（窗口坐标）。
fn Window::a11y_click_point(
  self : Window,
  bounds : @scene.Bounds,
) -> (Double, Double) {
  let visible = bounds.intersect(self.content_mask().bounds)
  let visible = if visible.width > 0.0 && visible.height > 0.0 {
    visible
  } else {
    bounds
  }
  let mapped = if self.transform.is_identity() {
    visible
  } else {
    self.transform.map_bounds(visible)
  }
  (
    (mapped.x + mapped.width / 2.0).to_double(),
    (mapped.y + mapped.height / 2.0).to_double(),
  )
}

// ---- 登记 ----

///|
fn Window::a11y_recording(self : Window) -> Bool {
  self.a11y_on && !self.inert && self.a11y.excluded == 0
}

///|
fn Window::a11y_push(self : Window, entry : A11yEntry) -> Int32 {
  let st = self.a11y
  st.stats.recorded += 1
  st.entries.push(entry)
  st.entries.length() - 1
}

///|
fn Window::a11y_top(self : Window) -> Int32 {
  let stack = self.a11y.stack
  if stack.is_empty() {
    -1
  } else {
    stack[stack.length() - 1]
  }
}

///|
/// 文字元素预绘制时调用。空白文字不登记。
fn Window::a11y_text(
  self : Window,
  content : String,
  bounds : @scene.Bounds,
) -> Unit {
  guard self.a11y_recording() else { return }
  guard !content.trim().is_empty() else { return }
  let (path, count_key, key, n) = self.a11y_key("t")
  let id = self.a11y_claim(key)
  let (cx, cy) = self.a11y_click_point(bounds)
  let rect = self.a11y_window_bounds(bounds)
  self.a11y_push({
    id,
    kind: Text,
    parent: self.a11y_top(),
    count_key,
    count_n: n,
    key,
    path,
    role: Label,
    props: None,
    sem: None,
    ia: None,
    text: Some(content),
    rect,
    shown: a11y_shrink(rect, self.a11y.clip),
    click_x: cx,
    click_y: cy,
    scroll: None,
    clips: false,
    view: self.painting_view,
  })
  |> ignore
}

///|
/// 图片、图标预绘制时调用。`alt` 是描述；`decorative` 的不登记。
fn Window::a11y_image(
  self : Window,
  alt : String?,
  decorative : Bool,
  bounds : @scene.Bounds,
) -> Unit {
  guard self.a11y_recording() && !decorative else { return }
  let (path, count_key, key, n) = self.a11y_key("i")
  let id = self.a11y_claim(key)
  let (cx, cy) = self.a11y_click_point(bounds)
  let rect = self.a11y_window_bounds(bounds)
  self.a11y_push({
    id,
    kind: Image,
    parent: self.a11y_top(),
    count_key,
    count_n: n,
    key,
    path,
    role: Image,
    props: None,
    sem: None,
    ia: None,
    text: alt,
    rect,
    shown: a11y_shrink(rect, self.a11y.clip),
    click_x: cx,
    click_y: cy,
    scroll: None,
    clips: false,
    view: self.painting_view,
  })
  |> ignore
}

///|
/// 登记 `occlude()` 的命中区域（`bounds` 是局部坐标，已按裁剪求过交）。
fn Window::a11y_occluder(self : Window, bounds : @scene.Bounds) -> Unit {
  guard self.a11y_recording() else { return }
  let mapped = if self.transform.is_identity() {
    bounds
  } else {
    self.transform.map_bounds(bounds).intersect(self.clip.bounds)
  }
  self.a11y.occluders.push({
    rect: rect_of(mapped),
    seq: self.a11y.entries.length(),
    top: self.a11y_top(),
  })
}

///|
/// 元素预绘制时调用，登记它的语义节点。返回的状态交给 `a11y_leave`：
/// 0 没有登记，1 登记了条目（子元素挂在它下面），2 进入了排除的子树。
fn Div::a11y_enter(
  self : Div,
  ia : Interactivity,
  bounds : @scene.Bounds,
  window : Window,
) -> Int32 {
  guard window.a11y_recording() else { return 0 }
  let props = match ia.semantics {
    Some(s) => Some(s.props)
    None => None
  }
  if props is Some({ exclude: true, .. }) {
    window.a11y.excluded += 1
    return 2
  }
  let click = !ia.click.is_empty() &&
    !(props is Some({ ignore_click: true, .. }))
  let scrolls = self.scroll is Some(_) &&
    (self.style.overflow_x is Scroll || self.style.overflow_y is Scroll)
  if props is None && !click && ia.focus is None && !scrolls {
    return 0
  }
  let role = match props {
    Some({ role: Some(role), .. }) => role
    _ =>
      if click {
        Button
      } else if scrolls {
        ScrollView
      } else {
        GenericContainer
      }
  }
  let (path, count_key, key, n) = window.a11y_key("e")
  let id = window.a11y_claim(key)
  let (cx, cy) = window.a11y_click_point(bounds)
  let rect = window.a11y_window_bounds(bounds)
  let idx = window.a11y_push({
    id,
    kind: Element,
    parent: window.a11y_top(),
    count_key,
    count_n: n,
    key,
    path,
    role,
    props,
    sem: ia.semantics,
    ia: Some(ia),
    text: None,
    rect,
    shown: a11y_shrink(rect, window.a11y.clip),
    click_x: cx,
    click_y: cy,
    scroll: if scrolls {
      self.scroll
    } else {
      None
    },
    clips: self.clip_mask(bounds) is Some(_),
    view: window.painting_view,
  })
  window.a11y.stack.push(idx)
  1
}

///|
fn Window::a11y_leave(self : Window, state : Int32) -> Unit {
  if state == 1 {
    self.a11y.stack.pop() |> ignore
  } else if state == 2 {
    self.a11y.excluded -= 1
  }
}

// ---- 缓存视图 ----

///|
fn Window::a11y_mark(self : Window) -> (Int32, Int32) {
  (self.a11y.entries.length(), self.a11y.occluders.length())
}

///|
/// 录下从 `mark` 起登记的条目和遮挡区域，父节点换成相对这一段的下标。
fn Window::a11y_slice(self : Window, mark : (Int32, Int32)) -> A11ySlice {
  let (from, from_occluders) = mark
  let entries = []
  for i in from..<self.a11y.entries.length() {
    let e = self.a11y.entries[i]
    entries.push({
      ..e,
      parent: if e.parent >= from {
        e.parent - from
      } else {
        -1
      },
    })
  }
  let occluders = []
  for i in from_occluders..<self.a11y.occluders.length() {
    let o = self.a11y.occluders[i]
    occluders.push({
      ..o,
      seq: o.seq - from,
      top: if o.top >= from {
        o.top - from
      } else {
        -1
      },
    })
  }
  { entries, occluders, }
}

///|
/// 在当前位置重放录下的条目：段外的父节点换成现在最内层的条目。
fn Window::a11y_replay(self : Window, slice : A11ySlice) -> Unit {
  guard self.a11y_recording() else { return }
  let st = self.a11y
  let base = st.entries.length()
  let anchor = self.a11y_top()
  for e in slice.entries {
    let cur = st.counts.get(e.count_key).unwrap_or(0)
    if cur <= e.count_n {
      st.counts.set(e.count_key, e.count_n + 1)
    }
    let id = if st.claimed.contains(e.id.to_u64()) {
      self.a11y_claim(e.key)
    } else {
      st.claimed.set(e.id.to_u64(), e.key)
      e.id
    }
    st.entries.push({
      ..e,
      id,
      parent: if e.parent >= 0 {
        base + e.parent
      } else {
        anchor
      },
    })
  }
  for o in slice.occluders {
    st.occluders.push({
      ..o,
      seq: base + o.seq,
      top: if o.top >= 0 {
        base + o.top
      } else {
        anchor
      },
    })
  }
}

// ---- 整理 ----

///|
/// 角色的名字来自内容：里面的文字元素合成它的名字。
fn name_from_content(role : Role) -> Bool {
  match role {
    Button
    | DefaultButton
    | CheckBox
    | RadioButton
    | Switch
    | Link
    | Tab
    | MenuItem
    | MenuItemCheckBox
    | MenuItemRadio
    | MenuListOption
    | ListBoxOption
    | TreeItem
    | ListItem
    | Heading
    | Cell
    | GridCell
    | ColumnHeader
    | RowHeader
    | DisclosureTriangle
    | Tooltip
    | Alert
    | Status
    | Caption
    | Legend
    | Label => true
    _ => false
  }
}

///|
/// 本身没有名字也没有语义的容器：文字从它里面穿过去，找外层的节点。
fn transparent_role(role : Role) -> Bool {
  role == GenericContainer || role == Unknown
}

///|
fn join_text(parts : Array[String]) -> String? {
  let parts = parts.filter(p => !p.trim().is_empty())
  if parts.is_empty() {
    None
  } else {
    Some(parts.join(" "))
  }
}

///|
fn common_prefix_len(a : String, b : String) -> Int32 {
  let n = a.length().min(b.length())
  let mut i = 0
  while i < n && a.code_unit_at(i) == b.code_unit_at(i) {
    i += 1
  }
  i
}

///|
/// 没有子节点、没有引用时共用的空数组，不能修改。
let no_node_ids : Array[NodeId] = []

///|
/// 字段和里面的控件的对应关系（`Div::a11y_field`），这一帧有字段时才建。
priv struct A11yFields {
  /// 控件的下标到所在字段的下标
  owner : @hashmap.HashMap[Int32, Int32]
  /// 里面有控件的字段；为真时名字也由唯一的控件报，外框只是普通容器
  handed : @hashmap.HashMap[Int32, Bool]
}

///|
/// 报字段状态的控件角色。
fn field_control(role : Role) -> Bool {
  match role {
    TextInput
    | MultilineTextInput
    | SearchInput
    | DateInput
    | DateTimeInput
    | WeekInput
    | MonthInput
    | TimeInput
    | EmailInput
    | NumberInput
    | PasswordInput
    | PhoneNumberInput
    | UrlInput
    | ComboBox
    | EditableComboBox
    | ListBox
    | CheckBox
    | Switch
    | RadioGroup
    | RadioButton
    | Slider
    | SpinButton
    | ColorWell => true
    _ => false
  }
}

///|
/// 字段里的控件用不用字段的名字：自己没有名字，或者写的、引用的就是字段的名字。`content`
/// 是并进控件的文字（复选框旁边的说明文字）。
fn takes_field_name(
  control : SemanticsProps?,
  content : Array[String]?,
  field : SemanticsProps,
) -> Bool {
  match control {
    Some({ label: Some(label), .. }) => field.label == Some(label)
    Some(p) if !p.labelled_by.is_empty() => p.labelled_by == field.labelled_by
    _ => content is None
  }
}

///|
/// 整理好的一棵树。
priv struct A11yTree {
  entries : Array[A11yEntry]
  /// 节点编号到条目下标，第一次按编号查时才建（见 `A11yTree::lookup`）
  mut index : @hashmap.HashMap[UInt64, Int32]?
  /// 条目的内容并进了外层节点（文字、图片、合并子树里的节点），不单独出现
  absorbed : Array[Bool]
  /// 条目读屏够不着：自己或祖先隐藏、被遮挡、在模态层下面
  hidden : Array[Bool]
  /// 合并子树时从后代接过来的点击处理
  adopted : Array[Interactivity?]
  /// 合并子树时从后代接过来的焦点：第一个能用 Tab 停靠的
  adopted_focus : Array[FocusHandle?]
  /// 发出的条目，按前序
  order : Array[Int32]
  /// 并进条目的文字和名字，按文档顺序
  contrib : Array[Array[String]?]
  /// 这一帧没有字段时是 `None`
  fields : A11yFields?
  /// 发出的子节点
  kids : Array[Array[NodeId]]
  /// 挂在根节点下的节点
  top : Array[NodeId]
  /// 条目在某个可滚动容器里面
  in_scroll : Array[Bool]
  /// 元素编号到条目下标（`labelled_by` 等引用用），第一次解析引用时才建
  mut locals : @hashmap.HashMap[String, Array[Int32]]?
  /// 窗口大小（根节点的边界）
  viewport : Rect
  focus : NodeId
}

///|
fn Window::a11y_build_tree(self : Window) -> A11yTree {
  let st = self.a11y
  let entries = st.entries
  let n = entries.length()
  // 子树的结束位置：条目按前序排列，子树是连续的一段
  let ends : Array[Int32] = Array::make(n, n)
  let open : Array[Int32] = []
  for i in 0..<n {
    let p = entries[i].parent
    while !open.is_empty() && open[open.length() - 1] != p {
      ends[open.pop().unwrap()] = i
    }
    open.push(i)
  }
  // 文字、图片并进外层节点；合并子树把里面的一切并进来
  let absorbed : Array[Bool] = Array::make(n, false)
  let contrib : Array[Array[String]?] = Array::make(n, None)
  let adopted : Array[Interactivity?] = Array::make(n, None)
  let adopted_focus : Array[FocusHandle?] = Array::make(n, None)
  fn contribute(target : Int32, text : String) -> Unit {
    match contrib[target] {
      Some(parts) => parts.push(text)
      None => contrib[target] = Some([text])
    }
  }

  for i in 0..<n {
    if absorbed[i] {
      continue
    }
    let e = entries[i]
    match e.kind {
      Element =>
        if e.props is Some({ merge: true, .. }) {
          for j in (i + 1)..<ends[i] {
            absorbed[j] = true
            let d = entries[j]
            match d.kind {
              Text | Image => if d.text is Some(t) { contribute(i, t) }
              Element => {
                if d.props is Some({ label: Some(l), .. }) {
                  contribute(i, l)
                }
                if adopted[i] is None && d.has_click() {
                  adopted[i] = d.ia
                }
                if adopted_focus[i] is None &&
                  d.ia is Some({ focus: Some(handle), .. }) &&
                  handle.tab_stop {
                  adopted_focus[i] = Some(handle)
                }
              }
            }
          }
        }
      Text | Image => {
        let mut p = e.parent
        let mut target = -1
        while p >= 0 {
          let pe = entries[p]
          if name_from_content(pe.role) {
            target = p
            break
          } else if transparent_role(pe.role) {
            p = pe.parent
          } else {
            break
          }
        }
        if target >= 0 {
          absorbed[i] = true
          if e.text is Some(t) {
            contribute(target, t)
          }
        }
      }
    }
  }
  // 字段里最外层的控件归这个字段；嵌套的字段管自己的控件
  let mut fields : A11yFields? = None
  for i in 0..<n {
    guard !absorbed[i] && entries[i].props is Some(field) && field.field else {
      continue
    }
    let found = match fields {
      Some(found) => found
      None => {
        let found : A11yFields = {
          owner: @hashmap.HashMap([]),
          handed: @hashmap.HashMap([]),
        }
        fields = Some(found)
        found
      }
    }
    let mut controls = 0
    let mut control = -1
    let mut j = i + 1
    while j < ends[i] {
      let e = entries[j]
      if e.props is (Some({ field: true, .. }) | Some({ hidden: true, .. })) {
        j = ends[j]
      } else if !absorbed[j] && field_control(e.role) {
        found.owner.set(j, i)
        controls += 1
        control = j
        j = ends[j]
      } else {
        j += 1
      }
    }
    if controls > 0 {
      let nameless = field.label is None && field.labelled_by.is_empty()
      found.handed.set(
        i,
        controls == 1 &&
        (
          nameless ||
          takes_field_name(entries[control].props, contrib[control], field)
        ),
      )
    }
  }
  // 隐藏：显式隐藏、被不透明的上层完整盖住、在模态层下面
  let own_hidden : Array[Bool] = Array::make(n, false)
  let mut modal = -1
  for i in 0..<n {
    if !absorbed[i] && entries[i].props is Some({ hidden: true, .. }) {
      own_hidden[i] = true
    }
    if !absorbed[i] && entries[i].props is Some({ modal: true, .. }) {
      modal = i
    }
  }
  fn ancestors_of(top : Int32) -> Array[Bool] {
    let mark : Array[Bool] = Array::make(n, false)
    let mut a = top
    while a >= 0 {
      mark[a] = true
      a = entries[a].parent
    }
    mark
  }

  if modal >= 0 {
    let keep = ancestors_of(modal)
    for i in 0..<modal {
      if !keep[i] {
        own_hidden[i] = true
      }
    }
  }
  for o in st.occluders {
    let keep = ancestors_of(o.top)
    for i in 0..<o.seq.min(n) {
      if !own_hidden[i] &&
        !absorbed[i] &&
        !keep[i] &&
        covers_rect(o.rect, entries[i].rect) {
        own_hidden[i] = true
      }
    }
  }
  let hidden : Array[Bool] = Array::make(n, false)
  for i in 0..<n {
    let p = entries[i].parent
    hidden[i] = own_hidden[i] || (p >= 0 && hidden[p])
  }
  // 挂到各自的父节点下；有可滚动祖先的节点可以“滚动到可见”
  let kids : Array[Array[NodeId]] = Array::make(n, no_node_ids)
  let top : Array[NodeId] = []
  let order : Array[Int32] = []
  let in_scroll : Array[Bool] = Array::make(n, false)
  for i in 0..<n {
    let p = entries[i].parent
    in_scroll[i] = p >= 0 && (entries[p].scroll is Some(_) || in_scroll[p])
    if absorbed[i] {
      continue
    }
    order.push(i)
    if p >= 0 {
      if physical_equal(kids[p], no_node_ids) {
        kids[p] = [entries[i].id]
      } else {
        kids[p].push(entries[i].id)
      }
    } else {
      top.push(entries[i].id)
    }
  }
  // 焦点。在合并子树里面时，算在合并后的节点上
  let mut focus = NodeId::root()
  if !self.inert && self.focused is Some(fid) {
    for i in 0..<n {
      if entries[i].ia is Some({ focus: Some(handle), .. }) && handle.id == fid {
        let mut target = i
        while target >= 0 && absorbed[target] {
          target = entries[target].parent
        }
        if target >= 0 && !hidden[target] {
          focus = entries[target].id
          break
        }
      }
    }
  }
  let (width, height, _) = self.last_frame
  let tree : A11yTree = {
    entries,
    index: None,
    absorbed,
    hidden,
    adopted,
    adopted_focus,
    order,
    contrib,
    fields,
    kids,
    top,
    in_scroll,
    locals: None,
    viewport: Rect(0.0, 0.0, width.to_double(), height.to_double()),
    focus,
  }
  tree
}

///|
/// 节点的焦点句柄：自己的，没有时是从合并的后代接过来的。
fn A11yTree::focus_handle(self : A11yTree, i : Int32) -> FocusHandle? {
  match self.entries[i].ia {
    Some({ focus: Some(_) as handle, .. }) => handle
    _ => self.adopted_focus[i]
  }
}

///|
/// `outer` 完整盖住 `inner`（允许半个像素的误差）。
fn covers_rect(outer : Rect, inner : Rect) -> Bool {
  let eps = 0.5
  !inner.is_empty() &&
  outer.x0 <= inner.x0 + eps &&
  outer.y0 <= inner.y0 + eps &&
  outer.x1 + eps >= inner.x1 &&
  outer.y1 + eps >= inner.y1
}

///|
/// 按节点编号找条目。
fn A11yTree::lookup(self : A11yTree, id : NodeId) -> Int32? {
  let index = match self.index {
    Some(index) => index
    None => {
      let index : @hashmap.HashMap[UInt64, Int32] = @hashmap.HashMap([])
      for i in 0..<self.entries.length() {
        index.set(self.entries[i].id.to_u64(), i)
      }
      self.index = Some(index)
      index
    }
  }
  index.get(id.to_u64())
}

///|
/// 元素编号到条目下标：只含自己单独出现的、有 `id` 的元素。
fn A11yTree::local_ids(
  self : A11yTree,
) -> @hashmap.HashMap[String, Array[Int32]] {
  match self.locals {
    Some(locals) => locals
    None => {
      let locals : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
      for i in 0..<self.entries.length() {
        if !self.absorbed[i] && self.entries[i].kind is Element {
          let name = self.entries[i].local_id()
          if name != "" {
            match locals.get(name) {
              Some(list) => list.push(i)
              None => locals.set(name, [i])
            }
          }
        }
      }
      self.locals = Some(locals)
      locals
    }
  }
}
