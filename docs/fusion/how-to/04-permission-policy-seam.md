# 工具策略注入缝

## 问题

offload 权限检查埋在 `handleShellExecute` 的方法体里。插件无法参与"这个工具调用放不放行"的决定。dsh 的做法是策略可注入（permission-presets / user-approval）。

## 你要做的

1. 新建一个纯 Swift 的策略协议 `ToolPolicy`。
2. 新建默认策略 `OffloadToolPolicy`（转调权限管理器）。
3. 让工具宿主带一个策略，分发时传给请求。
4. `handleShellExecute` 里那一处权限调用改走 `req.policy`。
5. 给等价性检查加一条归一化规则。

改完后，用户看到的行为一个字节都不变：默认策略就是权限管理器原来的答案。

## 步骤 1：新建策略协议

新建文件 `src/ios/Agent/Tools/ToolPolicy.swift`，内容如下：

```swift
// ToolPolicy.swift — 工具执行的策略注入缝（dsh permission-presets / user-approval 的 Swift 对应物）。
// 一个策略决定一次工具调用放不放行。插件可以换掉默认策略。
// 纯 Swift 无 import。

enum PermissionDecision: Equatable {
    case allowed
    case denied(String)
}

protocol ToolPolicy {
    /// 检查一次 offload 类调用。返回 .denied 时，消息作为工具结果返回给模型。
    func checkOffload(command: String, sessionId: String?, fullCommand: String) async -> PermissionDecision
}
```

## 步骤 2：新建默认策略

新建文件 `src/ios/Agent/Tools/OffloadToolPolicy.swift`，内容如下：

```swift
// OffloadToolPolicy.swift — 默认策略：走 OffloadPermissionManager 的权限级别。
// 它的返回值必须与 checkPermission 的返回逐一对应，这样用户看到的拒绝文案不变。
import Foundation

struct OffloadToolPolicy: ToolPolicy {
    func checkOffload(command: String, sessionId: String?, fullCommand: String) async -> PermissionDecision {
        switch await OffloadPermissionManager.shared.checkPermission(
            for: command, sessionId: sessionId, fullCommand: fullCommand
        ) {
        case .allowed:
            return .allowed
        case .denied(let message):
            return .denied(message)
        }
    }
}
```

## 步骤 3：宿主带策略

1. 打开 `src/ios/Agent/Tools/ToolHost.swift`。

2. 找到这一行：

```swift
    private var lastDeclaredNames: [String]?
```

在它上面加一行：

```swift
    /// 每次工具调用的放行策略。由构造方传入。
    let policy: ToolPolicy
```

3. 找到这一行：

```swift
    init(manifest: [PluginDescriptor]) {
```

换成：

```swift
    init(manifest: [PluginDescriptor], policy: ToolPolicy) {
        self.policy = policy
```

4. 找到这一行：

```swift
        return ToolStep(
            declaredDefinitions: definitions, declaredNames: names,
            declarationsChanged: changed, registry: registry
        )
```

换成：

```swift
        return ToolStep(
            declaredDefinitions: definitions, declaredNames: names,
            declarationsChanged: changed, registry: registry, policy: policy
        )
```

5. 找到 `struct ToolStep` 里这一行：

```swift
    let registry: ToolRegistry<Def, Req, Res>?
```

在它下面加一行：

```swift
    let policy: ToolPolicy
```

## 步骤 4：请求带策略

1. 打开 `src/ios/Agent/Tools/BuiltinTools.swift`。找到这一行：

```swift
    let toolArgs: [String: Any]
```

在它下面加一行：

```swift
    let policy: ToolPolicy
```

2. 打开 `src/ios/Agent/Chat/AIChatViewModel+ConcurrentTools.swift`。找到这一行：

```swift
            let req = ToolExecRequest(tu: tu, msgIdx: msgIdx, argsJson: argsJson, toolArgs: toolArgs)
```

换成：

```swift
            let req = ToolExecRequest(tu: tu, msgIdx: msgIdx, argsJson: argsJson, toolArgs: toolArgs,
                                      policy: step.policy)
```

## 步骤 5：换掉 handler 里的那一处调用

1. 打开 `src/ios/Agent/Chat/AIChatViewModel+ConcurrentTools.swift`。找到这一段：

```swift
            let permResult = await OffloadPermissionManager.shared.checkPermission(
                for: offloadCmd, sessionId: self.sessionId, fullCommand: command
            )
```

换成：

```swift
            let permResult = await req.policy.checkOffload(
                command: offloadCmd, sessionId: self.sessionId, fullCommand: command
            )
```

2. 打开 `src/ios/Agent/Chat/AIChatViewModel+AgentLoop.swift`。找到这一行：

```swift
        let toolHost = ToolHost<AgentToolDefinition, ToolExecRequest, BuiltinToolResult>(manifest: [
```

换成：

```swift
        let toolHost = ToolHost<AgentToolDefinition, ToolExecRequest, BuiltinToolResult>(
            manifest: [
```

然后找到这个清单的结尾行：

```swift
            HelloWorldPlugin.descriptor,
        ])
```

