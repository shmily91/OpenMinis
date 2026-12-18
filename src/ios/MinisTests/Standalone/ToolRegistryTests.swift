// ToolRegistryTests.swift — 独立行为单测（非 XCTest；顶层代码要求 main.swift 文件名）。不在 App target 内。
// 运行（仓库根目录）：
//   cd src/ios && cp MinisTests/Standalone/ToolRegistryTests.swift /tmp/main.swift \
//     && swiftc Agent/Tools/ToolRegistry.swift /tmp/main.swift -o /tmp/rt && /tmp/rt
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

    // 8. get on an unknown name returns nil (never registered) and on a disposed name.
    expect(r.get("never-registered") == nil, "get on unknown name returns nil")
    let rm = ToolRegistry<String, String, String>()
    let db = rm.register(name: "a", definition: "a") { _ in "a" }
    db?()
    expect(rm.get("a") == nil, "get on a disposed name returns nil")

    // 9. all reflects removals from the middle while preserving order of the rest.
    let mid = ToolRegistry<String, String, String>()
    mid.register(name: "a", definition: "a") { _ in "a" }
    let dmid = mid.register(name: "b", definition: "b") { _ in "b" }
    let dmid2 = mid.register(name: "c", definition: "c") { _ in "c" }
    mid.register(name: "d", definition: "d") { _ in "d" }
    mid.register(name: "e", definition: "e") { _ in "e" }
    dmid?()
    expect(mid.all.map(\.name) == ["a", "c", "d", "e"], "middle removal keeps remaining order")
    dmid2?()
    expect(mid.all.map(\.name) == ["a", "d", "e"], "second middle removal keeps remaining order")
    expect(mid.all.map(\.definition) == ["a", "d", "e"], "definitions still match after removals")

    // 10. execute propagates a thrown error from the handler (not swallowed, not wrapped).
    struct Boom: Error {}
    let re = ToolRegistry<String, String, String>()
    re.register(name: "boom", definition: "d") { _ in throw Boom() }
    var caught: Error?
    do { _ = try await re.get("boom")!.execute("{}") } catch { caught = error }
    expect(caught is Boom, "execute propagates handler error to caller")
    expect((caught as? Boom) != nil, "propagated error keeps its concrete type")

    // 11. two registries are independent (no shared state behind the generic type).
    let r1 = ToolRegistry<String, String, String>()
    let r2 = ToolRegistry<String, String, String>()
    let d1a = r1.register(name: "t", definition: "one") { _ in "1" }
    expect(r2.register(name: "t", definition: "two") { _ in "2" } != nil, "same name registers in a second registry")
    expect(r1.get("t")?.definition == "one" && r2.get("t")?.definition == "two", "registries resolve independently")
    d1a?()
    expect(r1.get("t") == nil && r2.get("t")?.definition == "two", "disposer in one registry leaves the other intact")
    expect(r2.all.map(\.name) == ["t"], "second registry unaffected by first registry's disposer")

    // 12. Stale disposer after re-register of the same name.
    // dsh contract (registry.ts:17-48): register returns the EXACT disposer for THAT registration
    // only; a disposer already consumed must be inert and must never touch a later registration
    // under the same name.
    let stale = ToolRegistry<String, String, String>()
    let oldD = stale.register(name: "dup", definition: "v1") { _ in "1" }
    oldD?()
    expect(stale.get("dup") == nil, "first registration disposed")
    let newD = stale.register(name: "dup", definition: "v2") { _ in "2" }
    expect(newD != nil && stale.get("dup")?.definition == "v2", "re-register after dispose succeeds")
    oldD?() // OLD disposer again
    expect(stale.get("dup")?.definition == "v2", "stale disposer is inert: re-registered 'dup' survives")
    expect(stale.all.map(\.name) == ["dup"], "registry keeps the new registration")
    newD?()
    expect(stale.get("dup") == nil, "new disposer removes the new registration")
    expect(stale.register(name: "dup", definition: "v3") { _ in "3" } != nil, "name is free again")

    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
try await runTests()