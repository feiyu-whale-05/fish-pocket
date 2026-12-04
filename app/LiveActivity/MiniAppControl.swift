import AppIntents
import SwiftUI
import WidgetKit

/// A Mini App in Control Center, on the Lock Screen, or on the Action Button (iOS 18). Each
/// control remembers which app it opens, so a few of them open a few different apps.
@available(iOS 18.0, *)
struct MiniAppControl: ControlWidget {
    static let kind = "DshMiniAppControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: Self.kind,
            provider: MiniAppControlValueProvider()
        ) { value in
            ControlWidgetButton(action: OpenMiniAppIntent(app: value.app)) {
                Label {
                    Text(verbatim: value.app.name)
                } icon: {
                    Image(systemName: "square.on.circle")
                }
            }
        }
        .displayName("Mini App")
        .description("点一下打开选好的 Mini App；放几个就有几个。")
    }
}

/// Which app a control opens. Left unpicked, it opens the first one there is.
@available(iOS 18.0, *)
struct MiniAppControlConfiguration: ControlConfigurationIntent {
    static var title: LocalizedStringResource = "打开 Mini App"

    @Parameter(title: "Mini App")
    var app: MiniAppEntity?
}

@available(iOS 18.0, *)
struct MiniAppControlValueProvider: AppIntentControlValueProvider {
    struct Value {
        let app: MiniAppEntity
    }

    func previewValue(configuration: MiniAppControlConfiguration) -> Value {
        Value(app: Self.chosen(configuration))
    }

    func currentValue(configuration: MiniAppControlConfiguration) async throws -> Value {
        Value(app: Self.chosen(configuration))
    }

    /// The configured app, or the first the app wrote down, or a placeholder while there is none:
    /// the control still draws, and opening it says the app is gone.
    private static func chosen(_ configuration: MiniAppControlConfiguration) -> MiniAppEntity {
        if let app = configuration.app { return app }
        if let first = MiniAppCatalog.read().first { return MiniAppEntity(first) }
        let placeholder = MiniAppSummary(id: "", name: String(localized: "Mini Apps"), icon: "🧩", color: "#8E8E93", image: nil)
        return MiniAppEntity(placeholder)
    }
}
