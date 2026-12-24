// `http/browser` 包的导入：浏览器的 fetch。请求用编号对应，响应经由登记的入口交回 MoonBit，
// 二进制数据打成字符串过边界（见 internal/jsbridge）。

import { packBytes, unpackBytes } from "./moonbow.js";

// 事件种类，和 http/browser/browser.mbt 的 dispatch 一致。
const HEAD = 0;
const CHUNK = 1;
const DONE = 2;
const FAILED = 3;

// 编号和 http/browser/browser.mbt 的 Credentials 一致。
const CREDENTIALS = ["omit", "same-origin", "include"];

/** 请求头按 `名字\0值\0` 依次排列。 */
function parseHeaders(block) {
  const parts = block.split("\0");
  const headers = [];
  for (let i = 0; i + 1 < parts.length; i += 2) headers.push([parts[i], parts[i + 1]]);
  return headers;
}

/** 浏览器已经解开压缩，但仍然报告压缩前的编码和长度，去掉这两条免得和正文对不上。 */
function formatHeaders(headers) {
  const decoded = headers.has("content-encoding");
  let block = "";
  for (const [name, value] of headers) {
    if (decoded && (name === "content-encoding" || name === "content-length")) continue;
    block += `${name}\0${value}\0`;
  }
  return block;
}

/** `host` 是 moonbow.js 的 Host。 */
export function httpImports(host) {
  const requests = new Map();
  let entry = null;

  // 直接进入 MoonBit，不等动画帧：页面在后台时没有动画帧，响应也要照常交付。之后请求一帧，
  // 画出变化、安排回调里新建的定时器。
  function emit(id, kind, number = 0, text = "") {
    try {
      entry(id, kind, number, text);
    } catch (error) {
      console.error("Moonbow：HTTP 响应处理出错", error);
    }
    host.requestFrame();
  }

  function end(id, kind) {
    if (requests.delete(id)) emit(id, kind);
  }

  async function run(id, url, init) {
    try {
      const response = await fetch(url, init);
      if (!requests.has(id)) return;
      if (response.type === "opaqueredirect") {
        host.log("服务器返回了重定向，网页读不到重定向响应本身。要跟随时设置 follow_redirects=true");
        end(id, FAILED);
        return;
      }
      emit(id, HEAD, response.status, formatHeaders(response.headers));
      const reader = response.body?.getReader();
      while (reader && requests.has(id)) {
        const { done, value } = await reader.read();
        if (done) break;
        if (requests.has(id)) emit(id, CHUNK, value.length, packBytes(value));
      }
      end(id, DONE);
    } catch {
      // 跨域被拒绝、域名解析、连接、证书：浏览器不区分，具体原因在开发者工具里
      end(id, FAILED);
    }
  }

  return {
    http_register: (callback) => {
      entry = callback;
    },
    // `length` 是 -1 时没有正文
    http_start: (id, url, method, headers, packed, length, follow, credentials) => {
      const controller = new AbortController();
      requests.set(id, controller);
      run(id, url, {
        method,
        headers: parseHeaders(headers),
        body: length < 0 ? undefined : unpackBytes(packed, length),
        redirect: follow ? "follow" : "manual",
        credentials: CREDENTIALS[credentials],
        cache: "no-store",
        signal: controller.signal,
      });
      // MoonBit 一侧刚设了时限
      host.requestFrame();
    },
    http_abort: (id) => {
      const controller = requests.get(id);
      requests.delete(id);
      controller?.abort();
    },
  };
}
