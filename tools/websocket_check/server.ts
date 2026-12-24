// WebSocket 自检（check.mbt）用的本地测试服务。
//
// 用法：
//   openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 30 \
//     -subj /CN=localhost -addext subjectAltName=DNS:localhost
//   deno run --allow-net --allow-read tools/websocket_check/server.ts 8789 cert.pem key.pem
// 8790 端口用这张不受信任的证书提供 wss，检查证书错误；不给证书时只有 8789。只监听本机，Android
// 先 `adb reverse` 这两个端口，鸿蒙用 `hdc rport`。
//
// 直接读写 TCP，握手和帧都自己处理，这样才能做出不守规矩的服务器：错误的
// Sec-WebSocket-Accept、不合法的 UTF-8、不回应心跳和关闭、不发关闭帧就断开。
// 只记录连接数和关闭码，不记录消息内容。

const port = Number(Deno.args[0] ?? "8789");
const encoder = new TextEncoder();
const decoder = new TextDecoder();

const TEXT = 1;
const BINARY = 2;
const CLOSE = 8;
const PING = 9;
const PONG = 10;

// 当前各条连接的路径、累计连接数，最近一次收到的关闭帧，以及那条连接上之前收到的消息字节数
const stats = { live: [] as string[], total: 0, closeCode: 0, closeReason: "", received: 0 };

interface Frame {
  opcode: number;
  fin: boolean;
  payload: Uint8Array<ArrayBuffer>;
}

class Peer {
  private buffer = new Uint8Array(0);
  private parts: Frame[] = [];

  constructor(private conn: Deno.Conn) {}

  private async more(): Promise<boolean> {
    const chunk = new Uint8Array(65536);
    const n = await this.conn.read(chunk);
    if (n === null) return false;
    const joined = new Uint8Array(this.buffer.length + n);
    joined.set(this.buffer);
    joined.set(chunk.subarray(0, n), this.buffer.length);
    this.buffer = joined;
    return true;
  }

  async take(n: number): Promise<Uint8Array<ArrayBuffer> | null> {
    if (this.buffer.length < n) {
      // 大消息按需要的长度一次分配，免得逐块拼接
      const out = new Uint8Array(n);
      out.set(this.buffer);
      let at = this.buffer.length;
      while (at < n) {
        const got = await this.conn.read(out.subarray(at));
        if (got === null) return null;
        at += got;
      }
      this.buffer = new Uint8Array(0);
      return out;
    }
    const out = this.buffer.slice(0, n);
    this.buffer = this.buffer.slice(n);
    return out;
  }

  /** 请求行和请求头；名字换成小写。 */
  async head(): Promise<{ target: string; headers: [string, string][] } | null> {
    for (;;) {
      const text = decoder.decode(this.buffer);
      const end = text.indexOf("\r\n\r\n");
      if (end >= 0) {
        const lines = text.slice(0, end).split("\r\n");
        this.buffer = this.buffer.slice(encoder.encode(text.slice(0, end + 4)).length);
        const headers = lines.slice(1).map((line): [string, string] => {
          const colon = line.indexOf(":");
          return [line.slice(0, colon).toLowerCase(), line.slice(colon + 1).trim()];
        });
        return { target: lines[0].split(" ")[1], headers };
      }
      if (!await this.more()) return null;
    }
  }

  /** 下一条完整的消息或控制帧。浏览器会把大消息拆成很多帧，这里拼起来；中间的控制帧先交出去。 */
  async frame(): Promise<Frame | null> {
    for (;;) {
      const frame = await this.single();
      if (!frame || frame.opcode >= CLOSE) return frame;
      if (frame.opcode !== 0) this.parts = [];
      this.parts.push(frame);
      if (!frame.fin) continue;
      const [first, ...rest] = this.parts;
      this.parts = [];
      if (rest.length === 0) return first;
      const payload = new Uint8Array(await new Blob([first, ...rest].map((part) => part.payload)).arrayBuffer());
      return { opcode: first.opcode, fin: true, payload };
    }
  }

