// 各桌面平台共用的窗口逻辑：读原生层给的显示器列表，把 `@ui.WindowRequest` 里的种类换成原生层
// 的编号。窗口位置、状态和父子关系的规则在 `ui`（`window_placement.mbt`、`window_control.mbt`）。

///|
/// 读原生层给的显示器列表，JSON：`[{id, name, bounds, work, scale, unit}]`，`bounds`、`work` 是
/// `[x, y, 宽, 高]`，主显示器在最前；没有 `unit` 时是 1。
fn parse_displays(raw : Bytes) -> Array[@ui.DisplayInfo] {
  let json = @json.parse(@utf8.decode(raw)) catch { _ => return [] }
  guard json is Array(items) else { return [] }
  let displays = []
  for item in items {
    guard item
      is {
        "id": String(id),
        "name": String(name),
        "bounds": bounds,
        "work": work,
        "scale": Number(scale, ..),
        ..
      } &&
      json_bounds(bounds) is Some(bounds) &&
      json_bounds(work) is Some(work_area) else {
      continue
    }
    let unit = if item is { "unit": Number(unit, ..), .. } { unit } else { 1.0 }
    displays.push(@ui.DisplayInfo::{
      id,
      name,
      bounds,
      work_area,
      scale: Float::from_double(scale),
      unit: Float::from_double(unit),
      primary: displays.is_empty(),
    })
  }
  displays
}

///|
fn json_bounds(json : Json) -> @scene.Bounds? {
  guard json
    is [Number(x, ..), Number(y, ..), Number(width, ..), Number(height, ..)] else {
    return None
  }
  Some(
    @scene.Bounds::new(
      Float::from_double(x),
      Float::from_double(y),
      Float::from_double(width),
      Float::from_double(height),
    ),
  )
}

///|
/// 原生层报告的位置和状态：`out` 是外框左上角 x、y，边框左、上、右、下，内容区宽、高（逻辑像素），
/// 所在显示器在列表里的下标。`state` 是 0 普通、1 最小化、2 最大化、3 全屏。
fn native_geometry(
  state : Int32,
  out : FixedArray[Double],
  displays : Array[@ui.DisplayInfo],
  unit~ : Float,
  positioned~ : Bool,
) -> @ui.WindowGeometry {
  let f = (i : Int32) => Float::from_double(out[i])
  {
    position: if positioned {
      Some({ x: f(0), y: f(1), })
    } else {
      None
    },
    frame: { left: f(2), top: f(3), right: f(4), bottom: f(5), },
    width: f(6),
    height: f(7),
    unit,
    state: match state {
      1 => Minimized
      2 => Maximized
      3 => Fullscreen
      _ => Normal
    },
    display: displays.get(out[8].to_int()).map(d => d.id),
  }
}

///|
/// 弹层窗口内容的底色。
let clear_color : @scene.Rgba = { r: 0.0, g: 0.0, b: 0.0, a: 0.0, }
