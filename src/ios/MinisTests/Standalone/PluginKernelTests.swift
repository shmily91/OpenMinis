// PluginKernelTests.swift — 独立行为单测（非 XCTest；顶层代码要求 main.swift 文件名）。不在 App target 内。
// 运行（仓库根目录）：
//   cd src/ios && cp MinisTests/Standalone/PluginKernelTests.swift /tmp/main.swift \
//     && swiftc Agent/Tools/PluginKernel.swift /tmp/main.swift -o /tmp/pk && /tmp/pk
var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
}

func runKernelTests() async throws {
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

    // 6. disposeAll rolls back, idempotent; a service registered BY a teardown
    // disposer is swept too (no leak), and teardown can still resolve its own service.
    let ctx5 = PluginContext()
    ctx5.registerService("a", 1)
    var sawDuringTeardown: Int? = nil
    ctx5.addEffect {
        sawDuringTeardown = ctx5.service("a") as? Int
        ctx5.registerService("b", 2)
    }
    ctx5.disposeAll()
    ctx5.disposeAll()
    expect(ctx5.service("a") == nil, "disposeAll removes services, idempotent")
    expect(ctx5.service("b") == nil, "service registered during teardown does not leak")
    expect(sawDuringTeardown == 1, "teardown disposer can resolve its own service")

    // 7. manifest load: a failing plugin is rolled back to its checkpoint and does not stop others
    let ctx6 = PluginContext()
    struct Boom: Error {}
    let failed = PluginLoader.load([
        PluginDescriptor(name: "ok1", apply: { c, _ in c.registerService("s1", 1) }, config: [:]),
        PluginDescriptor(name: "bad", apply: { c, _ in c.registerService("half", 9); throw Boom() }, config: [:]),
        PluginDescriptor(name: "ok2", apply: { c, _ in c.registerService("s2", 2) }, config: [:]),
    ], into: ctx6)
    expect(failed.map(\.name) == ["bad"], "loader reports failed plugins")
    expect(ctx6.service("s1") as? Int == 1 && ctx6.service("s2") as? Int == 2, "plugins after failure still applied")
    expect(ctx6.service("half") == nil, "failed plugin's registrations are rolled back")

    // 8. waterfall with zero listeners returns the payload unchanged (same instance, not a copy/transform).
    let cw = PluginContext()
    final class Ref { let id: Int; init(_ id: Int) { self.id = id } }
    let ref = Ref(3)
    expect((cw.waterfall("nobody", 7) as? Int) == 7, "waterfall with zero listeners returns value payload unchanged")
    expect((cw.waterfall("nobody", ref) as? Ref) === ref, "waterfall with zero listeners returns the same instance")

    // 9. emit with no listeners is a no-op (nothing queued, nothing replayed to later listeners).
    let cq = PluginContext()
    cq.emit("quiet", 1)
    var later: [Int] = []
    cq.on("quiet") { p in later.append(p as? Int ?? 0); return nil }
    expect(later.isEmpty, "emit with no listeners queues nothing for later listeners")
    cq.emit("quiet", 2)
    expect(later == [2], "later emit reaches listener; earlier no-listener emit was not replayed")

    // 10. waterfall listener registered FIRST that never calls next short-circuits the rest.
    let cs = PluginContext()
    var downstreamCalls = 0
    cs.onWaterfall("wf") { _, _ in "stop" } // first; ignores next
    cs.onWaterfall("wf") { p, next in downstreamCalls += 1; return next(p) }
    let short = cs.waterfall("wf", 1)
    expect((short as? String) == "stop", "first listener without next decides the result")
    expect(downstreamCalls == 0, "first listener without next prevents downstream listeners from running")

    // 11. disposeAll runs addEffect disposers in reverse registration order (recorded).
    let co = PluginContext()
    var effectOrder: [String] = []
    co.addEffect { effectOrder.append("e1") }
    co.addEffect { effectOrder.append("e2") }
    co.addEffect { effectOrder.append("e3") }
    expect(effectOrder.isEmpty, "effects do not run before disposeAll")
    co.disposeAll()
    expect(effectOrder == ["e3", "e2", "e1"], "disposeAll runs effects in reverse registration order")
    co.disposeAll()
    expect(effectOrder == ["e3", "e2", "e1"], "second disposeAll does not re-run effects")

    // 12. a service disposer invoked after disposeAll is safe: no crash, no resurrection.
    let cd = PluginContext()
    let dAfter = cd.registerService("s", 1)
    cd.disposeAll()
    dAfter?()
    expect(cd.service("s") == nil, "service disposer after disposeAll does not resurrect the service")

    // 13. service(_:as:) returns nil for a wrong type (and for an unknown name).
    let ct = PluginContext()
    ct.registerService("n", 42)
    expect(ct.service("n", as: String.self) == nil, "typed service returns nil for wrong type")
    expect(ct.service("n", as: Int.self) == 42, "typed service still resolves the correct type")
    expect(ct.service("missing", as: Int.self) == nil, "typed service returns nil for unknown name")

    // 14. empty manifest: nothing applied, no failures.
    let ce = PluginContext()
    let noneFailed = PluginLoader.load([], into: ce)
    expect(noneFailed.isEmpty, "empty manifest loads with no failures")

    // 15. registering after disposeAll. ACTUAL behavior: disposeAll clears state but leaves the
    // context reusable — later services/listeners work and are rolled back by the next disposeAll.
    let cr = PluginContext()
    cr.registerService("old", 1)
    cr.disposeAll()
    let dLate = cr.registerService("late", 9)
    expect(dLate != nil && cr.service("late") as? Int == 9, "context reusable after disposeAll: service registers and resolves")
    var late: [Int] = []
    cr.on("e") { p in late.append(p as? Int ?? 0); return nil }
    cr.emit("e", 1)
    expect(late == [1], "context reusable after disposeAll: listeners registered afterwards receive events")
    cr.disposeAll()
    expect(cr.service("late") == nil, "second disposeAll rolls back post-dispose registrations")

    // 16. stale service disposer after re-register of the same name: must be inert
    // (dsh contract: a disposer rolls back only its own registration).
    let cst = PluginContext()
    let oldS = cst.registerService("svc", "v1")
    oldS?()
    expect(cst.service("svc") == nil, "first service disposed")
    let newS = cst.registerService("svc", "v2")
    expect(newS != nil && cst.service("svc") as? String == "v2", "service re-register after dispose succeeds")
    oldS?() // OLD disposer again
    expect(cst.service("svc") as? String == "v2", "stale service disposer is inert: re-registered service survives")
    newS?()
    expect(cst.service("svc") == nil, "new service disposer removes the new service")

    // 17. listener registrations are reversible (on / onWaterfall return disposers).
    let cl = PluginContext()
    var hits: [Int] = []
    let off = cl.on("e") { p in hits.append(p as? Int ?? 0); return nil }
    cl.emit("e", 1)
    off()
    cl.emit("e", 2)
    expect(hits == [1], "on() disposer removes its listener")
    let cw2 = PluginContext()
    let offW = cw2.onWaterfall("wf") { _, _ in "short" }
    expect((cw2.waterfall("wf", 1) as? String) == "short", "waterfall listener fires before disposal")
    offW()
    expect((cw2.waterfall("wf", 1) as? Int) == 1, "onWaterfall() disposer removes its listener")

    // 18. rollback is partial: only effects registered after the checkpoint are undone.
    let cp = PluginContext()
    cp.registerService("keep", 1)
    let mark = cp.checkpoint()
    cp.registerService("drop", 2)
    cp.rollback(to: mark)
    expect(cp.service("keep") as? Int == 1, "rollback keeps effects before the checkpoint")
    expect(cp.service("drop") == nil, "rollback undoes effects after the checkpoint")

    // 19. plugin config reaches apply.
    let cc = PluginContext()
    var gotCfg: [String: Any] = [:]
    let cfgFailed = PluginLoader.load([
        PluginDescriptor(name: "cfg", apply: { _, cfg in gotCfg = cfg }, config: ["k": "v"]),
    ], into: cc)
    expect(cfgFailed.isEmpty && (gotCfg["k"] as? String) == "v", "plugin config is passed to apply")

    // 20. a listener that disposes another listener during emit does not crash.
    let cm = PluginContext()
    var order: [String] = []
    let offSecond = cm.on("m") { _ in order.append("second"); return nil }
    cm.on("m") { _ in order.append("first"); offSecond(); return nil }
    cm.emit("m", 1)
    expect(order == ["second", "first"], "emit iterates a snapshot: disposing a listener mid-emit is safe")
    order.removeAll()
    cm.emit("m", 2)
    expect(order == ["first"], "disposed listener no longer fires")

    // 21. async waterfall awaits each next before continuing.
    let cAsyncChain = PluginContext()
    var asyncOrder: [String] = []
    cAsyncChain.onAsyncWaterfall("wf") { p, next in
        asyncOrder.append("first-start")
        let result = await next(p)
        asyncOrder.append("first-end")
        return result
    }
    cAsyncChain.onAsyncWaterfall("wf") { p, next in
        asyncOrder.append("second")
        return await next((p as? Int ?? 0) + 1)
    }
    let asyncResult = await cAsyncChain.waterfallAsync("wf", 1)
    expect((asyncResult as? Int) == 2, "async waterfall returns the value passed through next")
    expect(asyncOrder == ["first-start", "second", "first-end"], "async waterfall awaits next before it continues")

    // 22. a listener that does not call next short-circuits.
    let cAsyncShort = PluginContext()
    var downstreamRan = false
    cAsyncShort.onAsyncWaterfall("wf") { _, _ in "stop" }
    cAsyncShort.onAsyncWaterfall("wf") { p, next in
        downstreamRan = true
        return await next(p)
    }
    expect((await cAsyncShort.waterfallAsync("wf", 1) as? String) == "stop", "async waterfall short-circuits without next")
    expect(downstreamRan == false, "the listener after a short-circuit does not run")

    // 23. zero listeners return the payload unchanged.
    let cAsyncEmpty = PluginContext()
    expect((await cAsyncEmpty.waterfallAsync("none", 7) as? Int) == 7, "async waterfall with zero listeners returns the payload")

    // 24. the disposer removes its listener. disposeAll clears the others.
    let cAsyncDispose = PluginContext()
    let offAsync = cAsyncDispose.onAsyncWaterfall("wf") { _, _ in "a" }
    cAsyncDispose.onAsyncWaterfall("wf") { p, next in await next(p) }
    offAsync()
    expect((await cAsyncDispose.waterfallAsync("wf", 1) as? Int) == 1, "onAsyncWaterfall disposer removes its listener")
    cAsyncDispose.onAsyncWaterfall("wf") { _, _ in "b" }
    cAsyncDispose.disposeAll()
    expect((await cAsyncDispose.waterfallAsync("wf", 1) as? Int) == 1, "disposeAll clears async listeners")

    // 25. async listeners and sync listeners are separate lists.
    let cAsyncSeparate = PluginContext()
    cAsyncSeparate.onWaterfall("wf") { _, _ in "sync" }
    expect((await cAsyncSeparate.waterfallAsync("wf", 1) as? Int) == 1, "waterfallAsync does not see sync listeners")
    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
try await runKernelTests()