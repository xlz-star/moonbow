// 组件自带的全部文字（按钮、占位、提示气泡、空状态、读屏名字、表单错误……）：从一张可整体
// 替换的字符串表里按当前语言读取。看得见的文字和读屏名字用同一个字段，所以一致。
//
// 表里内置 `en`、`zh`、`zh-Hant` 三种；组件在 `render` 里用 `KitStrings::of(window)` 取
// 它所在位置的语言对应的文字，所以和界面语言一起切换（`App::set_locale`、系统语言变化、
// `Div::locale` 覆盖的子树）。按 `Locale::fallback_chain` 在表里找，找不到用表的回退
// 项（默认英语）。
//
// 整体或部分替换：`KitStrings::set_table` 换成自己的表——改几句话、加一种语言都用它：
//
// ```
// let table = @kit.KitStringTable::builtin()
// table.insert("fr", { ..@kit.KitStrings::en(), ok: "Valider", cancel: "Annuler" })
// @kit.KitStrings::set_table(table, app)
// ```
//
// 带参数的文字是模板：`{0}`、`{1}` 在用的时候换成参数（占位符的位置按各语言的语序写，
// 数字按界面语言格式化）；随数量变化的文字是 `KitPlural`，按 `language` 的复数规则选一条。
//
// 不属于这张表的文字：快捷键的键名（`Ctrl`、`Esc`）是键盘上印的字，按平台而不是按界面语言写；
// 日期的月份名和格式由 `@i18n` 的数据包提供，见 `DatePicker::title`。

///|
/// 随数量变化的一组文字（CLDR 复数类别）。没有给的类别用 `other`。
#derive(Eq, Debug)
pub(all) struct KitPlural {
  zero : String?
  one : String?
  two : String?
  few : String?
  many : String?
  other : String
}

///|
/// 只给需要的类别：`KitPlural::new("{0} items", one="{0} item")`。
pub fn KitPlural::new(
  other : String,
  zero? : String,
  one? : String,
  two? : String,
  few? : String,
  many? : String,
) -> KitPlural {
  { zero, one, two, few, many, other, }
}

///|
/// 复数类别对应的那条文字。
pub fn KitPlural::select(
  self : KitPlural,
  category : @i18n.PluralCategory,
) -> String {
  let form = match category {
    Zero => self.zero
    One => self.one
    Two => self.two
    Few => self.few
    Many => self.many
    Other => None
  }
  form.unwrap_or(self.other)
}

