import SwiftUI
import UIKit

/// A turn that ran out of balance. It is said here in the conversation, never as a popup: someone
/// on their own key did not come to buy anything. Where Fish Pocket credits can be bought (the App
/// Store build, `FishPocketAccount.offeredOnQuota`), the card offers them; a route with a top-up
/// page of its own (the DeepSeek account) links that. With neither, it stays the line it was.
struct QuotaNotice: View {
    let id: String
    let text: String
    let model: SessionModel
    @Environment(AppModel.self) private var app
    /// The route the turn ran on, kept from first sight: switching to Fish Pocket here must not
    /// turn this card into Fish Pocket's own before the message goes out again.
    @State private var route: String?
    @State private var switching = false

    /// A later turn has moved on: this one is only a record, and only the last can be sent again.
    private var isLast: Bool { model.items.last?.id == id && !model.running }

    private var resendText: String? {
        guard isLast else { return nil }
        for item in model.items.reversed() {
            if case .user(_, let text, _, _) = item, !text.isEmpty { return text }
        }
        return nil
    }

    private var current: String? { model.modelCatalog?.selection(model)?.provider }
    private var offer: Bool { app.fishPocket.offeredOnQuota }

    var body: some View {
        content
            .task(id: current) { if route == nil { route = current } }
    }

    @ViewBuilder
    private var content: some View {
        let route = route ?? current
        if !isLast {
            line
        } else if route == FishPocketAPI.provider {
            if offer {
                ConversationCard("Fish Pocket 额度已用完", "购买额度后，把刚才的消息重新发送一次。", icon: "creditcard") {
                    Button("购买积分") { Haptics.tap(); app.fishPocket.quotaPrompt = true }
                        .buttonStyle(.capsule(.primary, height: 36))
                    resendButton
                }
            } else {
                line
            }
        } else if route == "deepseek-account", app.account.topUpURL != nil || offer {
            ConversationCard("DeepSeek 账号余额不足", offer
                ? "到 DeepSeek 充值后重新发送，或者改用 Fish Pocket 额度继续。"
                : "到 DeepSeek 充值后，把刚才的消息重新发送一次。", icon: "creditcard") {
                if let url = app.account.topUpURL {
                    Button("去 DeepSeek 充值") {
                        InAppSafari.open(url) { Task { await app.account.refreshDetails() } }
                    }
                    .buttonStyle(.capsule(.primary, height: 36))
                }
                resendButton
            } below: {
                if offer { fishPocketButton(primary: false) }
            }
        } else if route != "deepseek-account", offer {
            ConversationCard("API 余额不足", "服务商提示额度已用完。到服务商那里充值后重新发送，或者改用 Fish Pocket 额度继续。", icon: "creditcard") {
                fishPocketButton(primary: true)
                resendButton
            }
        } else {
            line
        }
    }

    private var line: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(Palette.removed)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    @ViewBuilder
    private var resendButton: some View {
        if let resendText {
            Button("重新发送") {
                Haptics.tap()
                Task { await model.send(text: resendText) }
            }
            .buttonStyle(.capsule(.outline, height: 36))
        }
    }

    /// With credits in hand it moves this conversation to Fish Pocket and sends again; before that it
    /// opens Fish Pocket, to sign in or to buy, and leaves the model as it is.
    @ViewBuilder
    private func fishPocketButton(primary: Bool) -> some View {
        let style: CapsuleButtonStyle = .capsule(primary ? .primary : .outline, height: 36)
        if app.fishPocket.signedIn, (app.fishPocket.balance ?? 0) > 0, resendText != nil {
            Button("改用 Fish Pocket 发送") { Task { await switchAndResend() } }
                .buttonStyle(style)
                .disabled(switching)
        } else {
            Button("用 Fish Pocket 继续") {
                Haptics.tap()
                if app.fishPocket.signedIn { app.fishPocket.quotaPrompt = true } else { app.requestCredentials(.fishPocket) }
            }
            .buttonStyle(style)
        }
    }

    private func switchAndResend() async {
        guard let text = resendText, let catalog = model.modelCatalog else { return }
        Haptics.tap()
        switching = true
        defer { switching = false }
        func offered() -> ModelChoice? { catalog.catalog.first { $0.id == FishPocketAPI.provider }?.models.first }
        // Signing in just now offers its models only once the catalog is read again.
        if offered() == nil { await catalog.loadCatalog(app: app, force: true) }
        guard let choice = offered() else {
            model.toast(String(localized: "没能切换到 Fish Pocket，请稍后再试。"))
            return
        }
        do {
            try await model.applyModel(provider: choice.provider, model: choice.model, effort: nil)
        } catch {
            model.toast(String(localized: "没能切换到 Fish Pocket，请稍后再试。"))
            return
        }
        await model.send(text: text)
    }
}

/// A turn on Fish Pocket credits the service held back until the account has a phone number bound:
/// the binding page, then the message again. Once a later turn has moved on, a line.
struct PhoneRequiredNotice: View {
    let id: String
    let model: SessionModel
    @Environment(AppModel.self) private var app

    private var isLast: Bool { model.items.last?.id == id && !model.running }

    private var resendText: String? {
        guard isLast else { return nil }
        for item in model.items.reversed() {
            if case .user(_, let text, _, _) = item, !text.isEmpty { return text }
        }
        return nil
    }

    /// Bound since the turn was held back: only the message is left to send again.
    private var bound: Bool {
        let account = app.fishPocket
        return account.signedIn && !account.phoneRequired && account.user?.phoneMasked != nil
    }

