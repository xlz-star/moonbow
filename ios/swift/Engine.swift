import Foundation
import UIKit

struct GPUIChannelError: Error, Sendable {
    let code: String
    let message: String

    init(_ code: String, _ message: String = "") {
        self.code = code
        self.message = message
    }
}

typealias GPUIEvents = AsyncThrowingStream<GPUIValue, Error>

extension AsyncThrowingStream where Element == GPUIValue, Failure == Error {
    /// 状态类事件只保留最新一项，在二进制编码前合并。生产者用 onTermination 释放资源。
    static func latest(_ build: (Continuation) -> Void) -> Self {
        Self(bufferingPolicy: .bufferingNewest(1), build)
    }
}

/// 单进程、单 MoonBit 运行时。可在导航栈中多次创建和展示 GPUIViewController。
@MainActor
final class GPUIEngine {
    static let shared = GPUIEngine()
    let messenger = GPUIMessenger()
    fileprivate private(set) var started = false
    /// 应用用到的插件（见 Plugins.swift）。第一次访问时注册，最迟在 `start()` 启动 MoonBit 之前。
    private(set) lazy var plugins = attachPlugins()
    private init() {}

    func start() {
        guard !started else { return }
        started = true
        _ = plugins
        gpui_ios_bind({ [messenger] kind, id, name, method, data in
            messenger.receive(kind, id, name, method, data)
        }, { [messenger] active in
            messenger.setActive(active)
        })
        let status = gpui_moon_main(CommandLine.argc, CommandLine.unsafeArgv)
        precondition(status == 0, "MoonBit initialization failed")
        if !gpui_ios_scene_connected() {
            NSLog("Moonbow: SceneDelegate 没有调用 GPUIEngine.shared.connect，应用收不到启动它的链接，也不能恢复状态，见 docs/lifecycle.md")
        }
    }

    func makeViewController() -> GPUIViewController {
        start()
        return GPUIViewController()
    }
}

@MainActor
final class GPUIMessenger {
    typealias BinaryHandler = @MainActor (Data) async throws -> Data
    typealias MethodHandler = @MainActor (String, GPUIValue) async throws -> GPUIValue
    typealias StreamHandler = @MainActor (GPUIValue) throws -> GPUIEvents

    private var methods: [String: MethodHandler] = [:]
    private var messages: [String: BinaryHandler] = [:]
    private var sources: [String: StreamHandler] = [:]
    private var subscriptions: [Int64: (String, Data)] = [:]
    private var tasks: [Int64: Task<Void, Never>] = [:]
    private var active = false
    private var response: Result<Data, GPUIChannelError>?
    fileprivate init() {}

    func setMethodHandler(_ name: String, _ handler: MethodHandler?) {
        methods[name] = handler
    }

    func setBinaryHandler(_ name: String, _ handler: BinaryHandler?) {
        messages[name] = handler
    }

    func setMessageHandler(_ name: String, _ handler: (@MainActor (GPUIValue) async throws -> GPUIValue)?) {
        guard let handler else { messages[name] = nil; return }
        messages[name] = { try await handler(GPUIValue.decode($0)).encoded() }
    }

    func setStreamHandler(_ name: String, _ handler: StreamHandler?) {
        sources[name] = handler
    }

    /// 在下一次主线程调度中进入 MoonBit，避免从当前实体的更新回调中再次访问该实体。
    func sendBinary(_ name: String, _ payload: Data) async throws -> Data {
        await Task.yield()
        try Task.checkCancellation()
        guard GPUIEngine.shared.started else { throw GPUIChannelError("unavailable") }
        guard payload.count <= Int32.max else { throw GPUIChannelError("message_too_large") }
        // MoonBit 消息处理函数同步回复。deliver 返回前没有挂起点。
        defer { response = nil }
        gpui_ios_deliver(.message, 0, name, "", payload)
        guard let response else { throw GPUIChannelError("missing_reply", name) }
        return try response.get()
    }

    func send(_ name: String, _ value: GPUIValue) async throws -> GPUIValue {
        try await GPUIValue.decode(sendBinary(name, value.encoded()))
    }

    fileprivate func receive(_ kind: GPUIRequest, _ id: Int64, _ name: String, _ method: String, _ data: Data) {
        switch kind {
        case .cancel:
            subscriptions[id] = nil
            tasks.removeValue(forKey: id)?.cancel()
        case .reply:
            response = .success(data)
        case .failure:
            response = .failure(GPUIChannelError(name, method))
        case .listen:
            subscriptions[id] = (name, data)
            if active { launch(kind, id, name, method, data) }
        case .binary, .method:
            launch(kind, id, name, method, data)
        @unknown default:
            preconditionFailure("Unknown GPUI request")
        }
    }

    fileprivate func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        for (id, (name, data)) in subscriptions {
            if active { launch(.listen, id, name, "", data) }
            else { tasks.removeValue(forKey: id)?.cancel() }
        }
    }

    private func launch(_ kind: GPUIRequest, _ id: Int64, _ name: String, _ method: String, _ data: Data) {
        // 每个请求只有一个任务。即使平台 API 忽略取消，也不能覆盖恢复后同一订阅的新任务。
        tasks[id] = Task { @MainActor in
            guard !Task.isCancelled else { return }
            do {
                let output: Data
                switch kind {
                case .listen:
                    guard let source = sources[name] else { throw GPUIChannelError("not_implemented", name) }
                    let events = try source(GPUIValue.decode(data))
                    for try await value in events {
                        guard !Task.isCancelled else { return }
                        let event = try value.encoded()
                        guard event.count <= Int32.max else { throw GPUIChannelError("message_too_large") }
                        gpui_ios_deliver(.event, id, "", "", event)
                    }
                    output = Data()
                case .binary:
                    guard let handler = messages[name] else { throw GPUIChannelError("not_implemented", name) }
                    output = try await handler(data)
                default:
                    guard let handler = methods[name] else { throw GPUIChannelError("not_implemented", name) }
                    output = try await handler(method, GPUIValue.decode(data)).encoded()
                }
                guard !Task.isCancelled else { return }
                guard output.count <= Int32.max else { throw GPUIChannelError("message_too_large") }
                finish(id, kind == .listen ? .end : .success, output)
            } catch {
                guard !Task.isCancelled else { return }
                let failure: GPUIChannelError
                if let error = error as? GPUIChannelError {
                    failure = error
                } else if let error = error as? GPUICodecError {
                    failure = GPUIChannelError("invalid_message", error.description)
                } else {
                    failure = GPUIChannelError("native_error", error.localizedDescription)
                }
                finish(id, .failure, Data(), failure)
            }
        }
    }

    private func finish(_ id: Int64, _ delivery: GPUIDelivery, _ data: Data, _ failure: GPUIChannelError? = nil) {
        subscriptions[id] = nil
        tasks[id] = nil
        gpui_ios_deliver(delivery, id, failure?.code ?? "", failure?.message ?? "", data)
    }
}
