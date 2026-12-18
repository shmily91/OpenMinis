// BuiltinTools.swift — [P1-tool-registry] The 8 static builtin tools registered
// into ToolRegistry. Definitions come from makeAgentTools() (contract untouched,
// see PIN-BASELINE.md); the handlers are the switch case bodies moved verbatim
// out of executeSingleToolUse (AIChatViewModel+ConcurrentTools.swift).
import Foundation

/// Everything a builtin tool handler needs from executeSingleToolUse.
struct ToolExecRequest {
    let tu: AIChatViewModel.StreamResult.ToolEntry
    let msgIdx: Int
    let tools: [AgentToolDefinition]
    let batchBudget: AIChatViewModel.BatchImageBudget
    let argsJson: String
    let toolArgs: [String: Any]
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
    /// Register the 8 builtin tools into `registry`. Definitions come from the
    /// caller's current tool list (the loop's makeAgentTools() output — the
    /// dispatcher already holds it, so it is not rebuilt per dispatch); a tool
    /// conditionally dropped from that list (AgentToolSwitch / memoryEnabled /
    /// vision gate) still gets a registration carrying a placeholder definition
    /// — the dispatch cases were unconditional before, and the handler bodies
    /// carry their own runtime gates (e.g. browser_use's AgentToolSwitch
    /// check), so dispatch behavior stays identical. The registry's definitions
    /// are held for the P3 plugin kernel's unified exit, not consumed by dispatch.
    func registerBuiltinTools(
        into registry: ToolRegistry<AgentToolDefinition, ToolExecRequest, BuiltinToolResult>,
        definitions toolList: [AgentToolDefinition]
    ) {
        // uniquingKeysWith, not uniqueKeysWithValues: a duplicate name in the
        // list must not trap at dispatch time.
        let defs = Dictionary(toolList.map { ($0.name, $0) }, uniquingKeysWith: { _, later in later })
        func definition(_ name: String) -> AgentToolDefinition {
            defs[name] ?? AgentToolDefinition(name: name, description: "", parameters: [:], required: [])
        }
        registry.register(name: "shell_execute", definition: definition("shell_execute")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return try await self.handleShellExecute(req)
        }
        registry.register(name: "file_read", definition: definition("file_read")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return await self.handleFileRead(req)
        }
        registry.register(name: "file_write", definition: definition("file_write")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return await self.handleFileWrite(req)
        }
        registry.register(name: "file_edit", definition: definition("file_edit")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return await self.handleFileEdit(req)
        }
        registry.register(name: "browser_use", definition: definition("browser_use")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return await self.handleBrowserUse(req)
        }
        registry.register(name: "read_image", definition: definition("read_image")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return await self.handleReadImage(req)
        }
        registry.register(name: "memory_write", definition: definition("memory_write")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return await self.handleMemoryWrite(req)
        }
        registry.register(name: "memory_get", definition: definition("memory_get")) { [weak self] req in
            guard let self else { throw CancellationError() }
            return await self.handleMemoryGet(req)
        }
    }
}