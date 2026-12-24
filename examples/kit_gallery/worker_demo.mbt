// 后台计算的演示：处理函数在工作端里执行（手机上是线程，桌面上是另一个进程，浏览器里是 Web
// Worker），界面照常响应。上半页是一段长计算，能看进度、取消，也能让工作端崩溃；下半页解析一大段
// JSON，结果以紧凑的表传回来，列表画到哪一行才解出哪一行的文字。

///|
/// 工作端里的一位客户。
priv struct Customer {
  name : String
  city : String
  orders : Int32
}

///|
/// 画廊在工作端里执行的处理函数。各平台入口的 main 第一句把它交给 `@worker.serve`。
pub fn register_workers(registry : @worker.Registry) -> Unit {
  // 解析出来的数据留在工作端里，搜索时不用再传过来
  let people : Ref[Array[Customer]] = Ref([])
  registry.handle("people.parse", (input, _) => {
    let source = sample_json(@string.parse_int(@utf8.decode(input)))
    let parsed = []
    guard @json.parse(source) is Array(items) else {
      fail("应该是一个数组")
    }
    for item in items {
      guard item
        is Object(
          {
            "name": String(name),
            "city": String(city),
            "orders": Number(orders, ..),
            ..
          },
        ) else {
        fail("缺少字段：\{item.stringify()}")
      }
      parsed.push({ name, city, orders: orders.to_int(), })
    }
    people.val = parsed
    customer_table(parsed)
  })
  registry.handle("people.search", (input, request) => {
    let query = @utf8.decode(input)
    let found = []
    for i, person in people.val {
      // 查得勤没有意义，每一千行看一次
      if i % 1000 == 0 && request.is_canceled() {
        break
      }
      if person.name.contains(query) || person.city.contains(query) {
        found.push(person)
      }
    }
    customer_table(found)
  })
  registry.handle("primes.count", (input, request) => {
    let limit = @string.parse_int(@utf8.decode(input))
    @utf8.encode("\{count_primes(limit, request)}")
  })
  registry.handle("crash", (_, _) => abort("演示用的崩溃"))
}

///|
/// 演示里没有服务器，就地生成一份，相当于收到的响应。
fn sample_json(rows : Int32) -> String {
  let families = ["林", "周", "陈", "许", "顾", "宋", "沈", "陆"]
  let names = [
    "小满", "知行", "安然", "北辰", "清和", "屿", "望舒",
  ]
  let cities = ["上海", "成都", "杭州", "西安", "厦门"]
  let out = StringBuilder()
  out.write_char('[')
  for i in 0..<rows {
    if i > 0 {
      out.write_char(',')
    }
    let name = families[i % 8] + names[i / 8 % 7]
    out.write_string(
      "{\"id\":\{i},\"name\":\"\{name}\",\"city\":\"\{cities[i % 5]}\",\"orders\":\{i * 37 % 500},\"tags\":[\"vip\",\"新客\"],\"note\":\"第 \{i} 位客户\"}",
    )
  }
  out.write_char(']')
  out.to_string()
}

///|
fn customer_table(people : Array[Customer]) -> Bytes {
  let writer = @worker.TableWriter::new([Text, Text, Int])
  for person in people {
    writer.text(person.name)
    writer.text(person.city)
    writer.int(person.orders.to_int64())
  }
  writer.finish()
}

///|
/// `limit` 以内有多少个质数，每算完百分之一回报一次进度。取消后提前返回。
fn count_primes(limit : Int32, request : @worker.Request) -> Int32 {
  let step = (limit / 100).max(1)
  let small = []
  let mut count = 0
  for n in 2..<=limit {
    if n % step == 0 {
      if request.is_canceled() {
        break
      }
      request.progress(@utf8.encode("\{n / step}"))
    }
    let mut prime = true
    for p in small {
      if p * p > n {
        break
      }
      if n % p == 0 {
        prime = false
        break
      }
    }
    if prime {
      count += 1
      // 只要能整除到 limit 的平方根
      if n <= 46340 {
        small.push(n)
      }
    }
  }
  count
}

