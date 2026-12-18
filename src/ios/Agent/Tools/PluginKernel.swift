// PluginKernel.swift — dsh Cordis 语义子集（融合 P3 内核骨架）。
// 纯 Swift 无 import：服务注册表 + 统一可逆 effect 日志 + 事件 emit/waterfall + 静态 manifest。
// 契约对齐 dsh：vendor/cordis（Context/inject/effect）、docs/cordis-primer.md（5 种 dispatch 取 emit+waterfall 子集）、
// tool-web 范例（name + apply(ctx, config)）。完整 inject 依赖等待、include、5 模式全集留待插件生态需要时再加。
// 并发约定：非线程安全，调用方须限定在单一 actor（App 侧为 @MainActor）。

/// 插件贡献的最小单元：加载函数 + 配置（dsh：apply(ctx, config)）。
struct PluginDescriptor {
    let name: String
    let apply: (PluginContext, [String: Any]) throws -> Void
    let config: [String: Any]
}

/// 可逆注册句柄。调用即回滚（dsh ctx.effect() 语义）。
typealias PluginDisposer = () -> Void

final class PluginContext {
    private var services: [String: Any] = [:]
    /// 每个服务注册的身份令牌：disposer 只移除自己那次注册。
    private var serviceTokens: [String: Int] = [:]
    private var nextToken = 0
    /// 统一可逆日志：服务、监听器、自定义 effect 的 disposer 都压到这里，rollback 逆序弹出。
    private var effects: [PluginDisposer] = []
    private var listeners: [String: [(id: Int, fn: (Any) -> Any?)]] = [:]
    private var waterfallListeners: [String: [(id: Int, fn: (Any, @escaping (Any) -> Any?) -> Any?)]] = [:]

    private var asyncWaterfallListeners: [String: [(id: Int, fn: (Any, @escaping (Any) async -> Any?) async -> Any?)]] = [:]

    // MARK: services

    /// 注册服务。返回精确 disposer（同名重注册后，旧 disposer 惰性）；同名冲突拒绝（不覆盖）。
    @discardableResult
    func registerService(_ name: String, _ value: Any) -> PluginDisposer? {
        guard services[name] == nil else { return nil }
        nextToken += 1
        let token = nextToken
        services[name] = value
        serviceTokens[name] = token
        let disposer: PluginDisposer = { [weak self] in self?.removeService(name, token: token) }
        effects.append(disposer)
        return disposer
    }

    private func removeService(_ name: String, token: Int) {
        guard serviceTokens[name] == token else { return }
        services[name] = nil
        serviceTokens[name] = nil
    }

    func service(_ name: String) -> Any? { services[name] }

    func service<T>(_ name: String, as type: T.Type) -> T? { services[name] as? T }

    // MARK: effects

    /// 登记一个可逆 effect；rollback/disposeAll 时逆序执行。
    func addEffect(_ effect: @escaping PluginDisposer) {
        effects.append(effect)
    }

    /// 当前 effect 日志深度，作为回滚检查点。
    func checkpoint() -> Int { effects.count }

    /// 逆序回滚到检查点（含回滚过程中新登记的 effect）。
    func rollback(to mark: Int) {
        while effects.count > mark { effects.popLast()?() }
    }

    // MARK: events

    /// emit：通知所有监听者，无返回值（dsh dispatch 模式之一）。
    func emit(_ event: String, _ payload: Any) {
        for listener in listeners[event] ?? [] { _ = listener.fn(payload) }
    }

    /// 注册监听者，返回可移除它的 disposer。
    @discardableResult
    func on(_ event: String, _ listener: @escaping (Any) -> Any?) -> PluginDisposer {
        nextToken += 1
        let id = nextToken
        listeners[event, default: []].append((id: id, fn: listener))
        let disposer: PluginDisposer = { [weak self] in self?.listeners[event]?.removeAll { $0.id == id } }
        effects.append(disposer)
        return disposer
    }

    /// waterfall：around 中间件链（dsh primer :35-37）。每个监听者收
    /// (payload, next)；调 next 委派并传递其结果，不调则短路。
    func waterfall(_ event: String, _ payload: Any) -> Any? {
        let chain = waterfallListeners[event] ?? []
        func run(_ index: Int, _ value: Any) -> Any? {
            guard index < chain.count else { return value }
            return chain[index].fn(value) { next in run(index + 1, next) }
        }
        return run(0, payload)
    }

    /// 注册 waterfall 监听者，返回可移除它的 disposer。
    @discardableResult
    func onWaterfall(_ event: String, _ listener: @escaping (Any, @escaping (Any) -> Any?) -> Any?) -> PluginDisposer {
        nextToken += 1
        let id = nextToken
        waterfallListeners[event, default: []].append((id: id, fn: listener))
        let disposer: PluginDisposer = { [weak self] in self?.waterfallListeners[event]?.removeAll { $0.id == id } }
        effects.append(disposer)
        return disposer
    }

    /// waterfall 的异步版。监听者可以 await，例如等待用户审批。
    /// 语义与同步版相同：调 next 委派并返回它的结果，不调 next 就短路。
    func waterfallAsync(_ event: String, _ payload: Any) async -> Any? {
        let chain = asyncWaterfallListeners[event] ?? []
        func run(_ index: Int, _ value: Any) async -> Any? {
            guard index < chain.count else { return value }
            return await chain[index].fn(value) { next in await run(index + 1, next) }
        }
        return await run(0, payload)
    }

    /// 注册异步 waterfall 监听者，返回可移除它的 disposer。
    @discardableResult
    func onAsyncWaterfall(
        _ event: String,
        _ listener: @escaping (Any, @escaping (Any) async -> Any?) async -> Any?
    ) -> PluginDisposer {
        nextToken += 1
        let id = nextToken
        asyncWaterfallListeners[event, default: []].append((id: id, fn: listener))
        let disposer: PluginDisposer = { [weak self] in
            self?.asyncWaterfallListeners[event]?.removeAll { $0.id == id }
        }
        effects.append(disposer)
        return disposer
    }

    // MARK: lifecycle

    /// 回滚全部 effect/服务/监听（插件卸载语义）：先逆序跑 disposer（teardown 期间仍能解析自己的
    /// 服务），再清扫残余。幂等；之后上下文可复用。
    func disposeAll() {
        rollback(to: 0)
        services.removeAll()
        serviceTokens.removeAll()
        listeners.removeAll()
        waterfallListeners.removeAll()
        asyncWaterfallListeners.removeAll()
    }
}

/// 静态 manifest 加载器（iOS 无 npm 动态安装；插件=随 App 打包的描述符清单）。
enum PluginLoader {
    struct LoadFailure {
        let name: String
        let error: Error
    }

    /// 按清单顺序应用插件。单个插件抛错不中断其余：该插件已做的注册回滚到加载前，失败带错误返回。
    static func load(_ manifest: [PluginDescriptor], into context: PluginContext) -> [LoadFailure] {
        var failures: [LoadFailure] = []
        for plugin in manifest {
            let mark = context.checkpoint()
            do {
                try plugin.apply(context, plugin.config)
            } catch {
                context.rollback(to: mark)
                failures.append(LoadFailure(name: plugin.name, error: error))
            }
        }
        return failures
    }
}
