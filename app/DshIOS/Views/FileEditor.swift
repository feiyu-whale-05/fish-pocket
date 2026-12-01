import SwiftUI

/// A text file of the workspace opened to be edited, saved straight back to where the engine
/// reads it. The engine's file API is read-only (`workspaceFiles/*` has no write), so the app
/// writes the file itself, the way 配置文件 is saved, and asks `workspaceFiles/stat` for the
/// version before writing: an agent or another window may have written the same file since it
/// was opened, and that save would otherwise replace it without a word.
struct FileEditorSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let sessionId: String
    /// The engine path, as the file was opened.
    let path: String
    /// The file on this phone (`EnginePaths.real` of the path).
    let url: URL
    /// The version the preview read it at; nil when it could not tell, and then nothing to compare.
    let version: String?
    /// The preview behind the sheet: it reads the file again after a save.
    let onSaved: () -> Void

    @State private var text = ""
    @State private var original: String?
    @State private var unreadable = false
    @State private var saving = false
    @State private var confirmingOverwrite = false
    @State private var confirmingDiscard = false
    @FocusState private var focused: Bool

    private var name: String { URL(fileURLWithPath: path).lastPathComponent }
    private var dirty: Bool { original != nil && text != original }

    var body: some View {
        NavigationStack {
            Group {
                if unreadable {
                    ContentUnavailableView("不能在这里编辑", systemImage: "doc.questionmark", description: Text("这个文件不是文本。"))
                } else {
                    TextEditor(text: $text)
                        .font(.footnote.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .focused($focused)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 12)
                }
            }
            .background(Palette.background)
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if dirty { confirmingDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .fontWeight(.semibold)
                        .disabled(!dirty || saving || unreadable)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text("保存后立即写回工作区，智能体下一轮读到的就是新内容。")
                    .font(.caption)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Palette.background)
            }
        }
        .interactiveDismissDisabled(dirty)
        .task { load() }
        .alert("放弃修改？", isPresented: $confirmingDiscard) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃", role: .destructive) { dismiss() }
        }
        .alert("文件已被改动", isPresented: $confirmingOverwrite) {
            Button("取消", role: .cancel) {}
            Button("覆盖", role: .destructive) { Task { await save(overwrite: true) } }
        } message: {
            Text("打开之后又有人改过这个文件；保存会用你的内容覆盖它。")
        }
    }

    private func load() {
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else {
            unreadable = true
            return
        }
        text = contents
        original = contents
        focused = true
    }

    /// `overwrite` skips the version check: the user has seen the warning and chosen to save.
    private func save(overwrite: Bool = false) async {
        guard original != nil, !saving else { return }
        saving = true
        defer { saving = false }
        if !overwrite, await changedSinceOpening() {
            confirmingOverwrite = true
            return
        }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            Haptics.success()
            app.showToast(String(localized: "已保存"))
            onSaved()
            dismiss()
        } catch {
            Haptics.error()
            app.showToast(String(localized: "保存失败：") + error.localizedDescription, tone: .warning)
        }
    }

    /// Whether the file as it stands is not the one that was opened. A version that cannot be
    /// read now (the file was moved away) counts as unchanged: saving puts the file back.
    private func changedSinceOpening() async -> Bool {
        guard let version else { return false }
        guard let value = try? await app.client.call("workspaceFiles/stat", [
            "workspaceFileScopeId": .string(sessionId),
            "path": .string(path),
        ]) else { return false }
        return value["version"].string != version
    }
}
