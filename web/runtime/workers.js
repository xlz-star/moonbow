// 页面一侧的工作端：每个工作端是一个 Web Worker（worker.js），里面再实例化一份应用的 wasm。
//
// 每个 Web Worker 同一时刻只交给它一个请求，其余的排在这里：Web Worker 执行 wasm 时收不到消息，
// 先交过去的就取消不了了。正在执行的请求靠共享内存通知取消，页面没有跨源隔离时没有共享内存，只能
// 丢掉结果。

// 发回 MoonBit 的结束原因，和 internal/worker/host_web.mbt 一致。其余的编号见 ReplyKind
const LOST_CRASHED = -1;
const LOST_NOT_SERVED = -2;
const KIND_READY = 0;
const KIND_PROGRESS = 1;
const KIND_DROPPED = 5;

export class Workers {
  /**
   * @param module 取得编译好的 wasm 模块
   * @param environment 交给工作端的宿主信息
   * @param wake 有新消息时唤醒主循环
   */
  constructor(module, environment, wake) {
    this.module = module;
    this.environment = environment;
    this.wake = wake;
    this.entry = null;
    this.links = new Map();
  }

  imports() {
    return {
      worker_role: () => 0,
      // 只有工作端会调用这几个
      worker_serve: () => {},
      worker_input: () => "",
      worker_is_canceled: () => 0,
      worker_reply: () => {},

      worker_listen: (entry) => {
        this.entry = entry;
      },
      worker_open: (link) => this.open(link),
      worker_part: (link, packed) => this.links.get(link)?.parts.push(packed),
      worker_send: (link, id, name, length) => {
        const state = this.links.get(link);
        if (!state) return;
        state.queue.push({ id, name, length, parts: state.parts });
        state.parts = [];
        this.pump(state);
      },
      worker_cancel: (link, id) => this.cancel(link, id),
      worker_close: (link) => {
        const state = this.links.get(link);
        this.links.delete(link);
        state?.worker.terminate();
      },
    };
  }

  open(link) {
    let worker;
    try {
      worker = new Worker(new URL("./worker.js", import.meta.url), { type: "module", name: "moonbow-worker" });
    } catch (error) {
      console.error("Moonbow：不能创建 Web Worker", error);
      return 0;
    }
    const canceled = globalThis.crossOriginIsolated ? new Int32Array(new SharedArrayBuffer(4)) : null;
    const state = { link, worker, canceled, queue: [], parts: [], ready: false, running: 0 };
    this.links.set(link, state);
    worker.onmessage = ({ data }) => this.receive(state, data);
    // 脚本加载不了、或者里面有没接住的异常
    worker.onerror = (event) => {
      event.preventDefault();
      const reason = event.message || "worker.js 加载失败";
      this.emit(state, state.ready ? LOST_CRASHED : LOST_NOT_SERVED, 0, reason, 0);
    };
    worker.postMessage({ module: this.module(), environment: this.environment(), canceled });
    return 1;
  }

  /** 交给 MoonBit。它可能正在更新，所以只在事件循环里调用。 */
  emit(state, kind, id, packed, length) {
    if (this.links.get(state.link) !== state) return;
    this.entry(state.link, kind, id, packed, length);
    this.wake();
  }

  receive(state, { kind, id, packed, length }) {
    if (kind === KIND_READY) {
      state.ready = true;
    } else if (kind >= 0 && kind !== KIND_PROGRESS) {
      state.running = 0;
    }
    this.pump(state);
    this.emit(state, kind, id, packed, length);
  }

  pump(state) {
    if (!state.ready || state.running !== 0) return;
    const request = state.queue.shift();
    if (!request) return;
    state.running = request.id;
    state.worker.postMessage(request);
  }

  cancel(link, id) {
    const state = this.links.get(link);
    if (!state) return;
    if (state.running === id) {
      if (state.canceled) Atomics.store(state.canceled, 0, id);
      return;
    }
    const index = state.queue.findIndex((request) => request.id === id);
    if (index < 0) return;
    state.queue.splice(index, 1);
    queueMicrotask(() => this.emit(state, KIND_DROPPED, id, "", 0));
  }
}
