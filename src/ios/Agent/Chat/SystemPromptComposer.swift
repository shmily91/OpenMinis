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
