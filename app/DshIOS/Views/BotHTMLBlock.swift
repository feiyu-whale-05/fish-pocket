import SwiftUI

/// The `html` part of a view card: markup a Bot wrote, for what the other parts cannot draw.
/// It runs shut in, the same way an ```html code block's preview does (`SandboxedHTML`).
struct BotHTMLBlock: View {
    let html: String
    let summary: String
    let height: Double?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SandboxedHTML(html: html, dark: scheme == .dark, tallest: height.map { CGFloat($0) } ?? 480)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityLabel(summary)
            if !summary.isEmpty { Text(summary).font(.caption2).foregroundStyle(Palette.faint) }
        }
    }
}
