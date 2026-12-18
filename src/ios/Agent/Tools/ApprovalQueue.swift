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
