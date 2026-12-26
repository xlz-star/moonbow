# A complete app

A task list: text field, Enter to add, checkboxes, a confirmation dialog, dark mode, tests and a rendered PNG. Created with `mb create tasks --platforms desktop`, then `app/` replaced. It also builds for the web unchanged after `mb create --platforms web .`.

`app/moon.pkg`

```moonbit
import {
  "xlz-star/moonbow/kit",
  "xlz-star/moonbow/scene",
  "xlz-star/moonbow/ui",
}

import {
  "xlz-star/moonbow/testing",
  "xlz-star/moonbow/testing/golden",
} for "wbtest"

supported_targets = "native"
```

`app/tasks.mbt`

```moonbit
///|
/// Bound to Enter while focus is inside `key_context("Tasks")`.
let add_task : @ui.Action = @ui.action("tasks::Add")

///|
/// Window color before the first frame. Every platform entry reads it.
pub let background : @scene.Rgba = @scene.rgb(0xFFFFFFU)

///|
/// Key bindings. Tests pass it to `@testing.run`.
fn setup(app : @ui.App) -> Unit {
  @kit.setup(app)
  app.bind_keys([@ui.KeyBinding::new("enter", add_task, context="Tasks")])
}

///|
/// Every platform entry calls this, so setup belongs here and not in `main`.
pub fn mount(window : @ui.Window, app : @ui.App) -> Unit {
  setup(app)
  @kit.Theme::follow_system(window) |> ignore
  let tasks = app.new_entity(Tasks::new)
  // `Root` hosts dialogs and sheets. Without it `open_dialog` has nowhere to draw.
  window.set_root(app.new_entity(_ => @kit.Root::from_view(tasks)))
}

///|
priv struct Task {
  id : Int32
  title : String
  mut done : Bool
}

///|
priv struct Tasks {
  input : @ui.Entity[@ui.TextInput]
  scroll : @ui.ScrollHandle
  tasks : Array[Task]
  mut next_id : Int32
}

///|
fn Tasks::new(cx : @ui.Context[Tasks]) -> Tasks {
  {
    input: cx.new_entity(cx => {
      @ui.TextInput::new(cx, placeholder="New task", style_fn=() => {
        @kit.input_style()
      })
    }),
    scroll: @ui.ScrollHandle::new(),
    tasks: [],
    next_id: 0,
  }
}

///|
fn Tasks::add(self : Tasks, cx : @ui.Context[Tasks]) -> Unit {
  let app = cx.app()
  let title = self.input.read(app).text().trim().to_owned()
  guard !title.is_empty() else { return }
  self.tasks.push({ id: self.next_id, title, done: false, })
  self.next_id += 1
  self.input.update(app, (input, cx) => input.set_text("", cx))
  cx.notify()
}

///|
fn task_row(task : Task, cx : @ui.Context[Tasks]) -> @ui.Div {
  let this = cx.entity()
  @kit.h_flex()
  .id("task-\{task.id}")
  .justify_between()
  .gap(8.0)
  .child(
    @kit.Checkbox::new("done-\{task.id}")
    .label(task.title)
    .checked(task.done)
    .on_click(
      cx.listener((_, done : Bool, _, cx) => {
        task.done = done
        cx.notify()
      }),
    ),
  )
  .child(
    @kit.Button::new("delete-\{task.id}")
    .icon(X)
    .a11y_label("Delete \{task.title}")
    .ghost()
    .small()
    .on_click((window, _) => {
      @kit.open_alert_dialog(window, (alert, _, _) => {
        alert
        .title("Delete this task?")
        .description(task.title)
        .confirm()
        .ok_text("Delete")
        .ok_variant(Danger)
        .on_ok((_, _, app) => {
          this.update(app, (state, cx) => {
            state.tasks.retain(other => other.id != task.id)
            cx.notify()
          })
          true
        })
      })
      |> ignore
    }),
  )
}

///|
impl @ui.Render for Tasks with fn render(self, window, cx) {
  let theme = @kit.Theme::global()
  window.set_background(theme.colors.background)
  if window.focused_id() is None {
    self.input.read(cx.app()).focus_handle().focus(window)
  }
  let list = @kit.v_flex()
    .flex_1()
    .min_h(0.0)
    .gap(8.0)
    .overflow_y_scroll(self.scroll)
  for task in self.tasks {
    list.child(task_row(task, cx)) |> ignore
  }
  @kit.v_flex()
  .size_full()
  .p(16.0)
  .gap(12.0)
  .bg(theme.colors.background)
  .text_color(theme.colors.foreground)
  .text_size(@kit.rem(0.875))
  .key_context("Tasks")
  .on_action(add_task, cx.handler((this, _, cx) => this.add(cx)))
  .child(
    @kit.h_flex()
    .gap(8.0)
    .child(@ui.div().flex_1().min_w(0.0).child(self.input))
    .child(
      @kit.Button::new("add")
      .label("Add")
      .primary()
      .on_click(cx.handler((this, _, cx) => this.add(cx))),
    ),
  )
  .child(list)
  .into_any()
}
```

`app/tasks_wbtest.mbt`

```moonbit
///|
test "adds with Enter, completes, deletes after confirming" {
  @testing.run(setup~, t => {
    let tasks = t.app().new_entity(Tasks::new)
    t.mount(_ => @kit.Root::from_view(tasks)) |> ignore
    t.type_text("Buy milk")
    t.press("enter")
    t.type_text("Write docs")
    t.tap(@testing.by_id("add"))
    assert_eq(t.read(tasks).tasks.map(task => task.title), [
      "Buy milk", "Write docs",
    ])
    t.tap(@testing.by_text("Buy milk"))
    assert_true(t.read(tasks).tasks[0].done)
    t.semantic_tap(@testing.by_role(Button, name="Delete Buy milk"))
    t.pump_and_settle()
    t.expect_one(@testing.by_text("Delete this task?"))
    t.tap(@testing.by_text("Delete"))
    t.pump_and_settle()
    assert_eq(t.read(tasks).tasks.map(task => task.title), ["Write docs"])
    t.expect_accessible()
  })
}

///|
test "looks right" {
  @testing.run(setup~, width=420.0, height=300.0, fonts=System, t => {
    let tasks = t.app().new_entity(Tasks::new)
    t.mount(_ => @kit.Root::from_view(tasks)) |> ignore
    for title in ["Buy milk", "Write docs"] {
      t.type_text(title)
      t.press("enter")
    }
    @golden.expect_matches(t, "tasks.png")
  })
}
```

`main/main.mbt` stays as generated. It reads `@app.background` and calls `@app.mount`.

## Things to notice

- The dialog callback runs outside the view's own update, so it goes through the entity handle: `this.update(app, ...)`. Event handlers wrapped in `cx.handler` or `cx.listener` are already inside an update and change `this` directly.
- `on_ok` returns `true` to close the dialog.
- `Tasks::new` is passed as a function, because creating child entities needs the `Context`.
- The view and the test both use `setup`, so shortcuts work the same in both.
- `tasks.png` does not exist on the first run. See "Test without a window" in SKILL.md.