///|
/// 组件自带的文字，一种语言一份。字段名说明用在哪里；注释里写了 `{0}`、`{1}` 的是模板。
#derive(Eq, Debug)
pub(all) struct KitStrings {
  /// 这份文字是用哪种语言写的（BCP 47 标签），决定复数形式。
  /// `KitStringTable::insert` 按放入的标签设置它
  language : String
  // ---- 通用 ----
  /// 对话框的确认按钮
  ok : String
  /// 对话框的取消按钮
  cancel : String
  /// 选择面板（时间、颜色）底部的完成按钮
  done : String
  /// 关闭按钮（对话框、提示条、通知、窗口）
  close : String
  /// 清除选中的按钮（下拉框、组合框、列表搜索框）
  clear : String
  /// 分体按钮右半边的下拉箭头
  more : String
  expand : String
  collapse : String
  /// 调整大小的分隔条
  resize : String
  /// 数字输入框的加减按钮
  increase : String
  decrease : String
  /// 加载中的转圈；应用自己的加载状态也可以用
  loading : String
  /// 进度条没有名字时的默认名字
  progress : String
  /// 列表、表格、树没有数据时的提示
  empty : String
  /// 搜索没有结果时的提示（下拉框、组合框、命令面板、设置页）
  no_results : String
  /// 没有标题也没有图标的标签、菜单项显示的名字
  untitled : String
  /// 下拉框、组合框没有选中项时的占位文字
  select_placeholder : String
  /// 列表搜索框的占位文字
  search_placeholder : String
  /// 多个值拼成一句时的分隔符（组合框多选、没有行名的表格行、图表朗读）
  list_separator : String
  // ---- 日期、时间 ----
  /// 日历表头的星期名，7 项，周日在前（`DatePicker` 按一周的起始日重新排）
  weekdays : Array[String]
  /// 时间输入框、时间选择的上午、下午
  am_pm : Array[String]
  previous_month : String
  next_month : String
  /// 日历里今天那一格的补充说明
  today : String
  /// 时间输入框的名字
  time : String
  hours : String
  minutes : String
  seconds : String
  /// 上午/下午那一段的名字
  period : String
  /// 时钟按钮（弹出选择面板）
  choose_time : String
  // ---- 表格、标签栏、命令面板、范围滑块 ----
  /// 表头里的排序按钮，`{0}` 列名
  sort : String
  sorted_ascending : String
  sorted_descending : String
  /// 没有任何文字的数据行的名字，`{0}` 行号（从 1 数起）
  row : String
  /// 标签栏溢出菜单按钮
  more_tabs : String
  /// 命令面板整体
  command_palette : String
  /// 命令列表
  command_results : String
  command_placeholder : String
  /// 范围滑块起点、终点两个滑块
  range_start : String
  range_end : String
  // ---- 导航、展示 ----
  avatar_group : String
  /// 头像组里省略号头像，`{0}` 被省略的人数
  avatar_more : String
  breadcrumb : String
  pagination : String
  previous_page : String
  next_page : String
  /// 分页的省略号按钮
  more_pages : String
  /// 页码按钮，`{0}` 页码
  page : String
  /// 分页整体的说明，`{0}` 当前页，`{1}` 总页数
  page_of : String
  toolbar : String
  sidebar : String
  /// 侧边栏折叠、展开按钮
  sidebar_toggle : String
  /// 窗口按钮
  minimize : String
  maximize : String
  restore : String
  stepper : String
  /// 没有文字的步骤，`{0}` 序号
  step : String
  rating : String
  /// 一颗星，`{0}` 第几颗
  rating_star : String
  /// 评分的当前值，`{0}` 评分，`{1}` 满分
  rating_value : String
  // ---- 取色器 ----
  color : String
  color_sv : String
  color_saturation : String
  color_brightness : String
  /// 饱和度/明度面板的当前值，`{0}` 饱和度百分比，`{1}` 明度百分比
  color_sv_value : String
  color_hue : String
  color_alpha : String
  color_hex : String
  color_featured : String
  color_palette : String
  /// 色板各色系的名字，和面板里的行一一对应：石灰、红、橙、黄、绿、青、蓝、紫、粉
  color_palette_names : Array[String]
  // ---- 轮播 ----
  carousel : String
  /// 一页（也是指示点），`{0}` 第几页
  carousel_slide : String
  /// `{0}` 当前页，`{1}` 总页数
  carousel_slide_of : String
  /// 指示点那一排
  carousel_slides : String
  carousel_previous : String
  carousel_next : String
  carousel_pause : String
  carousel_play : String
  // ---- 下拉刷新 ----
  /// 读屏里触发刷新的动作
  pull_refresh : String
  /// 开始刷新、刷新完成时的公告
  pull_refreshing : String
  pull_refreshed : String
  // ---- 表单 ----
  form_required : String
  /// 字符数不够，`{0}` 下限
  form_min_length : KitPlural
  /// 字符数超出，`{0}` 上限
  form_max_length : KitPlural
  form_invalid_email : String
  form_invalid_format : String
  form_not_a_number : String
  /// `{0}` 下限
  form_min_value : String
  /// `{0}` 上限
  form_max_value : String
  /// 提交没通过时的公告，按出错字段数选；`{0}` 出错的字段数，`{1}` 第一条错误
  form_invalid_submission : KitPlural
  // ---- 图表 ----
  chart_line : String
  chart_area : String
  chart_bar : String
  chart_pie : String
  /// 按类别数选；`{0}` 图表种类，`{1}` 系列数，`{2}` 类别数
  chart_summary : KitPlural
  /// 按块数选；`{0}` 图表种类，`{1}` 块数
  chart_pie_summary : KitPlural
  /// 接在概述后面，`{0}` 起始类别，`{1}` 结束类别
  chart_range : String
  /// `{0}` 系列名，`{1}` 最小值，`{2}` 最大值
  chart_series_range : String
  /// 饼图一块的朗读，`{0}` 名称，`{1}` 值，`{2}` 百分比
  chart_slice : String
  /// 饼图提示气泡里的值，`{0}` 值，`{1}` 百分比
  chart_slice_value : String
  /// 图例项被隐藏时的状态
  chart_hidden : String
  /// 图表绘图区（可聚焦、方向键换类别）
  chart_data : String
  chart_data_hint : String
  /// 图表说明里每句的句号
  sentence_end : String
  /// 图表说明里两句之间的间隔
  sentence_gap : String
  // ---- 通知 ----
  notification_region : String
  notification_info : String
  notification_success : String
  notification_warning : String
  notification_error : String
  /// 通知的公告，`{0}` 种类，`{1}` 内容
  notification_announce : String
  /// 带标题的通知内容，`{0}` 标题，`{1}` 正文
  notification_titled : String
  // ---- 设置页 ----
  setting_reset : String
  /// 重置按钮的读屏名字，`{0}` 设置项标题
  setting_reset_item : String
  setting_pages : String
  // ---- 停靠面板 ----
  dock_left : String
  dock_right : String
  dock_bottom : String
  dock_center : String
  /// 面板挪动后的公告，`{0}` 面板标题，`{1}` 位置名称
  dock_moved : String
  /// 标签上的关闭按钮，`{0}` 面板标题
  dock_close_panel : String
  /// 折叠后的展开按钮，`{0}` 位置名称
  dock_expand_side : String
  /// 分隔条，`{0}` 位置名称
  dock_resize_side : String
}

