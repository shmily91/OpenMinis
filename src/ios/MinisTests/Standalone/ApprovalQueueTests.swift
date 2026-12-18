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
