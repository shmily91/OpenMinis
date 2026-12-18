// SystemPromptComposerTests.swift — 独立行为单测（非 XCTest；顶层代码要求 main.swift 文件名）。不在 App target 内。
var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
}

// The concatenation exactly as AIChatViewModel+AgentLoop.swift did it before.
func oldConcat(base: String, capability: String?, behavior: String?, skills: String?, mcp: String?, global: String?, daily: String?, status: String) -> String {
    var p = base
    if let c = capability { p += "\n\n" + c }
    if let b = behavior { p += "\n\n" + b }
    if let s = skills { p += "\n\n" + s }
    if let m = mcp { p += "\n\n" + m }
    if let g = global { p += "\n\n" + g }
    if let d = daily { p += "\n\n" + d }
    p += status
    return p
}

func newCompose(base: String, capability: String?, behavior: String?, skills: String?, mcp: String?, global: String?, daily: String?, status: String) -> String {
    SystemPromptComposer.compose(SystemPromptComposer.sections(
        base: base, capability: capability, behavior: behavior, skills: skills, mcp: mcp,
        memoryGlobal: global, memoryDaily: daily, status: status))
}

func runComposerTests() {
    let status = "\n\nMemory status: ENABLED for this session."
    let cases: [(String, String?, String?, String?, String?, String?, String?, String)] = [
        ("BASE", "CAP", "BEH", "SKILLS", "MCP", "GLOBAL", "DAILY", status),
        ("BASE", nil, nil, nil, nil, nil, nil, status),
        ("BASE", "CAP", nil, "SKILLS", nil, nil, "DAILY", status),
        ("BASE", "", "", nil, "", nil, nil, status),
        ("BASE", nil, "BEH", nil, "MCP", "GLOBAL", nil, "\n\nMemory status: DISABLED for this session. "),
    ]
    for (i, c) in cases.enumerated() {
        let old = oldConcat(base: c.0, capability: c.1, behavior: c.2, skills: c.3, mcp: c.4, global: c.5, daily: c.6, status: c.7)
        let new = newCompose(base: c.0, capability: c.1, behavior: c.2, skills: c.3, mcp: c.4, global: c.5, daily: c.6, status: c.7)
        expect(old == new, "case \(i + 1): the composer output is byte-identical to the old concatenation")
    }
    let names = SystemPromptComposer.sections(base: "b", capability: nil, behavior: nil, skills: nil, mcp: nil, memoryGlobal: nil, memoryDaily: nil, status: "\n\ns").map(\.name)
    expect(names == ["base", "memory-status"], "sections have names")
    let sorted = SystemPromptComposer.compose([
        PromptSection(name: "z", order: 20, text: "Z"),
        PromptSection(name: "a", order: 10, text: "A"),
        PromptSection(name: "b", order: 20, text: "B"),
    ])
    expect(sorted == "A\n\nB\n\nZ", "compose sorts by order, then by name")

    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
runComposerTests()
