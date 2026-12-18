// ToolPolicy.swift — 工具执行的策略注入缝（dsh permission-presets / user-approval 的 Swift 对应物）。
// 一个策略决定一次工具调用放不放行。插件可以换掉默认策略。
// 纯 Swift 无 import。

enum PermissionDecision: Equatable {
    case allowed
    case denied(String)
}

protocol ToolPolicy {
    /// 检查一次 offload 类调用。返回 .denied 时，消息作为工具结果返回给模型。
    func checkOffload(command: String, sessionId: String?, fullCommand: String) async -> PermissionDecision
}
