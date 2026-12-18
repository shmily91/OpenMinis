# 系统提示词一处组装

## 问题

`src/ios/Agent/Chat/AIChatViewModel+AgentLoop.swift` 在两个地方拼接系统提示词。第一处是首轮请求。第二处是模型回退。两处的代码几乎一样。它们会各自变化。以后要让插件往系统提示词里加内容，也没有入口。

## 你要做的

1. 新建一个纯 Swift 的组装器，并证明它的输出和旧的拼接逐字节相同。
2. 给 `AIChatViewModel` 加一个方法，用组装器生成系统提示词。
3. 把两处拼接都换成调用这个方法。

改完后，发给模型的系统提示词一个字节都不变。

## 步骤 1：新建组装器

1. 新建文件 `src/ios/Agent/Chat/SystemPromptComposer.swift`，内容如下：

   ```swift
   // SystemPromptComposer.swift — 系统提示词的分节组装。
   // 每一节有名字和顺序号。组装结果只取决于传入的节。
   // 纯 Swift 无 import。

   struct PromptSection {
       let name: String
       let order: Int
       let text: String
   }

   enum SystemPromptComposer {
       /// Minis 系统提示词的节。参数是 nil 表示这一节不存在。
       /// `status` 对应 `memoryStatusFragment`。它以两个换行开头。组装器在节之间
       /// 自己加空行，所以这里去掉它的开头换行。
       static func sections(
           base: String,
           capability: String?,
           behavior: String?,
           skills: String?,
           mcp: String?,
           memoryGlobal: String?,
           memoryDaily: String?,
           status: String
       ) -> [PromptSection] {
           var out = [PromptSection(name: "base", order: 0, text: base)]
           if let capability {
               out.append(PromptSection(name: "model-capability", order: 10, text: capability))
           }
           if let behavior {
               out.append(PromptSection(name: "model-behavior", order: 20, text: behavior))
           }
           if let skills {
               out.append(PromptSection(name: "skills", order: 30, text: skills))
           }
           if let mcp {
               out.append(PromptSection(name: "mcp", order: 40, text: mcp))
           }
           if let memoryGlobal {
               out.append(PromptSection(name: "memory-global", order: 50, text: memoryGlobal))
           }
           if let memoryDaily {
               out.append(PromptSection(name: "memory-daily", order: 51, text: memoryDaily))
           }
           let statusBody = String(status.drop { $0 == "\n" || $0 == "\r" })
           out.append(PromptSection(name: "memory-status", order: 60, text: statusBody))
           return out
       }

       /// 按顺序号排序。顺序号相同按名字排序。节之间用空行连接。
       static func compose(_ sections: [PromptSection]) -> String {
           sections
               .sorted { ($0.order, $0.name) < ($1.order, $1.name) }
               .map(\.text)
               .joined(separator: "\n\n")
       }
   }
   ```

2. 新建测试文件 `src/ios/MinisTests/Standalone/SystemPromptComposerTests.swift`，内容如下：

   ```swift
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
   ```

3. 打开 `scripts/fusion/run-standalone-tests.sh`。找到这一行：

   ```sh
   run ApprovalQueue "$T/ApprovalQueueTests.swift" "$A/ApprovalQueue.swift"
   ```

   在它下面加一行：

   ```sh
   run SystemPromptComposer "$T/SystemPromptComposerTests.swift" "$SRC/Agent/Chat/SystemPromptComposer.swift"
   ```

   如果这一行还不存在（手册 03 还没做），就加在 `run ToolHost` 那一行的下面。

4. 跑测试：

   ```sh
   bash scripts/fusion/run-standalone-tests.sh
   ```

   你看到 `SystemPromptComposer: ALL PASS (7 assertions)` 和 `ALL SUITES PASS`。

5. 把 `SystemPromptComposer.swift` 登记进 Xcode 工程。它不在 `Agent/Tools/`，所以锚点不同。做法见本手册最后一节。

## 步骤 2：给 ViewModel 加组装方法

1. 打开 `src/ios/Agent/Chat/AIChatViewModel+SystemPrompt.swift`。

2. 文件的最后三行是：

   ```swift
           }
       }
   }
   ```

   第三行是整个文件的最后一个 `}`。在它上面加下面的代码：

   ```swift

       // [P4-c SystemPromptComposer] 系统提示词只在这里组装。首轮和模型回退两处
       // 都调用它，所以两处不可能再各拼各的。
       func composedSystemPrompt(
           capability: String?,
           behavior: String?,
           skills: String?,
           mcp: String?,
           memoryGlobal: String?,
           memoryDaily: String?
       ) -> String {
           SystemPromptComposer.compose(SystemPromptComposer.sections(
               base: baseSystemPrompt,
               capability: capability,
               behavior: behavior,
               skills: skills,
               mcp: mcp,
               memoryGlobal: memoryGlobal,
               memoryDaily: memoryDaily,
               status: memoryStatusFragment
           ))
       }
   ```

