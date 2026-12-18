// ToolPluginTests.swift — 独立行为单测（非 XCTest；顶层代码要求 main.swift 文件名）。不在 App target 内。
// 运行（仓库根目录）：
//   cd src/ios && cp MinisTests/Standalone/ToolPluginTests.swift /tmp/main.swift \
//     && swiftc Agent/Tools/ToolRegistry.swift Agent/Tools/PluginKernel.swift Agent/Tools/ToolPlugin.swift /tmp/main.swift -o /tmp/tp && /tmp/tp
var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
}

// 哑类型：定义 = 描述串，请求 = 一个 Int，结果 = 一个 Int。
typealias TestContribution = ToolPlugin.Contribution<String, Int, Int>

func plugin(_ name: String, _ tools: [(String, Int)]) -> PluginDescriptor {
    ToolPlugin.descriptor(named: name) { _ in
        tools.map { pair in TestContribution(name: pair.0, definition: "def-\(pair.0)", execute: { req in req + pair.1 }) }
    }
}

func runToolPluginTests() async throws {
    // 1. a plugin contributes tools into the context's `tools` service; they resolve and execute.
    let c1 = PluginContext()
    let f1 = PluginLoader.load([plugin("p1", [("a", 1), ("b", 2)])], into: c1)
    expect(f1.isEmpty, "tool plugin loads cleanly")
    let r1 = ToolPlugin.registry(in: c1) as ToolRegistry<String, Int, Int>?
    expect(r1?.all.map(\.name) == ["a", "b"], "contributed tools are registered in order")
    expect(r1?.get("a")?.definition == "def-a", "contribution definition is carried")
    let out = try await r1?.get("b")?.execute(10)
    expect(out == 12, "contributed tool executes with its own handler")

    // 2. two plugins share one registry: the later plugin adds to the same service.
    let c2 = PluginContext()
    PluginLoader.load([plugin("p1", [("a", 1)]), plugin("p2", [("x", 5)])], into: c2)
    let r2 = ToolPlugin.registry(in: c2) as ToolRegistry<String, Int, Int>?
    expect(r2?.all.map(\.name) == ["a", "x"], "second plugin contributes to the same registry")

    // 3. a duplicate tool name across plugins fails the later plugin and rolls back only that plugin.
    let c3 = PluginContext()
    let f3 = PluginLoader.load([plugin("p1", [("a", 1)]), plugin("p2", [("new", 9), ("a", 7)])], into: c3)
    expect(f3.map(\.name) == ["p2"], "duplicate tool name fails the later plugin")
    if let e = f3.first?.error as? ToolPlugin.ToolPluginError, case .duplicateTool(let dup) = e {
        expect(dup == "a", "failure names the duplicated tool")
    } else {
        expect(false, "failure carries a duplicateTool error")
    }
    let r3 = ToolPlugin.registry(in: c3) as ToolRegistry<String, Int, Int>?
    expect(r3?.all.map(\.name) == ["a"], "failed plugin's earlier contribution is rolled back; first plugin's tool survives")
    expect(r3?.get("a")?.definition == "def-a", "the surviving tool is still the first plugin's")

    // 4. disposeAll removes every contributed tool (registrations live on the effect log).
    c2.disposeAll()
    let r2after = ToolPlugin.registry(in: c2) as ToolRegistry<String, Int, Int>?
    expect(r2after !== r2, "disposeAll drops the tools service")
    expect(r2?.all.isEmpty == true, "disposeAll disposes every contributed tool")

    // 5. rollback to the current mark is a no-op (registry identity preserved).
    let c5 = PluginContext()
    PluginLoader.load([plugin("p1", [("a", 1)])], into: c5)
    let r5 = ToolPlugin.registry(in: c5) as ToolRegistry<String, Int, Int>?
    c5.rollback(to: c5.checkpoint())
    expect((ToolPlugin.registry(in: c5) as ToolRegistry<String, Int, Int>?) === r5, "rollback to the current mark is a no-op")

    // 6. a registry of another generic shape is not replaced silently.
    let c6 = PluginContext()
    PluginLoader.load([plugin("p1", [("a", 1)])], into: c6)
    let mismatched = ToolPlugin.registry(in: c6) as ToolRegistry<String, String, String>?
    expect(mismatched == nil, "type-mismatched lookup returns nil and leaves the service alone")
    expect((ToolPlugin.registry(in: c6) as ToolRegistry<String, Int, Int>?)?.get("a") != nil, "original registry still resolves")

    // 7. context is reusable: after disposeAll a new manifest loads again.
    c6.disposeAll()
    let f7 = PluginLoader.load([plugin("p3", [("z", 3)])], into: c6)
    let r7 = ToolPlugin.registry(in: c6) as ToolRegistry<String, Int, Int>?
    expect(f7.isEmpty && r7?.all.map(\.name) == ["z"], "context reusable after disposeAll for a new manifest")

    // 8. the descriptor reports its name and carries an empty config by default.
    expect(plugin("named", []).name == "named" && plugin("named", []).config.isEmpty, "descriptor has the plugin name and empty config")

    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
try await runToolPluginTests()
