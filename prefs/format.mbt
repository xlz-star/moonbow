// 存储格式：`{"version":1,"values":{键: 值}}`。字符串、布尔和字符串数组直接用 JSON 的
// 类型；JSON 的数字分不清整数和浮点，也放不下 64 位整数和 NaN，所以写成
// `{"int":"42"}`、`{"double":"0.5"}`。

///|
fn encode(values : Map[String, Value]) -> String {
  let entries = Map([], capacity=values.length())
  for key, value in values {
    entries[key] = match value {
      Text(value) => Json::string(value)
      Flag(value) => Json::boolean(value)
      Integer(value) => { "int": Json::string(value.to_string()) }
      Number(value) => { "double": Json::string(double_text(value)) }
      Texts(value) => Json::array(value.map(item => Json::string(item)))
    }
  }
  let root : Json = { "version": 1, "values": Json::object(entries) }
  root.stringify()
}

///|
/// `Double::to_string` 会丢掉负零的符号。
fn double_text(value : Double) -> String {
  if value == 0.0 && value.reinterpret_as_int64() != 0L {
    "-0"
  } else {
    value.to_string()
  }
}

///|
/// 内容不完整、不认识时返回 `None`，不做部分恢复。
fn decode(text : String) -> Map[String, Value]? {
  let root = @json.parse(text) catch { _ => return None }
  guard root is { "version": Number(1, ..), "values": Object(entries), .. } else {
    return None
  }
  let values = Map([], capacity=entries.length())
  for key, entry in entries {
    values[key] = decode_value(entry) catch { _ => return None }
  }
  Some(values)
}

///|
fn decode_value(entry : Json) -> Value raise {
  match entry {
    String(value) => Text(value)
    True => Flag(true)
    False => Flag(false)
    { "int": String(value), .. } => Integer(@string.parse_int64(value))
    { "double": String(value), .. } => Number(@string.parse_double(value))
    Array(items) =>
      Texts(
        items.map(item => {
          guard item is String(text) else { fail("数组里不是字符串") }
          text
        }),
      )
    _ => fail("不认识的值")
  }
}