///|
pub struct WorkerDemo {
  /// 长计算和数据各用一个工作端：计算时照样能搜索
  compute : @worker.Pool
  data : @worker.Pool
  limit : Int32
  rows : Int32
  mut running : @worker.Call?
  mut percent : Int32
  mut status : String
  /// 主线程两次定时之间最长隔了多久，卡住时会变大
  mut last_tick : Double
  mut longest_gap : Double
  mut table : @worker.Table?
  mut loading : @worker.Call?
  mut list_status : String
  query : @ui.Entity[@ui.TextInput]
  mut searched : String
  scroll : @ui.ScrollHandle
}

///|
/// `limit` 是数质数的范围，`rows` 是 JSON 的记录数，测试用小的。
pub fn WorkerDemo::new(
  cx : @ui.Context[WorkerDemo],
  limit~ : Int32 = 60000000,
  rows~ : Int32 = 50000,
) -> WorkerDemo {
  let app = cx.app()
  let query = cx.new_entity(input => {
    @ui.TextInput::new(input, placeholder="按姓名或城市搜索", style_fn=() => {
      @kit.input_style()
    })
  })
  cx.observe(query, (this, query, cx) => {
    let text = query.read(cx.app()).text()
    if text != this.searched && this.table is Some(_) {
      this.searched = text
      this.load("people.search", text, cx)
    }
  })
  |> ignore
  cx.on_release((this, _) => {
    this.compute.close()
    this.data.close()
  })
  |> ignore
  {
    compute: @worker.Pool::new(app, on_crash=(_, _) => ()),
    data: @worker.Pool::new(app),
    limit,
    rows,
    running: None,
    percent: 0,
    status: "还没有开始",
    last_tick: 0.0,
    longest_gap: 0.0,
    table: None,
    loading: None,
    list_status: "点“解析 JSON”，在后台生成并解析 \{rows} 条记录",
    query,
    searched: "",
    scroll: @ui.ScrollHandle::new(),
  }
}

///|
/// 在后台计算，期间每 16 毫秒看一次主线程有没有被占住。
fn WorkerDemo::compute(
  self : WorkerDemo,
  name : String,
  cx : @ui.Context[WorkerDemo],
) -> Unit {
  let this = cx.weak_entity()
  let started = cx.app().now()
  self.percent = 0
  self.status = "正在计算"
  self.last_tick = started
  self.longest_gap = 0.0
  let limit = self.limit
  self.running = Some(
    self.compute.call(
      name,
      @utf8.encode("\{limit}"),
      (result, app) => {
        this.update(app, (this, cx) => {
          this.measure(cx.app().now())
          this.running = None
          let seconds = ((cx.app().now() - started) / 100.0).round() / 10.0
          this.status = match result {
            Ok(count) =>
              "\{limit} 以内有 \{@utf8.decode_lossy(count)} 个质数，用了 \{seconds} 秒"
            Err(error) => "\{error}"
          }
          cx.notify()
        })
      },
      on_progress=(percent, app) => {
        this.update(app, (this, cx) => {
          this.percent = @string.parse_int(@utf8.decode_lossy(percent)) catch {
            _ => this.percent
          }
          cx.notify()
        })
      },
    ),
  )
  watch_main_thread(this, cx.app())
  cx.notify()
}

///|
fn watch_main_thread(this : @ui.WeakEntity[WorkerDemo], app : @ui.App) -> Unit {
  app.after(16.0, app => {
    this.update(app, (demo, _) => {
      demo.measure(app.now())
      if demo.running is Some(_) {
        watch_main_thread(this, app)
      }
    })
  })
  |> ignore
}

///|
fn WorkerDemo::measure(self : WorkerDemo, now : Double) -> Unit {
  self.longest_gap = self.longest_gap.max(now - self.last_tick)
  self.last_tick = now
}

///|
fn WorkerDemo::cancel(self : WorkerDemo, cx : @ui.Context[WorkerDemo]) -> Unit {
  if self.running is Some(call) {
    call.cancel()
    self.running = None
    self.status = "在 \{self.percent}% 时取消"
    cx.notify()
  }
}

