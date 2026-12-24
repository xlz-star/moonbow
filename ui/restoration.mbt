// 状态恢复：移动端的应用在后台被系统回收以后，用户再打开时回到原来的页面、滚动位置和没写完的
// 文字。退到后台时宿主取最新的值交给系统保存，重新启动时在 `init` 之前放回来。用法、各平台的行为
// 见 `docs/lifecycle.md`。

///|
/// 保存的全部内容最多多少个 UTF-16 码元。鸿蒙的上限是 200 KB，Android 的整个事务大约 1 MB；
/// 不管系统按 UTF-8 还是 UTF-16 存，这么长都不会超。
const MAX_SAVED_STATE : Int32 = 65536

///|
const SAVED_STATE_VERSION : Double = 1.0

///|
/// 恢复滚动位置时内容可能还在加载，最多等这么久（毫秒），之后内容再变长也不跳。
let restore_patience : Double = 5000.0

///|
priv struct Restoration {
  /// 上次保存的、还没有取走的值
  mut restored : Map[String, Json]
  /// 登记的值：键 -> (登记编号, 取最新值)
  savers : Map[String, (Int32, () -> Json?)]
}

///|
fn Restoration::new() -> Restoration {
  { restored: Map([]), savers: Map([]), }
}

///|
/// 登记一个可恢复的值。应用退到后台时调用 `value` 取最新值，交给系统保存；返回 `None` 时这次不
/// 保存。`key` 在整个应用里唯一，同一个键再次登记换掉旧的。
///
/// 重新启动以后用 `App::take_restored` 取回。桌面和 Web 没有这样的系统机制，不会保存，要跨启动
/// 保留的内容用 `prefs` 包自己存。密码、令牌等不要放进来。
pub fn App::restorable(
  self : App,
  key : String,
  value : () -> Json?,
) -> Subscription {
  let id = self.next_id()
  let savers = self.host.restoration.savers
  savers[key] = (id, value)
  {
    cancel: Some(() => {
      if savers.get(key) is Some(saver) && saver.0 == id {
        savers.remove(key)
      }
    }),
  }
}

///|
/// 同 `App::restorable`，`value` 的参数是本实体的状态；实体释放时自动取消。
pub fn[T] Context::restorable(
  self : Context[T],
  key : String,
  value : (T) -> Json?,
) -> Subscription {
  let this = self.weak_entity()
  let app = self.app
  self.own(
    app.restorable(key, () => {
      match this.upgrade() {
        Some(this) => value(this.read(app))
        None => None
      }
    }),
  )
}

///|
/// 取走上次保存的值，没有时返回 `None`。每个值只能取一次；一直没有取走的（例如还没打开的
/// 页面）下次退到后台时原样再保存。
///
/// 从 `init` 开始就能用。用户主动结束应用、系统没有保存、内容损坏或来自不认识的版本时都没有值。
pub fn App::take_restored(self : App, key : String) -> Json? {
  let restored = self.host.restoration.restored
  let value = restored.get(key)
  restored.remove(key)
  value
}

///|
/// 平台层在应用退到后台、系统要保存状态时调用，返回要保存的文字；没有要保存的返回空字符串。
/// 超出上限时打印警告，去掉最大的几项。
pub fn App::saved_state(self : App) -> String {
  let state = self.host.restoration
  let entries : Array[(String, String)] = []
  for key, value in state.restored {
    if !state.savers.contains(key) {
      entries.push((key, value.stringify()))
    }
  }
  for key, saver in state.savers {
    if (saver.1)() is Some(value) {
      entries.push((key, value.stringify()))
    }
  }
  let parts = entries.map(entry => {
    (entry.0, "\{Json::string(entry.0).stringify()}:\{entry.1}")
  })
  let mut length = 32
  for part in parts {
    length += part.1.length() + 1
  }
  while length > MAX_SAVED_STATE {
    let mut largest = 0
    for i, part in parts {
      if part.1.length() > parts[largest].1.length() {
        largest = i
      }
    }
    let (key, text) = parts.remove(largest)
    println(
      "Moonbow: 状态 \{key} 有 \{text.length()} 个字符，全部状态加起来超出了 \{MAX_SAVED_STATE} 的上限，这一项没有保存",
    )
    length -= text.length() + 1
  }
  if parts.is_empty() {
    return ""
  }
  let state = parts.map(part => part.1).join(",")
  "{\"version\":\{SAVED_STATE_VERSION.to_int()},\"state\":{\{state}}}"
}

