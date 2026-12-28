///|
/// 软键盘弹出、收起后的尺寸是否正确，用法见 `run.sh`。
///
/// 轮流聚焦三种输入框再收起：普通键盘、带“完成”工具栏的数字键盘、带“下一项”工具栏的
/// 小数键盘。收起的同时换到没有输入框的页面，和应用里提交后跳转一样。
struct Probe {
  inputs : Array[@ui.Entity[@ui.TextInput]]
  /// 正在显示的输入框，`None` 是没有输入框的页面
  mut shown : Int32?
}

///|
impl @ui.Render for Probe with fn render(self, _window, _cx) {
  let root = @ui.div().size_full().pt(100.0).px(20.0).bg(@scene.rgb(0xFFFFFFU))
  match self.shown {
    Some(i) => root.child(self.inputs[i]).into_any()
    None => root.into_any()
  }
}

///|
fn main {
  let app = @ui.App::new()
  let edge = @env.get_env_var("KEYBOARD_CHECK_EDGE") == Some("1")
  @ios.run(app, edge_to_edge=edge, (window, app) => {
    let probe = app.new_entity(cx => Probe::{
      inputs: [
        cx.new_entity(cx => @ui.TextInput::new(cx)),
        cx.new_entity(cx => {
          @ui.TextInput::new(cx, keyboard_type=Number, return_key=Done)
        }),
        cx.new_entity(cx => {
          @ui.TextInput::new(cx, keyboard_type=Decimal, return_key=Next)
        }),
      ],
      shown: None,
    })
    window.set_root(probe)
    let mut failed = false
    // 键盘占住的高度：画布铺满屏幕时看 insets，否则看画布矮了多少
    let rest : Ref[Float] = Ref(0.0)
    let covered = () => {
      if edge {
        window.insets().ime.bottom
      } else {
        rest.val - window.viewport_size().1
      }
    }
    let check = (name : String, ok : Bool) => {
      println("\{if ok { "通过" } else { "失败" }} \{name}：\{covered()}")
      if !ok {
        failed = true
      }
    }
    let at = (time : Double, f : (@ui.App) -> Unit) => {
      app.after(time, f) |> ignore
    }
    at(1500.0, _ => rest.val = window.viewport_size().1)
    let rounds = [
      (0, "普通键盘"),
      (1, "数字键盘带“完成”"),
      (2, "小数键盘带“下一项”"),
      (0, "再开普通键盘"),
    ]
    for i, round in rounds {
      let (input, name) = round
      let start = 2000.0 + i.to_double() * 3000.0
      at(start, app => {
        probe.update(app, (probe, cx) => {
          probe.shown = Some(input)
          cx.notify()
        })
        probe.read(app).inputs[input].read(app).focus_handle().focus(window)
      })
      at(start + 1400.0, app => {
        check(name + "弹出", covered() > 0.0)
        probe.update(app, (probe, cx) => {
          probe.shown = None
          cx.notify()
        })
        window.blur()
      })
      at(start + 2800.0, _ => check(name + "收起", covered() == 0.0))
    }
    at(2000.0 + rounds.length().to_double() * 3000.0, _ => {
      println(
        if failed {
          "KEYBOARD CHECK FAILED"
        } else {
          "KEYBOARD CHECK OK"
        },
      )
    })
  })
}
