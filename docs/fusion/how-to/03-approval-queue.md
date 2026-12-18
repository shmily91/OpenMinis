# 把权限请求从单槽改成队列

## 问题

`OffloadPermissionManager` 用一个属性 `pendingRequest` 保存等待中的审批请求。它只有一个槽位。两个请求同时到达时，第二个请求覆盖第一个。第一个请求的卡片再也应答不了，只能等 30 秒超时，然后被拒绝。

## 你要做的

1. 新建一个纯 Swift 的队列类型，并给它写测试。
2. 让 `OffloadPermissionManager` 用这个队列保存等待中的请求。

改完后，同时到达的多个请求按到达顺序逐个显示。每个请求的应答和超时只影响它自己。界面一次仍然只显示一张卡。

## 步骤 1：新建队列

1. 新建文件 `src/ios/Agent/Tools/ApprovalQueue.swift`，内容如下：

   ```swift
   // ApprovalQueue.swift — 等待中的审批请求队列。
   // 同一时刻可以有多个请求在等。界面只看队首。
   // 应答和超时都从队列里取请求。取到请求的一方负责结束它。
   // 纯 Swift 无 import。

   struct ApprovalQueue<Request> {
       private var items: [Request] = []
       private let id: (Request) -> String

       init(id: @escaping (Request) -> String) {
           self.id = id
       }

       /// 队首请求。界面显示这一张卡。
       var front: Request? { items.first }

       var count: Int { items.count }

       var isEmpty: Bool { items.isEmpty }

       mutating func enqueue(_ request: Request) {
           items.append(request)
       }

       /// 取走指定 id 的请求。它不在队列里就返回 nil。
       /// 两方同时想结束同一个请求时，只有一方能取到。
       mutating func take(id requestID: String) -> Request? {
           guard let index = items.firstIndex(where: { id($0) == requestID }) else { return nil }
           return items.remove(at: index)
       }

       /// 取走全部请求，按到达顺序。
       mutating func removeAll() -> [Request] {
           let all = items
           items.removeAll()
           return all
       }
   }
   ```

2. 新建测试文件 `src/ios/MinisTests/Standalone/ApprovalQueueTests.swift`，内容如下：

   ```swift
   // ApprovalQueueTests.swift — 独立行为单测（非 XCTest；顶层代码要求 main.swift 文件名）。不在 App target 内。
   var failures = 0
   func expect(_ cond: Bool, _ msg: String) {
       if cond { print("ok: \(msg)") } else { failures += 1; print("FAIL: \(msg)") }
   }

   struct QueueReq { let id: String; let n: Int }

   func runApprovalQueueTests() {
       var q = ApprovalQueue<QueueReq>(id: \.id)

       // 1. a new queue is empty
       expect(q.isEmpty && q.front == nil && q.count == 0, "a new queue is empty")
       expect(q.take(id: "x") == nil, "take on an empty queue returns nil")

       // 2. order
       q.enqueue(QueueReq(id: "a", n: 1))
       q.enqueue(QueueReq(id: "b", n: 2))
       q.enqueue(QueueReq(id: "c", n: 3))
       expect(q.count == 3 && q.front?.id == "a", "front is the first request that arrived")

       // 3. take from the middle
       let middle = q.take(id: "b")
       expect(middle?.n == 2 && q.count == 2, "take removes the request with that id")
       expect(q.front?.id == "a", "taking a request behind the front leaves the front alone")

       // 4. taking the front promotes the next request
       _ = q.take(id: "a")
       expect(q.front?.id == "c", "taking the front promotes the next request")

       // 5. only one caller can take a request
       expect(q.take(id: "c") != nil, "the first take of a request succeeds")
       expect(q.take(id: "c") == nil, "a second take of the same request returns nil")

       // 6. removeAll
       q.enqueue(QueueReq(id: "d", n: 4))
       q.enqueue(QueueReq(id: "e", n: 5))
       let all = q.removeAll()
       expect(all.map(\.id) == ["d", "e"] && q.isEmpty, "removeAll returns every request in order and empties the queue")

       print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
   }
   runApprovalQueueTests()
   ```

3. 打开 `scripts/fusion/run-standalone-tests.sh`。找到这一行：

   ```sh
   run ToolHost      "$T/ToolHostTests.swift"      "$A/ToolRegistry.swift" "$A/PluginKernel.swift" "$A/ToolPlugin.swift" "$A/ToolHost.swift"
   ```

   在它下面加一行：

   ```sh
   run ApprovalQueue "$T/ApprovalQueueTests.swift" "$A/ApprovalQueue.swift"
   ```

