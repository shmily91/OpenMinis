// PluginKernel.swift — dsh Cordis 语义子集（融合 P3 内核骨架）。
// 纯 Swift 无 import：服务注册表 + 可逆 effect（disposer）+ 事件 emit/waterfall + 静态 manifest。
// 契约对齐 dsh：vendor/cordis（Context/inject/effect）、docs/cordis-primer.md（5 种 dispatch 取 emit+waterfall 子集）、
// tool-web 范例（name + apply(ctx, config)）。完整 inject 依赖等待、include、5 模式全集留待插件生态需要时再加。

/// 插件贡献的最小单元：加载函数 + 可选配置。
struct PluginDescriptor {
    let name: String
    let apply: (PluginContext) throws -> Void
    let config: [String: Any]
}

/// 可逆注册句柄。调用即回滚（dsh ctx.effect() 语义）。
typealias PluginDisposer = () -> Void

final class PluginContext {
    private var services: [String: Any] = [:]
    /// 每个服务注册的身份令牌：disposer 只移除自己那次注册。
    private var serviceTokens: [String: Int] = [:]
    private var nextToken = 0
    private var disposers: [PluginDisposer] = []
    private var listeners: [String: [(Any) -> Any?]] = [:]
    private var waterfallListeners: [String: [(Any, @escaping (Any) -> Any?) -> Any?]] = [:]

    // MARK: services

    /// 注册服务。返回精确 disposer（同名重注册后，旧 disposer 惰性）；同名冲突拒绝（不覆盖）。
    @discardableResult
    func registerService(_ name: String, _ value: Any) -> PluginDisposer? {
        guard services[name] == nil else { return nil }
        nextToken += 1
        let token = nextToken
        services[name] = value
        serviceTokens[name] = token
        return { [weak self] in self?.removeService(name, token: token) }
    }

    private func removeService(_ name: String, token: Int) {
        guard serviceTokens[name] == token else { return }
        services[name] = nil
        serviceTokens[name] = nil
    }

    func service(_ name: String) -> Any? { services[name] }

    func service<T>(_ name: String, as type: T.Type) -> T? { services[name] as? T }

    // MARK: effects

    /// 登记一个可逆 effect；内核 dispose 时统一回滚（逆序）。
    func addEffect(_ effect: @escaping PluginDisposer) {
        disposers.append(effect)
    }

    // MARK: events

    /// emit：通知所有监听者，无返回值（dsh dispatch 模式之一）。
    func emit(_ event: String, _ payload: Any) {
        for listener in listeners[event] ?? [] { _ = listener(payload) }
    }

    func on(_ event: String, _ listener: @escaping (Any) -> Any?) {
        listeners[event, default: []].append(listener)
    }

    /// waterfall：around 中间件链（dsh primer :35-37）。每个监听者收
    /// (payload, next)；调 next 委派并传递其结果，不调则短路。
    func waterfall(_ event: String, _ payload: Any) -> Any? {
        let chain = waterfallListeners[event] ?? []
        func run(_ index: Int, _ value: Any) -> Any? {
            guard index < chain.count else { return value }
            return chain[index](value) { next in run(index + 1, next) }
        }
        return run(0, payload)
    }

    func onWaterfall(_ event: String, _ listener: @escaping (Any, @escaping (Any) -> Any?) -> Any?) {
        waterfallListeners[event, default: []].append(listener)
    }

    // MARK: lifecycle

    /// 回滚全部 effect/服务注册（插件卸载语义）。幂等；之后上下文可复用。
    func disposeAll() {
        let all = disposers
        disposers.removeAll()
        services.removeAll()
        serviceTokens.removeAll()
        listeners.removeAll()
        waterfallListeners.removeAll()
        for disposer in all.reversed() { disposer() }
    }
}

/// 静态 manifest 加载器（iOS 无 npm 动态安装；插件=随 App 打包的描述符清单）。
enum PluginLoader {
    /// 按清单顺序应用插件。单个插件抛错不中断其余（返回失败插件名）。
    static func load(_ manifest: [PluginDescriptor], into context: PluginContext) -> [String] {
        var failed: [String] = []
        for plugin in manifest {
            do { try plugin.apply(context) } catch { failed.append(plugin.name) }
        }
        return failed
    }
}
