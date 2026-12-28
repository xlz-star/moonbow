// 可搜索列表的共用状态和弹出位置，移植自 gpui-kit 的 `searchable_list/state.rs`
// 和 `popover.rs` 里的 `dropdown_popup`（Apache-2.0）。下拉框（`SelectState`）和
// 组合框共用。

///|
/// 菜单放在触发框的哪一侧：第一次定位时记下，之后一直用这一侧，免得搜索
/// 把列表筛矮了以后菜单从下面翻到上面。关闭时忘掉。
pub struct MenuSide {
  priv mut side : @ui.Placement?
}

///|
pub fn MenuSide::new() -> MenuSide {
  { side: None, }
}

///|
/// 菜单在触发框上方。
pub fn MenuSide::is_above(self : MenuSide) -> Bool {
  self.side == Some(Top)
}

///|
/// 忘掉记下的一侧。
pub fn MenuSide::reset(self : MenuSide) -> Unit {
  self.side = None
}

///|
/// 下拉面板入场的时长（毫秒）：shadcn/ui 的 `animate-in` 是 150 毫秒。
let dropdown_enter_duration : Double = 150.0

///|
/// 下拉面板入场时离开最终位置的距离：负数在上面，面板从触发框的边缘往下滑出
/// 最后 8 像素（shadcn/ui 的 `slide-in-from-top-2`）。
let dropdown_enter_offset : Float = -8.0

///|
/// 下拉面板外观：底色、文字色、圆角。阴影不在这里：入场动画里按进度加深。
fn dropdown_surface(element : @ui.Div) -> @ui.Div {
  let theme = Theme::global()
  element
  .bg(theme.colors.popover)
  .text_color(theme.colors.popover_foreground)
  .rounded(theme.radius)
}

///|
/// 把下拉面板放在触发框下面并播入场动画，下拉框、组合框共用：150 毫秒里面板
/// 淡入，同时从触发框边缘往下滑出最后 8 像素，缓动是先快后慢。
///
/// `surface` 必须是面板本身（带 `dropdown_surface` 外观的那个元素），不能是外面再包
/// 一层：阴影的形状取自设了阴影的元素。阴影也跟着入场：没有分层合成，半透明的
/// 面板盖不住自己的阴影，所以阴影按进度的立方加深，面板够不透明以后才露出来，
/// 最终和 `popover_shadow` 一致。
///
/// `id` 每次打开都要重新开始动画：动画状态按元素编号保存，面板关闭那一帧不画，
/// 状态随之丢掉，下次打开从头播。
pub fn dropdown_popup(
  id : String,
  surface : @ui.Div,
  match_width~ : Bool = true,
) -> @ui.Positioner {
  let animated = surface
    |> @ui.with_animation(
      @ui.Animation::new(dropdown_enter_duration).with_easing(
        @ui.ease_out_cubic,
      ),
      (surface, delta) => {
        let surface = surface
          .top(dropdown_enter_offset * (1.0 - delta))
          .opacity(delta)
        popover_shadow(surface, strength=delta * delta * delta)
      },
      id~,
    )
  let positioner = @ui.Positioner::side()
    .placement(Bottom)
    .align(Start)
    .offset(6.0)
    .margin(8.0)
  // 面板定了宽度就不再跟触发框一样宽
  if match_width {
    positioner.match_anchor_width() |> ignore
  }
  positioner.child(animated)
}

///|
/// 同 `dropdown_popup`，再记住第一次定位选的一侧，以后一直用它。
pub fn menu_popup(
  menu_side : MenuSide,
  id : String,
  surface : @ui.Div,
  match_width~ : Bool = true,
) -> @ui.Positioner {
  let popup = dropdown_popup(id, surface, match_width~)
  if menu_side.side is Some(placement) {
    popup.placement(placement) |> ignore
  }
  popup.on_position(position => {
    if menu_side.side is None {
      menu_side.side = position.placement
    }
  })
}