///|
/// 平台层在 `init` 之前放回系统保存的文字。空的、损坏的、版本不认识的都当作没有。
pub fn App::restore_state(self : App, text : String) -> Unit {
  self.host.restoration.restored = match
    (@json.parse(text) catch { _ => Json::null() }) {
    { "version": Number(version, ..), "state": Object(state), .. } if version ==
      SAVED_STATE_VERSION => state
    _ => Map([])
  }
}

///|
/// 从保存的对象里取一个有限的数。
fn saved_number(value : Json?) -> Double? {
  match value {
    Some(Number(n, ..)) if !n.is_nan() && !n.is_inf() => Some(n)
    _ => None
  }
}

///|
/// 取不大于 `limit` 的非负整数，超出范围的收回来。
fn saved_index(value : Json?, limit : Int32) -> Int32? {
  saved_number(value).map(n => n.clamp(min=0.0, max=limit.to_double()).to_int())
}

///|
/// 等内容加载好再滚过去的位置。
priv struct PendingScroll {
  x : Float
  y : Float
  /// 上一帧放在哪里：不一样了说明用户或应用滚过，不再恢复
  mut shown : (Float, Float)?
  /// 第一次布局之后等到什么时候
  mut until : Double
}

///|
fn ScrollHandle::hold(self : ScrollHandle, x : Float, y : Float) -> Unit {
  self.offset_x = x
  self.offset = y
  self.restoring = Some({ x, y, shown: None, until: 0.0, })
}

///|
/// 布局算出滚动范围以后、把偏移收回到范围里之前调用。
fn ScrollHandle::apply_restoring(self : ScrollHandle, now : Double) -> Unit {
  guard self.restoring is Some(target) else { return }
  match target.shown {
    None => target.until = now + restore_patience
    Some(shown) =>
      if shown != (self.offset_x, self.offset) || now > target.until {
        self.restoring = None
        return
      }
  }
  self.offset_x = target.x.min(self.max_offset_x)
  self.offset = target.y.min(self.max_offset)
  target.shown = Some((self.offset_x, self.offset))
  if self.max_offset_x >= target.x && self.max_offset >= target.y {
    self.restoring = None
  }
}

///|
/// 应用被系统回收以后重新打开时恢复滚动位置。在持有它的实体的构造函数里调用一次，`key` 在整个
/// 应用里唯一。内容晚一点才加载出来时，5 秒之内够长了就滚过去，期间用户滚过就不再动。
pub fn[T] ScrollHandle::restorable(
  self : ScrollHandle,
  key : String,
  cx : Context[T],
) -> Unit {
  if cx.app.take_restored(key) is Some(Object(saved)) {
    let x = saved_number(saved.get("x")).unwrap_or(0.0)
    let y = saved_number(saved.get("y")).unwrap_or(0.0)
    self.hold(
      Float::from_double(x.clamp(min=0.0, max=1.0e9)),
      Float::from_double(y.clamp(min=0.0, max=1.0e9)),
    )
  }
  cx.restorable(key, _ => {
    let (x, y) = match self.restoring {
      Some(target) => (target.x, target.y)
      None => (self.offset_x, self.offset)
    }
    Some({ "x": Json::number(x.to_double()), "y": Json::number(y.to_double()) })
  })
  |> ignore
}

///|
/// 等列表有了足够的项再放回去的位置。
priv struct PendingItem {
  item : Int32
  /// 列表里是离这一项顶边的距离，网格里是这一行滚出去的比例
  offset : Float
  mut until : Double?
}

///|
/// 从第一次布局起等够了时间，不再恢复。
fn PendingItem::expired(self : PendingItem, now : Double) -> Bool {
  match self.until {
    Some(until) => now > until
    None => {
      self.until = Some(now + restore_patience)
      false
    }
  }
}

///|
/// 取回保存的第几项和偏移。
fn PendingItem::parse(saved : Json?) -> PendingItem? {
  guard saved is Some(Object(saved)) &&
    saved_index(saved.get("item"), 0x7FFFFFFF) is Some(item) else {
    return None
  }
  let offset = saved_number(saved.get("offset"))
    .unwrap_or(0.0)
    .clamp(min=0.0, max=1.0e9)
  Some({ item, offset: Float::from_double(offset), until: None, })
}

