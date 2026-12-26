// 左侧栏的界面：头部（标题、加项目和新线程、线程 / 文件切换、分组方式）、线程列表
// （置顶、按项目或按状态、已归档）、线程行的右键菜单和“⋯”按钮、删除确认、提示。
// 线程的管理逻辑在 `threads.mbt`。

///|
/// 侧栏显示线程列表，还是当前线程工作目录的文件树。
#derive(Eq)
priv enum SidebarTab {
  Threads
  Files
}

///|
/// 线程行上打开的菜单：对哪个线程，开在哪个位置（窗口坐标）。
priv struct ThreadMenu {
  thread : Thread
  position : @ui.Point
}

///|
priv enum MenuAction {
  DoRename
  DoPin
  DoArchive
  DoReveal
  DoCopyPath
  DoDelete
}

///|
/// 左侧栏：标题、加项目和新线程按钮，线程 / 文件页签，下面是当前页。
fn Workspace::sidebar(self : Workspace, cx : @ui.Context[Workspace]) -> @ui.Div {
  let tab = (id : String, label : String, value : SidebarTab) => {
    segment(
      id,
      label,
      self.sidebar_tab == value,
      cx.listener((this, _, _, cx) => {
        this.sidebar_tab = value
        if value is Files {
          this.file_tree(cx) |> ignore
        }
        cx.notify()
      }),
    )
  }
  let mode = (
    id : String,
    icon : @icons.IconName,
    label : String,
    value : GroupMode,
  ) => {
    let button = icon_button(id, icon, label)
      .size(24.0)
      .on_click(
        cx.listener((this, _, _, cx) => {
          this.group_mode = value
          this.save(cx)
          cx.notify()
        }),
      )
    if self.group_mode == value {
      button.bg(surface_hover).text_color(text_primary)
    } else {
      button
    }
  }
  let tabs = @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(2.0)
    .h(32.0)
    .px(10.0)
    .child(tab("sidebar-tab-threads", "线程", Threads))
    .child(tab("sidebar-tab-files", "文件", Files))
    .child(@ui.div().flex_1())
  if self.sidebar_tab is Threads {
    tabs
    .child(mode("group-project", FolderTree, "按项目分组", ByProject))
    .child(mode("group-status", ListTree, "按状态分组", ByStatus))
    |> ignore
  }
  let body = match self.sidebar_tab {
    Threads => self.thread_list(cx)
    Files => self.file_page(cx)
  }
  @ui.div()
  .flex_none()
  .w(self.sidebar_width)
  .h_full()
  .flex_col()
  .bg(panel_bg)
  .child(
    @ui.div()
    .flex_none()
    .flex_row()
    .items_center()
    .gap(2.0)
    .h(48.0)
    .pl(16.0)
    .pr(10.0)
    .child(@ui.div().flex_1().font_weight(600).child("Agent Chat"))
    .child(
      icon_button("add-project", FolderPlus, "添加项目").on_click(
        cx.listener((_, _, window, cx) => pick_project(window, cx)),
      ),
    )
    .child(
      // 在当前线程的项目里开新线程
      icon_button("new-thread", Plus, "新线程").on_click(
        cx.listener((this, _, _, cx) => {
          this.open_thread(this.threads[this.active].project, false, cx)
        }),
      ),
    ),
  )
  .child(tabs)
  .child(body)
}

