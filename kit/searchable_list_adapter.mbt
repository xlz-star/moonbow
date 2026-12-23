// 把 `SearchableListDelegate` 接到 `ListDelegate` 上，移植自 gpui-kit 的
// `searchable_list/adapter.rs`（Apache-2.0）。
//
// 下拉框、组合框这类父状态创建适配器，给它确认、取消、空状态的处理；所有状态
// 的修改都留在父状态里，适配器只管每一行怎么画。

///|
/// 把 `SearchableListDelegate` 接到 `ListDelegate`。
pub struct SearchableListAdapter[V] {
  mut delegate : SearchableListDelegate[V]
  /// 键盘光标所在的行，`ListDelegate::set_selected_index` 更新它
  mut selected_index : IndexPath?
  /// 父状态已确认的选中，每次选中变化后由父状态同步。`render_item` 直接读它，
  /// 不去碰父实体（渲染列表时父实体可能正被更新）
  mut selection_snapshot : Array[(IndexPath, SearchableItem[V])]
  /// 最近一次的搜索词，开了 `highlight_matches` 时传给行
  mut query : String
  /// 行用 `render_highlighted_content` 画，匹配的部分高亮
  mut highlight_matches : Bool
  /// 用户确认某一项（点击或回车）
  on_confirm : (
    IndexPath?,
    Bool,
    @ui.Window,
    @ui.Context[ListState[SearchableListAdapter[V]]],
  ) -> Unit
  /// 用户取消（Esc）或焦点离开了下拉
  on_cancel : (
    IndexPath?,
    @ui.Window,
    @ui.Context[ListState[SearchableListAdapter[V]]],
  ) -> Unit
  /// 空状态占位
  on_render_empty : (@ui.Window, @ui.App) -> @ui.AnyElement
  mut size : Size
  /// 换掉右边的对勾图标，默认 `Check`
  mut check_icon : @icons.IconName?
}

///|
pub fn[V] SearchableListAdapter::new(
  delegate : SearchableListDelegate[V],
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
) -> SearchableListAdapter[V] {
  {
    delegate,
    selected_index: None,
    selection_snapshot: [],
    query: "",
    highlight_matches: false,
    on_confirm,
    on_cancel,
    on_render_empty,
    size: Medium,
    check_icon: None,
  }
}

///|
/// 换掉选中快照。选中每变一次都要调用，下一帧的行才能显示对的对勾。
pub fn[V] SearchableListAdapter::update_selection_snapshot(
  self : SearchableListAdapter[V],
  snapshot : Array[(IndexPath, SearchableItem[V])],
) -> Unit {
  self.selection_snapshot = snapshot
}

///|
/// 当前的选中快照。
pub fn[V] SearchableListAdapter::selection_snapshot(
  self : SearchableListAdapter[V],
) -> Array[(IndexPath, SearchableItem[V])] {
  self.selection_snapshot
}

///|
/// 换掉行右边默认的对勾图标。
pub fn[V] SearchableListAdapter::set_check_icon(
  self : SearchableListAdapter[V],
  icon : @icons.IconName?,
) -> Unit {
  self.check_icon = icon
}

///|
/// 键盘光标所在的行。
pub fn[V] SearchableListAdapter::cursor(
  self : SearchableListAdapter[V],
) -> IndexPath? {
  self.selected_index
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn sections_count(
  self,
  app,
) {
  (self.delegate.sections_count)(app)
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn items_count(
  self,
  section,
  _,
) {
  (self.delegate.items_count)(section)
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn render_section_header(
  self,
  section,
  window,
  cx,
) {
  match (self.delegate.render_section_header)(section, window, cx.app()) {
    Some(el) => Some(el)
    None =>
      match (self.delegate.section)(section) {
        Some(title) => {
          let theme = Theme::global()
          Some(
            @ui.div()
            .py(self.size.list_py())
            .px(searchable_row_px(self.size))
            .text_size(rem(0.875))
            .text_color(theme.colors.muted_foreground)
            .child(title)
            .into_any(),
          )
        }
        None => None
      }
  }
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn render_item(
  self,
  ix,
  window,
  cx,
) {
  guard (self.delegate.item)(ix) is Some(item) else { return None }
  let app = cx.app()
  // 对勾读快照，不读外部实体
  let checked = (self.delegate.is_item_checked)(
    ix,
    item,
    self.selection_snapshot,
    app,
  )
  let disabled = !(self.delegate.is_item_enabled)(ix, item, app)
  if (self.delegate.render_item)(ix, item, checked, window, app) is Some(el) {
    return Some(
      ListRow::new(
        SearchableListItemElement::new(ix.row)
        .disabled(disabled)
        .with_size(self.size)
        .child(el),
      ),
    )
  }
  let content = @ui.div().min_w(0.0).truncate()
  if self.highlight_matches {
    content.child(
      item.render_highlighted_content(self.query.trim().to_owned(), window, app),
    )
    |> ignore
  } else {
    content.child(item.render_content(window, app)) |> ignore
  }
  let row = SearchableListItemElement::new(ix.row)
    .checked(checked)
    .disabled(disabled)
    .with_size(self.size)
    .child(content)
  if self.check_icon is Some(icon) {
    row.check_icon(icon) |> ignore
  }
  Some(ListRow::new(row))
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn cancel(
  self,
  window,
  cx,
) {
  (self.on_cancel)(self.selected_index, window, cx)
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn confirm(
  self,
  secondary,
  window,
  cx,
) {
  guard self.selected_index is Some(ix) else { return }
  guard (self.delegate.item)(ix) is Some(item) else { return }
  guard (self.delegate.is_item_enabled)(ix, item, cx.app()) else { return }
  (self.on_confirm)(self.selected_index, secondary, window, cx)
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn perform_search(
  self,
  query,
  window,
  cx,
) {
  self.query = query
  (self.delegate.perform_search)(query, window, cx.app())
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn set_selected_index(
  self,
  ix,
  _,
  _,
) {
  self.selected_index = ix
}

///|
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn render_empty(
  self,
  window,
  cx,
) {
  (self.on_render_empty)(window, cx.app())
}

///|
/// 读屏：对勾那一项是“已选中的值”，不可用的项禁用。
pub impl[V] ListDelegate for SearchableListAdapter[V] with fn row_semantics(
  self,
  ix,
  app,
) {
  guard (self.delegate.item)(ix) is Some(item) else {
    return { checked: None, disabled: false, }
  }
  {
    checked: Some(
      (self.delegate.is_item_checked)(ix, item, self.selection_snapshot, app),
    ),
    disabled: !(self.delegate.is_item_enabled)(ix, item, app),
  }
}
