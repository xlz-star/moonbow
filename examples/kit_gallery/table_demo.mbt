// 数据表格的展示：固定列、排序、拖动调宽和换位、行/列/单元格选择、条纹、
// 一万行的虚拟滚动、加载中和空状态、分组表头、右键菜单，以及可以自由组合的
// 基础表格 `Table`。状态都存在 `TableDemo` 里，事件回来时改状态再 `notify`。

///|
priv struct Person {
  id : Int32
  name : String
  dept : String
  role : String
  city : String
  salary : Int32
  status : String
  joined : String
  email : String
  score : Int32
  notes : String
}

///|
/// 造第 `i` 个人：按下标取模挑名字、部门，数据固定，截图和测试都可复现。
fn make_person(i : Int32) -> Person {
  let names = [
    "林晓", "陈思远", "王可心", "张一鸣", "刘书涵", "赵启明", "周雨桐",
    "吴承泽", "郑安然", "孙若曦",
  ]
  let depts = ["研发", "设计", "市场", "运营", "财务"]
  let roles = [
    "工程师", "设计师", "产品经理", "数据分析师", "客服主管",
    "销售代表",
  ]
  let cities = ["上海", "北京", "深圳", "杭州", "成都"]
  let statuses = ["在职", "休假", "试用期"]
  let month = i % 12 + 1
  let day = i % 27 + 1
  {
    id: 1001 + i,
    name: names[i % names.length()] + (if i >= 10 { "\{i / 10}" } else { "" }),
    dept: depts[i % depts.length()],
    role: roles[i * 7 % roles.length()],
    city: cities[i * 3 % cities.length()],
    salary: 8000 + i * 1337 % 9000,
    status: statuses[i * 5 % statuses.length()],
    joined: "202\{i % 5}-\{if month < 10 { "0" } else { "" }}\{month}-\{if day < 10 { "0" } else { "" }}\{day}",
    email: "user\{1001 + i}@example.com",
    score: 60 + i * 13 % 41,
    notes: "第 \{i + 1} 位成员的备注，会超出列宽被截断显示",
  }
}

///|
fn person_text(p : Person, key : String) -> String {
  match key {
    "id" => p.id.to_string()
    "name" => p.name
    "dept" => p.dept
    "role" => p.role
    "city" => p.city
    "salary" => "¥ \{p.salary}"
    "status" => p.status
    "joined" => p.joined
    "email" => p.email
    "score" => p.score.to_string()
    "notes" => p.notes
    _ => ""
  }
}

///|
/// 按列的键比较两个人：数字列按数值，其他按文字。
fn compare_person(a : Person, b : Person, key : String) -> Int32 {
  match key {
    "id" => a.id.compare(b.id)
    "salary" => a.salary.compare(b.salary)
    "score" => a.score.compare(b.score)
    _ => person_text(a, key).compare(person_text(b, key))
  }
}

///|
/// 表格的数据委托：一个人一行，列可以排序、换位，还有分组表头、右键菜单、
/// 加载中状态和双击调宽时量内容宽度。
priv struct PeopleDelegate {
  rows : Array[Person]
  columns : Array[@kit.Column]
  mut loading : Bool
  /// 开启时画分组表头
  grouped : Bool
  /// 这一帧到现在为止建了多少个单元格，和上一帧建的总数：虚拟滚动只会建
  /// 看得见的
  mut cells_built : Int32
  mut last_built : Int32
  /// 右键菜单里点过的命令
  log : Ref[String]
  /// 表格的尺寸：右键菜单里选，展示页读它画表格
  size : Ref[@kit.Size]
}

