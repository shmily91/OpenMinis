// ToolHost.swift — 工具宿主：一次 agent 循环运行装载一次插件清单，每个模型步从它取一份固定声明。
// dsh 对应物：core/tools（ctx.tools 注册表）与 core/tools/src/step.ts（ToolStep：每步固定声明条目）。
// 纯 Swift 无 import（iOS 侧与 Linux 单测共用）。并发约定同 PluginKernel：限定单一 actor。

/// 一个模型步的工具面：该步声明给模型的工具定义 + 经清单装载出的分发面。
/// 同一步内模型发出的所有工具调用共享同一个 step。
struct ToolStep<Def, Req, Res> {
    /// 该步声明给模型的工具定义，按声明顺序。
    let declaredDefinitions: [Def]
    let declaredNames: [String]
    /// 与上一步相比声明是否变化。变了就意味着发给模型的工具列表不同，
    /// 下一次请求的前缀必然失配（前缀缓存整段失效）——缓存审计里的“工具列表波动”在此可观测。
    let declarationsChanged: Bool
    let registry: ToolRegistry<Def, Req, Res>?
    let policy: ToolPolicy

    /// 按名解析可执行的工具；未注册返回 nil（调用方走未知工具路径）。
    func handler(for name: String) -> ToolRegistration<Def, Req, Res>? { registry?.get(name) }
}

final class ToolHost<Def, Req, Res> {
    /// 装载清单用的插件上下文（服务、监听、effect 都在它的可逆日志上）。
    let context: PluginContext
    /// 装载失败的插件（每个都已各自回滚到加载前）。
    let loadFailures: [PluginLoader.LoadFailure]
    private let registry: ToolRegistry<Def, Req, Res>?
    /// 每次工具调用的放行策略。
    let policy: ToolPolicy
    private var lastDeclaredNames: [String]?

    /// 用静态清单装载一个宿主。清单里没有任何工具插件时 registry 为 nil，
    /// 之后每个 step 的 handler 解析都返回 nil。
    init(manifest: [PluginDescriptor], policy: ToolPolicy) {
        self.policy = policy
        let ctx = PluginContext()
        let failures = PluginLoader.load(manifest, into: ctx)
        context = ctx
        loadFailures = failures
        registry = ToolPlugin.registry(in: ctx)
    }

    /// 为一个模型步固定声明。
    func step(declaring definitions: [Def], name: (Def) -> String) -> ToolStep<Def, Req, Res> {
        let names = definitions.map(name)
        let changed = lastDeclaredNames.map { $0 != names } ?? false
        lastDeclaredNames = names
        return ToolStep(
            declaredDefinitions: definitions, declaredNames: names,
            declarationsChanged: changed, registry: registry, policy: policy
        )
    }

    /// 卸载：回滚清单装进来的一切（服务、监听、effect）。有状态插件（带监听的）
    /// 接入后，在循环运行结束时调用；当前插件都无状态，宿主随循环结束直接释放即可。
    func dispose() {
        context.disposeAll()
    }
}
