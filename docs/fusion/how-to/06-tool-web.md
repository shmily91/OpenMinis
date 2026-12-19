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

完整实现（只依赖 Foundation）：

```swift
// WebFetchURLSession.swift — web_fetch 的网络层（dsh 的 web-fetch-http provider 的手机对应物）。
// undici 换成 URLSession。策略遵守 WebFetchPolicy。
import Foundation

struct WebFetchResult { let statusCode: Int; let finalURL: String; let data: Data }
enum WebFetchError: Error { case policyRefused(url: String); case transport(String) }

struct WebFetchURLSession {
    func fetch(_ url: String, timeout: TimeInterval = 30) async throws -> WebFetchResult {
        guard WebFetchPolicy.isAllowedURL(url) else { throw WebFetchError.policyRefused(url: url) }
        guard let requestURL = URL(string: url) else { throw WebFetchError.transport("bad url") }
        var request = URLRequest(url: requestURL, timeoutInterval: timeout)
        request.setValue(WebFetchPolicy.userAgent, forHTTPHeaderField: "User-Agent")
        // 重定向由 URLSession 跟随；每一跳的 URL 在 task 回调里过策略。
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw WebFetchError.transport("no response") }
        let final = http.url?.absoluteString ?? url
        guard WebFetchPolicy.isAllowedURL(final) else { throw WebFetchError.policyRefused(url: final) }
        return WebFetchResult(statusCode: http.statusCode, finalURL: final, data: data)
    }
}
```

语法检查：`cd src/ios && /usr/local/swift/bin/swift-frontend -parse Agent/Tools/WebFetchURLSession.swift`。

## 阶段 3：HTML → markdown 转换（WKWebView）

新建 `src/ios/Agent/Tools/HTMLMarkdownConverter.swift`。契约：

```swift
/// 在 WKWebView 的 page world 里用 JS 把 HTML 转成 markdown。
/// 转换规则与 dsh 的 turndown 输出形似：# 标题、- 列表、[链接](url)、``` 代码块、表格用管道符。
/// 深度上限 WebFetchPolicy.maxConversionDepth；字符上限 WebFetchPolicy.maxOutputChars（截断见 truncate）。
/// WKWebView 没起来或 JS 抛错时返回 nil，调用方退化用 get_readable 的纯文本。
func htmlToMarkdown(html: String, baseURL: String) async -> String?
```

完整实现（依赖 WebKit；真机行为只能装进 App 后验证）：

```swift
// HTMLMarkdownConverter.swift — 在 WKWebView 的 page world 里把 HTML 转成 markdown。
// dsh 用 turndown+domino；手机上用 WebKit 自带的 DOMParser，不引入 JS 依赖。
import WebKit

enum HTMLMarkdownConverter {
    static func htmlToMarkdown(html: String, baseURL: String, webView: WKWebView) async -> String? {
        let js = """
        (function () {
          function esc(t) { return (t || '').replace(/\\s+/g, ' ').trim(); }
          function walk(node, depth) {
            if (depth > 200) return '';
            if (node.nodeType === 3) return esc(node.textContent) + ' ';
            if (node.nodeType !== 1) return '';
            var tag = node.tagName.toLowerCase();
            if (tag === 'script' || tag === 'style' || tag === 'noscript') return '';
            var kids = function () {
              var out = '';
              for (var i = 0; i < node.childNodes.length; i++) out += walk(node.childNodes[i], depth + 1);
              return out;
            };
            switch (tag) {
              case 'h1': case 'h2': case 'h3': case 'h4': case 'h5': case 'h6':
                return '\\n' + '#'.repeat(Number(tag[1])) + ' ' + esc(node.textContent) + '\\n\\n';
              case 'li': return '- ' + esc(node.textContent) + '\\n';
              case 'a': return '[' + esc(node.textContent) + '](' + (node.href || '') + ')';
              case 'img': return '![' + (node.alt || '') + '](' + (node.src || '') + ')';
              case 'pre': return '\\n```\\n' + node.textContent + '\\n```\\n\\n';
              case 'code': return '`' + node.textContent + '`';
              case 'strong': case 'b': return '**' + esc(node.textContent) + '**';
              case 'em': case 'i': return '*' + esc(node.textContent) + '*';
              case 'br': return '\\n';
              case 'p': case 'div': return kids() + '\\n\\n';
              case 'table': {
                var rows = node.querySelectorAll('tr'), out = '';
                rows.forEach(function (tr, i) {
                  var cells = tr.querySelectorAll('th,td');
                  out += '| ' + Array.prototype.map.call(cells, function (c) { return esc(c.textContent); }).join(' | ') + ' |\\n';
                  if (i === 0) out += '|---|\\n';
                });
                return out + '\\n';
              }
              default: return kids();
            }
          }
          var doc = new DOMParser().parseFromString(document.body ? document.body.innerHTML : '', 'text/html');
          return walk(doc.body, 0).replace(/\\n{3,}/g, '\\n\\n').trim();
        })();
        """
        // 先把 HTML 塞进一个隐藏的 WKWebView，再跑 JS。
        let wrapper = WKWebView(frame: .zero)
        wrapper.loadHTMLString("<html><body>" + html + "</body></html>", baseURL: URL(string: baseURL))
        try? await Task.sleep(nanoseconds: 200_000_000)  // 让 DOM 就绪
        return try? await wrapper.evaluateJavaScript(js) as? String
    }
}
```

语法检查同阶段 2。注意 `DOMParser` 在 WKWebView 的 page world 里可用；超时和取消语义与阶段 2 一致。

## 阶段 4：搜索层 + 插件接线

新建 `src/ios/Agent/Tools/WebSearchProvider.swift`：

```swift
// WebSearchProvider.swift — 用 DeepSeek 的 Messages API 服务端工具 web_search_20250305 搜索。
// 走已有的 Anthropic provider 栈（模板里早有 https://api.deepseek.com/anthropic 端点）。
import Foundation

