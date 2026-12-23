// 第三批组件的演示（二）：设置页。页面列表带分区标题和搜索框，开关、选择、数字步进、
// 输入框、重置按钮。

///|
pub struct SettingsDemo {
  state : @ui.Entity[@kit.SettingsState]
  name_input : @ui.Entity[@ui.TextInput]
  mut notify : Bool
  mut sound : Bool
  mut language : Int32
  mut font_size : Double
  mut line_numbers : Bool
  mut proxy : Bool
  mut retries : Double
}

///|
pub fn SettingsDemo::new(cx : @ui.Context[SettingsDemo]) -> SettingsDemo {
  let state = cx.new_entity(@kit.SettingsState::new)
  let name_input = cx.new_entity(icx => {
    let input = @ui.TextInput::new(icx, placeholder="显示名称", style_fn=() => {
      @kit.input_style()
    })
    input
  })
  name_input.update(cx.app(), (input, icx) => input.set_text("Ada", icx))
  {
    state,
    name_input,
    notify: true,
    sound: false,
    language: 1,
    font_size: 13.0,
    line_numbers: true,
    proxy: false,
    retries: 3.0,
  }
}

///|
pub impl @ui.Render for SettingsDemo with fn render(self, _window, cx) {
  let entity = cx.entity()
  let set = (f : (SettingsDemo) -> Unit) => {
    (_ : @ui.Window, app : @ui.App) => {
      entity.update(app, (this, cx) => {
        f(this)
        cx.notify()
      })
    }
  }
  let setb = (f : (SettingsDemo, Bool) -> Unit) => {
    (v : Bool, window : @ui.Window, app : @ui.App) => {
      set(this => f(this, v))(window, app)
    }
  }
  @kit.Settings::new("prefs", self.state)
  .section(
    @kit.SettingSection::new("通用")
    .page(
      @kit.SettingPage::new("外观")
      .icon(Settings)
      .description("主题、语言和字体")
      .group(
        @kit.SettingGroup::new()
        .title("主题")
        .description("控制整个应用的配色")
        .item(
          @kit.SettingItem::new(
            "dark",
            "深色模式",
            @kit.SettingField::switch(@kit.Theme::global().is_dark(), (
              dark,
              _,
              app,
            ) => @kit.Theme::change(if dark { Dark } else { Light }, app)),
          )
          .description("关闭后使用浅色主题")
          .keywords(["night", "theme", "夜间"]),
        )
        .item(
          @kit.SettingItem::new(
            "language",
            "界面语言",
            @kit.SettingField::choice(
              ["English", "简体中文", "繁體中文"],
              self.language,
              (i, window, app) => set(t => t.language = i)(window, app),
            ),
          )
          .description("切换后立即生效")
          .on_reset(self.language != 1, set(t => t.language = 1)),
        ),
      )
      .group(
        @kit.SettingGroup::new()
        .title("文字")
        .item(
          @kit.SettingItem::new(
            "font-size",
            "字号",
            @kit.SettingField::stepper(
              self.font_size,
              min=10.0,
              max=20.0,
              step=1.0,
              (v, window, app) => set(t => t.font_size = v)(window, app),
            ),
          )
          .description("编辑器和列表的基准字号")
          .on_reset(self.font_size != 13.0, set(t => t.font_size = 13.0)),
        )
        .item(
          @kit.SettingItem::new(
            "line-numbers",
            "显示行号",
            @kit.SettingField::checkbox(
              self.line_numbers,
              setb((t, v) => t.line_numbers = v),
            ),
          ),
        ),
      ),
    )
    .page(
      @kit.SettingPage::new("通知")
      .icon(Bell)
      .description("什么时候、用什么方式提醒你")
      .group(
        @kit.SettingGroup::new()
        .item(
          @kit.SettingItem::new(
            "notify",
            "桌面通知",
            @kit.SettingField::switch(self.notify, setb((t, v) => t.notify = v)),
          ).description("有新消息时弹出通知"),
        )
        .item(
          @kit.SettingItem::new(
            "sound",
            "提示音",
            @kit.SettingField::switch(self.sound, setb((t, v) => t.sound = v)),
          )
          .disabled(!self.notify)
          .description("需要先打开桌面通知"),
        ),
      ),
    ),
  )
  .section(
    @kit.SettingSection::new("账号")
    .page(
      @kit.SettingPage::new("个人资料")
      .icon(Info)
      .group(
        @kit.SettingGroup::new().item(
          @kit.SettingItem::new(
            "name",
            "显示名称",
            @kit.SettingField::input(self.name_input),
          )
          .vertical(true)
          .description("别人看到的名字"),
        ),
      ),
    )
    .page(
      @kit.SettingPage::new("网络")
      .icon(Folder)
      .group(
        @kit.SettingGroup::new()
        .title("连接")
        .item(
          @kit.SettingItem::new(
            "proxy",
            "使用代理",
            @kit.SettingField::switch(self.proxy, setb((t, v) => t.proxy = v)),
          ),
        )
        .item(
          @kit.SettingItem::new(
            "retries",
            "重试次数",
            @kit.SettingField::stepper(
              self.retries,
              min=0.0,
              max=10.0,
              step=1.0,
              (v, window, app) => set(t => t.retries = v)(window, app),
            ),
          ).keywords(["timeout", "重连"]),
        ),
      ),
    ),
  )
  .into_any()
}