## 步骤 3：替换第一处拼接

打开 `src/ios/Agent/Chat/AIChatViewModel+AgentLoop.swift`。这一处的缩进是 8 个空格。做四个替换。

1. 找到这一段：

   ```swift
           var userSystemPrompt = baseSystemPrompt
           // `var` for [T-ios-switch-model-next-request]: a mid-turn model switch
           // replaces it so the next request carries the new model's limits.
           var activeModel = ProviderConfigStore.shared.entry(for: entry.id)?.model ?? selectedModel
           if let capFragment = activeModel.capabilityPromptFragment {
               userSystemPrompt += "\n\n" + capFragment
           }
           if let behaviorFragment = activeModel.agentBehaviorPromptFragment {
               userSystemPrompt += "\n\n" + behaviorFragment
           }
   ```

   换成：

   ```swift
           // `var` for [T-ios-switch-model-next-request]: a mid-turn model switch
           // replaces it so the next request carries the new model's limits.
           var activeModel = ProviderConfigStore.shared.entry(for: entry.id)?.model ?? selectedModel
   ```

2. 找到这一段：

   ```swift
           if let sid = helperConfig?.parentSessionId ?? sessionId,
              let skillFragment = SkillStore.shared.skillPromptFragment(for: sid) {
               userSystemPrompt += "\n\n" + skillFragment
           }
   ```

   换成：

   ```swift
           let skillFragment = (helperConfig?.parentSessionId ?? sessionId).flatMap {
               SkillStore.shared.skillPromptFragment(for: $0)
           }
   ```

3. 找到这一段：

   ```swift
           if let sid = helperConfig?.parentSessionId ?? sessionId,
              let mcpFragment = MCPStore.shared.systemPromptSnippet(for: sid) {
               userSystemPrompt += "\n\n" + mcpFragment
           }
   ```

   换成：

   ```swift
           let mcpFragment = (helperConfig?.parentSessionId ?? sessionId).flatMap {
               MCPStore.shared.systemPromptSnippet(for: $0)
           }
   ```

4. 找到这一段：

   ```swift
           if memoryEnabled {
               // [P2-cache-contract] Frozen per session (byte-stable head for prefix cache).
               let frozen = frozenMemoryFragments()
               if let memoryFragment = frozen.global {
                   userSystemPrompt += "\n\n" + memoryFragment
               }
               if let dailyFragment = frozen.daily {
                   userSystemPrompt += "\n\n" + dailyFragment
               }
           }
           // Authoritative memory-status footer (overrides any earlier
           // baseSystemPrompt mentions when memory is disabled).
           userSystemPrompt += memoryStatusFragment
   ```

   换成：

   ```swift
           // [P4-c SystemPromptComposer] One assembly point. Memory is frozen per
           // session ([P2-cache-contract]) and read only while it is enabled.
           let memoryFragments = memoryEnabled ? frozenMemoryFragments() : nil
           var userSystemPrompt = composedSystemPrompt(
               capability: activeModel.capabilityPromptFragment,
               behavior: activeModel.agentBehaviorPromptFragment,
               skills: skillFragment,
               mcp: mcpFragment,
               memoryGlobal: memoryFragments?.global,
               memoryDaily: memoryFragments?.daily
           )
   ```

## 步骤 4：替换第二处拼接

同一个文件。这一处在模型回退的分支里，缩进是 16 个空格。做四个替换。

1. 找到这一段：

   ```swift
                   userSystemPrompt = baseSystemPrompt
                   if let capFragment = newEntry.model.capabilityPromptFragment {
                       userSystemPrompt += "\n\n" + capFragment
                   }
                   if let behaviorFragment = newEntry.model.agentBehaviorPromptFragment {
                       userSystemPrompt += "\n\n" + behaviorFragment
                   }
   ```

   删除它。不要换成别的内容。

2. 找到这一段：

   ```swift
                   if let sid = helperConfig?.parentSessionId ?? sessionId,
                      let skillFragment = SkillStore.shared.skillPromptFragment(for: sid) {
                       userSystemPrompt += "\n\n" + skillFragment
                   }
   ```

   换成：

   ```swift
                   let skillFragment = (helperConfig?.parentSessionId ?? sessionId).flatMap {
                       SkillStore.shared.skillPromptFragment(for: $0)
                   }
   ```

3. 找到这一段：

   ```swift
                   if let sid = helperConfig?.parentSessionId ?? sessionId,
                      let mcpFragment = MCPStore.shared.systemPromptSnippet(for: sid) {
                       userSystemPrompt += "\n\n" + mcpFragment
                   }
   ```

   换成：

   ```swift
                   let mcpFragment = (helperConfig?.parentSessionId ?? sessionId).flatMap {
                       MCPStore.shared.systemPromptSnippet(for: $0)
                   }
   ```

