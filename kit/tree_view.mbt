// 树的元素：把 `TreeState` 画成一列等高的行，只构建看得见的那些（`uniform_list`）。
// 键盘、鼠标的处理见 `tree.mbt` 开头。

///|
/// 缩进：每深一层缩进的像素数。
let tree_indent : Float = 16.0

///|
/// 树。`item` 可以换掉默认的行内容（缩进、箭头、图标、文字）。
///
/// ```mbt nocheck
/// Tree::new(state).id("files").item((ix, entry, st, _, _) => ...)
/// ```
pub struct Tree {
  priv state : @ui.Entity[TreeState]
  priv mut id : String
  priv mut render_item : ((
    Int32,
    TreeEntry,
    TreeEntryState,
    @ui.Window,
    @ui.App,
  ) -> @ui.AnyElement)?
  priv mut bounce : Bool?
  priv mut refine : ((@ui.Div) -> @ui.Div)?
  priv mut a11y_label : String?
}

///|
/// 画 `state`。默认占满父元素。
pub fn Tree::new(state : @ui.Entity[TreeState]) -> Tree {
  {
    state,
    id: "tree",
    render_item: None,
    bounce: None,
    refine: None,
    a11y_label: None,
  }
}

///|
/// 元素编号，默认 `tree`；各行的编号是 `"{id}-{节点编号}"`。同一个窗口里有几棵树时要不同。
pub fn Tree::id(self : Tree, id : String) -> Tree {
  self.id = id
  self
}

///|
/// 自定义每一行的内容：参数是行号、这一行的节点和深度、交互状态。返回的元素放在高度固定
/// 的行里，选中的底色和点击都由树处理（选中的底色需要自己按 `TreeEntryState::selected` 画）。
pub fn Tree::item(
  self : Tree,
  render : (Int32, TreeEntry, TreeEntryState, @ui.Window, @ui.App) -> @ui.AnyElement,
) -> Tree {
  self.render_item = Some(render)
  self
}

///|
/// 纵向到头时回弹，macOS 上默认开，见 `List::scroll_bounce`。
pub fn Tree::scroll_bounce(self : Tree, enabled : Bool) -> Tree {
  self.bounce = Some(enabled)
  self
}

///|
/// 在树自己的样式之后再追加样式。
pub fn Tree::refine(self : Tree, f : (@ui.Div) -> @ui.Div) -> Tree {
  self.refine = Some(f)
  self
}

///|
/// 读屏读出的树的名字（“文件”）。
pub fn Tree::a11y_label(self : Tree, label : String) -> Tree {
  self.a11y_label = Some(label)
  self
}

///|
pub impl @ui.IntoElement for Tree with fn into_any(self) {
  @ui.component(self)
}

///|
pub impl @ui.RenderOnce for Tree with fn render(self, _window, app) {
  let render_item = self.render_item
  let id = self.id
  let bounce = self.bounce
  let refine = self.refine
  let a11y_label = self.a11y_label
  self.state.update(app, (state, _) => {
    state.id = id
    state.render_item = render_item
    state.bounce = bounce
    state.refine = refine
    state.a11y_label = a11y_label
  })
  @ui.div().id("\{self.id}-root").size_full().child(self.state).into_any()
}

///|
/// 默认的行内容：缩进、箭头（叶子留空位）、图标、文字。
fn TreeState::default_row(
  self : TreeState,
  entry : TreeEntry,
  st : TreeEntryState,
  app : @ui.App,
) -> @ui.AnyElement {
  let theme = Theme::global()
  let c = theme.colors
  let item = entry.item
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  let content = h_flex()
    .flex_row_dir(app)
    .w_full()
    .min_w(0.0)
    .gap(4.0)
    .ps(Float::from_int(entry.depth) * tree_indent, app)
  // 箭头：文件夹显示展开、折叠的箭头，正在加载时换成转圈；叶子留同样宽的空位，文字才对得齐
  if item.is_folder() {
    if item.loading {
      content.child(
        @ui.div()
        .flex_none()
        .w(rem(0.875))
        .child(Spinner::new().xsmall().color(c.muted_foreground)),
      )
      |> ignore
    } else {
      let chevron : @icons.IconName = if item.expanded {
        ChevronDown
      } else if rtl {
        ChevronLeft
      } else {
        ChevronRight
      }
      content.child(
        @icons.icon(chevron)
        .size(rem(0.875))
        .decorative()
        .text_color(c.muted_foreground),
      )
      |> ignore
    }
  } else {
    content.child(@ui.div().flex_none().w(rem(0.875))) |> ignore
  }
  let icon : @icons.IconName = match item.icon {
    Some(icon) => icon
    None =>
      if item.is_folder() {
        if item.expanded {
          FolderOpen
        } else {
          Folder
        }
      } else {
        File
      }
  }
  content
  .child(
    @icons.icon(icon)
    .size(rem(0.875))
    .decorative()
    .text_color(c.muted_foreground),
  )
  .child(
    @ui.div().flex_1().min_w(0.0).truncate().text_start(app).child(item.label),
  )
  |> ignore
  let selected = st.selected
  let disabled = item.disabled
  let corner : Float = if st.previous_selected || st.next_selected {
    0.0
  } else {
    theme.radius
  }
  ListItem::new("\{self.id}-\{item.id}-item")
  .selected(selected)
  .disabled(disabled)
  .rounded(corner)
  .refine(row => {
    row.h(self.fitted_row_height()).py(0.0).px(8.0).text_size(rem(0.875))
  })
  .child(content)
  |> @ui.IntoElement::into_any
}

