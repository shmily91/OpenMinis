// ToolHostTests.swift — 独立行为单测（非 XCTest；顶层代码要求 main.swift 文件名）。不在 App target 内。
// 运行（仓库根目录）：
//   cd src/ios && cp MinisTests/Standalone/ToolHostTests.swift /tmp/main.swift \
//     && swiftc Agent/Tools/ToolRegistry.swift Agent/Tools/PluginKernel.swift Agent/Tools/ToolPlugin.swift \
//        Agent/Tools/ToolHost.swift /tmp/main.swift -o /tmp/th && /tmp/th
var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
}

struct Def { let name: String }
typealias Host = ToolHost<Def, Int, String>

/// 记录调用并给出固定决定的测试策略。
final class FakePolicy: ToolPolicy {
    let decision: PermissionDecision
    private(set) var calls: [(command: String, full: String)] = []
    init(decision: PermissionDecision) { self.decision = decision }
    func checkOffload(command: String, sessionId: String?, fullCommand: String) async -> PermissionDecision {
        calls.append((command: command, full: fullCommand))
        return decision
    }
}

typealias Step = ToolStep<Def, Int, String>

func plugin(_ name: String, _ tools: [String]) -> PluginDescriptor {
    ToolPlugin.descriptor(named: name) { _ in
        tools.map { tool in ToolPlugin.Contribution<Def, Int, String>(name: tool, definition: Def(name: tool), execute: { req in "\(tool):\(req)" }) }
    }
}

func runToolHostTests() async throws {
    let defs = [Def(name: "a"), Def(name: "b")]
    let name: (Def) -> String = { $0.name }

    // 1. host loads the manifest once; a step resolves and executes contributed tools
    let h1 = Host(manifest: [plugin("p1", ["a", "b"])], policy: FakePolicy(decision: .allowed))
    expect(h1.loadFailures.isEmpty, "manifest loads without failures")
    let s1 = h1.step(declaring: defs, name: name)
    expect(s1.declaredNames == ["a", "b"], "step carries the declarations in order")
    expect(s1.declaredDefinitions.map(\.name) == ["a", "b"], "step carries the declared definitions")
    let out = try await s1.handler(for: "a")?.execute(7)
    expect(out == "a:7", "step resolves a contributed tool and it executes")

    // 2. every call of the same step shares one registry (one load, not one per call)
    expect(s1.handler(for: "a")?.definition.name == "a" && s1.handler(for: "b")?.definition.name == "b", "different names resolve their own contributions")
    expect(s1.registry === h1.step(declaring: defs, name: name).registry, "all steps of a host share one registry")

    // 3. declaration-change detection across steps
    let h3 = Host(manifest: [plugin("p1", ["a", "b"])], policy: FakePolicy(decision: .allowed))
    expect(h3.step(declaring: defs, name: name).declarationsChanged == false, "first step is never reported as changed")
    expect(h3.step(declaring: defs, name: name).declarationsChanged == false, "same declarations again: unchanged")
    expect(h3.step(declaring: [Def(name: "a")], name: name).declarationsChanged == true, "dropping a tool is a change")
    expect(h3.step(declaring: [Def(name: "b"), Def(name: "a")], name: name).declarationsChanged == true, "reordering is a change")
    expect(h3.step(declaring: [], name: name).declarationsChanged == true, "emptying the list is a change")
    expect(h3.step(declaring: [], name: name).declarationsChanged == false, "empty twice: unchanged")

    // 4. a failed plugin is reported; the tools of the plugins that loaded still resolve
    struct Boom: Error {}
    let h4 = Host(manifest: [plugin("ok", ["a"]), PluginDescriptor(name: "bad", apply: { _, _ in throw Boom() }, config: [:])], policy: FakePolicy(decision: .allowed))
    expect(h4.loadFailures.map(\.name) == ["bad"], "failed plugin is reported")
    expect(h4.step(declaring: defs, name: name).handler(for: "a") != nil, "loaded plugins' tools still resolve")

    // 5. unknown names resolve to nil (caller takes its unknown-tool path)
    expect(s1.handler(for: "nope") == nil, "unknown tool name resolves to nil")

    // 6. dispose rolls back everything the manifest registered
    let h6 = Host(manifest: [plugin("p1", ["a"])], policy: FakePolicy(decision: .allowed))
    let s6 = h6.step(declaring: [Def(name: "a")], name: name)
    expect(s6.handler(for: "a") != nil, "tool resolves before dispose")
    h6.dispose()
    expect(s6.handler(for: "a") == nil, "tool no longer resolves after dispose")

    // 7. a manifest with no tool plugin: every step resolves nothing, without crashing
    let h7 = Host(manifest: [], policy: FakePolicy(decision: .allowed))
    let s7 = h7.step(declaring: defs, name: name)
    expect(s7.handler(for: "a") == nil && s7.declaredNames == ["a", "b"], "no tool plugin: handlers nil, declarations still carried")

    // 19. the step carries the policy the host was built with.
    let h19 = Host(manifest: [plugin("p1", ["a"])], policy: FakePolicy(decision: .denied("no")))
    let s19 = h19.step(declaring: [Def(name: "a")], name: name)
    let hostPolicy = h19.policy as? FakePolicy
    expect((s19.policy as? FakePolicy) === hostPolicy, "step carries the host's policy instance")
    let decision = await s19.policy.checkOffload(command: "x", sessionId: nil, fullCommand: "x")
    expect(decision == .denied("no"), "the policy's decision reaches the step caller")

    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
try await runToolHostTests()
