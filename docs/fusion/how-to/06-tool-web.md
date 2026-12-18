# tool-web 手机试点

目标：第一个非内置插件。它往插件清单里贡献两个工具：`web_search` 和 `web_fetch`。dsh 的实现跑在 Node 服务端；手机版把网络层换成设备自己的东西。

分四个阶段做。每个阶段结束都跑它指定的检查。

## 阶段 1：fetch 策略（纯 Swift，可测试）

新建文件 `src/ios/Agent/Tools/WebFetchPolicy.swift`：

```swift
// WebFetchPolicy.swift — web_fetch 的策略规则（dsh web/src/policy.ts 的 Swift 对应物）。
// 纯 Swift 无 import。

enum WebFetchPolicy {
    /// 只允许 http/https。返回 false 就拒绝这个 URL。
    static func isAllowedURL(_ url: String) -> Bool {
        url.hasPrefix("http://") || url.hasPrefix("https://")
    }

    /// 输出字符上限。超出就截断。默认 200 000（与 dsh 的 fetchMaxOutputChars 相同）。
    static let maxOutputChars = 200_000

    /// 转换深度上限。防深嵌套 DOM 把 CPU 吃光。
    static let maxConversionDepth = 200

    /// 用户代理。与 dsh 的 DEFAULT_USER_AGENT 同形。
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS) AppleWebKit/605.1.15"

    /// 把超限的输出截到上限内，并加一行截断说明。
    static func truncate(_ text: String) -> String {
        guard text.count > maxOutputChars else { return text }
        let prefix = text.prefix(maxOutputChars)
        return prefix + "\n\n[Output truncated at \(maxOutputChars) chars.]"
    }
}
```

测试加进 `src/ios/MinisTests/Standalone/WebFetchPolicyTests.swift`：

```swift
// WebFetchPolicyTests.swift — 独立行为单测。
var failures = 0
func expect(_ cond: Bool, _ msg: String) {
    if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
}

func runWebFetchPolicyTests() {
    expect(WebFetchPolicy.isAllowedURL("https://example.com"), "https is allowed")
    expect(WebFetchPolicy.isAllowedURL("http://example.com"), "http is allowed")
    expect(!WebFetchPolicy.isAllowedURL("file:///etc/passwd"), "file is refused")
    expect(!WebFetchPolicy.isAllowedURL("javascript:alert(1)"), "javascript is refused")
    expect(!WebFetchPolicy.isAllowedURL("ftp://example.com"), "ftp is refused")
    let long = String(repeating: "a", count: WebFetchPolicy.maxOutputChars + 10_000)
    let out = WebFetchPolicy.truncate(long)
    expect(out.count < long.count && out.hasSuffix("[Output truncated at \(WebFetchPolicy.maxOutputChars) chars.]"), "truncate caps the output and says so")
    expect(WebFetchPolicy.truncate("short") == "short", "short output passes through")
    print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
}
runWebFetchPolicyTests()
```

在 `scripts/fusion/run-standalone-tests.sh` 的 `run ApprovalQueue` 行下面加：

```sh
run WebFetchPolicy "$T/WebFetchPolicyTests.swift" "$A/WebFetchPolicy.swift"
```

检查：`bash scripts/fusion/run-standalone-tests.sh` 你看到 `WebFetchPolicy: ALL PASS (7 assertions)`。把 `WebFetchPolicy.swift` 和测试登记进 Xcode 工程（做法见手册 01），`pbx-sources.py` 的必需清单加 `"Agent/Tools/WebFetchPolicy.swift"`。

## 阶段 2：fetch 层（URLSession）

新建 `src/ios/Agent/Tools/WebFetchURLSession.swift`。接口契约（与 dsh 的 fetch provider 对齐）：

```swift
/// 抓取一个 URL。遵守 WebFetchPolicy：只放行 http/https；字节上限；超时；重定向跟随但只允许 http/https。
/// 返回 (状态码, 最终 URL, 字节数据)。
struct WebFetchResult { let statusCode: Int; let finalURL: String; let data: Data }
enum WebFetchError: Error { case policyRefused(url: String); case transport(String) }
struct WebFetchURLSession {
    func fetch(_ url: String, timeout: TimeInterval = 30) async throws -> WebFetchResult
}
```