    var body: some View {
        if isLast, bound {
            ConversationCard("已绑定手机号", "把刚才的消息重新发送一次。", icon: "iphone") { resendButton(.primary) }
        } else if isLast, app.fishPocket.signedIn {
            ConversationCard("需要绑定手机号", "绑定中国大陆手机号后，才能用 Fish Pocket 积分对话。绑好后把刚才的消息重新发送一次。", icon: "iphone") {
                Button("绑定手机号") { Haptics.tap(); app.fishPocket.phonePrompt = true }
                    .buttonStyle(.capsule(.primary, height: 36))
                resendButton(.outline)
            }
        } else {
            Label("绑定手机号后才能用 Fish Pocket 积分对话", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Palette.removed)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    @ViewBuilder
    private func resendButton(_ kind: CapsuleButtonStyle.Kind) -> some View {
        if let resendText {
            Button("重新发送") {
                Haptics.tap()
                Task { await model.send(text: resendText) }
            }
            .buttonStyle(.capsule(kind, height: 36))
        }
    }
}

/// A turn on the user's own key or address that the mainland edition held back: generative AI there
/// needs real-name verification, which is a Fish Pocket account with a phone number
/// (engine/plugins/fish-pocket/own-keys.mjs). The card signs in or binds, then sends the message
/// again; or moves the conversation to DeepSeek's own sign-in, which DeepSeek answers for. The keys
/// the user set up stay as they are. Once a later turn has moved on, a line.
struct RealNameNotice: View {
    let id: String
    let model: SessionModel
    @Environment(AppModel.self) private var app
    @State private var switching = false

    private var isLast: Bool { model.items.last?.id == id && !model.running }

    private var resendText: String? {
        guard isLast else { return nil }
        for item in model.items.reversed() {
            if case .user(_, let text, _, _) = item, !text.isEmpty { return text }
        }
        return nil
    }

    /// Signed in with a number since the turn was held back: only the message is left to send again.
    private var verified: Bool {
        let account = app.fishPocket
        return account.signedIn && !account.phoneRequired && account.user?.phoneMasked != nil
    }

    var body: some View {
        if isLast, verified {
            ConversationCard("已完成实名", "把刚才的消息重新发送一次。", icon: "person.text.rectangle") { resendButton }
        } else if isLast {
            ConversationCard("需要实名", "根据国家规定，使用生成式人工智能服务需要实名。登录 Fish Pocket 账号并绑定手机号后，就能继续使用自己配置的模型服务。也可以改用 DeepSeek 官方账号登录，那条线路由 DeepSeek 提供并负责。", icon: "person.text.rectangle") {
                if app.fishPocket.signedIn {
                    Button("绑定手机号") { Haptics.tap(); app.fishPocket.phonePrompt = true }
                        .buttonStyle(.capsule(.primary, height: 36))
                } else {
                    Button("登录 Fish Pocket") { Haptics.tap(); app.requestCredentials(.fishPocket) }
                        .buttonStyle(.capsule(.primary, height: 36))
                }
            } below: {
                // A row of its own: beside the first button it is cut short on a phone.
                Button("改用 DeepSeek 官方账号") { Task { await useDeepSeekAccount() } }
                    .buttonStyle(.capsule(.outline, height: 36))
                    .disabled(switching)
            }
        } else {
            Label("根据国家规定，使用生成式人工智能服务需要实名", systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Palette.removed)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    @ViewBuilder
    private var resendButton: some View {
        if let resendText {
            Button("重新发送") {
                Haptics.tap()
                Task { await model.send(text: resendText) }
            }
            .buttonStyle(.capsule(.primary, height: 36))
        }
    }

    /// Signs in to DeepSeek first when needed; once signed in, moves this conversation to the
    /// account's model and sends the message again.
    private func useDeepSeekAccount() async {
        Haptics.tap()
        guard app.account.signedIn else {
            app.requestCredentials(.signIn)
            return
        }
        guard let catalog = model.modelCatalog else { return }
        switching = true
        defer { switching = false }
        func offered() -> ModelChoice? { catalog.catalog.first { $0.id == "deepseek-account" }?.models.first }
        if offered() == nil { await catalog.loadCatalog(app: app, force: true) }
        guard let choice = offered() else {
            model.toast(String(localized: "没能切换到 DeepSeek 官方账号，请稍后再试。"))
            return
        }
        do {
            try await model.applyModel(provider: choice.provider, model: choice.model, effort: nil)
        } catch {
            model.toast(String(localized: "没能切换到 DeepSeek 官方账号，请稍后再试。"))
            return
        }
        if let resendText { await model.send(text: resendText) }
    }
}

/// Speech on the user's own Volcengine key that the mainland edition held back
/// (`VolcSpeech.synthesisAllowed`): a call, reading aloud, a voice message, trying a voice. The
/// same explanation as a conversation's card (`RealNameNotice`), over whatever is on top, with
/// signing in, or binding a number when signed in. Nothing is sent again by itself: the user tries
/// once more when they are verified. DeepSeek's own sign-in is not offered here: it has no voice
/// for these.
@MainActor
func presentRealNameAlert(signedIn: Bool, signIn: @escaping () -> Void, bind: @escaping () -> Void) {
    let alert = UIAlertController(
        title: String(localized: "需要实名"),
        message: CallError.realNameRequired.localizedDescription,
        preferredStyle: .alert
    )
    if signedIn {
        alert.addAction(UIAlertAction(title: String(localized: "绑定手机号"), style: .default) { _ in bind() })
    } else {
        alert.addAction(UIAlertAction(title: String(localized: "登录 Fish Pocket"), style: .default) { _ in signIn() })
    }
    alert.addAction(UIAlertAction(title: String(localized: "取消"), style: .cancel))
    presentOnTop(alert)
}
