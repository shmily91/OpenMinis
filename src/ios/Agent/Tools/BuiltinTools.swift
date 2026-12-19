// BuiltinTools.swift — [P1-tool-registry] The 8 static builtin tools.
// [P3-kernel-wiring] They are the first plugin: a ToolPlugin descriptor whose
// contributions carry the definitions and the handler methods that are the old
// switch case bodies moved verbatim out of executeSingleToolUse
// (AIChatViewModel+ConcurrentTools.swift).
import Foundation

/// Everything a builtin tool handler needs from executeSingleToolUse.
struct ToolExecRequest {
    let tu: AIChatViewModel.StreamResult.ToolEntry
    let msgIdx: Int
    let argsJson: String
    let toolArgs: [String: Any]
    let policy: ToolPolicy
}

/// Handler result. (output, success) per the wiring design, plus the fields
/// browser_use / read_image / shell_execute produce besides text and success:
/// the model-image side channel the post-switch snapshot/resultPart
/// construction consumes, and shell_execute's cancelledHere flag. Dropping
/// them would change behavior, so they travel in the tuple.
typealias BuiltinToolResult = (
    output: String,
    success: Bool,
    imageData: Data?,
    imageMimeType: String?,
    imageLinuxPath: String?,
    pageURL: String?,
    cancelledHere: Bool
)

extension AIChatViewModel {
    /// The builtin tools as a plugin. Definitions come from the caller's current
    /// tool list (the loop's makeAgentTools() output — the dispatcher already
    /// holds it, so it is not rebuilt per dispatch); a tool conditionally dropped
    /// from that list (AgentToolSwitch / memoryEnabled / vision gate) still gets a
    /// contribution carrying a placeholder definition — the dispatch cases were
    /// unconditional before, and the handler bodies carry their own runtime gates
    /// (e.g. browser_use's AgentToolSwitch check), so dispatch behavior stays
    /// identical. The definitions are held for the plugin kernel's unified exit,
    /// not consumed by dispatch.
    func builtinToolPlugin(definitions toolList: [AgentToolDefinition]) -> PluginDescriptor {
        // uniquingKeysWith, not uniqueKeysWithValues: a duplicate name in the
        // list must not trap at dispatch time.
        let defs = Dictionary(toolList.map { ($0.name, $0) }, uniquingKeysWith: { _, later in later })
        func definition(_ name: String) -> AgentToolDefinition {
            defs[name] ?? AgentToolDefinition(name: name, description: "", parameters: [:], required: [])
        }
        // Explicit return type: the `return []` fallback below gives the
        // compiler nothing to infer Def/Req/Res from.
        return ToolPlugin.descriptor(
            named: "builtin-tools"
        ) { [weak self] _ -> [ToolPlugin.Contribution<AgentToolDefinition, ToolExecRequest, BuiltinToolResult>] in
            // The dispatcher holds `self` for the whole call, so this is
            // unreachable in practice; an empty contribution list would route
            // the call to the unknown-tool path rather than crash.
            guard let self else { return [] }
            return [
                ToolPlugin.Contribution(name: "shell_execute", definition: definition("shell_execute")) { req in
                    try await self.handleShellExecute(req)
                },
                ToolPlugin.Contribution(name: "file_read", definition: definition("file_read")) { req in
                    await self.handleFileRead(req)
                },
                ToolPlugin.Contribution(name: "file_write", definition: definition("file_write")) { req in
                    await self.handleFileWrite(req)
                },
                ToolPlugin.Contribution(name: "file_edit", definition: definition("file_edit")) { req in
                    await self.handleFileEdit(req)
                },
                ToolPlugin.Contribution(name: "browser_use", definition: definition("browser_use")) { req in
                    await self.handleBrowserUse(req)
                },
                ToolPlugin.Contribution(name: "read_image", definition: definition("read_image")) { req in
                    await self.handleReadImage(req)
                },
                ToolPlugin.Contribution(name: "memory_write", definition: definition("memory_write")) { req in
                    await self.handleMemoryWrite(req)
                },
                ToolPlugin.Contribution(name: "memory_get", definition: definition("memory_get")) { req in
                    await self.handleMemoryGet(req)
                },
            ]
        }
    }
}
