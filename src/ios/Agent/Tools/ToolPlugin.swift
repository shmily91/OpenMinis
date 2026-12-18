// ToolPlugin.swift — 工具类插件（dsh `ctx.tools` 的 Swift 对应物）。
// 一个工具插件在 apply 时把一批工具贡献注册进上下文的 `tools` 服务；服务不存在就创建。
// 每条注册都进上下文的 effect 日志：插件回滚即它的工具消失，重名即该插件加载失败。
// 纯 Swift 无 import（iOS 侧与 Linux 单测共用）。并发约定同 PluginKernel：限定单一 actor。

enum ToolPlugin {
    /// 上下文里工具注册表的服务名。
    static let serviceName = "tools"

    enum ToolPluginError: Error, Equatable {
        /// 同名工具已由别的插件（或同插件更早一条）注册。
        case duplicateTool(String)
        /// 上下文里的 `tools` 服务不是这份清单所用的注册表类型。
        case registryTypeMismatch
    }

    /// 一个插件贡献的一个工具：定义 + 执行闭包。
    struct Contribution<Def, Req, Res> {
        let name: String
        let definition: Def
        let execute: (Req) async throws -> Res

        init(name: String, definition: Def, execute: @escaping (Req) async throws -> Res) {
            self.name = name
            self.definition = definition
            self.execute = execute
        }
    }

    /// 取出上下文里的工具注册表；没有就创建并注册为服务。
    /// 已存在的服务类型不符时返回 nil（编程错误，不静默替换）。
    static func registry<Def, Req, Res>(in context: PluginContext) -> ToolRegistry<Def, Req, Res>? {
        if let existing = context.service(serviceName) {
            return existing as? ToolRegistry<Def, Req, Res>
        }
        let registry = ToolRegistry<Def, Req, Res>()
        return context.registerService(serviceName, registry) == nil ? nil : registry
    }

    /// 工具插件描述符：apply 时把 `contributions(ctx)` 逐条注册进 `tools` 服务。
    /// 任一条重名即抛错——PluginLoader 会把该插件回滚到加载前并报告失败。
    static func descriptor<Def, Req, Res>(
        named name: String,
        contributions: @escaping (PluginContext) -> [Contribution<Def, Req, Res>]
    ) -> PluginDescriptor {
        PluginDescriptor(name: name, apply: { ctx, _ in
            guard let registry: ToolRegistry<Def, Req, Res> = registry(in: ctx) else {
                throw ToolPluginError.registryTypeMismatch
            }
            for contribution in contributions(ctx) {
                guard let disposer = registry.register(
                    name: contribution.name, definition: contribution.definition, execute: contribution.execute
                ) else {
                    throw ToolPluginError.duplicateTool(contribution.name)
                }
                ctx.addEffect(disposer)
            }
        }, config: [:])
    }
}
