import SwiftUI

/// 朗读和语音消息 → Breeze Blue: its API key (the keychain) and the voices this build offers.
/// The key is checked by synthesizing two characters, so a wrong one is found here rather than at
/// the first reply. Calls and recognition are not on this service; the rows say so where it matters.
struct BreezeVoiceSection: View {
    @State private var breeze = BreezeSpeech.shared
    @State private var reading = ReadAloud.shared
    @State private var draft = ""
    @State private var checking = false
    @State private var status: Status?

    private enum Status: Equatable {
        case passed
        case failed(String)
    }

    var body: some View {
        Section {
            if let key = breeze.key, !key.isEmpty {
                LabeledContent("API Key") {
                    Text(verbatim: Self.masked(key)).monospaced().foregroundStyle(.secondary)
                }
                Button("删除 Key", role: .destructive) {
                    breeze.removeKey()
                    status = nil
                }
            } else {
                HStack(spacing: 10) {
                    SecureField("粘贴或输入 API Key", text: $draft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { use(draft) }
                    // The system's paste button: one tap fills the key in and checks it, without a paste prompt.
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first else { return }
                        Task { @MainActor in use(text) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.capsule)
                    .inkTint()
                }
            }
        } header: {
            Text("Breeze Blue")
        } footer: {
            Text("在 Breeze Blue 的开发者控制台创建 API Key，朗读和语音消息都用它，费用由 Breeze Blue 按用量收取。Key 只保存在这台设备本地，只用来连接 Breeze Blue。")
        }
        .groupedRow()
        .task { await breeze.loadNames() }

        Section {
            ForEach(BreezeSpeech.Voice.allCases) { voice in
                Button {
                    Haptics.select()
                    breeze.chosen = voice
                } label: {
                    HStack {
                        Text(breeze.name(of: voice)).foregroundStyle(Palette.ink)
                        Spacer()
                        if breeze.chosen == voice {
                            Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("声音")
        } footer: {
            Text("Bot 和会话暂时不能单独选 Breeze Blue 的声音。")
        }
        .groupedRow()

        Section {
            Button { check() } label: {
                HStack(spacing: 8) {
                    if checking { ProgressView().tint(Palette.onInk) }
                    Text("测试连接")
                }
            }
            .buttonStyle(.capsule(height: 50))
            .disabled(checking || !breeze.configured)
        } footer: {
            statusFooter
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())

        Section {
            Button {
                Haptics.tap()
                if reading.speaking {
                    reading.stop()
                } else if let key = breeze.key, !key.isEmpty {
                    reading.enqueue(String(localized: "你好，我会用这个声音为你朗读。"), voice: .breezeblue(key: key, voice: breeze.chosen))
                }
            } label: {
                Text(reading.speaking ? LocalizedStringKey("停止") : LocalizedStringKey("试听"))
            }
            .buttonStyle(.capsule(height: 50))
            .disabled(!breeze.configured)
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    @ViewBuilder
    private var statusFooter: some View {
        switch status {
        case .passed:
            Label("连接成功，可以朗读了", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .frame(maxWidth: .infinity)
        case .failed(let message):
            Text(message).foregroundStyle(.red).frame(maxWidth: .infinity).multilineTextAlignment(.center)
        case nil:
            EmptyView()
        }
    }

    /// Save a pasted or typed key and check it.
    private func use(_ text: String) {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        dismissKeyboard()
        breeze.save(key)
        draft = ""
        check()
    }

    private func check() {
        guard let key = breeze.key, !key.isEmpty else { return }
        Haptics.tap()
        checking = true
        status = nil
        let voice = breeze.chosen
        Task {
            do {
                _ = try await BreezeSpeech.synthesize("你好", voice: voice.rawValue, key: key)
                status = .passed
                Haptics.success()
            } catch {
                status = .failed(error.localizedDescription)
                Haptics.error()
            }
            checking = false
        }
    }

    /// The first and last four characters.
    private static func masked(_ key: String) -> String {
        guard key.count > 10 else { return String(repeating: "•", count: key.count) }
        return key.prefix(4) + "••••" + key.suffix(4)
    }
}
