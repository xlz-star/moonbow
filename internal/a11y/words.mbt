// 读屏状态词：平台没有对应原生属性的状态，宿主把这些词拼进说明里读出来。语言按窗口当前
// 语言（默认跟随系统），内置 en、zh、zh-Hant，其余用英语。排序方向和 kit 写进表头说明的
// 文字一致，好让宿主认出重复。

///|
/// 一种语言的读屏词。`{0}`、`{1}` 是数字占位。
pub(all) struct Words {
  current : String
  current_page : String
  current_step : String
  current_location : String
  current_date : String
  current_time : String
  checked : String
  unchecked : String
  mixed : String
  on : String
  off : String
  expanded : String
  collapsed : String
  level : String
  position : String
  sorted_ascending : String
  sorted_descending : String
  sorted : String
  popup_menu : String
  popup_listbox : String
  popup_tree : String
  popup_grid : String
  popup_dialog : String
  multiselectable : String
  read_only : String
  required : String
  invalid : String
  busy : String
  /// 自定义动作名：关闭、展开、收起、显示菜单
  close : String
  expand : String
  collapse : String
  show_menu : String
}

///|
let en : Words = {
  current: "current item",
  current_page: "current page",
  current_step: "current step",
  current_location: "current location",
  current_date: "current date",
  current_time: "current time",
  checked: "checked",
  unchecked: "not checked",
  mixed: "partially checked",
  on: "on",
  off: "off",
  expanded: "expanded",
  collapsed: "collapsed",
  level: "level {0}",
  position: "{0} of {1}",
  sorted_ascending: "sorted ascending",
  sorted_descending: "sorted descending",
  sorted: "sorted",
  popup_menu: "menu pop-up",
  popup_listbox: "list pop-up",
  popup_tree: "tree pop-up",
  popup_grid: "grid pop-up",
  popup_dialog: "dialog pop-up",
  multiselectable: "multiple selection",
  read_only: "read only",
  required: "required",
  invalid: "invalid entry",
  busy: "busy",
  close: "Close",
  expand: "Expand",
  collapse: "Collapse",
  show_menu: "Show menu",
}

///|
let zh : Words = {
  current: "当前项",
  current_page: "当前页",
  current_step: "当前步骤",
  current_location: "当前位置",
  current_date: "当前日期",
  current_time: "当前时间",
  checked: "已选中",
  unchecked: "未选中",
  mixed: "部分选中",
  on: "开",
  off: "关",
  expanded: "已展开",
  collapsed: "已收起",
  level: "{0} 级",
  position: "第 {0} 项，共 {1} 项",
  sorted_ascending: "升序",
  sorted_descending: "降序",
  sorted: "已排序",
  popup_menu: "弹出菜单",
  popup_listbox: "弹出列表",
  popup_tree: "弹出树",
  popup_grid: "弹出网格",
  popup_dialog: "弹出对话框",
  multiselectable: "可多选",
  read_only: "只读",
  required: "必填",
  invalid: "输入无效",
  busy: "忙碌",
  close: "关闭",
  expand: "展开",
  collapse: "收起",
  show_menu: "显示菜单",
}

///|
let zh_hant : Words = {
  current: "目前項目",
  current_page: "目前頁面",
  current_step: "目前步驟",
  current_location: "目前位置",
  current_date: "目前日期",
  current_time: "目前時間",
  checked: "已勾選",
  unchecked: "未勾選",
  mixed: "部分勾選",
  on: "開",
  off: "關",
  expanded: "已展開",
  collapsed: "已收合",
  level: "{0} 級",
  position: "第 {0} 項，共 {1} 項",
  sorted_ascending: "遞增",
  sorted_descending: "遞減",
  sorted: "已排序",
  popup_menu: "彈出選單",
  popup_listbox: "彈出清單",
  popup_tree: "彈出樹狀清單",
  popup_grid: "彈出格狀清單",
  popup_dialog: "彈出對話框",
  multiselectable: "可多選",
  read_only: "唯讀",
  required: "必填",
  invalid: "輸入無效",
  busy: "忙碌中",
  close: "關閉",
  expand: "展開",
  collapse: "收合",
  show_menu: "顯示選單",
}

///|
/// 语言对应的词：沿回退链找 zh-Hant、zh、en，都没有用英语。
pub fn Words::of(locale : @i18n.Locale) -> Words {
  for candidate in locale.fallback_chain() {
    match candidate.to_tag() {
      "zh-Hant" => return zh_hant
      "zh" => return zh
      "en" => return en
      _ => ()
    }
  }
  en
}
