// ToolRegistryTests.swift — Linux 单测（顶层代码要求 main.swift 文件名）：
//   cp ToolRegistryTests.swift /tmp/main.swift && swiftc ToolRegistry.swift /tmp/main.swift -o t && ./t
var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
}

func runTests() async throws {
    // 1. register then get
    let r = ToolRegistry<String, String, String>()
    let d1 = r.register(name: "a", definition: "defA") { _ in "ran-a" }
    expect(d1 != nil, "register returns disposer")
    expect(r.get("a")?.definition == "defA", "get returns registered definition")

    // 2. duplicate name rejected, does not overwrite
    let d2 = r.register(name: "a", definition: "defX") { _ in "ran-x" }
    expect(d2 == nil, "duplicate register returns nil")
    expect(r.get("a")?.definition == "defA", "duplicate does not overwrite")

    // 3. order preserved
    r.register(name: "b", definition: "defB") { _ in "ran-b" }
    r.register(name: "c", definition: "defC") { _ in "ran-c" }
    expect(r.all.map(\.name) == ["a", "b", "c"], "registration order preserved")

    // 4. disposer removes exactly one
    d1?()
    expect(r.get("a") == nil, "disposer removes registration")
    expect(r.all.map(\.name) == ["b", "c"], "order updated after removal")

    // 5. disposer idempotent
    d1?()
    expect(r.all.count == 2, "double disposer is safe")

    // 6. execute runs
    let out = try await r.get("b")!.execute("{}")
    expect(out == "ran-b", "execute returns handler output")

    // 7. re-register after removal works
    let d3 = r.register(name: "a", definition: "defA2") { _ in "ran-a2" }
    expect(d3 != nil && r.get("a")?.definition == "defA2", "re-register after removal")
    expect(r.all.map(\.name) == ["b", "c", "a"], "re-register appends at end")

    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
try await runTests()