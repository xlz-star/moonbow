// 工作端：在 Web Worker 里实例化应用的 wasm，执行它的 main。main 里的 `@worker.serve` 登记执行请求
// 的函数后返回，之后每收到一个请求调用一次。页面一侧见 workers.js。

const KIND_READY = 0;
const LOST_CRASHED = -1;
const LOST_NOT_SERVED = -2;

let serve = null;
let canceled = null;
let request = null;

const post = (kind, packed = "", length = 0) => postMessage({ kind, id: request?.id ?? 0, packed, length });

const describe = (error) => String(error?.message ?? error);

/** 应用整个编译在一个模块里，界面用到的导入这里也要给，只是不能真的调用。 */
function imports(module, environment) {
  const provided = {
    __moonbit_time_unstable: {
      instant_now: () => performance.now(),
      instant_elapsed_as_secs_f64: (start) => (performance.now() - start) / 1000,
    },
    console: { log: (text) => console.log(text) },
    moonbow: {
      is_apple: () => (environment.apple ? 1 : 0),
      languages: () => environment.languages,
      now: () => performance.now(),
      worker_role: () => 1,
      worker_serve: (entry) => {
        serve = entry;
      },
      worker_input: (index) => request.parts[index],
      worker_is_canceled: () => (canceled && Atomics.load(canceled, 0) === request?.id ? 1 : 0),
      // 请求结束之后再报告的没有人要
      worker_reply: (kind, packed, length) => {
        if (request) post(kind, packed, length);
      },
    },
  };
  for (const { module: from, name, kind } of WebAssembly.Module.imports(module)) {
    if (kind !== "function" || provided[from]?.[name]) continue;
    provided[from] ??= {};
    provided[from][name] = () => {
      throw new Error(`工作端里不能使用界面（${from}.${name}）`);
    };
  }
  return provided;
}

async function start({ module, environment, canceled: flag }) {
  canceled = flag;
  try {
    const instance = await WebAssembly.instantiate(module, imports(module, environment));
    instance.exports._start();
  } catch (error) {
    post(LOST_NOT_SERVED, describe(error));
    return;
  }
  if (serve) post(KIND_READY);
  else post(LOST_NOT_SERVED, "main 没有先调用 @worker.serve");
}

onmessage = ({ data }) => {
  if (data.module) {
    start(data);
    return;
  }
  request = data;
  try {
    serve(data.name, data.length, data.parts.length);
  } catch (error) {
    // wasm 的陷阱之后这份实例的状态不可信，由页面换一个新的
    console.error("Moonbow：工作端崩溃", error);
    post(LOST_CRASHED, describe(error));
  }
  request = null;
};