///|
/// 所有可搜索列表组件（下拉框、组合框）共用的状态。
///
/// 它只是实体里的一个普通值，没有自己的上下文，不能 `notify`、`emit`：调用方
/// 改完状态后自己通知。
pub struct SearchableListState[V] {
  focus_handle : @ui.FocusHandle
  list : @ui.Entity[ListState[SearchableListAdapter[V]]]
  /// 已确认的选中：位置和项
  mut selection : Array[(IndexPath, SearchableItem[V])]
  mut open : Bool
  mut size : Size
  mut cleanable : Bool
  mut placeholder : String?
  mut search_placeholder : String?
  mut highlight_matches : Bool
  /// 弹出菜单的宽度，没有就和触发框一样宽
  mut menu_width : Float?
  /// 弹出菜单的最大高度，默认 20 rem
  mut menu_max_h : Float
  menu_side : MenuSide
  mut disabled : Bool
  mut appearance : Bool
  mut empty : ((@ui.Window, @ui.App) -> @ui.AnyElement)?
  /// 下拉列表纵向到头时是否回弹；没设置时按平台默认（`List::scroll_bounce`）
  mut scroll_bounce : Bool?
}

///|
/// 创建共用状态，列表实体建在父上下文 `cx` 里。
///
/// `on_confirm`、`on_cancel`、`on_render_empty` 交给适配器：确认和取消时父状态
/// 要做什么，空状态画什么。`on_blur` 在焦点离开触发框、列表或搜索框时在父实体
/// 里调用：回调自己查 `has_focus`，焦点只是在它们之间移动时什么也不做；订阅随
/// 父实体一起释放。
pub fn[V, P] SearchableListState::new(
  delegate : SearchableListDelegate[V],
  selected_indices : Array[IndexPath],
  on_confirm : (
    IndexPath?,
    Bool,
    @ui.Window,
    @ui.Context[ListState[SearchableListAdapter[V]]],
  ) -> Unit,
  on_cancel : (
    IndexPath?,
    @ui.Window,
    @ui.Context[ListState[SearchableListAdapter[V]]],
  ) -> Unit,
  on_render_empty : (@ui.Window, @ui.App) -> @ui.AnyElement,
  on_blur : (P, @ui.Window, @ui.Context[P]) -> Unit,
  window : @ui.Window,
  cx : @ui.Context[P],
) -> SearchableListState[V] {
  let app = cx.app()
  let adapter = SearchableListAdapter::new(
    delegate, on_confirm, on_cancel, on_render_empty,
  )
  let list = cx.new_entity(list_cx => {
    let state = ListState::new(adapter, window, list_cx)
    state.set_reset_on_cancel(false)
    // 弹出的选项列表：读屏里是列表框和选项
    state.listbox = true
    state
  })
  let selection : Array[(IndexPath, SearchableItem[V])] = []
  for ix in selected_indices {
    if (delegate.item)(ix) is Some(item) {
      selection.push((ix, item))
    }
  }
  if selected_indices.get(0) is Some(cursor) {
    list.update(app, (state, list_cx) => {
      state.set_selected_index(Some(cursor), list_cx)
    })
  }
  // 先把快照同步好，第一帧的行就有对的对勾
  list.read(app).delegate().update_selection_snapshot(selection.copy())
  let focus_handle = cx.focus_handle()
  let list_state = list.read(app)
  cx.on_blur(list_state.focus, window, on_blur) |> ignore
  cx.on_blur(list_state.query_input.read(app).focus_handle(), window, on_blur)
  |> ignore
  cx.on_blur(focus_handle, window, on_blur) |> ignore
  {
    focus_handle,
    list,
    selection,
    open: false,
    size: Medium,
    cleanable: false,
    placeholder: None,
    search_placeholder: None,
    highlight_matches: false,
    menu_width: None,
    menu_max_h: rem(20.0),
    menu_side: MenuSide::new(),
    disabled: false,
    appearance: true,
    empty: None,
    scroll_bounce: None,
  }
}

///|
/// 已确认的选中：位置和项。
pub fn[V] SearchableListState::selection(
  self : SearchableListState[V],
) -> Array[(IndexPath, SearchableItem[V])] {
  self.selection
}