///|
/// 内置的某个语言的星期窄名（取自 `@i18n` 的数据）。
fn narrow_weekdays(tag : String) -> Array[String] {
  @i18n.default_data().locale_data(@i18n.Locale::of(tag)).dates.weekdays_narrow
}

///|
/// 内置的某个语言的上午、下午（取自 `@i18n` 的数据）。
fn am_pm_names(tag : String) -> Array[String] {
  @i18n.default_data().locale_data(@i18n.Locale::of(tag)).dates.am_pm
}

///|
/// 英语。
pub fn KitStrings::en() -> KitStrings {
  {
    language: "en",
    ok: "OK",
    cancel: "Cancel",
    done: "Done",
    close: "Close",
    clear: "Clear",
    more: "More",
    expand: "Expand",
    collapse: "Collapse",
    resize: "Resize",
    increase: "Increase",
    decrease: "Decrease",
    loading: "Loading…",
    progress: "Progress",
    empty: "No data",
    no_results: "No results found",
    untitled: "Untitled",
    select_placeholder: "Select…",
    search_placeholder: "Search",
    list_separator: ", ",
    weekdays: narrow_weekdays("en"),
    am_pm: am_pm_names("en"),
    previous_month: "Previous month",
    next_month: "Next month",
    today: "Today",
    time: "Time",
    hours: "Hours",
    minutes: "Minutes",
    seconds: "Seconds",
    period: "AM/PM",
    choose_time: "Choose time",
    sort: "Sort by {0}",
    sorted_ascending: "sorted ascending",
    sorted_descending: "sorted descending",
    row: "Row {0}",
    more_tabs: "More tabs",
    command_palette: "Command palette",
    command_results: "Commands",
    command_placeholder: "Type a command or search…",
    range_start: "Start",
    range_end: "End",
    avatar_group: "Avatars",
    avatar_more: "{0} more",
    breadcrumb: "Breadcrumb",
    pagination: "Pagination",
    previous_page: "Previous page",
    next_page: "Next page",
    more_pages: "More pages",
    page: "Page {0}",
    page_of: "Page {0} of {1}",
    toolbar: "Toolbar",
    sidebar: "Sidebar",
    sidebar_toggle: "Toggle sidebar",
    minimize: "Minimize",
    maximize: "Maximize",
    restore: "Restore",
    stepper: "Steps",
    step: "Step {0}",
    rating: "Rating",
    rating_star: "Star {0}",
    rating_value: "{0} of {1}",
    color: "Color",
    color_sv: "Saturation and brightness",
    color_saturation: "Saturation",
    color_brightness: "Brightness",
    color_sv_value: "Saturation {0}%, Brightness {1}%",
    color_hue: "Hue",
    color_alpha: "Opacity",
    color_hex: "Hex color",
    color_featured: "Featured colors",
    color_palette: "Palette",
    color_palette_names: [
      "stone", "red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink",
    ],
    carousel: "Carousel",
    carousel_slide: "Slide {0}",
    carousel_slide_of: "Slide {0} of {1}",
    carousel_slides: "Slides",
    carousel_previous: "Previous slide",
    carousel_next: "Next slide",
    carousel_pause: "Pause auto-play",
    carousel_play: "Resume auto-play",
    pull_refresh: "Refresh",
    pull_refreshing: "Refreshing",
    pull_refreshed: "Refreshed",
    form_required: "This field is required",
    form_min_length: KitPlural::new(
      "Enter at least {0} characters",
      one="Enter at least {0} character",
    ),
    form_max_length: KitPlural::new(
      "Enter at most {0} characters",
      one="Enter at most {0} character",
    ),
    form_invalid_email: "Enter a valid email address",
    form_invalid_format: "Invalid format",
    form_not_a_number: "Enter a number",
    form_min_value: "Must be at least {0}",
    form_max_value: "Must be at most {0}",
    form_invalid_submission: KitPlural::new(
      "Submission failed, {0} fields need attention: {1}",
      one="Submission failed, {0} field needs attention: {1}",
    ),
    chart_line: "Line chart",
    chart_area: "Area chart",
    chart_bar: "Bar chart",
    chart_pie: "Pie chart",
    chart_summary: KitPlural::new(
      "{0}, {1} series, {2} categories",
      one="{0}, {1} series, {2} category",
    ),
    chart_pie_summary: KitPlural::new("{0}, {1} slices", one="{0}, {1} slice"),
    chart_range: " from {0} to {1}",
    chart_series_range: "{0}: minimum {1}, maximum {2}",
    chart_slice: "{0}: {1} ({2}%)",
    chart_slice_value: "{0} ({1}%)",
    chart_hidden: "hidden",
    chart_data: "Chart data",
    chart_data_hint: "Use the left and right arrow keys to move between categories",
    sentence_end: ".",
    sentence_gap: " ",
    notification_region: "Notifications",
    notification_info: "Info",
    notification_success: "Success",
    notification_warning: "Warning",
    notification_error: "Error",
    notification_announce: "{0}: {1}",
    notification_titled: "{0}. {1}",
    setting_reset: "Reset",
    setting_reset_item: "Reset {0}",
    setting_pages: "Settings pages",
    dock_left: "Left dock",
    dock_right: "Right dock",
    dock_bottom: "Bottom dock",
    dock_center: "Center",
    dock_moved: "{0} moved to {1}",
    dock_close_panel: "Close {0}",
    dock_expand_side: "Expand {0}",
    dock_resize_side: "Resize {0}",
  }
}