///|
/// 线程列表：置顶组在最上面，中间按项目或者按状态分组，已归档的在最下面。
fn Workspace::thread_list(
  self : Workspace,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let app = cx.app()
  let now = wall_clock()
  let list = @ui.div()
    .flex_1()
    .min_h(0.0)
    .flex_col()
    .gap(2.0)
    .px(8.0)
    .pb(8.0)
    .overflow_y_scroll(self.thread_scroll)
  let mut first = true
  for section in self.sections(app) {
    let rows = (two_line : Bool) => {
      for i in section.threads {
        list.child(self.thread_row(i, self.threads[i], two_line, now, cx))
        |> ignore
      }
    }
    match section.kind {
      Pinned => {
        list.child(
          section_header(
            "section-pinned",
            first,
            Pin,
            "置顶",
            section.threads.length(),
            None,
            cx,
          ),
        )
        |> ignore
        rows(true)
      }
      Project(p) => {
        let project = self.projects[p]
        list.child(self.project_row(p, project, first, cx)) |> ignore
        if !project.collapsed {
          rows(false)
        }
      }
      Status(group) => {
        list.child(
          section_header(
            "section-\{group.index()}",
            first,
            group.icon(),
            group.label(),
            section.threads.length(),
            None,
            cx,
          ),
        )
        |> ignore
        rows(true)
      }
      Archived => {
        list.child(
          section_header(
            "section-archived",
            first,
            Archive,
            "已归档",
            section.threads.length(),
            Some(self.archive_open),
            cx,
          ),
        )
        |> ignore
        if self.archive_open {
          rows(true)
        }
      }
    }
    first = false
  }
  list
}

///|
/// 分组的标题行：图标、名字和线程数。`open` 有值时是可以折叠的（已归档），值是当前
/// 是否展开。
fn section_header(
  id : String,
  first : Bool,
  icon : @icons.IconName,
  label : String,
  count : Int32,
  open : Bool?,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let header = @ui.div()
    .id(id)
    .flex_none()
    .flex_row()
    .items_center()
    .gap(6.0)
    .h(30.0)
    .pl(6.0)
    .pr(4.0)
    .mt(if first { 0.0 } else { 8.0 })
    .rounded(6.0)
    .text_size(12.0)
    .text_color(text_subtle)
  if open is Some(open) {
    header
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.archive_open = !this.archive_open
        this.save(cx)
        cx.notify()
      }),
    )
    .child(glyph(if open { ChevronDown } else { ChevronRight }).size(13.0))
    |> ignore
  }
  header
  .child(glyph(icon).size(14.0))
  .child(
    @ui.div()
    .flex_1()
    .min_w(0.0)
    .truncate()
    .font_weight(600)
    .child(if open is Some(_) { "\{label}（\{count}）" } else { label }),
  )
}