实现要点：
- 用 `URLSession.shared`。超时映射 `fetch` 的超时参数。取消传播用 `Task.isCancelled`。
- 重定向策略：跟随，但每一跳的 URL 都要过 `WebFetchPolicy.isAllowedURL`。
- 状态码 ≥400 仍返回结果（调用方决定文案），不抛错。
- 这个文件只依赖 Foundation。语法检查：`cd src/ios && /usr/local/swift/bin/swift-frontend -parse Agent/Tools/WebFetchURLSession.swift`。

## 阶段 3：HTML → markdown 转换（WKWebView）

新建 `src/ios/Agent/Tools/HTMLMarkdownConverter.swift`。契约：

```swift
/// 在 WKWebView 的 page world 里用 JS 把 HTML 转成 markdown。
/// 转换规则与 dsh 的 turndown 输出形似：# 标题、- 列表、[链接](url)、``` 代码块、表格用管道符。
/// 深度上限 WebFetchPolicy.maxConversionDepth；字符上限 WebFetchPolicy.maxOutputChars（截断见 truncate）。
/// WKWebView 没起来或 JS 抛错时返回 nil，调用方退化用 get_readable 的纯文本。
func htmlToMarkdown(html: String, baseURL: String) async -> String?
```

实现要点：
- JS 遍历 DOM：`h1`-`h6` 前缀 `#`；`li` 前缀 `- `（有序用 `1. `）；`a` 输出 `[text](href)`；`img` 输出 `![alt](src)`；`pre`/`code` 用 `` ` `` 或 ``` 围栏；`table` 用管道符；`p`/`div` 输出段落文本；空白节点跳过。
- 用 `evaluateJavaScript`（WKWebView 的 `callAsyncJavaScript`），超时用阶段 2 的 fetch 超时语义。
- 这个文件依赖 WebKit。语法检查同阶段 2。真机行为只能装进 App 后验证。

## 阶段 4：搜索层 + 插件接线

新建 `src/ios/Agent/Tools/WebSearchProvider.swift`。契约：

```swift
/// 用 DeepSeek 的 Messages API 服务端工具 web_search_20250305 搜索。
/// 走已有的 Anthropic provider 栈（模板里早有 https://api.deepseek.com/anthropic 端点）。
/// 输入 queries（多个，并行），输出结构化结果块（标题、链接、摘要）。
struct WebSearchQuery { let query: String }
struct WebSearchResult { let title: String; let url: String; let snippet: String }
```

新建 `src/ios/Agent/Tools/ToolWebPlugin.swift`。契约：

```swift
/// 清单里的第三个插件。贡献 web_search 和 web_fetch 两个工具。
/// 就绪条件：配置了带 API key 的 DeepSeek provider。不满足时不注册这两个工具（dsh 的 readiness 语义）。
enum ToolWebPlugin {
    static let name = "tool-web"
    static let markerService = "fusion.toolWeb"
    static func descriptor(readiness: @escaping () -> Bool) -> PluginDescriptor
}
```

接线：`AgentLoop.swift` 里 ToolHost 的清单加 `ToolWebPlugin.descriptor(readiness: { Self.hasConfiguredDeepSeekProvider() })`。`hasConfiguredDeepSeekProvider` 写在 `AIChatViewModel+ProviderFactory.swift`：遍历 `ProviderConfigStore`，有一个 provider 的模板 baseURL 含 `api.deepseek.com` 且配了 key 就返回 true。

变更下一会话生效：清单在循环创建时决定，改配置后下一次 agent 循环才看到新工具集。这是护前缀缓存的有意选择。

## 验证（阶段 4 之后）

1. `bash scripts/fusion/run-standalone-tests.sh` 全绿。
2. 登记全部新文件进 Xcode 工程，`pbx-sources.py` 全 OK。
3. 语法检查全部新文件。
4. 真机：装进 App 后，对模型说"搜一下 X"，`web_search` 出现；说"打开 Y 页面"，`web_fetch` 返回 markdown；撤掉 key 后这两个工具从下一步消失。
5. 缓存观测：多轮会话的 usage 行里 `cache:` 值逐轮上升。

## 注意

- 搜索走 Messages 服务端工具，不走计费搜索 API。
- `browser_use` 保留不动；`web_fetch` 是并存的默认抓取路径。
- 未信任内容：抓取回来的页面内容要在工具结果里标注"不可信来源"（dsh 的 trust.ts 语义）。