///|
/// 简体中文。
pub fn KitStrings::zh() -> KitStrings {
  {
    language: "zh",
    ok: "确定",
    cancel: "取消",
    done: "完成",
    close: "关闭",
    clear: "清除",
    more: "更多",
    expand: "展开",
    collapse: "收起",
    resize: "调整大小",
    increase: "增加",
    decrease: "减少",
    loading: "加载中…",
    progress: "进度",
    empty: "暂无数据",
    no_results: "没有找到结果",
    untitled: "未命名",
    select_placeholder: "请选择",
    search_placeholder: "搜索",
    list_separator: "，",
    weekdays: narrow_weekdays("zh"),
    am_pm: am_pm_names("zh"),
    previous_month: "上个月",
    next_month: "下个月",
    today: "今天",
    time: "时间",
    hours: "小时",
    minutes: "分钟",
    seconds: "秒",
    period: "上午/下午",
    choose_time: "选择时间",
    sort: "按“{0}”排序",
    sorted_ascending: "升序",
    sorted_descending: "降序",
    row: "第 {0} 行",
    more_tabs: "更多标签页",
    command_palette: "命令面板",
    command_results: "命令",
    command_placeholder: "输入命令或搜索…",
    range_start: "起点",
    range_end: "终点",
    avatar_group: "成员头像",
    avatar_more: "还有 {0} 位",
    breadcrumb: "面包屑",
    pagination: "分页",
    previous_page: "上一页",
    next_page: "下一页",
    more_pages: "更多页",
    page: "第 {0} 页",
    page_of: "第 {0} 页，共 {1} 页",
    toolbar: "工具栏",
    sidebar: "侧边栏",
    sidebar_toggle: "切换侧边栏",
    minimize: "最小化",
    maximize: "最大化",
    restore: "还原",
    stepper: "步骤",
    step: "第 {0} 步",
    rating: "评分",
    rating_star: "{0} 星",
    rating_value: "{0} / {1}",
    color: "颜色",
    color_sv: "饱和度和明度",
    color_saturation: "饱和度",
    color_brightness: "明度",
    color_sv_value: "饱和度 {0}%，明度 {1}%",
    color_hue: "色相",
    color_alpha: "不透明度",
    color_hex: "十六进制颜色",
    color_featured: "常用色",
    color_palette: "色板",
    color_palette_names: [
      "石灰", "红", "橙", "黄", "绿", "青", "蓝", "紫", "粉",
    ],
    carousel: "轮播",
    carousel_slide: "第 {0} 张",
    carousel_slide_of: "第 {0} 张，共 {1} 张",
    carousel_slides: "幻灯片",
    carousel_previous: "上一张",
    carousel_next: "下一张",
    carousel_pause: "暂停自动播放",
    carousel_play: "继续自动播放",
    pull_refresh: "刷新",
    pull_refreshing: "正在刷新",
    pull_refreshed: "刷新完成",
    form_required: "此项必填",
    form_min_length: KitPlural::new("至少需要 {0} 个字符"),
    form_max_length: KitPlural::new("最多 {0} 个字符"),
    form_invalid_email: "请输入有效的邮箱地址",
    form_invalid_format: "格式不正确",
    form_not_a_number: "请输入数字",
    form_min_value: "不能小于 {0}",
    form_max_value: "不能大于 {0}",
    form_invalid_submission: KitPlural::new(
      "提交失败，{0} 项需要修改：{1}",
    ),
    chart_line: "折线图",
    chart_area: "面积图",
    chart_bar: "柱状图",
    chart_pie: "饼图",
    chart_summary: KitPlural::new("{0}，{1} 个系列，{2} 个类别"),
    chart_pie_summary: KitPlural::new("{0}，{1} 块"),
    chart_range: "，从 {0} 到 {1}",
    chart_series_range: "{0}：最小 {1}，最大 {2}",
    chart_slice: "{0}：{1}（{2}%）",
    chart_slice_value: "{0}（{1}%）",
    chart_hidden: "已隐藏",
    chart_data: "图表数据",
    chart_data_hint: "用左右方向键在类别之间移动",
    sentence_end: "。",
    sentence_gap: "",
    notification_region: "通知",
    notification_info: "信息",
    notification_success: "成功",
    notification_warning: "警告",
    notification_error: "错误",
    notification_announce: "{0}：{1}",
    notification_titled: "{0}。{1}",
    setting_reset: "重置",
    setting_reset_item: "重置{0}",
    setting_pages: "设置页面",
    dock_left: "左侧面板区",
    dock_right: "右侧面板区",
    dock_bottom: "底部面板区",
    dock_center: "中心",
    dock_moved: "{0} 已移到{1}",
    dock_close_panel: "关闭 {0}",
    dock_expand_side: "展开{0}",
    dock_resize_side: "调整{0}大小",
  }
}