///|
/// 换掉列表的内容。新的请求取消上一个还没回来的，输入得快时只有最后一次有用。
fn WorkerDemo::load(
  self : WorkerDemo,
  name : String,
  input : String,
  cx : @ui.Context[WorkerDemo],
) -> Unit {
  if self.loading is Some(call) {
    call.cancel()
  }
  let this = cx.weak_entity()
  self.list_status = "正在读取"
  self.loading = Some(
    self.data.call(name, @utf8.encode(input), (result, app) => {
      this.update(app, (this, cx) => {
        this.loading = None
        try {
          let table = @worker.Table::open(result.unwrap_or_error())
          this.list_status = "\{table.rows()} 条记录"
          this.table = Some(table)
          this.scroll.scroll_to(0.0)
        } catch {
          error => this.list_status = "\{error}"
        }
        cx.notify()
      })
    }),
  )
  cx.notify()
}

///|
pub impl @ui.Render for WorkerDemo with fn render(self, _window, cx) {
  let c = @kit.Theme::global().colors
  let entity = cx.entity()
  let on = (action : (WorkerDemo, @ui.Context[WorkerDemo]) -> Unit) => {
    (_ : @ui.Window, app : @ui.App) => {
      entity.update(app, (this, cx) => action(this, cx))
    }
  }
  let busy = self.running is Some(_)
  let gap = self.longest_gap.round().to_int()
  let compute = section(
      "长时间计算", "数质数，占满一个核几秒到十几秒。期间图标应当一直转，页面能照常滚动、点击",
    )
    .child(
      @kit.h_flex()
      .flex_wrap()
      .gap(8.0)
      .child(
        @kit.Button::new("worker-start")
        .label("开始计算")
        .primary()
        .disabled(busy)
        .on_click(on((this, cx) => this.compute("primes.count", cx))),
      )
      .child(
        @kit.Button::new("worker-cancel")
        .label("取消")
        .outline()
        .disabled(!busy)
        .on_click(on((this, cx) => this.cancel(cx))),
      )
      .child(
        @kit.Button::new("worker-crash")
        .label("让工作端崩溃")
        .outline()
        .disabled(busy)
        .on_click(on((this, cx) => this.compute("crash", cx))),
      ),
    )
    .child(
      @kit.Progress::new("worker-progress")
      .a11y_label("计算进度")
      .value(Float::from_int(self.percent)),
    )
    .child(
      @kit.h_flex()
      .gap(8.0)
      .min_h(24.0)
      .children(if busy { [@kit.Spinner::new()] } else { [] })
      .child(@ui.div().flex_1().min_w(0.0).child(self.status)),
    )
    .child(
      @ui.div()
      .text_color(c.muted_foreground)
      .child("主线程最长隔 \{gap} 毫秒响应一次，50 以内正常"),
    )
  let table = self.table
  let rows = match table {
    Some(table) => table.rows()
    None => 0
  }
  let list = @ui.uniform_list(
    @ui.div().h(320.0).w_full(),
    self.scroll,
    rows,
    36.0,
    (start, end) => {
      guard table is Some(table) else { return [] }
      Array::makei(end - start, i => {
        let row = start + i
        @kit.h_flex()
        .h(36.0)
        .w_full()
        .gap(12.0)
        .border_b(1.0)
        .border_color(c.border)
        .child(@ui.div().flex_1().min_w(0.0).child(table.text(row, 0)))
        .child(
          @ui.div().text_color(c.muted_foreground).child(table.text(row, 1)),
        )
        .child(@ui.div().child("\{table.int(row, 2)} 单"))
        .into_any()
      })
    },
  )
  let data = section(
      "解析 JSON", "解析、搜索都在后台，数据留在工作端里；列表画到哪一行才解出那一行",
    )
    .child(
      @kit.h_flex()
      .flex_wrap()
      .gap(8.0)
      .child(
        @kit.Button::new("worker-parse")
        .label("解析 JSON")
        .primary()
        .on_click(
          on((this, cx) => {
            this.searched = this.query.read(cx.app()).text()
            this.load("people.parse", "\{this.rows}", cx)
          }),
        ),
      )
      .child(@ui.div().flex_1().min_w(180.0).child(@ui.view(self.query))),
    )
    .child(@ui.div().text_color(c.muted_foreground).child(self.list_status))
    .child(list)
  @kit.v_flex().p(16.0).gap(16.0).child(compute).child(data).into_any()
}