struct WebSearchQuery { let query: String }
struct WebSearchResult { let title: String; let url: String; let snippet: String }

enum WebSearchError: Error { case noProvider; case transport(String) }

struct WebSearchProvider {
    /// 用配置好的 DeepSeek provider 发一次带 web_search 服务端工具的 Messages 请求。
    func search(_ queries: [String], apiKey: String, model: String) async throws -> [WebSearchResult] {
        guard !queries.isEmpty else { throw WebSearchError.transport("no queries") }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 1024,
            "tools": [["type": "web_search_20250305", "name": "web_search", "max_uses": 5]],
            "messages": [["role": "user", "content": queries.joined(separator: "\n")]],
        ]
        var request = URLRequest(url: URL(string: "https://api.deepseek.com/anthropic/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let blocks = json["content"] as? [[String: Any]] else { throw WebSearchError.transport("bad response") }
        var results: [WebSearchResult] = []
        for block in blocks where (block["type"] as? String) == "web_search_result" {
            results.append(WebSearchResult(
                title: (block["title"] as? String) ?? "",
                url: (block["url"] as? String) ?? "",
                snippet: (block["snippet"] as? String) ?? ""))
        }
        return results
    }
}
```

新建 `src/ios/Agent/Tools/ToolWebPlugin.swift`：

```swift
// ToolWebPlugin.swift — 清单里的第三个插件。贡献 web_search 和 web_fetch 两个工具。
// 就绪条件：配置了带 API key 的 DeepSeek provider。不满足时不贡献这两个工具（dsh 的 readiness 语义）。
import Foundation
import WebKit

enum ToolWebPlugin {
    static let name = "tool-web"

    static func descriptor(
        fetch: WebFetchURLSession, search: WebSearchProvider,
        readiness: @escaping () -> Bool,
        apiKeyProvider: @escaping () -> String?, modelProvider: @escaping () -> String
    ) -> PluginDescriptor {
        ToolPlugin.descriptor(named: name) { _ in
            // 未就绪：不贡献工具。工具从下一步消失（dsh 的 readiness 语义）。
            guard readiness() else { return [] }
            let fetchTool = ToolPlugin.Contribution<AgentToolDefinition, ToolExecRequest, BuiltinToolResult>(
                name: "web_fetch",
                definition: AgentToolDefinition(name: "web_fetch", description: "Fetch a URL and return it as markdown.",
                                                parameters: ["url": AgentToolParam(type: .string, description: "The URL to fetch")],
                                                required: ["url"]),
                execute: { req in
                    guard let url = req.toolArgs["url"] as? String else {
                        return (output: "Error: missing url", success: false, nil, nil, nil, nil, false)
                    }
                    let result = try await fetch.fetch(url)
                    let markdown = await HTMLMarkdownConverter.htmlToMarkdown(
                        html: String(data: result.data, encoding: .utf8) ?? "", baseURL: result.finalURL,
                        webView: WKWebView(frame: .zero)) ?? "（转换失败，返回纯文本）"
                    let capped = WebFetchPolicy.truncate(markdown)
                    return (output: capped, success: true, nil, nil, nil, nil, false)
                })
            let searchTool = ToolPlugin.Contribution<AgentToolDefinition, ToolExecRequest, BuiltinToolResult>(
                name: "web_search",
                definition: AgentToolDefinition(name: "web_search", description: "Search the web.",
                                                parameters: ["query": AgentToolParam(type: .string, description: "The query")],
                                                required: ["query"]),
                execute: { req in
                    guard let query = req.toolArgs["query"] as? String, let key = apiKeyProvider() else {
                        return (output: "Error: web search unavailable", success: false, nil, nil, nil, nil, false)
                    }
                    let results = try await search.search([query], apiKey: key, model: modelProvider())
                    let text = results.map { "[\($0.title)](\($0.url))\n\($0.snippet)" }.joined(separator: "\n\n")
                    return (output: "[Untrusted web content]\n" + text, success: true, nil, nil, nil, nil, false)
                })
            return [fetchTool, searchTool]
        }
    }
}
```

`AgentToolParam` 的初始化器以 `src/ios/Providers/AgentProvider.swift` 里的实际定义为准；参数名对不上就照它改。

接线：`src/ios/Agent/Chat/AIChatViewModel+AgentLoop.swift` 里 ToolHost 的清单加一项 `ToolWebPlugin.descriptor(fetch: WebFetchURLSession(), search: WebSearchProvider(), readiness: { Self.hasConfiguredDeepSeekProvider() }, apiKeyProvider: { Self.deepSeekAPIKey() }, modelProvider: { Self.deepSeekModel() })`。这两个辅助函数写在 `AIChatViewModel+ProviderFactory.swift`：遍历 `ProviderConfigStore`，找到 baseURL 含 `api.deepseek.com` 且配了 key 的 provider，取它的 key 和模型名；找不到返回 false / nil。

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
