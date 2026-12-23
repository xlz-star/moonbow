// 标签栏和滑块的演示：标签栏的六种样式、尺寸、前缀后缀（可关闭的标签）、放不下
// 时的横向滚动和溢出菜单、最大宽度、右到左；滑块的单值、范围、竖向、反向、
// 禁用、自定义颜色、对数映射、右到左。各控件的状态都存在这里，操作了就改，
// `notify` 重画。

///|
/// 演示页的逻辑宽度。
pub let tabs_slider_demo_width : Float = 940.0

///|
pub let tabs_slider_demo_height : Float = 1860.0

///|
/// 一块带标题的卡片。
fn ts_section(title : String, description : String) -> @ui.Div {
  let theme = @kit.Theme::global()
  let c = theme.colors
  @kit.v_flex()
  .gap(12.0)
  .p(16.0)
  .rounded(theme.radius_lg)
  .border(1.0)
  .border_color(c.border)
  .bg(c.background)
  .child(
    @kit.v_flex()
    .gap(2.0)
    .child(@ui.div().text_size(@kit.rem(1.0)).font_weight(600).child(title))
    .child(
      @ui.div()
      .text_size(@kit.rem(0.8125))
      .text_color(c.muted_foreground)
      .child(description),
    ),
  )
}

///|
/// 一行前面的小标题。
fn ts_caption(text : String) -> @ui.Div {
  @ui.div()
  .w(72.0)
  .flex_none()
  .text_size(@kit.rem(0.75))
  .text_color(@kit.Theme::global().colors.muted_foreground)
  .child(text)
}

///|
/// 带小标题的一行。
fn ts_line(label : String, content : @ui.Div) -> @ui.Div {
  @kit.h_flex().gap(8.0).child(ts_caption(label)).child(content.min_w(0.0))
}

///|
fn ts_readout(text : String) -> @ui.Div {
  @ui.div()
  .w(88.0)
  .flex_none()
  .text_size(@kit.rem(0.75))
  .text_color(@kit.Theme::global().colors.muted_foreground)
  .child(text)
}

///|
pub struct TabsSliderDemo {
  /// 六种样式各自选中的标签
  selected : Array[Int32]
  /// 尺寸演示：分段、折叠夹各四档
  size_selected : Array[Int32]
  /// 可关闭的标签
  docs : Array[String]
  mut doc_selected : Int32
  /// 放不下的一条：选中项和滚动位置
  mut many_selected : Int32
  many_scroll : @kit.TabScroll
  mut capped_selected : Int32
  // 滑块
  mut volume : Double
  mut range_start : Double
  mut range_end : Double
  mut remaining : Double
  mut vertical : Double
  mut vertical_start : Double
  mut vertical_end : Double
  mut frequency : Double
  mut committed : Double
}

///|
pub fn TabsSliderDemo::new(_cx : @ui.Context[TabsSliderDemo]) -> TabsSliderDemo {
  {
    selected: [1, 0, 2, 1, 0, 1],
    size_selected: [0, 1, 2, 1, 0, 1, 2, 1],
    docs: ["main.mbt", "tabs.mbt", "slider.mbt", "theme.mbt"],
    doc_selected: 1,
    many_selected: 3,
    many_scroll: @kit.TabScroll::new(),
    capped_selected: 0,
    volume: 40.0,
    range_start: 25.0,
    range_end: 70.0,
    remaining: 65.0,
    vertical: 60.0,
    vertical_start: 20.0,
    vertical_end: 80.0,
    frequency: 440.0,
    committed: 40.0,
  }
}

