// 打进安装包的资源。`scripts/lib/assets.cjs` 按 moonbow.json 的声明把文件和清单
// manifest.json 放进各平台的安装包，这里按清单找文件、挑分辨率。约定见 docs/assets.md。

///|
/// 一个资源的某一档分辨率。
#derive(Eq, Debug)
priv struct Variant {
  name : String
  /// 一个逻辑像素对应几个图片像素；主资源是 1
  scale : Float
}

///|
/// 声明的一个字体族：族名和字体文件的资源名。
pub(all) struct FontFamily {
  family : String
  files : Array[String]
}

///|
/// 一份清单和读取它里面文件的方法。
priv struct Bundle {
  /// 资源名对应的位置
  files : Map[String, String]
  /// 资源名对应的变体，按倍率从小到大
  variants : Map[String, Array[Variant]]
  fonts : Array[FontFamily]
  read : (String) -> Bytes?
}

///|
#derive(FromJson)
priv struct Manifest {
  version : Int32
  files : Map[String, String]
  fonts : Array[ManifestFont]
}

///|
#derive(FromJson)
priv struct ManifestFont {
  family : String
  files : Array[String]
}

///|
/// 分辨率目录里的文件（`icons/2.0x/a.png`）对应的主资源名和倍率。
fn variant_of(name : String) -> (String, Float)? {
  guard name.rev_find("/") is Some(slash) else { return None }
  let dir = name[:slash]
  let start = match dir.rev_find("/") {
    Some(i) => i + 1
    None => 0
  }
  let folder = dir[start:]
  guard folder.has_suffix("x") else { return None }
  let digits = folder[:folder.length() - 1]
  guard !digits.is_empty() && digits.iter().all(c => c is ('0'..<='9' | '.')) else {
    return None
  }
  let scale = @string.parse_double(digits) catch { _ => return None }
  guard scale > 0.0 else { return None }
  let main = name[:start].to_owned() + name[slash + 1:].to_owned()
  Some((main, Float::from_double(scale)))
}

///|
fn Bundle::parse(manifest : Json, read : (String) -> Bytes?) -> Bundle {
  let manifest : Manifest = @json.from_json(manifest) catch {
    err => abort("Moonbow 资源清单无效，请重新构建应用：\{err}")
  }
  guard manifest.version == 1 else {
    abort(
      "不认识版本 \{manifest.version} 的 Moonbow 资源清单，请重新构建应用",
    )
  }
  let variants : Map[String, Array[Variant]] = Map([])
  let add = (main, variant) => {
    match variants.get(main) {
      Some(list) => list.push(variant)
      None => variants[main] = [variant]
    }
  }
  for name, _ in manifest.files {
    match variant_of(name) {
      Some((main, scale)) => {
        add(main, { name, scale, })
        // 直接写变体的名字时就用它，倍率不变
        add(name, { name, scale, })
      }
      None => add(name, { name, scale: 1.0, })
    }
  }
  for _, list in variants {
    list.sort_by((a, b) => a.scale.compare(b.scale))
  }
  {
    files: manifest.files,
    variants,
    fonts: manifest.fonts.map(font => {
      family: font.family,
      files: font.files,
    }),
    read,
  }
}

///|
/// 低于这个像素密度时放大的痕迹更显眼，宁可取大一档。
const LOW_SCALE : Float = 2.0

///|
/// 按倍率挑变体，规则和 Flutter 的 `AssetImage` 一样：有正好的用正好的；在两档之间时，密度
/// 低于 2 取大的，否则取近的，一样近取小的；超出范围取两端。`list` 从小到大，不为空。
fn choose(list : Array[Variant], scale : Float) -> Variant {
  let mut lower : Variant? = None
  for variant in list {
    if variant.scale == scale {
      return variant
    }
    if variant.scale > scale {
      guard lower is Some(below) else { return variant }
      return if scale < LOW_SCALE || scale > (below.scale + variant.scale) / 2.0 {
        variant
      } else {
        below
      }
    }
    lower = Some(variant)
  }
  list[list.length() - 1]
}

///|
/// 应用里只有一份资源。第一次用到时读清单。
let current : Ref[Bundle?] = Ref(None)

///|
let changes : Ref[Int32] = Ref(0)

///|
fn bundle() -> Bundle {
  if current.val is Some(bundle) {
    return bundle
  }
  let bundle = match packaged_manifest() {
    Some(text) => {
      let json = @json.parse(text) catch {
        err =>
          abort(
            "Moonbow 资源清单不是有效的 JSON，请重新构建应用：\{err}",
          )
      }
      Bundle::parse(json, read_packaged)
    }
    None => { files: Map([]), variants: Map([]), fonts: [], read: _ => None, }
  }
  current.val = Some(bundle)
  bundle
}

///|
/// 改由 `read` 提供资源，`manifest` 和打包的 manifest.json 同一格式，`read` 收到的是清单里写的
/// 位置。开发会话用它换上刚保存的资源，测试可以用它放进自己的资源。
pub fn install(manifest : Json, read : (String) -> Bytes?) -> Unit {
  current.val = Some(Bundle::parse(manifest, read))
  changes.val += 1
}

///|
/// 资源换过几次。只有开发会话会换（见 `install`），按资源名缓存解码结果的代码据此失效。
pub fn revision() -> Int32 {
  changes.val
}

///|
/// 按 `scale`（窗口的缩放系数，`Window::scale`）选出 `name` 的变体，返回它的名字和倍率，例如
/// `("2.0x/logo.png", 2.0)`；没有这个资源时返回 `None`。图片的逻辑尺寸是像素尺寸除以倍率。
/// 返回的名字可以再交给 `load`。
pub fn resolve(name : String, scale~ : Float = 1.0) -> (String, Float)? {
  bundle().variants
  .get(name)
  .map(list => {
    let variant = choose(list, scale)
    (variant.name, variant.scale)
  })
}

///|
/// 同步读取资源；没有声明过这个名字时返回 `None`。每次都重新读，要反复用的内容请自己保存。
///
/// 名字相对应用的 `assets/` 目录，用 `/` 分隔，例如 `icons/logo.png`；声明在别处的文件用相对应用
/// 根目录的路径。绝对路径和 `..` 不是资源名，一律返回 `None`。旁边有 `2.0x/logo.png` 这样的
/// 分辨率目录时，按 `scale` 选最合适的一份，见 `resolve`。
pub fn load(name : String, scale~ : Float = 1.0) -> Bytes? {
  let bundle = bundle()
  guard bundle.variants.get(name) is Some(list) else { return None }
  (bundle.read)(bundle.files[choose(list, scale).name])
}

///|
/// 读取 UTF-8 文字，去掉开头的 BOM；没有这个资源或不是 UTF-8 时返回 `None`。
pub fn load_text(name : String) -> String? {
  guard load(name) is Some(data) else { return None }
  Some(@utf8.decode(data, ignore_bom=true)) catch {
    _ => None
  }
}

///|
/// moonbow.json 声明的字体。
pub fn fonts() -> Array[FontFamily] {
  bundle().fonts
}