///|
/// 繁体中文。
pub fn KitStrings::zh_hant() -> KitStrings {
  {
    language: "zh-Hant",
    ok: "確定",
    cancel: "取消",
    done: "完成",
    close: "關閉",
    clear: "清除",
    more: "更多",
    expand: "展開",
    collapse: "收合",
    resize: "調整大小",
    increase: "增加",
    decrease: "減少",
    loading: "載入中…",
    progress: "進度",
    empty: "暫無資料",
    no_results: "找不到結果",
    untitled: "未命名",
    select_placeholder: "請選擇",
    search_placeholder: "搜尋",
    list_separator: "，",
    weekdays: narrow_weekdays("zh-Hant"),
    am_pm: am_pm_names("zh-Hant"),
    previous_month: "上個月",
    next_month: "下個月",
    today: "今天",
    time: "時間",
    hours: "小時",
    minutes: "分鐘",
    seconds: "秒",
    period: "上午/下午",
    choose_time: "選擇時間",
    sort: "依「{0}」排序",
    sorted_ascending: "遞增",
    sorted_descending: "遞減",
    row: "第 {0} 行",
    more_tabs: "更多標籤頁",
    command_palette: "命令面板",
    command_results: "命令",
    command_placeholder: "輸入命令或搜尋…",
    range_start: "起點",
    range_end: "終點",
    avatar_group: "成員頭像",
    avatar_more: "還有 {0} 位",
    breadcrumb: "導覽列",
    pagination: "分頁",
    previous_page: "上一頁",
    next_page: "下一頁",
    more_pages: "更多頁",
    page: "第 {0} 頁",
    page_of: "第 {0} 頁，共 {1} 頁",
    toolbar: "工具列",
    sidebar: "側邊欄",
    sidebar_toggle: "切換側邊欄",
    minimize: "最小化",
    maximize: "最大化",
    restore: "還原",
    stepper: "步驟",
    step: "第 {0} 步",
    rating: "評分",
    rating_star: "{0} 星",
    rating_value: "{0} / {1}",
    color: "顏色",
    color_sv: "飽和度與明度",
    color_saturation: "飽和度",
    color_brightness: "明度",
    color_sv_value: "飽和度 {0}%，明度 {1}%",
    color_hue: "色相",
    color_alpha: "不透明度",
    color_hex: "十六進位色碼",
    color_featured: "常用色",
    color_palette: "色盤",
    color_palette_names: [
      "石灰", "紅", "橙", "黃", "綠", "青", "藍", "紫", "粉",
    ],
    carousel: "輪播",
    carousel_slide: "第 {0} 張",
    carousel_slide_of: "第 {0} 張，共 {1} 張",
    carousel_slides: "投影片",
    carousel_previous: "上一張",
    carousel_next: "下一張",
    carousel_pause: "暫停自動播放",
    carousel_play: "繼續自動播放",
    pull_refresh: "重新整理",
    pull_refreshing: "正在重新整理",
    pull_refreshed: "已重新整理",
    form_required: "此欄位必填",
    form_min_length: KitPlural::new("至少需要 {0} 個字元"),
    form_max_length: KitPlural::new("最多 {0} 個字元"),
    form_invalid_email: "請輸入有效的電子郵件地址",
    form_invalid_format: "格式不正確",
    form_not_a_number: "請輸入數字",
    form_min_value: "不能小於 {0}",
    form_max_value: "不能大於 {0}",
    form_invalid_submission: KitPlural::new(
      "送出失敗，{0} 項需要修改：{1}",
    ),
    chart_line: "折線圖",
    chart_area: "面積圖",
    chart_bar: "長條圖",
    chart_pie: "圓餅圖",
    chart_summary: KitPlural::new("{0}，{1} 個系列，{2} 個類別"),
    chart_pie_summary: KitPlural::new("{0}，{1} 塊"),
    chart_range: "，從 {0} 到 {1}",
    chart_series_range: "{0}：最小 {1}，最大 {2}",
    chart_slice: "{0}：{1}（{2}%）",
    chart_slice_value: "{0}（{1}%）",
    chart_hidden: "已隱藏",
    chart_data: "圖表資料",
    chart_data_hint: "用左右方向鍵在類別之間移動",
    sentence_end: "。",
    sentence_gap: "",
    notification_region: "通知",
    notification_info: "資訊",
    notification_success: "成功",
    notification_warning: "警告",
    notification_error: "錯誤",
    notification_announce: "{0}：{1}",
    notification_titled: "{0}。{1}",
    setting_reset: "重設",
    setting_reset_item: "重設{0}",
    setting_pages: "設定頁面",
    dock_left: "左側面板區",
    dock_right: "右側面板區",
    dock_bottom: "底部面板區",
    dock_center: "中心",
    dock_moved: "{0} 已移到{1}",
    dock_close_panel: "關閉 {0}",
    dock_expand_side: "展開{0}",
    dock_resize_side: "調整{0}大小",
  }
}