///|
/// 侧栏里的一个线程：状态图标、标题、右边是最后活动的相对时间（悬停时换成“⋯”
/// 按钮）；有未读时标题加粗并有一个小圆点。`two_line` 时标题下面多一行项目名和
/// 状态（不按项目分组的组里用）。双击标题或者右键、点“⋯”可以重命名、置顶、归档、
/// 删除等。
fn Workspace::thread_row(
  self : Workspace,
  index : Int32,
  thread : Thread,
  two_line : Bool,
  now : Double,
  cx : @ui.Context[Workspace],
) -> @ui.Div {
  let app = cx.app()
  let chat = thread.chat.read(app)
  let (icon, color, label) = chat.thread_state()
  let (icon, color) = if thread.archived {
    (@icons.IconName::Archive, text_subtle)
  } else {
    (icon, color)
  }
  let active = index == self.active
  let menu_open = self.menu is Some({ thread: target, .. }) &&
    physical_equal(target, thread)
  let hovered = menu_open ||
    (self.hovered is Some(h) && physical_equal(h, thread))
  let renaming = self.renaming is Some({ thread: target, in_top_bar: false, }) &&
    physical_equal(target, thread)
  let row = @ui.div()
    .id("thread-\{index}")
    .flex_none()
    .flex_row()
    .items_center()
    .gap(8.0)
    .h(if two_line { 44.0 } else { 32.0 })
    .pl(if two_line { 12.0 } else { 22.0 })
    .pr(6.0)
    .rounded(6.0)
    .on_mouse_move(
      cx.listener((this, _, _, cx) => {
        this.hover_hit = true
        if !(this.hovered is Some(h) && physical_equal(h, thread)) {
          this.hovered = Some(thread)
          cx.notify()
        }
      }),
    )
  if active {
    row.bg(surface_hover) |> ignore
  }
  if !renaming {
    row
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .on_click(
      cx.listener((this, _, window, cx) => {
        this.select(index, window, cx)
        if window.click_count() >= 2 {
          this.begin_rename(thread, false, cx)
        }
      }),
    )
    .on_mouse_down(
      Right,
      cx.listener((this, event, window, cx) => {
        this.open_menu(thread, event.position, cx)
        window.stop_propagation()
      }),
    )
    |> ignore
  }
  let title_color = if active || thread.unread {
    text_primary
  } else {
    text_muted
  }
  let title = if renaming {
    @ui.div()
    .flex_1()
    .min_w(0.0)
    .on_mouse_down_out(cx.listener((this, _, _, cx) => this.commit_rename(cx)))
    .child(self.rename_input)
  } else {
    let title = @ui.div()
      .min_w(0.0)
      .truncate()
      .text_color(title_color)
      .child(thread.display_title(app))
    if thread.unread {
      title.font_weight(600) |> ignore
    }
    let column = @ui.div().flex_1().min_w(0.0).flex_col().child(title)
    if two_line {
      let detail = [basename(self.projects[thread.project].path)]
      if !label.is_empty() && !thread.archived {
        detail.push(label)
      }
      column.child(
        @ui.div()
        .min_w(0.0)
        .truncate()
        .text_size(11.0)
        .text_color(text_subtle)
        .child(detail.join(" · ")),
      )
      |> ignore
    }
    column
  }
  let state_icon = @icons.icon(icon).size(14.0).text_color(color)
  row
  .child(
    if thread.archived {
      state_icon.alt("已归档")
    } else if label.is_empty() || two_line {
      state_icon.decorative()
    } else {
      state_icon.alt(label)
    },
  )
  .child(title)
  |> ignore
  if self.multi_agent() {
    row.child(agent_label(chat.agent_spec.name)) |> ignore
  }
  if chat.branch() is Some(_) {
    row.child(glyph(GitBranch).size(12.0).text_color(text_subtle)) |> ignore
  }
  if thread.unread {
    row.child(@ui.div().flex_none().size(7.0).rounded(3.5).bg(accent)) |> ignore
  }
  if !renaming {
    if hovered {
      row.child(
        icon_button(
          "thread-more-\{index}",
          Ellipsis,
          "\{thread.display_title(app)} 的更多操作",
        )
        .size(22.0)
        .on_click(
          cx.listener((this, event, window, cx) => {
            this.open_menu(thread, event.position, cx)
            window.stop_propagation()
          }),
        ),
      )
      |> ignore
    } else {
      let time = relative_time(now, thread.last_active, tz=self.tz_offset)
      if !time.is_empty() {
        row.child(
          @ui.div()
          .flex_none()
          .text_size(11.0)
          .text_color(text_subtle)
          .child(time),
        )
        |> ignore
      }
    }
  }
  row
}

// ---- 右键菜单 ----

///|
fn Workspace::open_menu(
  self : Workspace,
  thread : Thread,
  position : @ui.Point,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.thread_menu = None
  self.menu = Some({ thread, position, })
  cx.notify()
}

///|
fn Workspace::menu_do(
  self : Workspace,
  thread : Thread,
  action : MenuAction,
  cx : @ui.Context[Workspace],
) -> Unit {
  self.menu = None
  match action {
    DoRename => self.begin_rename(thread, false, cx)
    DoPin => self.toggle_pin(thread, cx)
    DoArchive => self.set_archived(thread, !thread.archived, cx)
    DoReveal => {
      let cwd = thread.chat.read(cx.app()).cwd
      @process.open(cwd)
      cx.notify()
    }
    DoCopyPath => {
      cx.app().write_clipboard(thread.chat.read(cx.app()).cwd)
      self.show_toast("已复制路径", cx)
    }
    DoDelete => {
      let shared = self.worktree_users_after_delete(thread, cx.app())
      self.confirm = Some({ thread, remove_worktree: false, shared, })
      cx.notify()
    }
  }
}

///|
let menu_width : Float = 200.0

///|
let menu_item_height : Float = 30.0

