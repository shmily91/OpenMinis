// ToolRegistry.swift — 可逆工具注册表（dsh ToolRegistry 契约子集，三重泛型：定义/请求/结果）。
// 纯 Swift 无 import：iOS 侧实例化为 ToolRegistry<AgentToolDefinition, ToolExecRequest, BuiltinToolResult>，
// Linux 单测用任意哑类型。
// 契约（对齐 dsh packages/core/tools/src/registry.ts:17-48 的最小子集）：
//   register 返回精确 disposer——只移除它自己那次注册，用过的 disposer 惰性（同名重注册后不会被旧 disposer 误删）；
//   同名冲突拒绝（dsh 抛错，这里返回 nil 软失败）；get 按名解析；all 按注册序。
//   include/作用域解析留待 P3 插件内核。

struct ToolRegistration<T, Req, Res> {
    let name: String
    let definition: T
    let execute: (Req) async throws -> Res
}

final class ToolRegistry<T, Req, Res> {
    private final class Entry {
        let registration: ToolRegistration<T, Req, Res>
        init(_ registration: ToolRegistration<T, Req, Res>) { self.registration = registration }
    }
    private var order: [String] = []
    private var tools: [String: Entry] = [:]

    /// 注册工具。返回移除该注册的 disposer；名字已被占用时返回 nil 且不覆盖。
    @discardableResult
    func register(name: String, definition: T, execute: @escaping (Req) async throws -> Res) -> (() -> Void)? {
        guard tools[name] == nil else { return nil }
        let entry = Entry(ToolRegistration(name: name, definition: definition, execute: execute))
        tools[name] = entry
        order.append(name)
        return { [weak self] in self?.remove(name: name, entry: entry) }
    }

    /// 只在 `entry` 仍是该名字的当前注册时移除；已被同名新注册取代则不动。
    private func remove(name: String, entry: Entry) {
        guard tools[name] === entry else { return }
        tools[name] = nil
        order.removeAll { $0 == name }
    }

    func get(_ name: String) -> ToolRegistration<T, Req, Res>? { tools[name]?.registration }

    /// 全部注册，按注册顺序。
    var all: [ToolRegistration<T, Req, Res>] { order.compactMap { tools[$0]?.registration } }
}