///|
/// 把模板里的 `{0}`、`{1}`… 换成 `args` 里对应的字符串；只扫一遍，参数里的花括号原样保留。
/// 没有对应参数的占位符原样保留。
fn kit_format(template : String, args : Array[String]) -> String {
  let out = StringBuilder()
  let mut start = 0
  let mut i = 0
  while i + 2 < template.length() {
    if template.code_unit_at(i) == '{' && template.code_unit_at(i + 2) == '}' {
      let index = template.code_unit_at(i + 1).to_int() - 48
      if index >= 0 && index < args.length() {
        out.write_view(template[start:i])
        out.write_string(args[index])
        i += 3
        start = i
        continue
      }
    }
    i += 1
  }
  out.write_view(template[start:])
  out.to_string()
}

///|
/// 读屏里控件的当前值写成念的样子：整数不带小数点（40，不是 40.0）。值不按语言分组。
fn a11y_number(value : Double) -> String {
  if value == value.floor() && value.abs() < 1.0e15 {
    value.to_int64().to_string()
  } else {
    value.to_string()
  }
}

///|
/// 按语言写一个数字（分组符、小数点、数字系统）。
fn kit_number(locale : @i18n.Locale, value : Double) -> String {
  @i18n.NumberFormat::decimal(locale, max_fraction=10).format(value)
}

