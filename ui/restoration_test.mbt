///|
/// 从 `saved` 恢复的新应用。
fn revived(saved : String) -> @ui.App {
  let app = @ui.App::new()
  app.restore_state(saved)
  app
}

///|
test "恢复：保存最新值，每个值取一次，没取走的下次原样保存，取消登记的不保存" {
  let app = @ui.App::new()
  assert_eq(app.saved_state(), "")
  let draft = Ref("一")
  app.restorable("draft", () => Some(Json::string(draft.val))) |> ignore
  app.restorable("page", () => Some(Json::number(3.0))) |> ignore
  app.restorable("empty", () => None) |> ignore
  let gone = app.restorable("gone", () => Some(Json::number(1.0)))
  gone.unsubscribe()
  draft.val = "“二”\n🎈"
  let next = revived(app.saved_state())
  assert_eq(next.take_restored("draft"), Some(Json::string("“二”\n🎈")))
  assert_eq(next.take_restored("draft"), None)
  assert_eq(next.take_restored("empty"), None)
  assert_eq(next.take_restored("gone"), None)
  // page 还没有人取：再次被回收后仍在；登记了同一个键时以新值为准
  let last = revived(next.saved_state())
  assert_eq(last.take_restored("page"), Some(Json::number(3.0)))
  let again = revived(app.saved_state())
  again.restorable("page", () => Some(Json::number(4.0))) |> ignore
  assert_eq(
    revived(again.saved_state()).take_restored("page"),
    Some(Json::number(4.0)),
  )
}

///|
test "恢复：同一个键换了登记的人之后，旧的取消不影响新的；实体释放后不再保存" {
  let app = @ui.App::new()
  let old = app.restorable("k", () => Some(Json::string("旧")))
  let entity = app.new_entity(cx => {
    cx.restorable("k", value => Some(Json::string(value))) |> ignore
    "新"
  })
  old.unsubscribe()
  assert_eq(
    revived(app.saved_state()).take_restored("k"),
    Some(Json::string("新")),
  )
  app.release(entity)
  assert_eq(app.saved_state(), "")
}

///|
test "恢复：损坏的、版本不认识的、形状不对的当作没有" {
  for
    text in [
      "", "{", "[]", "null", "{\"version\":1}", "{\"version\":2,\"state\":{\"k\":1}}",
      "{\"version\":\"1\",\"state\":{\"k\":1}}", "{\"version\":1,\"state\":[1]}",
      "{\"version\":1,\"state\":{\"k\":1}",
    ] {
    assert_eq(revived(text).take_restored("k"), None)
  }
  assert_eq(
    revived("{\"version\":1,\"state\":{\"k\":1}}").take_restored("k"),
    Some(Json::number(1.0)),
  )
}

///|
test "恢复：超出上限时去掉最大的几项，其余照常保存" {
  let app = @ui.App::new()
  app.restorable("small", () => Some(Json::string("留下"))) |> ignore
  app.restorable("huge", () => Some(Json::string("长".repeat(70000))))
  |> ignore
  app.restorable("big", () => Some(Json::string("a".repeat(40000)))) |> ignore
  app.restorable("mid", () => Some(Json::string("b".repeat(30000)))) |> ignore
  let saved = app.saved_state()
  assert_true(saved.length() <= 65536)
  let next = revived(saved)
  assert_eq(next.take_restored("huge"), None)
  assert_eq(next.take_restored("big"), None)
  assert_eq(next.take_restored("small"), Some(Json::string("留下")))
  assert_true(next.take_restored("mid") is Some(_))
}

///|
/// 登记了滚动状态的实体，`register` 在构造函数里调用。
fn holder(app : @ui.App, register : (@ui.Context[Unit]) -> Unit) -> Unit {
  app.new_entity(cx => register(cx)) |> ignore
}

///|
fn scroll_page(scroll : @ui.ScrollHandle, height : Float) -> @ui.AnyElement {
  @ui.div()
  .size_full()
  .overflow_y_scroll(scroll)
  .child(@ui.div().h(height))
  .into_any()
}

///|
test "恢复滚动：第一帧就在原处；内容晚到时跟过去，用户滚过或等久了不再动" {
  let app = @ui.App::new()
  let scroll = @ui.ScrollHandle::new()
  holder(app, cx => scroll.restorable("s", cx))
  let window = @ui.Window::new(app)
  window.draw(scroll_page(scroll, 1000.0), 200.0, 100.0, 1.0)
  scroll.scroll_to(600.0)
  let saved = app.saved_state()
  let start = () => {
    let app = revived(saved)
    let now = Ref(0.0)
    app.set_clock(() => now.val)
    let scroll = @ui.ScrollHandle::new()
    holder(app, cx => scroll.restorable("s", cx))
    let window = @ui.Window::new(app)
    (
      app,
      now,
      scroll,
      height => {
        window.draw(scroll_page(scroll, height), 200.0, 100.0, 1.0)
        scroll.offset()
      },
      window,
    )
  }
  let (_, _, _, draw, _) = start()
  assert_eq(draw(1000.0), 600.0)
  // 内容只加载了一部分：先到头，又被回收时存的仍是原来的位置，加载完再过去
  let (app, _, _, draw, _) = start()
  assert_eq(draw(300.0), 200.0)
  let partial = revived(app.saved_state()).take_restored("s")
  assert_true(partial is Some({ "y": Number(600, ..), .. }))
  assert_eq(draw(1000.0), 600.0)
  // 恢复完以后内容变短再变长，不再跳回去
  assert_eq(draw(300.0), 200.0)
  assert_eq(draw(1000.0), 200.0)
  let (_, _, _, draw, window) = start()
  draw(300.0) |> ignore
  wheel_at(window, 10.0, 10.0, 50.0)
  assert_eq(draw(1000.0), 150.0)
  let (_, now, _, draw, _) = start()
  draw(300.0) |> ignore
  now.val = 6000.0
  assert_eq(draw(1000.0), 200.0)
  // 应用自己指定了位置
  let (_, _, scroll, draw, _) = start()
  scroll.scroll_to(10.0)
  assert_eq(draw(1000.0), 10.0)
}

