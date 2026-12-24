// `websocket/browser` 包的导入：浏览器自带的 WebSocket。连接用编号对应，事件经由登记的入口
// 交回 MoonBit，二进制数据打成字符串过边界（见 internal/jsbridge）。

import { packBytes, unpackBytes } from "./moonbow.js";

// 事件种类，和 websocket/browser/browser.mbt 的 dispatch 一致。
const OPENED = 0;
const TEXT = 1;
const BINARY = 2;
const CLOSED = 3;
const FAILED = 4;

/** `host` 是 moonbow.js 的 Host。 */
export function websocketImports(host) {
  const sockets = new Map();
  let entry = null;

  // 直接进入 MoonBit，不等动画帧：页面在后台时没有动画帧，消息也要照常交付。之后请求一帧，
  // 画出变化、安排回调里新建的定时器。
  function emit(id, kind, number = 0, text = "") {
    try {
      entry(id, kind, number, text);
    } catch (error) {
      console.error("Moonbow：WebSocket 事件处理出错", error);
    }
    host.requestFrame();
  }

  function open(id, url, protocols) {
    let socket;
    try {
      socket = new WebSocket(url, protocols ? protocols.split(",") : []);
    } catch (error) {
      // 例如 https 页面里的 ws 地址。不能在 connect 里同步回调
      host.log(`WebSocket 无法连接：${error.message ?? error}`);
      setTimeout(() => emit(id, FAILED), 0);
      return;
    }
    socket.binaryType = "arraybuffer";
    socket.onopen = () => emit(id, OPENED, 0, socket.protocol);
    socket.onmessage = ({ data }) => {
      if (typeof data === "string") {
        emit(id, TEXT, 0, data);
      } else {
        const bytes = new Uint8Array(data);
        emit(id, BINARY, bytes.length, packBytes(bytes));
      }
    };
    socket.onclose = ({ wasClean, code, reason }) => {
      if (!sockets.delete(id)) return;
      if (wasClean) emit(id, CLOSED, code, reason);
      else emit(id, FAILED);
    };
    // 出错之后一般马上有 close；Safari 拒绝连接被封锁的端口时只有 error
    socket.onerror = () =>
      setTimeout(() => {
        if (socket.readyState === WebSocket.CLOSED && sockets.delete(id)) emit(id, FAILED);
      }, 0);
    sockets.set(id, socket);
    // MoonBit 一侧刚设了连接时限
    host.requestFrame();
  }

  return {
    websocket_register: (callback) => {
      entry = callback;
    },
    websocket_open: open,
    websocket_send_text: (id, text) => sockets.get(id)?.send(text),
    websocket_send_bytes: (id, packed, length) => sockets.get(id)?.send(unpackBytes(packed, length)),
    websocket_buffered: (id) => sockets.get(id)?.bufferedAmount ?? 0,
    websocket_close: (id, code, reason) => sockets.get(id)?.close(code, reason),
    websocket_abort: (id) => {
      const socket = sockets.get(id);
      if (!socket) return;
      sockets.delete(id);
      socket.onopen = socket.onmessage = socket.onclose = socket.onerror = null;
      // 页面没有办法直接切断连接，只能按正常方式关闭
      socket.close();
      host.requestFrame();
    },
  };
}
