// 系统语言一节：语言标签、kit 文案和布局方向。

///|
fn locale_section(window : @ui.Window) -> @ui.Div {
  let app = window.app()
  let strings = @kit.KitStrings::of(window)
  let c = @kit.Theme::global().colors
  @ui.div()
  .flex_col()
  .gap(10.0)
  .child(
    @ui.div()
    .flex_row_dir(app)
    .items_center()
    .gap(10.0)
    .child(
      @ui.div()
      .id("locale")
      .px(10.0)
      .py(6.0)
      .rounded(8.0)
      .bg(c.success.opacity(0.15))
      .text_size(14.0)
      .child("\{window.locale().language()}"),
    )
    .child(
      @ui.div()
      .id("kit-strings")
      .text_size(14.0)
      .text_color(c.muted_foreground)
      .child(
        "\{strings.ok} / \{strings.cancel} / \{strings.select_placeholder}",
      ),
    ),
  )
  .child(
    @ui.div()
    .flex_row()
    .child(
      @kit.Button::new("open-dialog")
      .label(strings.select_placeholder)
      .outline()
      .on_click((window, _) => {
        @kit.open_alert_dialog(window, (alert, _, _) => {
          alert.title("Moonbow").description("kit alert").confirm()
        })
        |> ignore
      }),
    ),
  )
}