///|
test "恢复列表：回到原来那一项里的位置，数据晚到也一样；贴着末尾的仍贴着末尾" {
  let heights = Array::makei(40, i => Float::from_int(20 + i % 3 * 10))
  let first = @ui.App::new()
  let window = @ui.Window::new(first)
  let state = @ui.ListState::new(40)
  holder(first, cx => state.restorable("l", cx))
  draw_list(window, state, heights) |> ignore
  wheel_at(window, 10.0, 10.0, -315.0)
  // 滚过去时路过的项也会构建，看最下面的一项
  let last = draw_list(window, state, heights).last().unwrap()
  let y = item_y(window, last)
  let saved = first.saved_state()
  // 数据加载完才有项
  let app = revived(saved)
  let window = @ui.Window::new(app)
  let state = @ui.ListState::new(0)
  holder(app, cx => state.restorable("l", cx))
  assert_eq(draw_list(window, state, heights), [])
  state.reset(40)
  assert_eq(draw_list(window, state, heights).last(), Some(last))
  assert_eq(item_y(window, last), y)
  let bottom = @ui.ListState::new(40, alignment=Bottom)
  holder(app, cx => bottom.restorable("chat", cx))
  draw_list(window, bottom, heights) |> ignore
  let app = revived(app.saved_state())
  let state = @ui.ListState::new(40, alignment=Bottom)
  holder(app, cx => state.restorable("chat", cx))
  assert_true(state.is_following_tail())
}

///|
test "恢复网格：列数变了仍停在原来的那一行" {
  let grid = (window : @ui.Window, state : @ui.GridState, columns : Int32) => {
    window.draw(
      @ui.uniform_grid(
        @ui.div().size_full(),
        state,
        100,
        Count(columns),
        Fixed(40.0),
        i => @ui.div().size_full().bg(color(i.reinterpret_as_uint())),
      ),
      200.0,
      100.0,
      1.0,
    )
  }
  let app = @ui.App::new()
  let state = @ui.GridState::new()
  holder(app, cx => state.restorable("g", cx))
  let window = @ui.Window::new(app)
  grid(window, state, 2)
  // 第 10 行（格子 20、21）滚出去一半
  state.scroll().scroll_to(420.0)
  grid(window, state, 2)
  let app = revived(app.saved_state())
  let state = @ui.GridState::new()
  holder(app, cx => state.restorable("g", cx))
  let window = @ui.Window::new(app)
  grid(window, state, 4)
  assert_eq(state.first_visible(), 20)
  assert_eq(state.scroll().offset(), 220.0)
}

///|
test "恢复输入框：文字和选区都在，撤销不会退回空白；越界的选区收回来" {
  let app = @ui.App::new()
  let make = (app : @ui.App, key : String) => {
    app.new_entity(cx => {
      let input = @ui.TextInput::new(cx, multiline=true)
      input.restorable(key, cx)
      input
    })
  }
  let input = make(app, "draft")
  input.update(app, (input, cx) => {
    input.replace_text_in_range(None, "第一行\n🎈草稿", cx)
  })
  let window = @ui.Window::new(app)
  window.set_root(input)
  window.render_root(300.0, 100.0, 1.0) |> ignore
  input.read(app).focus_handle().focus(window)
  window.render_root(300.0, 100.0, 1.0) |> ignore
  window.dispatch_key_down({
    keystroke: @ui.Keystroke::parse("shift-left"),
    is_held: false,
  })
  |> ignore
  let selected = input.read(app).selected_range()
  assert_eq(selected, (7, 8))
  let next = revived(app.saved_state())
  let input = make(next, "draft")
  assert_eq(input.read(next).text(), "第一行\n🎈草稿")
  assert_eq(input.read(next).selected_range(), selected)
  input.update(next, (input, cx) => input.undo(cx))
  assert_eq(input.read(next).text(), "第一行\n🎈草稿")
  // 选区越界、落在代理对中间、类型不对
  let next = revived(
    "{\"version\":1,\"state\":{\"a\":{\"text\":\"🎈b\",\"start\":1,\"end\":99},\"b\":{\"text\":3},\"c\":\"x\",\"d\":{\"text\":\"ab\",\"start\":\"1\",\"end\":-5}}}",
  )
  let a = make(next, "a")
  assert_eq(a.read(next).selected_range(), (0, 3))
  assert_eq(make(next, "b").read(next).text(), "")
  assert_eq(make(next, "c").read(next).text(), "")
  assert_eq(make(next, "d").read(next).selected_range(), (0, 2))
}

///|
test "恢复输入框：密码和一次性验证码不保存" {
  let app = @ui.App::new()
  let secret = (app : @ui.App, one_time_code : Bool) => {
    app.new_entity(cx => {
      let input = @ui.TextInput::new(
        cx,
        keyboard_type=if one_time_code { Number } else { Password },
        one_time_code~,
      )
      input.restorable("\{one_time_code}", cx)
      input
    })
  }
  for one_time_code in [false, true] {
    secret(app, one_time_code).update(app, (input, cx) => {
      input.set_text("123456", cx)
    })
  }
  assert_eq(app.saved_state(), "")
}