///|
/// 线程的右键菜单：重命名、置顶 / 取消置顶、归档 / 取消归档、在访达中显示、复制
/// 路径、删除。贴着点击的位置，靠近窗口边缘时往里挪。
fn menu_overlay(
  menu : ThreadMenu,
  window : @ui.Window,
  cx : @ui.Context[Workspace],
) -> @ui.Deferred {
  let thread = menu.thread
  let item = (
    id : String,
    icon : @icons.IconName,
    label : String,
    action : MenuAction,
  ) => {
    let danger_item = action is DoDelete
    @ui.div()
    .id(id)
    .flex_row()
    .items_center()
    .gap(10.0)
    .h(menu_item_height)
    .px(10.0)
    .rounded(6.0)
    .cursor_pointer()
    .hover(s => s.bg(surface_hover))
    .text_color(if danger_item { danger } else { text_primary })
    .on_click(
      cx.listener((this, _, window, cx) => {
        this.menu_do(thread, action, cx)
        window.stop_propagation()
      }),
    )
    .child(
      glyph(icon)
      .size(14.0)
      .text_color(if danger_item { danger } else { text_muted }),
    )
    .child(label)
  }
  let card = menu_card()
    .w(menu_width)
    .occlude()
    .on_mouse_down_out(
      cx.listener((this, _, window, cx) => {
        this.menu = None
        cx.notify()
        window.stop_propagation()
      }),
    )
    .child(item("menu-rename", Pencil, "重命名", DoRename))
  // 归档的线程不在主列表里，置顶没有意义
  if !thread.archived {
    card.child(
      item(
        "menu-pin",
        if thread.pinned {
          PinOff
        } else {
          Pin
        },
        if thread.pinned {
          "取消置顶"
        } else {
          "置顶"
        },
        DoPin,
      ),
    )
    |> ignore
  }
  card
  .child(
    item(
      "menu-archive",
      Archive,
      if thread.archived {
        "取消归档"
      } else {
        "归档"
      },
      DoArchive,
    ),
  )
  .child(item("menu-reveal", FolderOpen, "在访达中显示", DoReveal))
  .child(item("menu-copy-path", Copy, "复制路径", DoCopyPath))
  .child(item("menu-delete", Trash, "删除", DoDelete))
  |> ignore
  let viewport = window.content_mask().bounds
  let count : Float = if thread.archived { 5.0 } else { 6.0 }
  let height = menu_item_height * count + 10.0
  let x = menu.position.x.min(viewport.width - menu_width - 8.0).max(8.0)
  let y = menu.position.y.min(viewport.height - height - 8.0).max(8.0)
  @ui.deferred(@ui.div().absolute().left(x).top(y).child(card))
}

// ---- 删除确认 ----

