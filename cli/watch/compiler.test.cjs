"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const vm = require("node:vm");
const { transform, compile, declarations } = require("./compiler.cjs");

async function load(components, dir) {
  const context = vm.createContext({});
  const values = vm.runInContext(await compile(components, dir), context);
  return (key, ...args) => JSON.parse(key === "values" ? values : context.__moonbow[key](JSON.stringify(args)));
}

function project(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), "mbwatch-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return path.join(root, "js cache");
}

test("改变文案、正负数、字号和颜色后开发源码保持不变", () => {
  const view = (title, size, gap, weight, tint) => `
    pub impl @ui.Render for Panel with fn render(self, window, cx) {
      @ui.div().label("${title}", tracking=-0.5)
      .child("相同").note("相同").text_size(${size}).gap(\n  ${gap},\n)
      .font_weight(${weight}).bg(@scene.rgb(${tint}))
      .hover(s => s.bg(@scene.rgba(0xFFFF_FFFFU)))
    }`;
  const before = transform("ui/view.mbt", view("旧标题", "34.0", "23.0", "600", "0x123456U"));
  const after = transform("ui/view.mbt", view("新标题 · 第二版", "9.5", "-0.125", "400", "0x0000aaU"));
  assert.equal(after.source, before.source);
  assert.deepEqual(Object.values(before.values), ["旧标题", "相同", "相同", 34, 23, 600, 0x123456, 0xffffffff]);
  assert.deepEqual(Object.values(after.values), ["新标题 · 第二版", "相同", "相同", 9.5, -0.125, 400, 170, 0xffffffff]);
  assert.doesNotMatch(after.source, /新标题|相同|9\.5|-0\.125|400\)|0x0000aaU/);
  assert.match(after.source, /\.label\(@mbwatch\.text\("[^"]+"\), tracking=-0\.5\)/);
  assert.match(after.source, /\.text_size\(@mbwatch\.float\(/);
  assert.match(after.source, /\.font_weight\(@mbwatch\.int\(/);
  assert.match(after.source, /@scene\.rgb\(@mbwatch\.uint\(/);
  for (const key of Object.keys(after.values)) assert.ok(after.source.includes(`"${key}"`));
});

test("跳过注释、字符、插值、字节串、两种多行文本和匹配模式", () => {
  const prefix = String.raw`fn render(input : String) {
  // x.note("注释") } {
  /* x.gap(3.0) /* 内层 */ x.text_size(2.0) */
  let a = '}'
  let b = '"'
  let message = "\{if input == "}" { x.label("插值内") } else { "{" }}"
  let literal = "大括号 } 与引号 \" .gap(4.0)"
  let raw =
    #|.label("多行") } fn value() -> String { "文字" }
    $|.note("多行") {
  x.child(b"bytes").child("换行\n").child("\{message}")
  match input {
    "匹配" | "另一个模式" => x
    _ => x
  }
  `;
  const result = transform("src/view.mbt", prefix + 'x.child("正文")\n}');
  assert.ok(result.source.startsWith(prefix));
  assert.deepEqual(Object.values(result.values), ["正文"]);
  assert.deepEqual(result.components, []);
});

test("顶层初始化、默认参数、类型不匹配和非完整实参保持原样", () => {
  const prefix = `pub let color = @scene.rgb(0x123456U)
let panel = { x: @ui.div().child("顶层"), y: @scene.rgba(0xFFU) }
let render = fn() { @ui.div().text_size(3.0) }
fn init { x.label("初始化") }
fn draw(bg~ : @scene.Rgba = @scene.rgb(0xFFFFFFFFU)) {
  node.id("id").key("key").child("前缀" + name).child("foo".trim())
  node.gap(2).gap(3.0 + offset).text_size(5.0F).text_size(1e80)
  node.font_weight(3.0).font_weight(700U).font_weight(2147483648)
  node.gap(1.0.to_double()).gap(1.0 * 2.0).gap(-x)
  @other.rgb(0xFFU).rgb(0x00U)
  @scene.rgb(0xFFFFFFFFFU)
  @scene.rgb(0xFF)
  @other.text("字符串")
  `;
  const result = transform("src/view.mbt", prefix + '@ui.text("后续内容")\n}');
  assert.ok(result.source.startsWith(prefix));
  assert.deepEqual(Object.values(result.values), ["后续内容"]);
});

test("自动选择闭合表达式，原生调用、捕获、方法和嵌套函数不脱离原上下文", () => {
  const native = `fn read() -> String { @host.read() }
fn step(n : Int) -> Int { n + delta }
fn Counter::action(self : Counter) -> Unit {
  fn next(n : Int) -> Int { n + 2 }
  self.count = next(self.count)
}`;
  const input = `${native}\nfn increment(n : Int) -> Int { n + 4 }`;
  const result = transform("view.mbt", input);
  assert.ok(result.source.startsWith(native));
  assert.deepEqual(result.components.map(c => c.name), ["increment"]);
  assert.throws(() => transform("page.mbt", "fn bad() -> Json { {\"n\":1}"), /page\.mbt.*bad.*大括号/);
});

test("更换整棵 Render 树、新增辅助函数和事件闭包可复用宿主，状态与初始化更改需重建", () => {
  const app = `priv struct State { mut count : Int }
fn init { start(1) }
impl @ui.Render for State with fn render(self, win, cx) {
  @ui.div().child("旧").into_any()
}`;
  const changed = app.replace('.child("旧")', String.raw`.flex_row().child(button(cx)).child("值=\{self.count}")`) + `
///|
fn button(cx : @ui.Context[State]) -> @ui.Div {
  @ui.div().on_click(cx.listener((s, _, _, c) => { s.count += 2; c.notify() }))
}`;
  assert.equal(declarations(changed), declarations(app));
  assert.notEqual(declarations(changed.replace('mut count : Int', 'mut count : Int64')), declarations(app));
  assert.notEqual(declarations(app.replace('start(1)', 'start(2)')), declarations(app));
  assert.notEqual(declarations(app + '\nlet scale = 2'), declarations(app));
});

test("同名无注解函数按来源隔离，替换事件后沿用旧状态", async t => {
  const dir = project(t);
  const actions = step => transform("model.mbt", `fn update(count : Int, action : String) -> Int {
    if action == "增加" { count + ${step} } else { count }
  }
  fn title() -> String { "文本 }" }
  fn notes() -> Array[String] { ["一", "二"] }`);
  const old = actions(1), next = actions(4);
  assert.equal(old.source, next.source);
  const other = transform('sub/model.mbt', 'fn title() -> String { "不同" }').components[0];
  const [update, title, notes] = old.components;
  const first = await load([...old.components, other], dir);
  assert.deepEqual(first('values'), { [title.key]: '文本 }', [notes.key]: ['一', '二'], [other.key]: '不同' });
  const count = first(update.key, 3, "增加");
  assert.equal(count, 4);
  const call = await load(next.components, dir);
  assert.equal(call(update.key, count, "增加"), 8);
  assert.equal(call(update.key, count, "保持"), 4);
  assert.equal(await compile([], dir), '');
});

test("语法错误报告来源和函数名，修复后不沿用旧产物", async t => {
  const dir = project(t);
  const component = body => transform("ui/bad.mbt", `fn panel(n : Int) -> Int { ${body} }`).components;
  const broken = component("n +");
  await assert.rejects(compile(broken, dir), /ui\/bad\.mbt.*panel[\s\S]*MoonBit 编译[\s\S]*Error/);
  assert.equal((await load(component("n + 2"), dir))(broken[0].key, 3), 5);
});

test("不会预执行有副作用的无参函数，事件异常保留调用方输入", async t => {
  const code = `fn title() -> String { println("extra"); "name" }
fn apply(n : Int) -> Int { if n > 0 { abort("计算失败") } else { n + 1 } }`;
  const { components } = transform('ui/view.mbt', code);
  assert.deepEqual(components.map(c => c.name), ['apply']);
  const call = await load(components, project(t));
  assert.throws(() => call(components[0].key, 1), /计算失败/);
  assert.equal(call(components[0].key, 0), 1);
});
