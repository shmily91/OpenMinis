# 现状

本文是参考文档。它描述融合代码在分支 `plugin-fusion/p1-tool-registry` 上的样子。读它来了解有哪些文件、一次工具调用怎么走、怎么验证。

## 文件

融合代码在 `src/ios/Agent/Tools/`。六个文件都不依赖 UIKit，可以用 `swiftc` 单独编译和测试。

| 文件 | 职责 |
|---|---|
| `ToolRegistry.swift` | 可逆工具注册表。`register` 返回一个只属于这次注册的 disposer。同名重注册会被拒绝，返回 `nil`。 |
| `PluginKernel.swift` | 插件内核。`PluginContext` 提供服务注册、事件、以及一条可逆 effect 日志。`PluginLoader.load` 按清单装载插件。插件抛错时，它回滚到加载前的检查点。 |
| `ToolPlugin.swift` | 工具类插件。插件把工具贡献进上下文里名为 `tools` 的服务。重名的工具让后装载的插件失败。 |
| `ToolHost.swift` | 工具宿主。一次 agent 循环运行装载一次清单。每个模型步调用 `step(declaring:name:)` 得到一个 `ToolStep`。宿主还带一个 `policy`（`ToolPolicy`），决定工具调用放不放行。 |
| `ToolPolicy.swift` | 策略协议 `ToolPolicy` + `PermissionDecision`。纯 Swift。 |
| `OffloadToolPolicy.swift` | 默认策略：转调 `OffloadPermissionManager.checkPermission`，返回值逐一映射。 |
| `ApprovalQueue.swift` | 等待中的审批请求队列。界面只看队首。 |
| `SystemPromptComposer.swift`（在 `Agent/Chat/`） | 系统提示词分节组装器。节有名字和顺序号，输出与旧的拼接逐字节相同。 |
| `BuiltinTools.swift` | 8 个内置工具作为第一个插件。`ToolExecRequest` 和 `BuiltinToolResult` 也在这里。 |
| `FusionPlugins.swift` | `HelloWorldPlugin`。它只登记一个标记服务，用来确认清单装载成功。 |

`src/ios/Agent/Chat/AIChatViewModel+ConcurrentTools.swift` 里有 8 个 handler 方法。它们是原来的 `switch` 分支体，内容逐字搬过来的。

## 一次工具调用怎么走

1. agent 循环调用 `makeAgentTools()` 得到工具声明。
2. 循环用这份声明创建 `ToolHost`，清单是 `[builtinToolPlugin, HelloWorldPlugin.descriptor]`。
3. 每个模型步调用 `toolHost.step(declaring:name:)`，得到一个 `ToolStep`。
4. 步内的每个工具调用进入 `executeSingleToolUse(tu:msgIdx:step:batchBudget:)`。
5. `step.handler(for:)` 按名字解析工具。解析到就执行它的 handler。没解析到就走 `switch`。`switch` 里只剩 `UserAskTool` 和子代理工具。
6. `switch` 之后统一构造 `ToolExecOutcome`。

## 验证

在仓库根目录运行：

```sh
bash scripts/fusion/run-standalone-tests.sh
```

你看到四行 `ALL PASS` 和一行 `ALL SUITES PASS`。在提交 `482f287` 上，四个套件的断言数是 28、44、16、18。

改了 handler 方法所在的文件之后，再运行：

```sh
python3 scripts/fusion/equiv-check.py
```

你看到 `TOTAL DIFF LINES: 0`。这个脚本把 8 个 handler 的方法体归一化回原来的 `switch` 分支体，然后逐行比较。

在 `src/ios/Agent/Tools/` 下加了 Swift 文件之后，运行：

```sh
python3 scripts/fusion/pbx-sources.py
```

你在输出里看到 `OK   Agent/Tools/<你的文件>.swift`。看不到就说明文件没进 App target。

## 你需要知道的约束

- **手机上编不了整个 App。** 手机的 Swift 工具链没有 Xcode 自带的 SwiftUI 宏插件（`SwiftUIMacros`、`SwiftMacros`），`@Observable`、`@State` 展不开，整模块编译必失败。App 只能在有 Xcode 的地方编（CI 的 macOS runner）。纯 Swift 的融合文件不受影响。产物的构建路径见手册 08。
- **CI runner 的 brew 下载被限速。** ghcr.io 只有几十 KB/s，`llvm`/`go`/`meson` 装不动。手册 08 用手机编好的原生依赖绕开它。
- `src/ios/Agent/` 不是 Xcode 的同步根组。往这个目录加 Swift 文件，必须在 `src/ios/Minis.xcodeproj/project.pbxproj` 里登记四处：`PBXBuildFile`、`PBXFileReference`、分组的孩子列表、Sources 构建阶段。漏掉任何一处，Xcode 构建会报 `cannot find type in scope`。
- 独立测试不是 XCTest。它们的顶层代码要求文件名叫 `main.swift`，所以运行脚本会先把测试文件拷贝到临时目录。
- 在手机的 Linux 容器里跑全应用 typecheck 不可靠。内存不够，进程会卡死。不要跑。类型的最终检查是 CI 里的 Xcode 构建。
- `docs/` 下的 Markdown 文件不需要在 `project.pbxproj` 里登记。

## 还没做的事

- 还没有外部插件。计划里的试点是 dsh 的 tool-web（手册 06 未写）。
- 技能（skills）和 MCP 的片段每次循环仍然重新读取。会话中途开关一个技能，系统提示词会变，下一次请求的前缀缓存会失效。把它们在会话内冻结可以解决，但那样开关要到下一个会话才生效。要用户决定，没做。
- 记忆快照的时效 = 这个 ViewModel 在 ViewModelCache 里的寿命。重开会话时如果 ViewModel 还在缓存里，快照不刷新。没有干净的"会话打开"钩子，留作产品取舍。
