import Foundation

/// `AIMark`: text copied out of the app carries 「内容由 AI 生成」 on a line of its own when AI wrote
/// it, a part picked from a reply as well as the whole reply; what the user wrote goes as it is.
@main
enum AIMarkTextTests {
    static func main() {
        let words = AIMark.words
        precondition(words == "内容由 AI 生成")

        // A whole reply: the words after it, its closing blank lines and spaces dropped.
        precondition(AIMark.after("好的。\n\n") == "好的。\n\n" + words)
        precondition(AIMark.after("第一段\n\n第二段  ") == "第一段\n\n第二段\n\n" + words)

        // Words picked from a reply in place, or in 「选择文本」: marked as the whole reply is.
        precondition(AIMark.copied("另写了 `notes.md`", byAI: true) == "另写了 `notes.md`\n\n" + words)
        precondition(AIMark.copied("一段中间的话\n", byAI: true) == "一段中间的话\n\n" + words)
        precondition(AIMark.copied("$x^2$", byAI: true) == AIMark.after("$x^2$"))
        // Across paragraphs: the paragraphs stay as they were.
        precondition(AIMark.copied("上一段末尾\n下一段开头", byAI: true) == "上一段末尾\n下一段开头\n\n" + words)

        // Picked from the user's own message: as it is, trailing spaces and all.
        precondition(AIMark.copied("帮我看看这段 ", byAI: false) == "帮我看看这段 ")
        precondition(AIMark.copied("第一行\n第二行\n", byAI: false) == "第一行\n第二行\n")

        // Nothing but blanks picked: nothing AI wrote goes out, so nothing is marked.
        precondition(AIMark.copied(" \n", byAI: true) == " \n")
        precondition(AIMark.copied("", byAI: true) == "")

        print("whole reply, part of a reply, across paragraphs, the user's own words, blanks passed")
    }
}