///|
fn PendingItem::to_saved(self : PendingItem) -> Json {
  {
    "item": Json::number(self.item.to_double()),
    "offset": Json::number(self.offset.to_double()),
  }
}

///|
/// 同 `ScrollHandle::restorable`：恢复到原来看着的那一项，`Bottom` 对齐的列表原来停在末尾时仍停在末尾。
/// 数据还没加载时，5 秒之内有了那一项再过去。
pub fn[T] ListState::restorable(
  self : ListState,
  key : String,
  cx : Context[T],
) -> Unit {
  match cx.app.take_restored(key) {
    Some(String("end")) => self.scroll_to_end()
    saved => self.restoring = PendingItem::parse(saved)
  }
  cx.restorable(key, _ => {
    Some(
      match self.restoring {
        Some(target) => target.to_saved()
        None if self.follow_tail => Json::string("end")
        None => {
          let position : PendingItem = {
            item: self.top.max(0),
            offset: self.offset.max(0.0),
            until: None,
          }
          position.to_saved()
        }
      },
    )
  })
  |> ignore
}

///|
/// 布局之前放回恢复的位置。
fn ListState::apply_restoring(self : ListState, now : Double) -> Unit {
  guard self.restoring is Some(target) else { return }
  if target.expired(now) {
    self.restoring = None
  } else if target.item < self.count {
    self.top = target.item
    self.offset = target.offset
    self.follow_tail = false
    self.restoring = None
  }
}

///|
/// 同 `ScrollHandle::restorable`：恢复到原来排在最上面的那一行，列数变了也对得上。
pub fn[T] GridState::restorable(
  self : GridState,
  key : String,
  cx : Context[T],
) -> Unit {
  self.restoring = PendingItem::parse(cx.app.take_restored(key))
  cx.restorable(key, _ => {
    let position : PendingItem = match (self.restoring, self.scroll.restoring) {
      (Some(target), _) => target
      // 已经换算成偏移、内容还不够长
      (None, Some(target)) => self.position(target.y)
      (None, None) => self.position(self.scroll.offset)
    }
    Some(position.to_saved())
  })
  |> ignore
}

///|
/// 滚动偏移对应的那一行的第一个格子，和这一行滚出去的比例。
fn GridState::position(self : GridState, offset : Float) -> PendingItem {
  if self.stride <= 0.0 {
    return { item: self.pending.max(0), offset: 0.0, until: None, }
  }
  let rows = offset / self.stride
  let row = rows.floor()
  { item: row.to_int() * self.columns, offset: rows - row, until: None, }
}

///|
/// 应用被系统回收以后重新打开时恢复文字和选区。在创建输入框的函数里调用一次，`key` 在整个应用里
/// 唯一（同时编辑几份内容时带上编号）：
///
/// ```moonbit nocheck
/// app.new_entity(cx => {
///   let input = TextInput::new(cx, multiline=true)
///   input.restorable("draft/\{id}", cx)
///   input
/// })
/// ```
///
/// 密码和一次性验证码不保存，调用没有效果。
pub fn TextInput::restorable(
  self : TextInput,
  key : String,
  cx : Context[TextInput],
) -> Unit {
  if self.keyboard.keyboard_type is Password || self.keyboard.one_time_code {
    return
  }
  if cx.app.take_restored(key)
    is Some(Object({ "text": String(text), .. } as saved)) {
    self.set_content(self.normalize(text))
    let end = self.content.length()
    let boundary = value => {
      let at = saved_index(value, end).unwrap_or(end)
      // 不停在代理对中间
      if at > 0 && at < end && self.content[at].is_trailing_surrogate() {
        at - 1
      } else {
        at
      }
    }
    let from = boundary(saved.get("start"))
    let to = boundary(saved.get("end"))
    self.selected = (from.min(to), from.max(to))
    self.reversed = saved.get("reversed") is Some(True)
    self.changed(cx)
  }
  cx.restorable(key, input => {
    Some({
      "text": Json::string(input.content),
      "start": Json::number(input.selected.0.to_double()),
      "end": Json::number(input.selected.1.to_double()),
      "reversed": Json::boolean(input.reversed),
    })
  })
  |> ignore
}
