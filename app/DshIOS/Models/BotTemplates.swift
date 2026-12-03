import Foundation

/// What 新建 Bot can start from: a few ready-made team members, filled in before the person
/// types anything. The name, role and instructions are what the Bot will show and work by, so
/// they are user-facing copy and live in the string catalog with everything else; the shape and
/// colour are the built-in look, and the model stays the team's default.
struct BotTemplate: Identifiable, Equatable {
    let id: String
    /// An SF Symbol for the card.
    let symbol: String
    let shape: String
    let color: String
    /// Keys in the string catalog; the values become the Bot's name, role and instructions.
    let nameKey: String
    let roleKey: String
    let instructionsKey: String

    var name: String { translated(nameKey) }
    var role: String { translated(roleKey) }
    var instructions: String { translated(instructionsKey) }

    /// A key resolved at runtime: the catalog is looked up by the key itself.
    private func translated(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    }

    static let all: [BotTemplate] = [
        BotTemplate(id: "researcher", symbol: "magnifyingglass", shape: "star", color: "blue",
                    nameKey: "研究员",
                    roleKey: "查资料、给出处、写摘要",
                    instructionsKey: "先找来源再下结论；每条结论带上链接；不确定就说不确定。"),
        BotTemplate(id: "writer", symbol: "pencil", shape: "bunny", color: "orange",
                    nameKey: "写手",
                    roleKey: "周报、文案、润色",
                    instructionsKey: "先把素材整理成要点再动笔；保留我的语气；不要用套话。"),
        BotTemplate(id: "coder", symbol: "chevron.left.forwardslash.chevron.right", shape: "octopus", color: "violet",
                    nameKey: "程序员",
                    roleKey: "读代码、改文件、跑命令",
                    instructionsKey: "先读相关文件再改；改完跑一遍测试；改动控制在最小范围。"),
        BotTemplate(id: "assistant", symbol: "calendar", shape: "kitty", color: "green",
                    nameKey: "助理",
                    roleKey: "看日历、加提醒、安排会议",
                    instructionsKey: "时间以本机日历为准；安排前先看有没有冲突；改期要告诉我。"),
        BotTemplate(id: "briefing", symbol: "newspaper", shape: "spark", color: "red",
                    nameKey: "简报",
                    roleKey: "每天整理一份行业早报",
                    instructionsKey: "只报过去 24 小时；按重要性排序，最多 8 条；每条一句话加链接。"),
    ]
}