换成：

```swift
            HelloWorldPlugin.descriptor,
        ], policy: OffloadToolPolicy())
```

## 步骤 6：更新测试

1. 打开 `src/ios/MinisTests/Standalone/ToolHostTests.swift`。找到这一行：

```swift
typealias Host = ToolHost<Def, Int, String>
```

在它下面加这些：

```swift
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
```

2. 给测试里每一处 `Host(manifest: ...)` 构造加上策略参数。加在**最外层右括号之前**，不要加进 `plugin(...)` 里面。改完之后这五处长这样：

```swift
    let h1 = Host(manifest: [plugin("p1", ["a", "b"])], policy: FakePolicy(decision: .allowed))
    let h3 = Host(manifest: [plugin("p1", ["a", "b"])], policy: FakePolicy(decision: .allowed))
    let h4 = Host(manifest: [plugin("ok", ["a"]), PluginDescriptor(name: "bad", apply: { _, _ in throw Boom() }, config: [:])], policy: FakePolicy(decision: .allowed))
    let h6 = Host(manifest: [plugin("p1", ["a"])], policy: FakePolicy(decision: .allowed))
    let h7 = Host(manifest: [], policy: FakePolicy(decision: .allowed))
```

3. 在 `runToolHostTests()` 的最后（`print(failures == 0 ...)` 之前）加：

```swift
    // 19. the step carries the policy the host was built with.
    let h19 = Host(manifest: [plugin("p1", ["a"])], policy: FakePolicy(decision: .denied("no")))
    let s19 = h19.step(declaring: [Def(name: "a")], name: name)
    let hostPolicy = h19.policy as? FakePolicy
    expect((s19.policy as? FakePolicy) === hostPolicy, "step carries the host's policy instance")
    let decision = await s19.policy.checkOffload(command: "x", sessionId: nil, fullCommand: "x")
    expect(decision == .denied("no"), "the policy's decision reaches the step caller")
```

## 步骤 7：等价性检查的归一化规则

打开 `scripts/fusion/equiv-check.py`。找到这一行：

```python
        if RET_EARLY.match(s): s = 'break'
```

在它上面加一行：

```python
        s = s.replace("req.policy.checkOffload(", "OffloadPermissionManager.shared.checkPermission(")
        s = s.replace("command: offloadCmd, sessionId: self.sessionId, fullCommand: command", "for: offloadCmd, sessionId: self.sessionId, fullCommand: command")
```

## 步骤 8：验证

1. 跑测试：

```sh
bash scripts/fusion/run-standalone-tests.sh
```

你看到 ToolHost 那行断言数比之前多 2，最后一行是 `ALL SUITES PASS`。

2. 跑等价性检查：

```sh
python3 scripts/fusion/equiv-check.py
```

你看到 `TOTAL DIFF LINES: 0`。

3. 登记两个新文件进 Xcode 工程（都在 `Agent/Tools/`，做法见[验证基线并提交](01-verify-and-commit.md)的"把文件登记进 Xcode 工程"）。然后运行：

```sh
python3 scripts/fusion/pbx-sources.py
```

你在必需文件清单里加上这两个文件名（找到 `"Agent/Tools/ApprovalQueue.swift"]`，加上 `", "Agent/Tools/ToolPolicy.swift", "Agent/Tools/OffloadToolPolicy.swift"`），再运行一次。你看到两行 `OK   Agent/Tools/ToolPolicy.swift` 和 `OK   Agent/Tools/OffloadToolPolicy.swift`。

4. 语法检查：

```sh
cd src/ios && /usr/local/swift/bin/swift-frontend -parse Agent/Tools/ToolPolicy.swift Agent/Tools/OffloadToolPolicy.swift Agent/Tools/ToolHost.swift Agent/Tools/BuiltinTools.swift Agent/Chat/AIChatViewModel+ConcurrentTools.swift Agent/Chat/AIChatViewModel+AgentLoop.swift && cd ../..
```

没有输出就是通过。在 Mac 上把 `/usr/local/swift/bin/swift-frontend` 换成 `xcrun swift-frontend`。

5. 按[验证基线并提交](01-verify-and-commit.md)的步骤 7 到 9 提交，分三次提交：
   - `ToolPolicy.swift` + `OffloadToolPolicy.swift` + 测试更新 + `ToolHost.swift` + `BuiltinTools.swift`：`kernel: injectable tool policy seam (ToolPolicy, OffloadToolPolicy default)`
   - `ConcurrentTools.swift` + `AgentLoop.swift` + `equiv-check.py`：`tools: route the offload permission check through the step's policy`
   - `project.pbxproj` + `pbx-sources.py`：`build: register ToolPolicy and OffloadToolPolicy in the Minis target`

## 为什么这样做

- `handleShellExecute` 只改了一处调用。拒绝文案、日志行、空命令检查的顺序全部不变。
- 默认策略 `OffloadToolPolicy` 把权限管理器的返回值逐一映射。用户看不到任何变化。
- 以后一个插件可以在清单里换一个策略，就能改变"哪些工具调用需要用户确认"。这是审批链的第一步。