///|
fn people_columns(actions : Bool) -> Array[@kit.Column] {
  let columns = [
    @kit.Column::new("id", "ID").width(72.0).fixed_left().sortable(),
    @kit.Column::new("name", "姓名").width(120.0).fixed_left().sortable(),
    @kit.Column::new("dept", "部门").width(110.0).sortable(),
    @kit.Column::new("role", "职位").width(130.0),
    @kit.Column::new("city", "城市").width(100.0).sortable(),
    @kit.Column::new("salary", "月薪").width(110.0).sortable().text_right(),
    @kit.Column::new("status", "状态").width(110.0),
    @kit.Column::new("joined", "入职日期").width(130.0).sortable(),
    @kit.Column::new("email", "邮箱").width(230.0),
    @kit.Column::new("score", "评分").width(90.0).sortable().text_center(),
    @kit.Column::new("notes", "备注").width(220.0),
  ]
  if actions {
    columns.push(
      @kit.Column::new("actions", "操作")
      .width(96.0)
      .fixed_right()
      .resizable(false)
      .movable(false)
      .selectable(false)
      .text_center(),
    )
  }
  columns
}

///|
fn PeopleDelegate::new(
  count : Int32,
  actions~ : Bool = true,
  grouped~ : Bool = false,
) -> PeopleDelegate {
  {
    rows: Array::makei(count, make_person),
    columns: people_columns(actions),
    loading: false,
    grouped,
    cells_built: 0,
    last_built: 0,
    log: Ref(""),
    size: Ref(@kit.Size::Medium),
  }
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn columns_count(self, _) {
  self.columns.length()
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn rows_count(self, _) {
  self.rows.length()
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn column(self, col_ix, _) {
  self.columns[col_ix]
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn render_td(
  self,
  row_ix,
  col_ix,
  _window,
  _cx,
) {
  self.cells_built += 1
  let key = self.columns[col_ix].key
  let person = self.rows[row_ix]
  match key {
    "status" => {
      let color = match person.status {
        "在职" => @scene.rgb(0x22C55EU)
        "休假" => @scene.rgb(0xF59E0BU)
        _ => @scene.rgb(0x3B82F6U)
      }
      @kit.h_flex()
      .gap(6.0)
      .child(@ui.div().size(8.0).rounded(4.0).bg(color))
      .child(person.status)
      .into_any()
    }
    "actions" =>
      @ui.div()
      .text_color(@kit.Theme::global().colors.primary)
      .child("编辑")
      .into_any()
    _ => @ui.div().child(person_text(person, key)).into_any()
  }
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn perform_sort(
  self,
  col_ix,
  sort,
  _window,
  _cx,
) {
  let key = self.columns[col_ix].key
  // 列的排序状态记在表格里；这里只负责把行排好，回到默认时按 ID 排
  for i, column in self.columns {
    if i != col_ix && column.sort is Some(_) {
      column.sort = Some(Default)
    }
  }
  self.columns[col_ix].sort = Some(sort)
  match sort {
    Ascending => self.rows.sort_by((a, b) => compare_person(a, b, key))
    Descending => self.rows.sort_by((a, b) => compare_person(b, a, key))
    Default => self.rows.sort_by((a, b) => compare_person(a, b, "id"))
  }
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn move_column(
  self,
  col_ix,
  to_ix,
  _window,
  _cx,
) {
  let column = self.columns.remove(col_ix)
  self.columns.insert(to_ix, column)
}

///|
/// 双击手柄：取这一列最宽的文字估算宽度（每个字按 14 像素、字母数字 8 像素），
/// 可排序的列再加上排序图标的 16 像素。
impl @kit.TableDelegate for PeopleDelegate with fn fit_column(
  self,
  col_ix,
  _window,
  _cx,
) {
  let column = self.columns[col_ix]
  let width = (text : String) => {
    let mut total : Float = 0.0
    for c in text {
      total += if c.to_int() > 255 { 14.0 } else { 8.0 }
    }
    total
  }
  let mut widest = width(column.name)
  for person in self.rows {
    widest = widest.max(width(person_text(person, column.key)))
  }
  let icon : Float = if column.sort is Some(_) { 16.0 } else { 0.0 }
  Some(widest + icon)
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn render_header(
  self,
  _window,
  _cx,
) {
  // 表头在每次渲染表格时最先建：把上一次的数记下来，重新开始数；这次什么也没建
  // （比如加载中）时留着上一次的
  if self.cells_built > 0 {
    self.last_built = self.cells_built
  }
  self.cells_built = 0
  @ui.div().id("header")
}

///|
/// 可见的行变了：让展示页重画，上面的说明文字跟着变。
impl @kit.TableDelegate for PeopleDelegate with fn visible_rows_changed(
  _self,
  _range,
  _window,
  cx,
) {
  cx.notify()
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn loading(self, _) {
  self.loading
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn group_headers(self, _) {
  if self.grouped {
    Some([
      [
        @kit.ColumnGroup::new("基本信息", 2),
        @kit.ColumnGroup::new("岗位", 3),
        @kit.ColumnGroup::new("薪酬与考核", 3),
        @kit.ColumnGroup::new("其他", 3),
        @kit.ColumnGroup::new("", 1),
      ],
    ])
  } else {
    None
  }
}

///|
impl @kit.TableDelegate for PeopleDelegate with fn cell_text(
  self,
  row_ix,
  col_ix,
  _,
) {
  person_text(self.rows[row_ix], self.columns[col_ix].key)
}

///|
/// 行菜单（和 gpui-kit 的示例一样）：拿到空菜单，加上菜单项再交回。点菜单项把
/// 命令记到日志里，选尺寸就改表格的尺寸；改完通知表格，展示页跟着重画。
impl @kit.TableDelegate for PeopleDelegate with fn context_menu(
  self,
  row_ix,
  menu,
  _window,
  cx,
) {
  let person = self.rows[row_ix]
  let table = cx.entity()
  let log = self.log
  let size = self.size
  let say = (text : String) => {
    (_ : @ui.ClickEvent, _ : @ui.Window, app : @ui.App) => {
      log.val = text
      table.update(app, (_, cx) => cx.notify())
    }
  }
  let resize = (label : String, to : @kit.Size) => {
    @kit.PopupMenuItem::new("尺寸：\{label}")
    .checked(size.val == to)
    .on_click((_, _, app) => {
      size.val = to
      log.val = "表格尺寸改为\{label}"
      table.update(app, (_, cx) => cx.notify())
    })
  }
  menu
  .item(
    @kit.PopupMenuItem::new(
      "选中的行：第 \{row_ix + 1} 行（\{person.name}）",
    ).on_click(say("查看第 \{row_ix + 1} 行：\{person.name}")),
  )
  .item(
    @kit.PopupMenuItem::new("复制整行").on_click(
      say("复制整行：\{person.name}"),
    ),
  )
  .item(
    @kit.PopupMenuItem::new("写邮件").on_click(
      say("写邮件：\{person.email}"),
    ),
  )
  .separator()
  .item(resize("大", Large))
  .item(resize("中", Medium))
  .item(resize("小", Small))
  .item(resize("特小", XSmall))
  .separator()
  .item(
    @kit.PopupMenuItem::new("移除成员")
    .danger()
    .on_click(say("移除成员：\{person.name}")),
  )
}

///|
/// 一组演示表格和各自的状态。
pub struct TableDemo {
  priv main : @ui.Entity[@kit.TableState[PeopleDelegate]]
  priv cells : @ui.Entity[@kit.TableState[PeopleDelegate]]
  priv big : @ui.Entity[@kit.TableState[PeopleDelegate]]
  priv loading : @ui.Entity[@kit.TableState[PeopleDelegate]]
  priv empty : @ui.Entity[@kit.TableState[PeopleDelegate]]
  priv grouped : @ui.Entity[@kit.TableState[PeopleDelegate]]
  /// 基础表格每列至少 100 宽，窄屏放不下时横向滚动
  priv basic_scroll : @ui.ScrollHandle
  /// 最近一次表格事件的说明
  priv mut status : String
  priv mut cell_status : String
  priv mut stripe : Bool
}

///|
pub fn TableDemo::new(cx : @ui.Context[TableDemo]) -> TableDemo {
  let main = cx.new_entity(c => {
    @kit.TableState::new(PeopleDelegate::new(40), c).multi_sort(false)
  })
  let cells = cx.new_entity(c => {
    @kit.TableState::new(PeopleDelegate::new(30, actions=false), c).cell_selectable(
      true,
    )
  })
  let big = cx.new_entity(c => {
    @kit.TableState::new(PeopleDelegate::new(10000, actions=false), c).frozen_rows(
      1,
    )
  })
  let loading = cx.new_entity(c => {
    let delegate = PeopleDelegate::new(5, actions=false)
    // 一开始就是加载中，点“切换加载中”在骨架屏和数据之间切换
    delegate.loading = true
    @kit.TableState::new(delegate, c)
  })
  let empty = cx.new_entity(c => {
    @kit.TableState::new(PeopleDelegate::new(0, actions=false), c)
  })
  let grouped = cx.new_entity(c => {
    @kit.TableState::new(PeopleDelegate::new(8, grouped=true), c)
  })
  let demo : TableDemo = {
    main,
    cells,
    big,
    loading,
    empty,
    grouped,
    basic_scroll: @ui.ScrollHandle::new(),
    status: "点一行、点表头选列、拖表头换位、拖右边缘调宽、点排序图标排序",
    cell_status: "点单元格；方向键、Home、End、PageUp、PageDown 在单元格间移动",
    stripe: true,
  }
  cx.subscribe(main.read(cx.app()).events(), (this, event, cx) => {
    this.status = match event {
      SelectRow(ix) => "选中第 \{ix + 1} 行"
      DoubleClickedRow(ix) => "双击第 \{ix + 1} 行"
      SelectColumn(ix) => "选中第 \{ix + 1} 列"
      ColumnWidthsChanged(widths) =>
        "列宽变了：" + widths.map(w => w.to_int().to_string()).join(" ")
      MoveColumn(from, to) => "第 \{from + 1} 列移到第 \{to + 1} 列"
      RightClickedRow(Some(ix)) => "右键点了第 \{ix + 1} 行"
      ClearSelection => "选择已清除"
      _ => this.status
    }
    cx.notify()
  })
  |> ignore
  cx.subscribe(cells.read(cx.app()).events(), (this, event, cx) => {
    this.cell_status = match event {
      SelectCell(r, c) => "选中单元格（\{r + 1}, \{c + 1}）"
      DoubleClickedCell(r, c) => "双击单元格（\{r + 1}, \{c + 1}）"
      SelectRow(ix) => "选中第 \{ix + 1} 行"
      RightClickedCell(r, c) => "右键点了单元格（\{r + 1}, \{c + 1}）"
      ClearSelection => "选择已清除"
      _ => this.cell_status
    }
    cx.notify()
  })
  |> ignore
  cx.observe(big, (_, _, cx) => cx.notify()) |> ignore
  // 右键菜单里选了尺寸、点了命令：主表格通知，展示页跟着重画
  cx.observe(main, (_, _, cx) => cx.notify()) |> ignore
  demo
}

///|
/// 一节：标题、说明和表格（固定高度的容器里）。
fn table_section(
  title : String,
  note : String,
  height : Float,
  table : @ui.AnyElement,
) -> @ui.Div {
  let theme = @kit.Theme::global()
  @kit.v_flex()
  .gap(6.0)
  .child(
    @ui.div()
    .text_size(@kit.rem(0.875))
    .font_weight(600)
    .text_color(theme.colors.foreground)
    .child(title),
  )
  .child(
    @ui.div()
    .text_size(@kit.rem(0.75))
    .text_color(theme.colors.muted_foreground)
    .child(note),
  )
  .child(@ui.div().w_full().h(height).child(table))
}

///|
pub impl @ui.Render for TableDemo with fn render(self, _window, cx) {
  let theme = @kit.Theme::global()
  let app = cx.app()
  let big_state = self.big.read(app)
  let built = big_state.delegate().last_built
  let (rows_start, rows_end) = big_state.visible_range().rows()
  let menu_log = self.main.read(app).delegate().log.val
  let main_size = self.main.read(app).delegate().size.val
  let basic = @kit.Table::new()
    .id("basic-table")
    .small()
    .accessibility_label("最近的发票")
    .child(
      @kit.TableHeader::new().child(
        @kit.TableRow::new()
        .child(@kit.TableHead::new().child("发票"))
        .child(@kit.TableHead::new().child("状态"))
        .child(@kit.TableHead::new().child("方式"))
        .child(@kit.TableHead::new().text_right().child("金额")),
      ),
    )
    .child(
      @kit.TableBody::new()
      .child(
        @kit.TableRow::new()
        .id("inv-1")
        .hover(r => r.bg(theme.tokens.table_hover))
        .child(@kit.TableCell::new().child("INV-001"))
        .child(@kit.TableCell::new().child("已支付"))
        .child(@kit.TableCell::new().child("信用卡"))
        .child(@kit.TableCell::new().text_right().child("¥ 250.00")),
      )
      .child(
        @kit.TableRow::new()
        .id("inv-2")
        .hover(r => r.bg(theme.tokens.table_hover))
        .child(@kit.TableCell::new().child("INV-002"))
        .child(@kit.TableCell::new().child("待支付"))
        .child(@kit.TableCell::new().child("银行转账"))
        .child(@kit.TableCell::new().text_right().child("¥ 150.00")),
      ),
    )
    .child(
      @kit.TableFooter::new().child(
        @kit.TableRow::new()
        .child(@kit.TableCell::new().col_span(3).child("合计"))
        .child(@kit.TableCell::new().text_right().child("¥ 400.00")),
      ),
    )
    .child(@kit.TableCaption::new().child("最近的发票。"))
  @kit.v_flex()
  .w_full()
  .gap(20.0)
  .text_color(theme.colors.foreground)
  .child(
    table_section(
      "数据表格：固定列、排序、调宽、换位",
      self.status +
      (if menu_log == "" { "" } else { "　｜　菜单：" + menu_log }),
      312.0,
      @kit.DataTable::new(self.main)
      .with_size(main_size)
      .stripe(self.stripe)
      .into_any(),
    ),
  )
  .child(
    @kit.h_flex()
    .gap(8.0)
    .child(
      @kit.Button::new("table-stripe")
      .label(if self.stripe { "关闭条纹" } else { "开启条纹" })
      .small()
      .outline()
      .on_click(
        cx.handler((this, _, cx) => {
          this.stripe = !this.stripe
          cx.notify()
        }),
      ),
    )
    .child(
      @kit.Button::new("table-loading")
      .label("切换加载中")
      .small()
      .outline()
      .on_click(
        cx.handler((this, _, cx) => {
          this.loading.update(cx.app(), (table, c) => {
            table.delegate().loading = !table.delegate().loading
            c.notify()
          })
        }),
      ),
    ),
  )
  .child(
    table_section(
      "单元格选择、小尺寸",
      self.cell_status,
      236.0,
      @kit.DataTable::new(self.cells).small().stripe(true).into_any(),
    ),
  )
  .child(
    table_section(
      "虚拟滚动：一万行，冻结首行，滚动条一直显示",
      "可见行 \{rows_start + 1}–\{rows_end}，上一帧只构建了 \{built} 个单元格",
      236.0,
      @kit.DataTable::new(self.big).scrollbar_mode(Always).xsmall().into_any(),
    ),
  )
  .child(
    flow()
    .child(
      flow_block(@ui.div(), 340.0).child(
        table_section(
          "加载中",
          "委托的 loading 返回真时显示骨架屏",
          180.0,
          @kit.DataTable::new(self.loading).into_any(),
        ),
      ),
    )
    .child(
      flow_block(@ui.div(), 340.0).child(
        table_section(
          "没有数据",
          "行数为 0 时显示空状态",
          180.0,
          @kit.DataTable::new(self.empty).into_any(),
        ),
      ),
    ),
  )
  .child(
    table_section(
      "分组表头、大尺寸",
      "分组行在列名上面，横向滚动时跟着列走",
      212.0,
      @kit.DataTable::new(self.grouped).large().into_any(),
    ),
  )
  .child(
    table_section(
      "基础表格：自由组合的表头、表体、表尾和标题",
      "没有虚拟滚动和列管理，适合少量数据",
      190.0,
      @ui.div()
      .overflow_x_scroll(self.basic_scroll)
      .child(@ui.div().min_w(400.0).child(basic))
      .into_any(),
    ),
  )
  .into_any()
}