  private async single(): Promise<Frame | null> {
    const head = await this.take(2);
    if (!head) return null;
    let length = head[1] & 0x7f;
    if (length >= 126) {
      const size = length === 126 ? 2 : 8;
      const bytes = await this.take(size);
      if (!bytes) return null;
      length = 0;
      for (const b of bytes) length = length * 256 + b;
    }
    if (!(head[1] & 0x80)) throw new Error("客户端的帧没有掩码");
    const mask = await this.take(4);
    const payload = await this.take(length);
    if (!mask || !payload) return null;
    for (let i = 0; i < payload.length; i++) payload[i] ^= mask[i & 3];
    return { opcode: head[0] & 0x0f, fin: (head[0] & 0x80) !== 0, payload };
  }

  async write(bytes: Uint8Array): Promise<void> {
    for (let at = 0; at < bytes.length;) at += await this.conn.write(bytes.subarray(at));
  }

  async send(opcode: number, payload: Uint8Array | string, fin = true): Promise<void> {
    const data = typeof payload === "string" ? encoder.encode(payload) : payload;
    const head = data.length < 126
      ? [data.length]
      : data.length < 65536
      ? [126, data.length >> 8, data.length & 255]
      : [127, 0, 0, 0, 0, data.length >>> 24, (data.length >> 16) & 255, (data.length >> 8) & 255, data.length & 255];
    const frame = new Uint8Array(1 + head.length + data.length);
    frame.set([(fin ? 0x80 : 0) | opcode, ...head]);
    frame.set(data, 1 + head.length);
    await this.write(frame);
  }

  sendClose(code: number, reason: string): Promise<void> {
    return this.send(CLOSE, new Uint8Array([code >> 8, code & 255, ...encoder.encode(reason)]));
  }
}

async function accept(key: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-1", encoder.encode(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"));
  return btoa(String.fromCharCode(...new Uint8Array(digest)));
}

function sleep(ms: number): Promise<void> {
  const { promise, resolve } = Promise.withResolvers<void>();
  setTimeout(resolve, ms);
  return promise;
}

/** 收到的关闭帧记下来，回应同样的内容。 */
async function answerClose(peer: Peer, payload: Uint8Array, received: number): Promise<void> {
  stats.received = received;
  stats.closeCode = payload.length >= 2 ? payload[0] * 256 + payload[1] : 1005;
  stats.closeReason = decoder.decode(payload.subarray(2));
  await peer.send(CLOSE, payload);
}

async function serve(conn: Deno.Conn): Promise<void> {
  const peer = new Peer(conn);
  const request = await peer.head();
  if (!request) return;
  const url = new URL(request.target, "http://localhost");
  const query = url.searchParams;
  const header = (name: string) => request.headers.find(([key]) => key === name)?.[1];
  const plain = (status: string, body: string, extra = "") =>
    peer.write(encoder.encode(
      `HTTP/1.1 ${status}\r\nContent-Type: application/json\r\nAccess-Control-Allow-Origin: *\r\n${extra}` +
        `Content-Length: ${encoder.encode(body).length}\r\nConnection: close\r\n\r\n${body}`,
    ));

  if (url.pathname === "/reject") {
    const status = query.get("status") ?? "401";
    const extra: Record<string, string> = {
      "401": 'WWW-Authenticate: Basic realm="test"\r\n',
      "302": "Location: /echo\r\n",
    };
    return plain(`${status} Rejected`, "{}", extra[status] ?? "");
  }
  // 建立了 TCP 连接，但一直不回应握手
  if (url.pathname === "/stall") return sleep(Number(query.get("ms") ?? "20000"));
  // 握手的响应头没完没了
  if (url.pathname === "/endless-head") {
    await peer.write(encoder.encode("HTTP/1.1 101 Switching Protocols\r\n"));
    for (;;) {
      await peer.write(encoder.encode(`X-Pad: ${"a".repeat(1000)}\r\n`));
      await sleep(1);
    }
  }
  const key = header("sec-websocket-key");
  if (!key) return plain("200 OK", JSON.stringify(stats));

  const offered = (header("sec-websocket-protocol") ?? "").split(",").map((s) => s.trim());
  const protocol = query.get("protocol") ?? ["chat", "superchat"].find((name) => offered.includes(name));
  const proof = url.pathname === "/bad-accept" ? "AAAAAAAAAAAAAAAAAAAAAAAAAAA=" : await accept(key);
  await peer.write(encoder.encode(
    "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" +
      `Sec-WebSocket-Accept: ${proof}\r\n${protocol ? `Sec-WebSocket-Protocol: ${protocol}\r\n` : ""}\r\n`,
  ));
  // 查询状态的连接自己不计数
  if (url.pathname === "/stats") {
    await peer.send(TEXT, JSON.stringify(stats));
    await peer.frame();
    return;
  }
  stats.live.push(url.pathname);
  stats.total += 1;
  try {
    await talk(peer, url, request.headers);
  } finally {
    stats.live.splice(stats.live.indexOf(url.pathname), 1);
  }
}

