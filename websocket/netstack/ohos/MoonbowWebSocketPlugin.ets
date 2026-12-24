import { bundleManager } from '@kit.AbilityKit'
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit'
import { cert } from '@kit.DeviceCertificateKit'
import { connection, socket } from '@kit.NetworkKit'
import { ChannelValue } from '../../GPUICodec'
import { Cancellation, ChannelError } from '../../GPUIMessenger'
import { GPUIPlugin, GPUIPluginBinding } from '../../GPUIPlugin'

// websocket/netstack 的 ArkTS 部分，只负责建立 TCP、TLS 连接和收发原始字节，协议在 MoonBit
// 一侧。收到的字节按系统回调的次序排队，MoonBit 用 `next` 成批取走。一条连接同时最多有一个
// open、connect 或 send，由 MoonBit 保证，见 netstack.mbt。

const CHANNEL = 'xlz-star/moonbow/websocket'

const IPV6 = 2
// 连接时限由 MoonBit 一侧计，这里只是不用系统较短的默认值。
const NO_TIMEOUT = 0x7fffffff
// TLSSocket 没能建立 TCP 连接时的错误码（“SSL is null”）。
const NOT_CONNECTED = 2303501

// 系统在线程池里同步完成 TLS 握手，对方没有反应时一直占着线程。线程池很小，占满之后应用里的
// 异步接口全部停住，所以限制同时握手的条数，其余的排队。
const MAX_HANDSHAKES = 2
let handshakes = 0
const turns: Array<() => void> = []

async function inTurn(action: () => Promise<void>): Promise<void> {
  if (handshakes < MAX_HANDSHAKES) {
    handshakes++
  } else {
    await new Promise<void>((resolve) => { turns.push(resolve) })
  }
  try {
    await action()
  } finally {
    // 有人在等时直接把名额让给它
    const next = turns.shift()
    if (next === undefined) handshakes--
    else next()
  }
}

// 收到一段字节，null 表示对方断开或者连接中断。
type Receive = (chunk: Uint8Array | null) => void

interface Wire {
  // 绑定到任意本地端口，返回描述符。
  bind(local: socket.NetAddress): Promise<number>
  connect(remote: socket.NetAddress): Promise<void>
  send(data: ArrayBuffer): Promise<void>
  close(): Promise<void>
}

class TcpWire implements Wire {
  private readonly tcp: socket.TCPSocket = socket.constructTCPSocketInstance()

  constructor(receive: Receive) {
    this.tcp.on('message', (info: socket.SocketMessageInfo) => receive(new Uint8Array(info.message)))
    this.tcp.on('close', () => receive(null))
    this.tcp.on('error', () => receive(null))
  }

  async bind(local: socket.NetAddress): Promise<number> {
    await this.tcp.bind(local)
    return await this.tcp.getSocketFd()
  }

  async connect(remote: socket.NetAddress): Promise<void> {
    await this.tcp.connect({ address: remote, timeout: NO_TIMEOUT })
  }

  async send(data: ArrayBuffer): Promise<void> {
    await this.tcp.send({ data: data })
  }

  async close(): Promise<void> {
    await this.tcp.close()
  }
}

class TlsWire implements Wire {
  private readonly tls: socket.TLSSocket = socket.constructTLSSocketInstance()
  private readonly receive: Receive
  private readonly ipName: Uint8Array

  // `ipName` 是目标 IP 作为证书备用名称的 DER 编码，目标是域名时为空。
  constructor(receive: Receive, ipName: Uint8Array) {
    this.receive = receive
    this.ipName = ipName
  }

  async bind(local: socket.NetAddress): Promise<number> {
    await this.tls.bind(local)
    // 绑定之前登记的监听会被系统丢掉，也不报错
    this.tls.on('message', (info: socket.SocketMessageInfo) => this.receive(new Uint8Array(info.message)))
    this.tls.on('close', () => this.receive(null))
    this.tls.on('error', () => this.receive(null))
    return await this.tls.getSocketFd()
  }

  async connect(remote: socket.NetAddress): Promise<void> {
    try {
      await this.tls.connect({ address: remote, secureOptions: {} })
      await this.checkHost(remote.address)
    } catch (error) {
      const failure = error as BusinessError
      throw new ChannelError(failure.code === NOT_CONNECTED ? 'unreachable' : 'tls',
        `${failure.code} ${failure.message}`)
    }
  }

  // 系统校验了证书链，但 6.1 和更早的版本不管主机名对不对都算连上，所以自己核对。
  private async checkHost(host: string): Promise<void> {
    const raw = await this.tls.getRemoteCertificate()
    const leaf = await cert.createX509Cert({ data: raw.data, encodingFormat: cert.EncodingFormat.FORMAT_DER })
    if (this.ipName.length > 0) {
      // sslHostname 只和证书里的域名比
      const found = leaf.match({
        subjectAlternativeNames: [{ type: cert.GeneralNameType.GENERAL_NAME_TYPE_IP_ADDRESS, name: this.ipName }],
        matchAllSubjectAltNames: false
      })
      if (!found) throw new ChannelError('tls', '证书不是发给这个 IP 的')
      return
    }
    // 不指定 SSL 策略时系统不看 sslHostname
    await cert.createX509CertChain([leaf]).validate({
      trustAnchors: [{ CACert: leaf }],
      policy: cert.ValidationPolicyType.VALIDATION_POLICY_TYPE_SSL,
      sslHostname: host
    })
  }

