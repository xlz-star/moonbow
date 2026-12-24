import native from 'libmoonbow.so'
import { ChannelValue, CodecError, GPUICodec } from './GPUICodec'

// 两个方向分别与 channel/channel.mbt 的 send 和 deliver 对应。
enum Incoming {
  Binary = 0,
  Method = 1,
  Listen = 2,
  Cancel = 3,
  Reply = 4,
  Failure = 5
}

enum Delivery {
  Success = 0,
  Error = 1,
  Event = 2,
  End = 3,
  Message = 4
}

const EMPTY = new Uint8Array(0)
const MESSAGE_ID = BigInt(0)
const MAX_PAYLOAD = 0x7fffffff

export class ChannelError extends Error {
  readonly code: string

  constructor(code: string, message: string) {
    super(message)
    this.code = code
  }
}

export interface EventSink {
  emit(value: ChannelValue): void
  end(): void
  error(code: string, message: string): void
}

// Promise 本身不能取消。处理器可登记一个停止底层操作的回调，也可在异步操作后检查 cancelled。
export interface Cancellation {
  readonly cancelled: boolean
  onCancel(action: () => void): void
}

export type MethodHandler = (method: string, value: ChannelValue, token: Cancellation) => Promise<ChannelValue>
export type MessageHandler = (value: ChannelValue, token: Cancellation) => Promise<ChannelValue>
export type BinaryHandler = (data: Uint8Array, token: Cancellation) => Promise<Uint8Array>
export type StreamHandler = (value: ChannelValue, sink: EventSink) => () => void

function register<T>(handlers: Map<string, T>, name: string, handler: T | null): void {
  if (handler === null) handlers.delete(name)
  else handlers.set(name, handler)
}

function channelError(error: Error): ChannelError {
  if (error instanceof ChannelError) return error
  if (error instanceof CodecError) return new ChannelError('invalid_message', error.message)
  return new ChannelError('native_error', error instanceof Error ? error.message : String(error))
}

class ChannelRequest implements EventSink, Cancellation {
  readonly kind: number
  readonly id: bigint
  readonly name: string
  readonly method: string
  readonly data: Uint8Array
  private readonly pending: Map<bigint, ChannelRequest>
  private cleanup?: () => void

  constructor(pending: Map<bigint, ChannelRequest>, kind: number, id: bigint, name: string,
    method: string, data: Uint8Array) {
    this.pending = pending
    this.kind = kind
    this.id = id
    this.name = name
    this.method = method
    this.data = data
  }

  get cancelled(): boolean {
    return this.pending.get(this.id) !== this
  }

  onCancel(action: () => void): void {
    this.cleanup = action
    if (this.cancelled) this.stop()
  }

  stop(): void {
    const action = this.cleanup
    if (action === undefined) return
    this.cleanup = undefined
    try {
      action()
    } catch (error) {
      // 清理失败不能阻断其他订阅的暂停或吞掉已经确定的结束通知。
      console.error(`GPUI 通道 ${this.name} 清理失败：${String(error)}`)
    }
  }

  finish(kind: Delivery, code: string, message: string, data: Uint8Array): void {
    if (this.cancelled) return
    this.pending.delete(this.id)
    if (this.kind === Incoming.Listen) this.stop()
    native.deliver(kind, this.id, code, message, data)
  }

  fail(error: Error): void {
    const failure = channelError(error)
    this.finish(Delivery.Error, failure.code, failure.message, EMPTY)
  }

  // 事件也排队交付。即使生产者在注册时立即结束，仍能先拿到清理回调。
  emit(value: ChannelValue): void {
    setTimeout(() => {
      if (this.cancelled) return
      let bytes: Uint8Array
      try {
        bytes = GPUICodec.encode(value)
      } catch (error) {
        this.fail(error as Error)
        return
      }
      native.deliver(Delivery.Event, this.id, '', '', bytes)
    }, 0)
  }

  end(): void {
    setTimeout(() => this.finish(Delivery.End, '', '', EMPTY), 0)
  }

  error(code: string, message: string): void {
    setTimeout(() => this.finish(Delivery.Error, code, message, EMPTY), 0)
  }
}

// 单进程、单 MoonBit 运行时。宿主在 UI 线程注册处理器，传 null 注销。
export class GPUIMessenger {
  private static readonly instance: GPUIMessenger = new GPUIMessenger()
  private readonly methods = new Map<string, MethodHandler>()
  private readonly messages = new Map<string, BinaryHandler>()
  private readonly sources = new Map<string, StreamHandler>()
  private readonly requests = new Map<bigint, ChannelRequest>()
  private running: boolean = false
  private active: boolean = false
  private response?: Uint8Array | ChannelError

