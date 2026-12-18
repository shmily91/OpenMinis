// PluginKernelTests.swift — Linux 单测：
//   cp PluginKernelTests.swift /tmp/main.swift && swiftc PluginKernel.swift /tmp/main.swift -o t && ./t
var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
}

func runKernelTests() throws {
    // 1. service register/resolve
    let ctx = PluginContext()
    let d = ctx.registerService("tools", 42)
    expect(d != nil, "registerService returns disposer")
    expect(ctx.service("tools") as? Int == 42, "service resolves")
    expect(ctx.service("tools", as: Int.self) == 42, "typed service resolves")

    // 2. duplicate rejected
    expect(ctx.registerService("tools", 7) == nil, "duplicate service rejected")
    expect(ctx.service("tools") as? Int == 42, "duplicate does not overwrite")

    // 3. disposer removes
    d?()
    expect(ctx.service("tools") == nil, "service disposer removes")

    // 4. emit
    var seen: [Int] = []
    ctx.on("tick") { p in seen.append(p as? Int ?? 0); return nil }
    ctx.emit("tick", 1)
    ctx.emit("tick", 2)
    expect(seen == [1, 2], "emit reaches listeners in order")

    // 5. waterfall pass-through and short-circuit
    let ctx3 = PluginContext()
    ctx3.onWaterfall("wf") { p, next in next((p as? Int ?? 0) * 10) }
    ctx3.onWaterfall("wf") { p, next in next((p as? Int ?? 0) + 5) }
    expect((ctx3.waterfall("wf", 1) as? Int) == 15, "waterfall chains through next")

    let ctx4 = PluginContext()
    ctx4.onWaterfall("wf") { _, _ in "short" }
    ctx4.onWaterfall("wf") { p, next in next(p) }
    expect((ctx4.waterfall("wf", "x") as? String) == "short", "waterfall short-circuits without next")

    // 6. disposeAll rolls back, idempotent
    let ctx5 = PluginContext()
    ctx5.registerService("a", 1)
    ctx5.addEffect { ctx5.registerService("b", 2) }
    ctx5.disposeAll()
    ctx5.disposeAll()
    expect(ctx5.service("a") == nil, "disposeAll removes services, idempotent")

    // 7. manifest load: failing plugin does not stop others
    let ctx6 = PluginContext()
    struct Boom: Error {}
    let failed = PluginLoader.load([
        PluginDescriptor(name: "ok1", apply: { c in c.registerService("s1", 1) }, config: [:]),
        PluginDescriptor(name: "bad", apply: { _ in throw Boom() }, config: [:]),
        PluginDescriptor(name: "ok2", apply: { c in c.registerService("s2", 2) }, config: [:]),
    ], into: ctx6)
    expect(failed == ["bad"], "loader reports failed plugins")
    expect(ctx6.service("s1") as? Int == 1 && ctx6.service("s2") as? Int == 2, "plugins after failure still applied")

    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
try runKernelTests()