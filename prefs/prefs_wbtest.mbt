///|
/// 每种类型一个值，带上边界和非 ASCII 内容。
fn fill(prefs : Prefs) -> Unit {
  prefs.set_string("主题 🌓", "深色\n\"引号\"\\ 𝄞")
  prefs.set_string("", "空键")
  prefs.set_string("空值", "")
  prefs.set_bool("on", true)
  prefs.set_bool("off", false)
  prefs.set_int("min", @int64.MIN_VALUE)
  prefs.set_int("max", @int64.MAX_VALUE)
  // 超出双精度能精确表示的范围
  prefs.set_int("2^53+1", 9007199254740993L)
  prefs.set_double("double", 0.1)
  prefs.set_double("whole", 3.0)
  prefs.set_double("tiny", 5.0e-324)
  prefs.set_double("nan", @double.not_a_number)
  prefs.set_double("inf", @double.neg_infinity)
  prefs.set_double("-0", -0.0)
  prefs.set_string_list("list", ["甲", "", "a,b"])
  prefs.set_string_list("empty", [])
}

///|
fn check(prefs : Prefs) -> Unit raise {
  assert_eq(prefs.get_string("主题 🌓"), Some("深色\n\"引号\"\\ 𝄞"))
  assert_eq(prefs.get_string(""), Some("空键"))
  assert_eq(prefs.get_string("空值"), Some(""))
  assert_eq(prefs.get_bool("on"), Some(true))
  assert_eq(prefs.get_bool("off"), Some(false))
  assert_eq(prefs.get_int("min"), Some(@int64.MIN_VALUE))
  assert_eq(prefs.get_int("max"), Some(@int64.MAX_VALUE))
  assert_eq(prefs.get_int("2^53+1"), Some(9007199254740993L))
  assert_eq(prefs.get_double("double"), Some(0.1))
  assert_eq(prefs.get_double("whole"), Some(3.0))
  assert_eq(prefs.get_double("tiny"), Some(5.0e-324))
  assert_true(prefs.get_double("nan").unwrap().is_nan())
  assert_eq(prefs.get_double("inf"), Some(@double.neg_infinity))
  assert_eq(
    prefs.get_double("-0").unwrap().reinterpret_as_int64(),
    @int64.MIN_VALUE,
  )
  assert_eq(prefs.get_string_list("list"), Some(["甲", "", "a,b"]))
  assert_eq(prefs.get_string_list("empty"), Some([]))
  assert_eq(prefs.keys().length(), 16)
}

///|
test "各类型读写，编码后再解码不变" {
  let prefs = memory()
  fill(prefs)
  check(prefs)
  guard decode(encode(prefs.values)) is Some(values) else {
    fail("解码失败")
  }
  check({ values, corrupted_backup: None, disk: None, })
}

///|
test "类型不符、没有这个键时返回 None" {
  let prefs = memory()
  prefs.set_int("n", 1)
  prefs.set_string("s", "1")
  assert_eq(prefs.get_double("n"), None)
  assert_eq(prefs.get_bool("n"), None)
  assert_eq(prefs.get_string("n"), None)
  assert_eq(prefs.get_int("s"), None)
  assert_eq(prefs.get_string_list("s"), None)
  assert_eq(prefs.get_string("missing"), None)
}

///|
test "覆盖、删除、清空、枚举" {
  let prefs = memory()
  prefs.set_string("a", "1")
  prefs.set_bool("b", true)
  prefs.set_int("a", 2)
  assert_eq(prefs.get_string("a"), None)
  assert_eq(prefs.get_int("a"), Some(2))
  assert_eq(prefs.keys(), ["a", "b"])
  prefs.remove("a")
  prefs.remove("missing")
  assert_false(prefs.contains("a"))
  assert_true(prefs.contains("b"))
  prefs.clear()
  assert_eq(prefs.keys(), [])
  let flushed = Ref(false)
  prefs.flush(result => flushed.val = result is Ok(_))
  assert_true(flushed.val)
}

///|
test "字符串数组存副本，读出来的也是副本" {
  let prefs = memory()
  let list = ["a"]
  prefs.set_string_list("k", list)
  list.push("b")
  prefs.get_string_list("k").unwrap().push("c")
  assert_eq(prefs.get_string_list("k"), Some(["a"]))
}

///|
test "命名空间不能带路径成分和大写" {
  for name in ["default", "a", "user-1", "a.b_c", "3"] {
    assert_true(valid_name(name))
  }
  for
    name in [
      "",
      ".",
      "..",
      "../x",
      "a/b",
      "a\\b",
      "a:b",
      ".a",
      "a b",
      "A",
      "设置",
      "a\u{0}",
      "a".repeat(101),
    ] {
    assert_false(valid_name(name))
    let error = try open(@ui.App::new(), name~) |> ignore catch {
      e => Some(e)
    } noraise {
      _ => None
    }
    assert_true(error is Some(InvalidName(_)))
  }
}

///|
test "不完整、不认识的内容都判为损坏" {
  let good = encode({ "a": Text("b") })
  assert_true(decode(good) is Some(_))
  for
    text in [
      "",
      good[:good.length() - 1].to_owned(),
      "[]",
      "{}",
      "{\"version\":2,\"values\":{}}",
      "{\"version\":1,\"values\":{\"a\":null}}",
      "{\"version\":1,\"values\":{\"a\":1}}",
      "{\"version\":1,\"values\":{\"a\":{\"int\":\"1.5\"}}}",
      "{\"version\":1,\"values\":{\"a\":{\"int\":\"9223372036854775808\"}}}",
      "{\"version\":1,\"values\":{\"a\":[1]}}",
    ] {
    assert_true(decode(text) is None)
  }
}
