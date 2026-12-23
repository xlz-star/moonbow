// 第三批组件的演示（三）：通知。四种通知、标题加正文、操作按钮、不同位置、自动消失（鼠标
// 停在上面暂停）。通知中心嵌在根视图的最后一个子元素里。

///|
pub struct NotificationsDemo {
  center : @ui.Entity[@kit.NotificationCenter]
  scroll : @ui.ScrollHandle
  mut seeded : Bool
  mut counter : Int32
}

///|
pub fn NotificationsDemo::new(
  cx : @ui.Context[NotificationsDemo],
) -> NotificationsDemo {
  {
    center: cx.new_entity(@kit.NotificationCenter::new),
    scroll: @ui.ScrollHandle::new(),
    seeded: false,
    counter: 0,
  }
}

///|
fn nd_push(
  center : @ui.Entity[@kit.NotificationCenter],
  notification : @kit.Notification,
  window : @ui.Window,
  app : @ui.App,
) -> Unit {
  center.update(app, (c, cx) => ignore(c.push(notification, window, cx)))
}

///|
pub impl @ui.Render for NotificationsDemo with fn render(self, window, cx) {
  let c = @kit.Theme::global().colors
  let center = self.center
  let entity = cx.entity()
  let first = !self.seeded
  self.seeded = true
  // 演示页一打开就带几条（不自动消失），方便看四种样式；手机上会盖住按钮，不带
  if first && !is_narrow(window) {
    let app = window.app()
    nd_push(
      center,
      @kit.Notification::info("新版本 1.2 已经可以安装。")
      .title("有更新")
      .autohide(false),
      window,
      app,
    )
    nd_push(
      center,
      @kit.Notification::success("文档已同步到云端。")
      .title("已保存")
      .autohide(false),
      window,
      app,
    )
    nd_push(
      center,
      @kit.Notification::warning("磁盘剩余空间不足 10%。")
      .title("存储空间不足")
      .action("清理", (_, _) => ())
      .action("忽略", (_, _) => ()),
      window,
      app,
    )
    nd_push(
      center,
      @kit.Notification::error(
        "无法连接到服务器，请检查网络后重试。",
      )
      .title("同步失败")
      .autohide(false),
      window,
      app,
    )
  }
  let button = (
    id : String,
    label : String,
    notification : () -> @kit.Notification,
  ) => {
    @kit.Button::new(id)
    .label(label)
    .outline()
    .small()
    .on_click((window, app) => {
      entity.update(app, (this, _) => this.counter += 1)
      nd_push(center, notification(), window, app)
    })
  }
  @ui.div()
  .size_full()
  .bg(c.background)
  .text_color(c.foreground)
  // 窗口矮时按钮区自己滚动，通知始终贴着可见区的边
  .child(
    @ui.div()
    .size_full()
    .overflow_y_scroll(self.scroll)
    .child(
      bd_section(
        "通知", "点按钮推送；默认 5 秒后自动消失，鼠标停在上面时暂停，带操作按钮的不自动消失；右上角和右下角的位置从右往左时对调",
      )
      .m(20.0)
      .max_w(560.0)
      .child(
        @kit.h_flex()
        .gap(8.0)
        .flex_wrap()
        .child(
          button("push-info", "信息", () => {
            @kit.Notification::info("这是一条信息。").title("提示")
          }),
        )
        .child(
          button("push-success", "成功", () => {
            @kit.Notification::success("操作已完成。")
          }),
        )
        .child(
          button("push-warning", "警告", () => {
            @kit.Notification::warning("即将超出配额。")
            .title("注意")
            .action("查看", (_, _) => ())
          }),
        )
        .child(
          button("push-error", "错误", () => {
            @kit.Notification::error("请求失败，错误码 500。").title(
              "出错了",
            )
          }),
        )
        .child(
          button("push-left", "左下角", () => {
            @kit.Notification::info("出现在左下角。").placement(
              BottomLeft,
            )
          }),
        )
        .child(
          button("push-center", "上方居中", () => {
            @kit.Notification::success("出现在上方居中。").placement(
              TopCenter,
            )
          }),
        ),
      )
      .child(
        @kit.h_flex()
        .gap(8.0)
        .child(
          @kit.Button::new("clear")
          .label("全部关闭")
          .small()
          .on_click((window, app) => {
            center.update(app, (c, cx) => c.clear(window, cx))
          }),
        ),
      ),
    ),
  )
  .child(@ui.view(center))
  .into_any()
}