///|
/// 删除线程前的确认：说明会发生什么；开在 worktree 里的线程可以勾选同时删除
/// worktree 和分支（写明目录和分支）。
fn confirm_overlay(
  confirm : DeleteConfirm,
  cx : @ui.Context[Workspace],
) -> @ui.Deferred {
  let app = cx.app()
  let thread = confirm.thread
  let chat = thread.chat.read(app)
  let card = menu_card()
    .w(440.0)
    .p(18.0)
    .gap(12.0)
    .occlude()
    .child(
      @ui.div()
      .flex_row()
      .items_center()
      .gap(8.0)
      .text_size(15.0)
      .font_weight(600)
      .child(glyph(Trash).size(16.0).text_color(danger))
      .child("删除线程？"),
    )
    .child(
      @ui.div()
      .flex_col()
      .gap(6.0)
      .child(
        @ui.div().truncate().font_weight(600).child(thread.display_title(app)),
      )
      .child(
        @ui.div()
        .text_size(13.0)
        .line_height(20.0)
        .text_color(text_muted)
        .child(
          "会结束它的 agent，并从列表里移除，聊天记录不会保留。",
        ),
      ),
    )
  if chat.repo is Repo({ root, worktree: Some(worktree), .. }) &&
    confirm.shared == 0 {
    let checked = confirm.remove_worktree
    let detail = (label : String, value : String) => {
      @ui.div()
      .flex_row()
      .gap(8.0)
      .text_size(12.0)
      .line_height(18.0)
      .child(@ui.div().flex_none().w(28.0).text_color(text_subtle).child(label))
      .child(@ui.div().flex_1().min_w(0.0).text_color(text_muted).child(value))
    }
    card.child(
      @ui.div()
      .id("confirm-worktree")
      .a11y_checked(checked)
      .flex_row()
      .items_start()
      .gap(10.0)
      .p(10.0)
      .rounded(8.0)
      .bg(panel_bg)
      .border(1.0)
      .border_color(if checked { danger.opacity(0.6) } else { border })
      .cursor_pointer()
      .on_click(
        cx.listener((this, _, _, cx) => {
          if this.confirm is Some(confirm) {
            confirm.remove_worktree = !confirm.remove_worktree
            cx.notify()
          }
        }),
      )
      .child(
        @ui.div()
        .flex_none()
        .flex_row()
        .items_center()
        .justify_center()
        .size(16.0)
        .mt(1.0)
        .rounded(4.0)
        .border(1.0)
        .border_color(if checked { danger } else { border_strong })
        .bg(if checked { danger } else { surface })
        .text_color(on_accent)
        .child(
          if checked {
            glyph(Check).size(12.0).into_any()
          } else {
            @ui.div().into_any()
          },
        ),
      )
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .flex_col()
        .gap(4.0)
        .child(@ui.div().child("同时删除 worktree 和分支"))
        .child(detail("目录", root))
        .child(detail("分支", worktree.branch)),
      ),
    )
    |> ignore
  } else if chat.repo is Repo({ worktree: Some(worktree), .. }) {
    // 分叉出来的线程和原线程共用一个 worktree：还有线程在用就不能删
    card.child(
      @ui.div()
      .flex_row()
      .items_start()
      .gap(8.0)
      .p(10.0)
      .rounded(8.0)
      .bg(panel_bg)
      .border(1.0)
      .border_color(border)
      .text_size(12.0)
      .line_height(18.0)
      .text_color(text_muted)
      .child(glyph(GitFork).size(14.0).text_color(text_subtle))
      .child(
        @ui.div()
        .flex_1()
        .min_w(0.0)
        .child(
          "worktree 和分支 \{worktree.branch} 还有 \{confirm.shared} 个线程在用（分叉出来的线程和原线程共用），这次不会删除。",
        ),
      ),
    )
    |> ignore
  }
  card.child(
    @ui.div()
    .flex_row()
    .justify_end()
    .gap(8.0)
    .child(
      @ui.div()
      .id("confirm-cancel")
      .px(14.0)
      .h(30.0)
      .flex_row()
      .items_center()
      .rounded(8.0)
      .bg(surface_hover)
      .border(1.0)
      .border_color(border_strong)
      .cursor_pointer()
      .hover(s => s.bg(border_strong))
      .on_click(
        cx.listener((this, _, _, cx) => {
          this.confirm = None
          cx.notify()
        }),
      )
      .child("取消"),
    )
    .child(
      @ui.div()
      .id("confirm-delete")
      .px(14.0)
      .h(30.0)
      .flex_row()
      .items_center()
      .rounded(8.0)
      .bg(danger)
      .text_color(on_accent)
      .font_weight(600)
      .cursor_pointer()
      .hover(s => s.bg(danger_hover))
      .on_click(
        cx.listener((this, _, _, cx) => {
          if this.confirm is Some(confirm) {
            this.delete_thread(confirm.thread, confirm.remove_worktree, cx)
          }
        }),
      )
      .child("删除"),
    ),
  )
  |> ignore
  @ui.deferred(
    @ui.div()
    .id("confirm-backdrop")
    .a11y_ignore_click()
    .absolute()
    .top(0.0)
    .left(0.0)
    .size_full()
    .occlude()
    .bg(@scene.rgba(0x00000066U))
    .on_click(
      cx.listener((this, _, _, cx) => {
        this.confirm = None
        cx.notify()
      }),
    )
    .flex_col()
    .items_center()
    .pt(160.0)
    .child(card),
  )
}

///|
/// 窗口左下角的提示。
fn toast_overlay(message : String) -> @ui.Deferred {
  @ui.deferred(
    @ui.div()
    .absolute()
    .left(16.0)
    .bottom(16.0)
    .child(
      menu_card()
      .px(14.0)
      .py(10.0)
      .max_w(420.0)
      .text_size(13.0)
      .line_height(18.0)
      .child(message),
    ),
  )
}