///|
impl @ui.Render for TreeState with fn render(self, window, cx) {
  let app = cx.app()
  let theme = Theme::global()
  let root = v_flex()
    .id("\{self.id}-state")
    .size_full()
    .key_context("KitTree")
    .track_focus(self.focus)
  if self.refine is Some(f) {
    f(root) |> ignore
  }
  if window.accessibility_recording() {
    root.a11y_role(Tree) |> ignore
    if self.multiple {
      root.a11y_multiselectable() |> ignore
    }
    if self.a11y_label is Some(label) {
      root.a11y_label(label) |> ignore
    }
  }
  root
  .on_action(
    select_down,
    cx.handler((this, _, cx) => this.select_adjacent(true, cx)),
  )
  .on_action(
    select_up,
    cx.handler((this, _, cx) => this.select_adjacent(false, cx)),
  )
  .on_action(
    select_first,
    cx.handler((this, _, cx) => this.select_edge(true, cx)),
  )
  .on_action(
    select_last,
    cx.handler((this, _, cx) => this.select_edge(false, cx)),
  )
  .on_action(confirm, cx.handler((this, _, cx) => this.confirm_lead(cx)))
  |> ignore
  // 终点边的方向键展开，另一个折叠
  let rtl = @ui.LayoutDirection::global(app).is_rtl()
  root
  .on_action(
    select_right,
    cx.handler((this, _, cx) => this.set_lead_expanded(!rtl, cx)),
  )
  .on_action(
    select_left,
    cx.handler((this, _, cx) => this.set_lead_expanded(rtl, cx)),
  )
  |> ignore
  if self.multiple {
    root
    .on_action(
      tree_extend_down,
      cx.handler((this, _, cx) => this.extend_adjacent(true, cx)),
    )
    .on_action(
      tree_extend_up,
      cx.handler((this, _, cx) => this.extend_adjacent(false, cx)),
    )
    .on_action(
      tree_select_all,
      cx.handler((this, _, cx) => this.select_all_items(cx)),
    )
    |> ignore
  }
  if self.entries.is_empty() {
    root.child(
      h_flex()
      .size_full()
      .justify_center()
      .text_size(rem(0.875))
      .text_color(theme.colors.muted_foreground)
      .child(KitStrings::of(window).empty),
    )
    |> ignore
    return root.into_any()
  }
  let count = self.entries.length()
  let lead = self.lead_index()
  self.update_text_growth(window)
  let row_height = self.fitted_row_height()
  let rows = @ui.div().size_full()
  let list = rows
    |> @ui.uniform_list(self.scroll, count, row_height, (start, end) => {
      Array::makei(end - start, k => {
        let ix = start + k
        let entry = self.entries[ix]
        let selected = self.is_row_selected(ix)
        let joined = selected && self.multiple
        let st : TreeEntryState = {
          selected,
          previous_selected: joined && ix > 0 && self.is_row_selected(ix - 1),
          next_selected: joined &&
          ix + 1 < count &&
          self.is_row_selected(ix + 1),
          lead: lead == Some(ix),
        }
        let content = match self.render_item {
          Some(render) => render(ix, entry, st, window, app)
          None => self.default_row(entry, st, app)
        }
        let item_id = entry.item.id
        let row = @ui.div()
          .id("\{self.id}-\{item_id}")
          .w_full()
          .h(row_height)
          .child(content)
        if window.accessibility_recording() {
          let item = entry.item
          // 层级从 1 数起；位置是在所有可见行里的第几行（虚拟化时没画出来的行也算）
          row
          .a11y_role(TreeItem)
          .a11y_label(item.label)
          .a11y_level(entry.depth + 1)
          .a11y_position(ix + 1, count)
          .a11y_selected(selected)
          |> ignore
          if item.is_folder() {
            row.a11y_expanded(item.expanded) |> ignore
          }
          if item.loading {
            row.a11y_busy() |> ignore
          }
          if item.disabled {
            row.a11y_disabled() |> ignore
          } else if item.is_folder() {
            let item_id = item.id
            row
            .a11y_on_expand(
              cx.handler((this, _, cx) => this.set_expanded(item_id, true, cx)),
            )
            .a11y_on_collapse(
              cx.handler((this, _, cx) => this.set_expanded(item_id, false, cx)),
            )
            |> ignore
          }
        }
        if !entry.item.disabled {
          // 整个点击（按下、松开都在这一行）才选中、展开，按下后拖走不算
          row.on_click(
            cx.listener((this, event : @ui.ClickEvent, window, cx) => {
              this.focus.focus(window)
              this.on_entry_click(item_id, event.modifiers, cx)
            }),
          )
          |> ignore
        }
        row
      })
    })
  let bounce = ScrollBounce::new("\{self.id}-bounce", self.scroll, list)
  let bounce = match self.bounce {
    Some(enabled) => bounce.enabled(enabled)
    None => bounce
  }
  root.child(bounce).into_any()
}
