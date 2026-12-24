// examples/http_check 用的本地测试服务。
//
// 用法：deno run --allow-net --allow-write=<目录> tools/http_check/server.ts [端口] [报告目录]
// Android 模拟器先 `adb reverse tcp:8787 tcp:8787`，鸿蒙用 `hdc rport tcp:8787 tcp:8787`。
//
// 只记录检查结果和取消状态，不记录请求的头和正文。

const port = Number(Deno.args[0] ?? "8787");
const reports = Deno.args[1];
const slow = new Map<string, string>();

function json(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "content-type": "application/json" },
  });
}

function hex(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

function sleep(ms: number, signal: AbortSignal): Promise<boolean> {
  return new Promise((resolve) => {
    const timer = setTimeout(() => resolve(true), ms);
    signal.addEventListener("abort", () => {
      clearTimeout(timer);
      resolve(false);
    });
  });
}

async function handle(request: Request, info: Deno.ServeHandlerInfo): Promise<Response> {
  const url = new URL(request.url);
  const query = url.searchParams;
  switch (url.pathname) {
    case "/echo": {
      const body = new Uint8Array(await request.arrayBuffer());
      return json({
        method: request.method,
        headers: [...request.headers],
        body_len: body.length,
        body_hex: hex(body),
      });
    }
    case "/cookies": {
      const headers = new Headers();
      headers.append("set-cookie", "a=1; Path=/; Expires=Wed, 21 Oct 2026 07:28:00 GMT; HttpOnly");
      headers.append("x-multi", "one");
      headers.append("set-cookie", "b=2; Path=/");
      headers.append("x-multi", "two");
      return new Response("cookies", { headers });
    }
    case "/conn":
      // 客户端的源端口：同一个 TCP 连接上的请求相同
      return new Response(String((info.remoteAddr as Deno.NetAddr).port));
    case "/redirect":
      return new Response("moved", { status: 302, headers: { location: "/echo" } });
    case "/gzip": {
      // 正文是 4000 个 a；请求接受 gzip 时压缩
      const plain = new TextEncoder().encode("a".repeat(4000));
      const accepts = request.headers.get("accept-encoding") ?? "";
      if (!/gzip/.test(accepts)) return new Response(plain);
      const zipped = await new Response(
        new Blob([plain]).stream().pipeThrough(new CompressionStream("gzip")),
      ).arrayBuffer();
      return new Response(zipped, { headers: { "content-encoding": "gzip" } });
    }
    case "/big": {
      const n = Number(query.get("n") ?? "0");
      // 分块发送，不带长度
      const stream = new ReadableStream({
        start(controller) {
          for (let sent = 0; sent < n; sent += 1000) {
            controller.enqueue(new Uint8Array(Math.min(1000, n - sent)).fill(0x62));
          }
          controller.close();
        },
      });
      return new Response(stream);
    }
    case "/slow": {
      const id = query.get("id") ?? "";
      slow.set(id, "waiting");
      const done = await sleep(Number(query.get("ms") ?? "3000"), request.signal);
      slow.set(id, done ? "completed" : "aborted");
      return new Response("slow");
    }
    case "/slow-status":
      return new Response(slow.get(query.get("id") ?? "") ?? "unknown");
    case "/drip": {
      // 立即返回头，之后每 300 毫秒一个字节，共 10 秒
      let count = 0;
      let timer = 0;
      const stream = new ReadableStream({
        start(controller) {
          timer = setInterval(() => {
            controller.enqueue(new Uint8Array([0x2e]));
            if (++count >= 33) {
              clearInterval(timer);
              controller.close();
            }
          }, 300);
        },
        cancel() {
          clearInterval(timer);
        },
      });
      return new Response(stream);
    }
    case "/report": {
      const text = await request.text();
      console.log(text);
      if (reports) {
        const name = (query.get("platform") ?? "unknown").replace(/[^a-z0-9-]/gi, "");
        await Deno.writeTextFile(`${reports}/${name}.txt`, text);
      }
      return new Response("ok");
    }
    default:
      return new Response("not found", { status: 404 });
  }
}

/** 网页和这个服务不同源：允许跨域，让页面能读全部响应头。 */
async function serve(request: Request, info: Deno.ServeHandlerInfo): Promise<Response> {
  const cross = request.headers.has("origin");
  const response = cross && request.method === "OPTIONS"
    ? new Response(null, { status: 204 })
    : await handle(request, info);
  if (cross) {
    response.headers.set("access-control-allow-origin", "*");
    response.headers.set("access-control-expose-headers", "*");
    response.headers.set("access-control-allow-methods", "GET, HEAD, POST, PUT, PATCH, DELETE");
    response.headers.set("access-control-allow-headers", "content-type, x-check, x-other");
  }
  return response;
}

Deno.serve({ port, hostname: "0.0.0.0" }, serve);
