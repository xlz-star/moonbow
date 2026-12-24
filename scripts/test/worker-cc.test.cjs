// 为工作线程改写生成的 C（scripts/lib/worker-cc.cjs）。改写后的程序能不能真的多线程执行，见
// scripts/test/worker-threads.sh。
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { transform, transformRuntime, usesWorker } = require("../lib/worker-cc.cjs");

const entry = `
void moonbit_init() {
  moonbit_layout_table = moonbit_layout_table_data;
}

int main(int argc, char** argv) {
  moonbit_runtime_init(argc, argv);
  moonbit_init();
  return 0;
}`;

const array = (name, type = "int32_t") => `
static struct { int32_t rc; uint32_t meta; ${type} data[3]; 
       } ${name}$object =
         { Moonbit_make_static_rc(moonbit_BLOCK_KIND_VAL_ARRAY), 3, 1, 2, 3};

static ${type}* ${name} =
         ${name}$object.data;
`;

const run = (declarations, body = "") => transform(`${declarations}
static int32_t _M0Fuse(int32_t* _M0L1aS1) {
${body}
}
${entry}`);

test("没有初值的全局变量变成线程局部，常量和函数声明不动", () => {
  const { source, names } = run(`
static struct _M0TMap* _M0FP1m;
static int64_t _M0constr = 1ll;
static uint32_t const moonbit_layout_table_data[2] = {1, 2};
static int32_t _M0Fproto(int32_t);
static int32_t (*_M0Fpointer)(int32_t);`);
  assert.match(source, /^static _Thread_local struct _M0TMap\* _M0FP1m;$/m);
  assert.match(source, /^static _Thread_local int32_t \(\*_M0Fpointer\)/m);
  assert.match(source, /^static int64_t _M0constr/m);
  assert.match(source, /^static int32_t _M0Fproto/m);
  assert.deepEqual([...names].sort(), ["_M0FP1m", "_M0Fpointer"]);
});

test("有初值、在函数里又被赋值的也是", () => {
  const { source } = run("\nstatic int32_t _M0n = 1;\nstatic int32_t _M0k = 1;", "  _M0n = _M0k == 1;");
  assert.match(source, /^static _Thread_local int32_t _M0n/m);
  assert.match(source, /^static int32_t _M0k/m);
});

test("顶层数组字面量：只读的共用，可能被改的每个线程一份", () => {
  const { source, names } = run(array("_M0read") + array("_M0alias") + array("_M0write") + array("_M0passed"), `
  int32_t* _M0L1bS2;
  _M0L1bS2 = _M0alias;
  if (0 >= Moonbit_array_length(_M0read)) return _M0read[_M0L1bS2[0]];
  _M0write[_M0read[1]] = 3;
  _M0Fuse(_M0passed);`);
  assert.deepEqual([...names].sort(), ["_M0passed$object", "_M0write$object"]);
  assert.match(source, /^static _Thread_local struct \{[^}]*\} _M0write\$object/m);
  assert.match(source, /^#define _M0write \(_M0write\$object\.data\)$/m);
  assert.match(source, /^static int32_t\* _M0read =/m);
});

test("局部变量改了数组，数组也算被改", () => {
  const { names } = run(array("_M0a"), "  int32_t* _M0L1bS2;\n  _M0L1bS2 = _M0a;\n  _M0L1bS2[0] = 1;");
  assert.ok(names.has("_M0a$object"));
});

test("局部变量在循环里先改后赋值，数组也算被改", () => {
  const { names } = run(array("_M0a"), `
  int32_t* _M0L1bS2;
  _M0L1bS2 = _M0L1aS1;
  while (1) {
    _M0L1bS2[0] = 1;
    _M0L1bS2 = _M0a;
  }`);
  assert.ok(names.has("_M0a$object"));
});

test("入口：工作线程不再初始化运行时，也不重写布局表", () => {
  const { source } = run("");
  assert.match(source, /if \(gpui_worker_enter\(main\)\) moonbit_runtime_init\(argc, argv\);/);
  assert.match(source, /if \(moonbit_layout_table != moonbit_layout_table_data\)/);
});

test("没见过的写法报错，不悄悄放过", () => {
  assert.throws(() => run("\nstatic struct { int32_t other; } _M0x$object = {1};"), /没见过的静态对象/);
  assert.throws(() => transform("static int32_t _M0n;\n"), /恰好有一处/);
  assert.throws(() => transformRuntime("runtime.c", "int x;", true), /换了写法/);
  assert.equal(transformRuntime("runtime.c", "int x;", false), "int x;");
});

test("只处理用到 @worker.serve 的应用", () => {
  assert.ok(usesWorker("int32_t gpui_worker_next(void);"));
  assert.ok(!usesWorker("int32_t gpui_worker_role(void);"));
});