  async send(data: ArrayBuffer): Promise<void> {
    await this.tls.send(data)
  }

  async close(): Promise<void> {
    await this.tls.close()
  }
}

class Connection {
  private readonly secure: boolean
  private readonly host: string
  private readonly port: number
  private readonly wire: Wire
  private family: number = 1
  private chunks: Array<ChannelValue> = []
  private waiting?: (chunks: Array<ChannelValue>) => void
  // 进行中的操作，不会失败
  private busy: Promise<void> = Promise.resolve()
  private closed: boolean = false

  constructor(host: string, port: number, secure: boolean, ipName: Uint8Array) {
    this.host = host
    this.port = port
    this.secure = secure
    const receive: Receive = (chunk) => this.push(chunk)
    this.wire = secure ? new TlsWire(receive, ipName) : new TcpWire(receive)
  }

  // 建立套接字，还不连接。返回描述符，MoonBit 用它打断后面的操作。
  open(): Promise<number> {
    return this.track((async (): Promise<number> => {
      // 系统把当前网络能用的地址排在前面
      const found = await connection.getAddressesByName(this.host)
      this.family = found[0].family ?? 1
      return await this.wire.bind({ address: this.family === IPV6 ? '::' : '0.0.0.0', family: this.family })
    })())
  }

  connect(): Promise<void> {
    const action = async (): Promise<void> => {
      if (this.closed) throw new ChannelError('closed', '连接已经结束')
      await this.wire.connect({ address: this.host, port: this.port, family: this.family })
    }
    return this.track(this.secure ? inTurn(action) : action())
  }

  send(data: ArrayBuffer): Promise<void> {
    return this.track((async (): Promise<void> => {
      if (this.closed) return
      try {
        await this.wire.send(data)
      } catch (error) {
        console.error(`Moonbow WebSocket：发送失败 ${(error as BusinessError).code}`)
        this.push(null)
      }
    })())
  }

  // 取走收到的字节，没有时等到有为止。
  next(token: Cancellation): Promise<Array<ChannelValue>> {
    return new Promise<Array<ChannelValue>>((resolve) => {
      this.waiting = resolve
      token.onCancel(() => { this.waiting = undefined })
      this.deliver()
    })
  }

  // 等进行中的操作返回后关闭：系统的 TLS 实现在发送途中关闭，会访问已经释放的内存。
  async close(): Promise<void> {
    this.closed = true
    this.chunks = []
    this.waiting = undefined
    await this.busy
    try {
      await this.wire.close()
    } catch (error) {
      // 没有连上时系统报告失败，描述符由 MoonBit 一侧释放
    }
  }

  private track<T>(work: Promise<T>): Promise<T> {
    this.busy = work.then(() => {}, () => {})
    return work
  }

  private push(chunk: Uint8Array | null): void {
    if (this.closed) return
    this.chunks.push(chunk)
    this.deliver()
  }

  private deliver(): void {
    const waiting = this.waiting
    if (waiting === undefined || this.chunks.length === 0) return
    const chunks = this.chunks
    this.waiting = undefined
    this.chunks = []
    waiting(chunks)
  }
}

function field(value: ChannelValue, name: string): ChannelValue {
  if (!(value instanceof Map)) throw new ChannelError('invalid_arguments', name)
  return (value as Map<string, ChannelValue>).get(name) ?? null
}

// 只留可见 ASCII，和其他平台的默认 User-Agent 格式相同。
function userAgent(): string {
  const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
  const version = info.versionName.replace(/[^A-Za-z0-9._-]/g, '')
  const os = `${deviceInfo.distributionOSName} ${deviceInfo.distributionOSVersion}`.replace(/[^\x20-\x7e]|[()\\]/g, '')
  return `${info.name}/${version === '' ? '0' : version} (${os.trim()})`
}

export class MoonbowWebSocketPlugin implements GPUIPlugin {
  readonly name: string = 'MoonbowWebSocketPlugin'
  private readonly connections: Map<bigint, Connection> = new Map()

  onAttach(binding: GPUIPluginBinding): void {
    binding.messenger.setMethodHandler(CHANNEL,
      async (method: string, value: ChannelValue, token: Cancellation): Promise<ChannelValue> => {
        if (method === 'open') {
          const opened = new Connection(String(field(value, 'host')), Number(field(value, 'port')),
            field(value, 'secure') === true, (field(value, 'ip_name') as Uint8Array).slice())
          this.connections.set(field(value, 'id') as bigint, opened)
          const reply: Array<ChannelValue> = [BigInt(await opened.open()), userAgent()]
          return reply
        }
        if (method === 'send') {
          // 通道给的数组可能只是一大块缓冲区里的一段
          const bytes = field(value, 'data') as Uint8Array
          await this.find(field(value, 'id')).send(bytes.slice().buffer as ArrayBuffer)
          return null
        }
        if (method === 'connect') {
          await this.find(value).connect()
          return null
        }
        if (method === 'next') return await this.find(value).next(token)
        if (method === 'close') {
          const closing = this.find(value)
          this.connections.delete(value as bigint)
          await closing.close()
          return null
        }
        throw new ChannelError('not_implemented', method)
      })
  }

  private find(id: ChannelValue): Connection {
    const found = this.connections.get(id as bigint)
    if (found === undefined) throw new ChannelError('closed', '连接已经结束')
    return found
  }
}