async function talk(peer: Peer, url: URL, headers: [string, string][]): Promise<void> {
  const query = url.searchParams;
  switch (url.pathname) {
    case "/close":
      // 握手后马上由服务器关闭；code 为空时发不带码的关闭帧
      if (query.get("code")) await peer.sendClose(Number(query.get("code")), query.get("reason") ?? "");
      else await peer.send(CLOSE, new Uint8Array(0));
      await peer.frame();
      return;
    case "/drop":
      // 不发关闭帧就断开
      await sleep(Number(query.get("ms") ?? "0"));
      return;
    case "/big": {
      const data = new Uint8Array(Number(query.get("n") ?? "0")).fill(0x62);
      await peer.send(query.get("text") ? TEXT : BINARY, data);
      break;
    }
    case "/declare": {
      // 只声明一个很大的长度，不发内容
      const n = Number(query.get("n") ?? "0");
      const bytes = [n / 2 ** 32, n].map((v) => Math.floor(v) >>> 0).flatMap((v) => [v >>> 24, (v >> 16) & 255, (v >> 8) & 255, v & 255]);
      await peer.write(new Uint8Array([0x80 | BINARY, 127, ...bytes]));
      break;
    }
    case "/fragments":
      // 一条文字分三片，在汉字中间切开，中间夹一个 ping
      {
        const data = encoder.encode("分片的消息");
        await peer.send(TEXT, data.subarray(0, 4), false);
        await peer.send(PING, "mid");
        await peer.send(0, data.subarray(4, 10), false);
        await peer.send(0, data.subarray(10));
      }
      break;
    case "/bad-utf8":
      await peer.send(TEXT, new Uint8Array([0x61, 0xff, 0xfe]));
      break;
    case "/headers":
      await peer.send(TEXT, JSON.stringify(headers));
      break;
    case "/burst": {
      // 连续很多条小消息，然后关闭：检查顺序，以及关闭在所有消息之后
      const n = Number(query.get("n") ?? "1000");
      for (let i = 0; i < n; i++) await peer.send(TEXT, String(i));
      await peer.sendClose(1000, "burst");
      await peer.frame();
      return;
    }
    case "/ping":
      await peer.send(PING, "are you there");
      break;
  }
  // /silent 不回应 ping 和关闭，/sink 只收不回，其余的都回显
  const silent = url.pathname === "/silent";
  const slow = Number(query.get("slow") ?? "0");
  if (slow) await sleep(slow);
  let received = 0;
  for (;;) {
    const frame = await peer.frame();
    if (!frame) return;
    if (frame.opcode === PONG) {
      if (url.pathname === "/ping") await peer.send(TEXT, `pong ${decoder.decode(frame.payload)}`);
    } else if (frame.opcode === PING) {
      if (!silent) await peer.send(PONG, frame.payload);
    } else if (frame.opcode === CLOSE) {
      if (silent) continue;
      await answerClose(peer, frame.payload, received);
      return;
    } else {
      received += frame.payload.length;
      if (silent || url.pathname === "/sink") continue;
      await peer.send(frame.opcode, frame.payload);
      if (url.pathname === "/close-after") {
        // 收到第一条消息后回显，再由服务器关闭
        await peer.sendClose(4002, "收到了");
        await peer.frame();
        return;
      }
    }
  }
}

async function listen(listener: Deno.Listener): Promise<void> {
  for await (const conn of listener) {
    serve(conn).catch(() => {}).finally(() => {
      try {
        conn.close();
      } catch {
        // 对方已经断开
      }
    });
  }
}

const jobs = [listen(Deno.listen({ port, hostname: "127.0.0.1" }))];
if (Deno.args[2]) {
  const cert = await Deno.readTextFile(Deno.args[1]);
  const key = await Deno.readTextFile(Deno.args[2]);
  jobs.push(listen(Deno.listenTls({ port: port + 1, hostname: "127.0.0.1", cert, key })));
}
console.log(`监听 ${port}`);
await Promise.all(jobs);