///|
/// 已确认的选中的值。
pub fn[V] SearchableListState::selected_values(
  self : SearchableListState[V],
) -> Array[V] {
  self.selection.map(entry => entry.1.value)
}

///|
pub fn[V] SearchableListState::is_open(self : SearchableListState[V]) -> Bool {
  self.open
}

///|
/// 触发框的焦点句柄。
pub fn[V] SearchableListState::focus_handle(
  self : SearchableListState[V],
) -> @ui.FocusHandle {
  self.focus_handle
}

///|
/// 触发框、列表或搜索框有焦点。
pub fn[V] SearchableListState::has_focus(
  self : SearchableListState[V],
  window : @ui.Window,
  app : @ui.App,
) -> Bool {
  self.focus_handle.is_focused(window) ||
  self.list.read(app).is_focused(window, app)
}

///|
/// 清掉搜索词，让按值查位置时查的是完整列表，不是筛选后的视图。
///
/// 委托的 `position` 回答的是列表当前显示的样子，点击、键盘光标要的就是它；
/// 从外面给一个确定的值就不是“视图里的位置”了：值对应的项可能被筛掉，那样用户
/// 上次输入的搜索词就决定了哪些值能被选中。数据在委托自己手里时搜索是同步的，
/// 调用后马上查就能看到完整数据；要远程取数据的委托在没取到之前回答不了，这里
/// 也没办法。
pub fn[V] SearchableListState::clear_query(
  self : SearchableListState[V],
  app : @ui.App,
) -> Unit {
  self.list.update(app, (list, cx) => {
    if !list.query(app).is_empty() {
      list.set_query("", cx)
    }
  })
}

///|
/// 加入一项到选中里；已经在里面则什么也不做。
pub fn[V] SearchableListState::add_by_item(
  self : SearchableListState[V],
  index : IndexPath,
  item : SearchableItem[V],
) -> Unit {
  if self.selection.any(entry => entry.0 == index) {
    return
  }
  self.selection.push((index, item))
}

///|
/// 按位置从选中里去掉，返回是否去掉了。
pub fn[V] SearchableListState::remove_by_index(
  self : SearchableListState[V],
  index : IndexPath,
) -> Bool {
  match self.selection.search_by(entry => entry.0 == index) {
    Some(pos) => {
      self.selection.remove(pos) |> ignore
      true
    }
    None => false
  }
}

///|
/// 按位置加一项到选中里（项从列表里查），返回是否加了。
pub fn[V] SearchableListState::add_selected_index(
  self : SearchableListState[V],
  index : IndexPath,
  app : @ui.App,
) -> Bool {
  if self.selection.any(entry => entry.0 == index) {
    return false
  }
  match (self.list.read(app).delegate().delegate.item)(index) {
    Some(item) => {
      self.add_by_item(index, item)
      true
    }
    None => false
  }
}

///|
pub fn[V] SearchableListState::remove_selected_index(
  self : SearchableListState[V],
  index : IndexPath,
) -> Bool {
  self.remove_by_index(index)
}

///|
/// 整个换掉选中，项从列表里查，查不到的位置丢掉。
pub fn[V] SearchableListState::set_selected_indices(
  self : SearchableListState[V],
  indices : Array[IndexPath],
  app : @ui.App,
) -> Unit {
  let delegate = self.list.read(app).delegate()
  let selection : Array[(IndexPath, SearchableItem[V])] = []
  for ix in indices {
    if (delegate.delegate.item)(ix) is Some(item) {
      selection.push((ix, item))
    }
  }
  self.selection = selection
}

///|
/// 把当前选中同步给适配器的快照，下一帧的行才能显示对的对勾。每次改了
/// `selection` 都要调用。
pub fn[V] SearchableListState::sync_snapshot(
  self : SearchableListState[V],
  app : @ui.App,
) -> Unit {
  self.list
  .read(app)
  .delegate()
  .update_selection_snapshot(self.selection.copy())
}