///|
/// 按语言写一个整数。
fn kit_integer(locale : @i18n.Locale, value : Int32) -> String {
  kit_number(locale, value.to_double())
}

///|
/// 随数量变化的文字里这个数量该用的那条，按这份文字所用语言的复数规则。
fn KitStrings::plural(
  self : KitStrings,
  forms : KitPlural,
  count : Int32,
) -> String {
  forms.select(@i18n.cardinal(@i18n.Locale::of(self.language), count))
}

///|
/// 字符串表：语言标签 -> 那个语言的文字，加一个找不到时用的回退项。
pub struct KitStringTable {
  priv entries : Map[String, KitStrings]
  priv mut fallback : KitStrings
}

///|
/// 空表，回退项是英语。
pub fn KitStringTable::new() -> KitStringTable {
  { entries: Map([]), fallback: KitStrings::en(), }
}

///|
/// 内置的表：`en`、`zh`、`zh-Hant`，回退项是英语。
pub fn KitStringTable::builtin() -> KitStringTable {
  let table = KitStringTable::new()
  table.insert("en", KitStrings::en())
  table.insert("zh", KitStrings::zh())
  table.insert("zh-Hant", KitStrings::zh_hant())
  table
}

///|
/// 放入（或替换）一个语言的文字，`tag` 是 BCP 47 标签（`zh-Hant`、`fr`、`pt-BR`）；
/// 地区变体没有自己的条目时用它的上级（`zh-Hant-HK` 用 `zh-Hant`）。条目的 `language`
/// 设成这个标签。
pub fn KitStringTable::insert(
  self : KitStringTable,
  tag : String,
  strings : KitStrings,
) -> Unit {
  let canonical = @i18n.Locale::of(tag).to_tag()
  self.entries[canonical] = { ..strings, language: canonical, }
}

///|
/// 去掉一个语言的条目。
pub fn KitStringTable::remove(self : KitStringTable, tag : String) -> Unit {
  self.entries.remove(@i18n.Locale::of(tag).to_tag())
}

///|
/// 设置表里找不到语言时用的文字。
pub fn KitStringTable::set_fallback(
  self : KitStringTable,
  strings : KitStrings,
) -> Unit {
  self.fallback = strings
}

///|
/// 表里有文字的语言标签，按字典序。
pub fn KitStringTable::tags(self : KitStringTable) -> Array[String] {
  let out : Array[String] = []
  for tag, _ in self.entries {
    out.push(tag)
  }
  out.sort()
  out
}

///|
/// `locale` 对应的文字：沿回退链找第一个有条目的，都没有用回退项。
pub fn KitStringTable::lookup(
  self : KitStringTable,
  locale : @i18n.Locale,
) -> KitStrings {
  for candidate in locale.fallback_chain() {
    if self.entries.get(candidate.to_tag()) is Some(strings) {
      return strings
    }
  }
  self.fallback
}

///|
let current_strings : Ref[KitStringTable?] = Ref(None)

///|
/// 当前使用的字符串表，没有设置过时是 `KitStringTable::builtin`。
pub fn KitStrings::table() -> KitStringTable {
  match current_strings.val {
    Some(table) => table
    None => {
      let table = KitStringTable::builtin()
      current_strings.val = Some(table)
      table
    }
  }
}

///|
/// 整体换掉字符串表，所有窗口重画。
pub fn KitStrings::set_table(table : KitStringTable, app : @ui.App) -> Unit {
  current_strings.val = Some(table)
  app.refresh_windows()
}

///|
/// 窗口里当前位置的文字：按 `Window::locale`（`Div::locale` 覆盖的子树里是覆盖的语言）
/// 在当前表里找。组件在 `render` 里读它。
pub fn KitStrings::of(window : @ui.Window) -> KitStrings {
  KitStrings::table().lookup(window.locale())
}

///|
/// 某个语言的文字，不看窗口。
pub fn KitStrings::for_locale(locale : @i18n.Locale) -> KitStrings {
  KitStrings::table().lookup(locale)
}
