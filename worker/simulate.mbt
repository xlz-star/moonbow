///|
/// 测试用的替身：`simulate` 返回，用来停止或者模拟崩溃。
struct Simulation {
  app : @ui.App
  setup : (Registry) -> Unit
  latency : Double
  /// 正在使用的工作端
  mut links : Array[SimulatedLink]
}

///|
priv struct SimulatedLink {
  registry : Registry
  receive : (Event, @ui.App) -> Unit
  mut open : Bool
  mut busy : Bool
  /// 正在执行的请求，以及它有没有被取消
  mut running : Int32
  mut canceled : Bool
  queue : @queue.Queue[(Int32, String, Bytes)]
}

///|
let simulations : Ref[Array[Simulation]] = Ref([])

///|
/// 界面测试用：`app` 的 `Pool` 不再启动真正的工作端，处理函数在主线程的更新之间执行，每个请求隔
/// `latency` 毫秒（按 `App::now` 的时钟）完成，结果可以重现。测试里没有 main，所以把登记处理函数的
/// `setup` 传进来。一般用 `Tester::serve_workers`。
pub fn simulate(
  app : @ui.App,
  setup : (Registry) -> Unit,
  latency~ : Double = 0.0,
) -> Simulation {
  let simulation = { app, setup, latency, links: [], }
  simulations.val = simulations.val.filter(other => {
    !physical_equal(other.app, app)
  })
  simulations.val.push(simulation)
  simulation
}

///|
/// 停止模拟。之后新启动的工作端是真正的。
pub fn Simulation::stop(self : Simulation) -> Unit {
  simulations.val = simulations.val.filter(other => !physical_equal(other, self))
}

///|
/// 让正在使用的工作端都崩溃，检查应用能不能恢复。
pub fn Simulation::crash(self : Simulation) -> Unit {
  let links = self.links
  self.links = []
  for link in links {
    if link.open {
      link.open = false
      self.app.update(() => {
        (link.receive)(Lost(Crashed("模拟的崩溃")), self.app)
      })
    }
  }
}

///|
fn simulated_link(app : @ui.App, receive : (Event, @ui.App) -> Unit) -> Link? {
  guard simulations.val
    .iter()
    .find_first(simulation => physical_equal(simulation.app, app))
    is Some(simulation) else {
    return None
  }
  let link = {
    registry: Registry::new(simulation.setup),
    receive,
    open: true,
    busy: false,
    running: 0,
    canceled: false,
    queue: @queue.Queue([]),
  }
  simulation.links.push(link)
  receive(Reply(Ready, 0, b""), app)
  Some({
    send: (id, name, input) => {
      link.queue.push((id, name, input))
      simulation.schedule(link)
    },
    cancel: id => {
      if link.running == id {
        link.canceled = true
        return false
      }
      let kept = link.queue.iter().filter(item => item.0 != id).collect()
      let removed = kept.length() < link.queue.length()
      link.queue.clear()
      for item in kept {
        link.queue.push(item)
      }
      removed
    },
    close: () => {
      link.open = false
      link.queue.clear()
      simulation.links = simulation.links.filter(other => {
        !physical_equal(other, link)
      })
    },
  })
}

///|
fn Simulation::schedule(self : Simulation, link : SimulatedLink) -> Unit {
  guard !link.busy else { return }
  link.busy = true
  self.app.after(self.latency, app => {
    link.busy = false
    guard link.open && link.queue.pop() is Some((id, name, input)) else {
      return
    }
    link.running = id
    link.canceled = false
    let request = {
      canceled: () => link.running != id || link.canceled || !link.open,
      send_progress: data => {
        if link.running == id && !link.canceled && link.open {
          (link.receive)(Reply(Progress, id, data), app)
        }
      },
    }
    let (kind, output) = link.registry.run(name, input, request)
    link.running = 0
    if link.open {
      (link.receive)(Reply(kind, id, output), app)
    }
    if link.open && !link.queue.is_empty() {
      self.schedule(link)
    }
  })
  |> ignore
}