4. 找到这一段：

   ```swift
                   if memoryEnabled {
                       // [P2-cache-contract] Same frozen fragments as the first injection site.
                       let frozen = frozenMemoryFragments()
                       if let memoryFragment = frozen.global {
                           userSystemPrompt += "\n\n" + memoryFragment
                       }
                       if let dailyFragment = frozen.daily {
                           userSystemPrompt += "\n\n" + dailyFragment
                       }
                   }
                   userSystemPrompt += memoryStatusFragment
   ```

   换成：

   ```swift
                   // [P4-c SystemPromptComposer] Same assembly point as the first
                   // injection site, so a fallback rebuilds the same bytes.
                   let memoryFragments = memoryEnabled ? frozenMemoryFragments() : nil
                   userSystemPrompt = composedSystemPrompt(
                       capability: newEntry.model.capabilityPromptFragment,
                       behavior: newEntry.model.agentBehaviorPromptFragment,
                       skills: skillFragment,
                       mcp: mcpFragment,
                       memoryGlobal: memoryFragments?.global,
                       memoryDaily: memoryFragments?.daily
                   )
   ```

## 步骤 5：验证

1. 确认旧的拼接都没有了：

   ```sh
   rg -n 'userSystemPrompt \+=' src/ios/Agent/Chat/AIChatViewModel+AgentLoop.swift
   ```

   你看不到任何输出。

2. 确认两处都走组装方法：

   ```sh
   rg -n 'composedSystemPrompt' src/ios/Agent/Chat/AIChatViewModel+AgentLoop.swift
   ```

   你看到恰好两行。一行在 8 个空格的缩进处（第一处）。一行在 16 个空格的缩进处（模型回退处）。

   这个文件里还有别的行提到 `baseSystemPrompt`。它们是会话中途切换模型时的局部重建，以及把 `baseSystemPrompt` 作为参数传给别的函数。它们与本手册无关。不要改它们。

3. 检查语法：

   ```sh
   cd src/ios && /usr/local/swift/bin/swift-frontend -parse Agent/Chat/AIChatViewModel+AgentLoop.swift Agent/Chat/AIChatViewModel+SystemPrompt.swift Agent/Chat/SystemPromptComposer.swift && cd ../..
   ```

   没有输出就是通过。在 Mac 上把 `/usr/local/swift/bin/swift-frontend` 换成 `xcrun swift-frontend`。

4. 跑测试：

   ```sh
   bash scripts/fusion/run-standalone-tests.sh
   ```

   你看到 `ALL SUITES PASS`。

5. 按[验证基线并提交](01-verify-and-commit.md)的步骤 7 到 9 提交。分两次提交。第一次是组装器和它的测试，说明用 `agent: SystemPromptComposer (pure, byte-identical to the old concatenation)`。第二次是接线，说明用 `agent: assemble the system prompt in one place for both injection sites`。

## 把 Agent/Chat 下的文件登记进 Xcode 工程

`src/ios/Agent/Chat/` 也不是同步根组。加文件要在 `src/ios/Minis.xcodeproj/project.pbxproj` 里加四处。下面用 `<File>` 表示文件名，用 `<B>` 和 `<R>` 表示两个新的标识符。标识符的选法见[验证基线并提交](01-verify-and-commit.md)。

1. 找到这一行，在它下面加一行：

   ```
   E5VMC0007 /* AIChatViewModel+ConcurrentTools.swift in Sources */ = {isa = PBXBuildFile; fileRef = E5VMC0017 /* AIChatViewModel+ConcurrentTools.swift */; };
   ```

   加的行：

   ```
   <B> /* <File>.swift in Sources */ = {isa = PBXBuildFile; fileRef = <R> /* <File>.swift */; };
   ```

2. 找到这一行，在它下面加一行：

   ```
   E5VMC0017 /* AIChatViewModel+ConcurrentTools.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "AIChatViewModel+ConcurrentTools.swift"; sourceTree = "<group>"; };
   ```

   加的行：

   ```
   <R> /* <File>.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "<File>.swift"; sourceTree = "<group>"; };
   ```

3. 在 `F1A00010 /* Chat */ = {` 的 `children = (` 列表里找到这一行，在它下面加一行：

   ```
   E5VMC0017 /* AIChatViewModel+ConcurrentTools.swift */,
   ```

   加的行：

   ```
   <R> /* <File>.swift */,
   ```

4. 在 `E51000041 /* Sources */ = {` 的 `files = (` 列表里找到这一行，在它下面加一行：

   ```
   E5VMC0007 /* AIChatViewModel+ConcurrentTools.swift in Sources */,
   ```

   加的行：

   ```
   <B> /* <File>.swift in Sources */,
   ```

## 没有做的事

技能和 MCP 的片段每次循环仍然重新读取。用户在会话中途开关一个技能，系统提示词会变，下一次请求的前缀缓存会失效。把这两个片段也在会话内冻结可以解决这个问题，但那样开关要到下一个会话才生效。这是一个要用户决定的变化，本手册不做。