///|
fn TabsSliderDemo::variants(
  self : TabsSliderDemo,
  cx : @ui.Context[TabsSliderDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let variants : Array[(String, @kit.TabVariant)] = [
    ("Tab", Tab),
    ("Outline", Outline),
    ("Pill", Pill),
    ("Segmented", Segmented),
    ("Underline", Underline),
    ("Folder", Folder),
  ]
  let card = ts_section(
    "标签栏 · 六种样式", "选中的标记在分段、胶囊、下划线里用弹簧滑到新标签；折叠夹的选中标签向两侧弯出去；Tab 键进入后用左右方向键移动焦点，回车、空格选中",
  )
  for i, entry in variants {
    let (name, variant) = entry
    card.child(
      ts_line(
        name,
        @ui.div()
        .w(520.0)
        .child(
          @kit.TabBar::new("variant-\{i}")
          .with_variant(variant)
          .w_full()
          .children([
            @kit.Tab::new("概览").icon(Eye),
            @kit.Tab::new("文件"),
            @kit.Tab::new("设置").icon(Settings),
            @kit.Tab::new("归档").disabled(true),
          ])
          .selected_index(self.selected[i])
          .on_click((index, _, app) => {
            entity.update(app, (this, cx) => {
              this.selected[i] = index
              cx.notify()
            })
          }),
        ),
      ),
    )
    |> ignore
  }
  card
}

///|
fn TabsSliderDemo::sizes(
  self : TabsSliderDemo,
  cx : @ui.Context[TabsSliderDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let sizes : Array[(String, @kit.Size)] = [
    ("XSmall", XSmall),
    ("Small", Small),
    ("Medium", Medium),
    ("Large", Large),
  ]
  let card = ts_section(
    "尺寸", "四档尺寸：标签高度、文字、内边距、折叠夹的留白和圆角都跟着变",
  )
  for row in 0..<2 {
    let variant : @kit.TabVariant = if row == 0 { Segmented } else { Folder }
    for i, entry in sizes {
      let (name, size) = entry
      let slot = row * 4 + i
      card.child(
        ts_line(
          name,
          @ui.div()
          .w(360.0)
          .child(
            @kit.TabBar::new("size-\{slot}")
            .with_variant(variant)
            .with_size(size)
            .w_full()
            .children([
              @kit.Tab::new("日"),
              @kit.Tab::new("周"),
              @kit.Tab::new("月"),
              @kit.Tab::new("年"),
            ])
            .selected_index(self.size_selected[slot])
            .on_click((index, _, app) => {
              entity.update(app, (this, cx) => {
                this.size_selected[slot] = index
                cx.notify()
              })
            }),
          ),
        ),
      )
      |> ignore
    }
  }
  card
}

///|
/// 标签末端的关闭按钮：盖在标签上，点它不会同时点到标签。
fn ts_close_button(
  name : String,
  entity : @ui.Entity[TabsSliderDemo],
) -> @ui.Div {
  let c = @kit.Theme::global().colors
  @ui.div()
  .id("close-\{name}")
  .size(16.0)
  .flex()
  .items_center()
  .justify_center()
  .rounded(4.0)
  .occlude()
  .cursor_pointer()
  .hover(s => s.bg(c.accent).text_color(c.accent_foreground))
  .on_click((_, _, app) => {
    entity.update(app, (this, cx) => {
      let at = this.docs.search(name)
      match at {
        Some(i) => {
          this.docs.remove(i) |> ignore
          if this.doc_selected >= this.docs.length() {
            this.doc_selected = (this.docs.length() - 1).max(0)
          }
          cx.notify()
        }
        None => ()
      }
    })
  })
  .child(@icons.icon(X).size(10.0).alt("关闭 \{name}"))
}

///|
/// 关掉满足 `pick` 的标签，选中项跟着标签走：选中的被关掉时选它前面的。
fn TabsSliderDemo::close_docs(
  self : TabsSliderDemo,
  cx : @ui.Context[TabsSliderDemo],
  pick : (Int32) -> Bool,
) -> Unit {
  let selected_name = self.docs.get(self.doc_selected)
  let kept : Array[String] = []
  for i, name in self.docs {
    if !pick(i) {
      kept.push(name)
    }
  }
  if kept.is_empty() {
    return
  }
  let before = (self.doc_selected - 1).max(0)
  self.docs.clear()
  self.docs.append(kept)
  self.doc_selected = match selected_name {
    Some(name) =>
      match kept.search(name) {
        Some(i) => i
        None => before.min(kept.length() - 1)
      }
    None => 0
  }
  cx.notify()
}

///|
fn TabsSliderDemo::closable(
  self : TabsSliderDemo,
  cx : @ui.Context[TabsSliderDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let card = ts_section(
    "前缀、后缀、最大宽度与右键菜单", "文字前面的图标，后面放关闭按钮；超过最大宽度的文字用省略号截短，前缀后缀保持原大小；右键点标签（或聚焦后按 Shift+F10）打开针对这个标签的菜单",
  )
  let bar = @kit.TabBar::new("docs")
    .w_full()
    .selected_index(self.doc_selected)
    .context_menu((ix, menu, _, _) => {
      let last = ix + 1 >= self.docs.length()
      let only = self.docs.length() <= 1
      menu
      .item(
        @kit.PopupMenuItem::new("关闭").on_click((_, _, app) => {
          entity.update(app, (this, cx) => this.close_docs(cx, i => i == ix))
        }),
      )
      .item(
        @kit.PopupMenuItem::new("关闭其它")
        .disabled(only)
        .on_click((_, _, app) => {
          entity.update(app, (this, cx) => this.close_docs(cx, i => i != ix))
        }),
      )
      .item(
        @kit.PopupMenuItem::new("关闭右侧")
        .disabled(last)
        .on_click((_, _, app) => {
          entity.update(app, (this, cx) => this.close_docs(cx, i => i > ix))
        }),
      )
    })
    .on_click((index, _, app) => {
      entity.update(app, (this, cx) => {
        this.doc_selected = index
        cx.notify()
      })
    })
  for name in self.docs {
    bar.child(
      @kit.Tab::new(name).icon(FileText).suffix(ts_close_button(name, entity)),
    )
    |> ignore
  }
  card.child(ts_line("可关闭", @ui.div().w(520.0).child(bar))) |> ignore
  let long_names = [
    "一个名字特别特别长的标签页.mbt", "short.mbt", "another-quite-long-file-name.mbt",
  ]
  card.child(
    ts_line(
      "最大宽度",
      @ui.div()
      .w(520.0)
      .child(
        @kit.TabBar::new("capped")
        .segmented()
        .max_width(130.0)
        .w_full()
        .selected_index(self.capped_selected)
        .on_click((index, _, app) => {
          entity.update(app, (this, cx) => {
            this.capped_selected = index
            cx.notify()
          })
        })
        .children(long_names.map(name => @kit.Tab::new(name).icon(File))),
      ),
    ),
  )
  |> ignore
  card
}

///|
fn TabsSliderDemo::overflow(
  self : TabsSliderDemo,
  cx : @ui.Context[TabsSliderDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let card = ts_section(
    "放不下时：滚动", "鼠标滚轮横向滚动标签条；点到被裁掉的标签会连同旁边一点滚进来；右边的菜单按钮列出全部标签，选一项和点标签一样",
  )
  let scroll = self.many_scroll
  card.child(
    ts_line(
      "Tab",
      @ui.div()
      .w(520.0)
      .child(
        @kit.TabBar::new("many")
        .w_full()
        .track_scroll(scroll)
        .selected_index(self.many_selected)
        .menu(true)
        .on_click((index, _, app) => {
          entity.update(app, (this, cx) => {
            this.many_selected = index
            cx.notify()
          })
        })
        .children(
          [
            "首页", "组件", "主题", "动画", "布局", "文本", "图片",
            "列表", "表格", "对话框", "菜单", "设置",
          ].map(name => @kit.Tab::new(name).w(84.0)),
        ),
      ),
    ),
  )
  |> ignore
  card.child(
    ts_line(
      "位置",
      @ui.div()
      .text_size(@kit.rem(0.75))
      .text_color(@kit.Theme::global().colors.muted_foreground)
      .child(
        "滚动 \{scroll.offset().to_int()} / \{scroll.max_offset().to_int()} 像素",
      ),
    ),
  )
  |> ignore
  card
}

///|
fn TabsSliderDemo::sliders(
  self : TabsSliderDemo,
  cx : @ui.Context[TabsSliderDemo],
) -> @ui.Div {
  let entity = cx.entity()
  let card = ts_section(
    "滑块", "拖动或点轨道；Tab 聚焦后方向键走一步、翻页键走十步、Home End 到两端；松开鼠标、每次按键后“提交”",
  )
  let theme = @kit.Theme::global()
  let muted = theme.colors.muted_foreground
  // 单值，步长 5
  card.child(
    @kit.h_flex()
    .gap(12.0)
    .child(ts_caption("单值"))
    .child(
      @ui.div()
      .w(400.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("volume")
        .a11y_label("单值")
        .value(self.volume)
        .step(5.0)
        .on_change((v, _, app) => {
          entity.update(app, (this, cx) => {
            this.volume = v
            cx.notify()
          })
        })
        .on_release((v, _, app) => {
          entity.update(app, (this, cx) => {
            this.committed = v
            cx.notify()
          })
        }),
      ),
    )
    .child(
      ts_readout(
        "\{self.volume.to_int()}（提交 \{self.committed.to_int()}）",
      ),
    ),
  )
  |> ignore
  // 范围
  card.child(
    @kit.h_flex()
    .gap(12.0)
    .child(ts_caption("范围"))
    .child(
      @ui.div()
      .w(400.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("range")
        .a11y_label("范围")
        .range(self.range_start, self.range_end)
        .on_range_change((a, b, _, app) => {
          entity.update(app, (this, cx) => {
            this.range_start = a
            this.range_end = b
            cx.notify()
          })
        }),
      ),
    )
    .child(
      ts_readout("\{self.range_start.to_int()} – \{self.range_end.to_int()}"),
    ),
  )
  |> ignore
  // 反向填充
  card.child(
    @kit.h_flex()
    .gap(12.0)
    .child(ts_caption("反向"))
    .child(
      @ui.div()
      .w(400.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("remaining")
        .a11y_label("反向")
        .value(self.remaining)
        .reverse()
        .on_change((v, _, app) => {
          entity.update(app, (this, cx) => {
            this.remaining = v
            cx.notify()
          })
        }),
      ),
    )
    .child(ts_readout("剩余 \{(100.0 - self.remaining).to_int()}")),
  )
  |> ignore
  // 对数映射
  card.child(
    @kit.h_flex()
    .gap(12.0)
    .child(ts_caption("对数"))
    .child(
      @ui.div()
      .w(400.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("frequency")
        .a11y_label("频率")
        .min(20.0)
        .max(20000.0)
        .step(0.0)
        .mapping(Logarithmic)
        .value(self.frequency)
        .on_change((v, _, app) => {
          entity.update(app, (this, cx) => {
            this.frequency = v
            cx.notify()
          })
        }),
      ),
    )
    .child(ts_readout("\{self.frequency.to_int()} Hz")),
  )
  |> ignore
  // 自定义颜色和圆角
  card.child(
    @kit.h_flex()
    .gap(12.0)
    .child(ts_caption("自定义"))
    .child(
      @ui.div()
      .w(190.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("custom-red")
        .a11y_label("自定义红色")
        .value(70.0)
        .bar_color(@scene.rgb(0xDC2626U))
        .thumb_color(@scene.rgb(0xFEE2E2U))
        .radius(0.0),
      ),
    )
    .child(
      @ui.div()
      .w(190.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("custom-green")
        .a11y_label("自定义绿色范围")
        .range(20.0, 60.0)
        .bar_color(@scene.rgb(0x16A34AU))
        .radius(3.0),
      ),
    ),
  )
  |> ignore
  // 禁用
  card.child(
    @kit.h_flex()
    .gap(12.0)
    .child(ts_caption("禁用"))
    .child(
      @ui.div()
      .w(190.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("off").a11y_label("禁用").value(45.0).disabled(true),
      ),
    )
    .child(
      @ui.div()
      .w(190.0)
      .min_w(0.0)
      .child(
        @kit.Slider::new("off-range")
        .a11y_label("禁用范围")
        .range(20.0, 60.0)
        .disabled(true),
      ),
    ),
  )
  |> ignore
  // 竖向
  let verticals = @kit.h_flex().flex_wrap().gap(36.0).items_center()
  // 竖向的滑块在横排的容器里会按 flex_1 撑宽，包一层固定宽度
  let slot = (slider : @kit.Slider) => {
    @ui.div().w(24.0).flex_none().child(slider)
  }
  verticals.child(ts_caption("竖向")) |> ignore
  verticals.child(
    slot(
      @kit.Slider::new("v-single")
      .a11y_label("竖向单值")
      .vertical()
      .value(self.vertical)
      .on_change((v, _, app) => {
        entity.update(app, (this, cx) => {
          this.vertical = v
          cx.notify()
        })
      }),
    ),
  )
  |> ignore
  verticals.child(
    slot(
      @kit.Slider::new("v-range")
      .a11y_label("竖向范围")
      .vertical()
      .range(self.vertical_start, self.vertical_end)
      .on_range_change((a, b, _, app) => {
        entity.update(app, (this, cx) => {
          this.vertical_start = a
          this.vertical_end = b
          cx.notify()
        })
      }),
    ),
  )
  |> ignore
  verticals.child(
    slot(
      @kit.Slider::new("v-reverse")
      .a11y_label("竖向反向")
      .vertical()
      .value(35.0)
      .reverse(),
    ),
  )
  |> ignore
  verticals.child(
    slot(
      @kit.Slider::new("v-off")
      .a11y_label("竖向禁用")
      .vertical()
      .value(55.0)
      .disabled(true),
    ),
  )
  |> ignore
  verticals.child(
    @ui.div()
    .text_size(@kit.rem(0.75))
    .text_color(muted)
    .child(
      "单值 \{self.vertical.to_int()}，范围 \{self.vertical_start.to_int()}–\{self.vertical_end.to_int()}",
    ),
  )
  |> ignore
  card.child(verticals) |> ignore
  card
}

///|
pub impl @ui.Render for TabsSliderDemo with fn render(self, _window, cx) {
  let c = @kit.Theme::global().colors
  let rtl = @ui.LayoutDirection::global(cx.app()).is_rtl()
  // 布局方向是整个应用的设置：标签栏、滑块都跟着它镜像
  let direction = @kit.h_flex()
    .justify_end()
    .child(
      @kit.Switch::new("rtl")
      .label("从右到左")
      .label_side(Left)
      .checked(rtl)
      .on_click((next, _, app) => {
        @ui.LayoutDirection::set_global(if next { Rtl } else { Ltr }, app)
      }),
    )
  @kit.v_flex()
  .size_full()
  .gap(16.0)
  .p(20.0)
  .bg(c.background)
  .text_color(c.foreground)
  .child(direction)
  .child(self.variants(cx))
  .child(self.sizes(cx))
  .child(self.closable(cx))
  .child(self.overflow(cx))
  .child(self.sliders(cx))
  .into_any()
}
