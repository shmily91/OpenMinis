// OffloadToolPolicy.swift — 默认策略：走 OffloadPermissionManager 的权限级别。
// 它的返回值必须与 checkPermission 的返回逐一对应，这样用户看到的拒绝文案不变。
import Foundation

struct OffloadToolPolicy: ToolPolicy {
    func checkOffload(command: String, sessionId: String?, fullCommand: String) async -> PermissionDecision {
        switch await OffloadPermissionManager.shared.checkPermission(
            for: command, sessionId: sessionId, fullCommand: fullCommand
        ) {
        case .allowed:
            return .allowed
        case .denied(let message):
            return .denied(message)
        }
    }
}