4. 跑测试：

   ```sh
   bash scripts/fusion/run-standalone-tests.sh
   ```

   你看到 `ApprovalQueue: ALL PASS (9 assertions)` 和 `ALL SUITES PASS`。

5. 按[验证基线并提交](01-verify-and-commit.md)里"把文件登记进 Xcode 工程"一节，登记 `ApprovalQueue.swift`。

6. 让成员检查脚本认识这个新文件。打开 `scripts/fusion/pbx-sources.py`，找到这一段：

   ```python
   "Agent/Tools/FusionPlugins.swift", "Agent/Tools/ToolHost.swift"]
   ```

   换成：

   ```python
   "Agent/Tools/FusionPlugins.swift", "Agent/Tools/ToolHost.swift", "Agent/Tools/ApprovalQueue.swift"]
   ```

7. 运行：

   ```sh
   python3 scripts/fusion/pbx-sources.py
   ```

   你看到 `OK   Agent/Tools/ApprovalQueue.swift`。看到 `MISSING` 就回到上一步，检查四处登记。

## 步骤 2：让权限管理器用队列

1. 打开 `src/ios/Agent/Offload/OffloadPermissionManager.swift`。

2. 找到这一行：

   ```swift
       @Published var pendingRequest: PermissionRequest?
   ```

   换成：

   ```swift
       /// 队首请求。界面只显示这一张卡。它被应答或超时后，下一个请求顶上来。
       @Published var pendingRequest: PermissionRequest?
       /// 所有等待中的请求。应答和超时都从这里取，取到的一方负责结束这个请求。
       private var requestQueue = ApprovalQueue<PermissionRequest>(id: \.id)
   ```

3. 找到这一段：

   ```swift
                   self.pendingRequest = request

                   // 30s timeout
                   Task { @MainActor in
                       try? await Task.sleep(nanoseconds: 30_000_000_000)
                       if self.pendingRequest?.id == request.id {
                           self.pendingRequest = nil
                           continuation.resume(returning: false)
                       }
                   }
   ```

   换成：

   ```swift
                   self.requestQueue.enqueue(request)
                   self.pendingRequest = self.requestQueue.front

                   // 30s timeout. It only ends this request.
                   Task { @MainActor in
                       try? await Task.sleep(nanoseconds: 30_000_000_000)
                       guard self.requestQueue.take(id: request.id) != nil else { return }
                       self.pendingRequest = self.requestQueue.front
                       continuation.resume(returning: false)
                   }
   ```

4. 找到这一段：

   ```swift
       func respond(to requestId: String, allowed: Bool) {
           guard let request = pendingRequest, request.id == requestId else { return }
           pendingRequest = nil
           request.continuation.resume(returning: allowed)
       }
   ```

   换成：

   ```swift
       func respond(to requestId: String, allowed: Bool) {
           guard let request = requestQueue.take(id: requestId) else { return }
           pendingRequest = requestQueue.front
           request.continuation.resume(returning: allowed)
       }
   ```

## 步骤 3：验证

1. 确认 `pendingRequest` 只在这个文件里被赋值，并且每次赋值的右边都是 `requestQueue.front`：

   ```sh
   rg -n 'pendingRequest = ' src/ios --glob '*.swift'
   ```

   你看到三行，都在 `Agent/Offload/OffloadPermissionManager.swift` 里，右边都是 `self.requestQueue.front` 或 `requestQueue.front`。

2. 检查语法：

   ```sh
   cd src/ios && /usr/local/swift/bin/swift-frontend -parse Agent/Offload/OffloadPermissionManager.swift && cd ../..
   ```

   没有输出就是通过。在 Mac 上把 `/usr/local/swift/bin/swift-frontend` 换成 `xcrun swift-frontend`。

3. 跑测试：

   ```sh
   bash scripts/fusion/run-standalone-tests.sh
   ```

   你看到 `ALL SUITES PASS`。

4. 按[验证基线并提交](01-verify-and-commit.md)的步骤 7 到 9 提交，分两次提交。第一次包含 `ApprovalQueue.swift`、它的测试和运行脚本，说明用 `kernel: ApprovalQueue, a queue of pending approval requests`。第二次包含 `OffloadPermissionManager.swift`，说明用 `fix(offload): queue pending permission requests instead of one slot`。

## 为什么这样做

- `take(id:)` 把请求从队列里拿走。应答和超时两条路径都调用它。同一个请求只有一方能拿走，所以每个请求的 continuation 只被结束一次。
- `pendingRequest` 每次取走请求之后都指向新的队首。界面读这个属性，不用改。
- 这是修一个缺陷，不是重构。同时到达的两个请求，第一个不再等到超时。