  private constructor() {}

  static shared(): GPUIMessenger {
    return GPUIMessenger.instance
  }

  started(): void {
    this.running = true
  }

  setMethodHandler(name: string, handler: MethodHandler | null): void {
    register(this.methods, name, handler)
  }

  setStreamHandler(name: string, handler: StreamHandler | null): void {
    register(this.sources, name, handler)
  }

  setBinaryHandler(name: string, handler: BinaryHandler | null): void {
    register(this.messages, name, handler)
  }

  setMessageHandler(name: string, handler: MessageHandler | null): void {
    if (handler === null) {
      this.setBinaryHandler(name, null)
      return
    }
    this.setBinaryHandler(name, async (data: Uint8Array, token: Cancellation): Promise<Uint8Array> => {
      const value = await handler(GPUICodec.decode(data), token)
      return GPUICodec.encode(value)
    })
  }

  // 延后一轮进入 MoonBit，避免重入正在更新的实体。deliver 和同步回复之间没有挂起点。
  async sendBinary(name: string, payload: Uint8Array, isCancelled?: () => boolean): Promise<Uint8Array> {
    await new Promise<void>((resolve) => {
      setTimeout(resolve, 0)
    })
    if (isCancelled !== undefined && isCancelled()) throw new ChannelError('cancelled', name)
    if (!this.running) throw new ChannelError('unavailable', name)
    if (payload.length > MAX_PAYLOAD) throw new ChannelError('message_too_large', name)
    try {
      native.deliver(Delivery.Message, MESSAGE_ID, name, '', payload)
      if (this.response instanceof ChannelError) throw this.response
      if (this.response === undefined) throw new ChannelError('missing_reply', name)
      return this.response
    } finally {
      this.response = undefined
    }
  }

  async send(name: string, value: ChannelValue, isCancelled?: () => boolean): Promise<ChannelValue> {
    try {
      const data = await this.sendBinary(name, GPUICodec.encode(value), isCancelled)
      return GPUICodec.decode(data)
    } catch (error) {
      throw channelError(error as Error)
    }
  }

  receive(kind: number, id: bigint, name: string, method: string, data: Uint8Array): void {
    if (kind === Incoming.Reply || kind === Incoming.Failure) {
      this.response = kind === Incoming.Reply ? data : new ChannelError(name, method)
      return
    }
    if (kind === Incoming.Cancel) {
      const previous = this.requests.get(id)
      if (previous !== undefined) {
        this.requests.delete(id)
        setTimeout(() => previous.stop(), 0)
      }
      return
    }
    const request = new ChannelRequest(this.requests, kind, id, name, method, data)
    this.requests.set(id, request)
    if (kind !== Incoming.Listen || this.active) this.schedule(request)
  }

  setActive(active: boolean): void {
    if (this.active === active) return
    this.active = active
    this.requests.forEach((request: ChannelRequest) => {
      if (request.kind !== Incoming.Listen) return
      if (active) {
        this.schedule(request)
      } else {
        // 恢复时沿用订阅编号，但已排队的旧事件只能匹配原来的请求对象。
        const next = new ChannelRequest(this.requests, request.kind, request.id, request.name,
          request.method, request.data)
        this.requests.set(request.id, next)
        request.stop()
      }
    })
  }

  private schedule(request: ChannelRequest): void {
    setTimeout(() => this.run(request), 0)
  }

  private async run(request: ChannelRequest): Promise<void> {
    if (request.cancelled) return
    let output: Uint8Array
    try {
      if (request.kind === Incoming.Listen) {
        const source = this.sources.get(request.name)
        if (source === undefined) throw new ChannelError('not_implemented', request.name)
        request.onCancel(source(GPUICodec.decode(request.data), request))
        return
      }
      if (request.kind === Incoming.Method) {
        const handler = this.methods.get(request.name)
        if (handler === undefined) throw new ChannelError('not_implemented', request.name)
        const value = await handler(request.method, GPUICodec.decode(request.data), request)
        if (request.cancelled) return
        output = GPUICodec.encode(value)
      } else {
        const handler = this.messages.get(request.name)
        if (handler === undefined) throw new ChannelError('not_implemented', request.name)
        output = await handler(request.data, request)
        if (!(output instanceof Uint8Array)) throw new CodecError('二进制回复必须为 Uint8Array')
        if (output.length > MAX_PAYLOAD) throw new ChannelError('message_too_large', request.name)
      }
    } catch (error) {
      request.fail(error as Error)
      return
    }
    request.finish(Delivery.Success, '', '', output)
  }
}
