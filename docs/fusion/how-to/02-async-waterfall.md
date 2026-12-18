# 给内核事件加异步支持

内核的 waterfall 事件现在是同步的。监听者不能等待。要等待的事情用不了，例如等待用户审批。本手册给 `PluginContext` 加一个异步版的 waterfall。

你只改两个文件：`src/ios/Agent/Tools/PluginKernel.swift` 和它的测试。改完后，同步版的 `waterfall` 和 `onWaterfall` 不受影响。

## 步骤 1：先写失败的测试

1. 打开 `src/ios/MinisTests/Standalone/PluginKernelTests.swift`。

2. 找到这一行：

   ```swift
   func runKernelTests() throws {
   ```

   换成：

   ```swift
   func runKernelTests() async throws {
   ```

3. 找到文件最后一行：

   ```swift
   try runKernelTests()
   ```

   换成：

   ```swift
   try await runKernelTests()
   ```

4. 找到这一行：

   ```swift
       print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
   ```

   在它上面加下面的代码：

   ```swift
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
   ```

5. 跑测试：

   ```sh
   bash scripts/fusion/run-standalone-tests.sh
   ```

   你看到 `PluginKernel: COMPILE FAILED`，错误里有 `has no member 'onAsyncWaterfall'`。这是预期结果。其他三个套件是 `ALL PASS`。

## 步骤 2：实现

1. 打开 `src/ios/Agent/Tools/PluginKernel.swift`。

2. 找到这一行：

   ```swift
       private var waterfallListeners: [String: [(id: Int, fn: (Any, @escaping (Any) -> Any?) -> Any?)]] = [:]
   ```

   在它下面加一行：

   ```swift
       private var asyncWaterfallListeners: [String: [(id: Int, fn: (Any, @escaping (Any) async -> Any?) async -> Any?)]] = [:]
   ```

3. 找到这一行：

   ```swift
       // MARK: lifecycle
   ```

   在它上面加下面的代码：

   ```swift
       /// waterfall 的异步版。监听者可以 await，例如等待用户审批。
       /// 语义与同步版相同：调 next 委派并返回它的结果，不调 next 就短路。
       func waterfallAsync(_ event: String, _ payload: Any) async -> Any? {
           let chain = asyncWaterfallListeners[event] ?? []
           func run(_ index: Int, _ value: Any) async -> Any? {
               guard index < chain.count else { return value }
               return await chain[index].fn(value) { next in await run(index + 1, next) }
           }
           return await run(0, payload)
       }

       /// 注册异步 waterfall 监听者，返回可移除它的 disposer。
       @discardableResult
       func onAsyncWaterfall(
           _ event: String,
           _ listener: @escaping (Any, @escaping (Any) async -> Any?) async -> Any?
       ) -> PluginDisposer {
           nextToken += 1
           let id = nextToken
           asyncWaterfallListeners[event, default: []].append((id: id, fn: listener))
           let disposer: PluginDisposer = { [weak self] in
               self?.asyncWaterfallListeners[event]?.removeAll { $0.id == id }
           }
           effects.append(disposer)
           return disposer
       }

   ```

4. 找到 `func disposeAll()` 这个函数。在它的函数体里找到这一行：

   ```swift
           waterfallListeners.removeAll()
   ```

   在它下面加一行：

   ```swift
           asyncWaterfallListeners.removeAll()
   ```

## 步骤 3：验证

1. 跑测试：

   ```sh
   bash scripts/fusion/run-standalone-tests.sh
   ```

   你看到 `PluginKernel: ALL PASS (52 assertions)` 和 `ALL SUITES PASS`。

2. 按[验证基线并提交](01-verify-and-commit.md)的步骤 7 到 9 提交。提交说明用：`kernel: async waterfall (onAsyncWaterfall / waterfallAsync)`。

## 注意

- 不要改同步版的 `waterfall` 和 `onWaterfall`。
- 异步监听者的列表和同步监听者的列表是两个。同名事件互不可见。这是有意的：已有的同步调用方不受影响。
- 回调里不要捕获会变的局部变量去做并发访问。`PluginContext` 不是线程安全的，调用方要把它限定在一个 actor 上。
