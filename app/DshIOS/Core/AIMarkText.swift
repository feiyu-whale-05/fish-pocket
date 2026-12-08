import Foundation

/// The words that say content was written by AI, in what leaves the app: the same as under a
/// conversation's title (`AIContentLabel`). Text and Markdown carry them on a line of their own,
/// pictures in a corner (`AIPictureMark`) and in their metadata (`png`), a ZIP as a small file of its own.
/// The text's part is plain Foundation, so `scripts/test-swift-units.sh` checks it on the Mac.
enum AIMark {
    static var words: String { String(localized: "内容由 AI 生成") }

    /// A reply going out as text or a Markdown file: the words on their own line after it.
    static func after(_ text: String) -> String {
        var text = text
        while text.last?.isNewline == true || text.last == " " { text.removeLast() }
        return text + "\n\n" + words
    }

    /// What a copy of text picked from a message puts on the pasteboard (in place, or in
    /// 「选择文本」): a part of a reply carries the words as a copy of the whole reply does; what the
    /// user wrote goes as it is, and so do blanks, nothing of the reply in them.
    static func copied(_ text: String, byAI: Bool) -> String {
        guard byAI, !text.allSatisfy(\.isWhitespace) else { return text }
        return after(text)
    }
}
