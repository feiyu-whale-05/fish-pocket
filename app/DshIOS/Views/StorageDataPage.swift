import SwiftUI

/// 存储空间 → 对话数据: what the conversation itself takes, by file or by conversation. Only
/// conversations the user archived can be deleted (the plugin deletes any session it is given;
/// what goes in is decided by `SessionDeletion`), and deleting one takes its subagents and the
/// pictures only it used with it.
struct DataPage: View {
    @Environment(AppModel.self) private var app

    @State private var attachments: [StorageFootprint.StoredAttachment] = []
    @State private var conversations: [StoredConversation] = []
    @State private var loading = true

    /// What one conversation takes as the user sees it: a conversation with its subagents, a Bot's
    /// chat over all its sessions, or a group.
    struct StoredConversation: Identifiable {
        let id: String
        let title: String
        let size: Int64
        /// The conversation's own session (a subagent's size is counted here too); nil for a
        /// Bot's chat, a group, or rows the app does not list.
        let root: String?
    }

    private var attachmentsTotal: Int64 { attachments.reduce(0) { $0 + $1.size } }
    private var conversationsTotal: Int64 { conversations.reduce(0) { $0 + $1.size } }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    AttachmentSizesPage(items: attachments)
                } label: {
                    row("按文件大小排序",
                        detail: loading ? String(localized: "正在统计…") : String(localized: "\(attachments.count) 个文件"),
                        size: attachmentsTotal)
                }
                NavigationLink {
                    ConversationSizesPage(rows: conversations) { await load() }
                } label: {
                    row("按对话大小排序",
                        detail: loading ? String(localized: "正在统计…") : String(localized: "\(conversations.count) 个对话"),
                        size: conversationsTotal)
                }
            } footer: {
                Text("附件、会话记录和发出的动图是对话内容本身。已归档的会话可以在「按对话大小排序」里永久删除。")
            }
        }
        .navigationTitle("对话数据")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func row(_ title: LocalizedStringKey, detail: String, size: Int64) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Palette.ink)
                Text(detail).font(.caption).foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 8)
            Text(StorageFootprint.text(size))
                .foregroundStyle(Palette.secondary)
                .monospacedDigit()
        }
    }

    private func load() async {
        attachments = await StorageFootprint.StoredAttachment.scan()
        let sessions = await StorageFootprint.sessionSizes()
        var sizes: [String: (title: String, size: Int64, root: String?)] = [:]
        for session in sessions {
            let (key, title, root) = owner(of: session.id)
            sizes[key, default: (title, 0, root)].size += session.size
        }
        conversations = sizes.map { StoredConversation(id: $0.key, title: $0.value.title, size: $0.value.size, root: $0.value.root) }
            .sorted { $0.size > $1.size }
        loading = false
    }

    /// The row a session's size goes to. Sessions the app does not list (deleted, or kept by a
    /// plugin) share one row.
    private func owner(of session: String) -> (key: String, title: String, root: String?) {
        let place = app.place(of: session)
        if case .session(let id) = place, app.sessions[id] == nil {
            return ("other", String(localized: "其他对话"), nil)
        }
        if case .session(let id) = place { return ("\(place)", app.title(of: place), id) }
        return ("\(place)", app.title(of: place), nil)
    }
}

/// Every attachment on the phone, biggest first. A file shows the name it was sent under; a
/// picture has none, so it shows its type.
struct AttachmentSizesPage: View {
    let items: [StorageFootprint.StoredAttachment]

    var body: some View {
        List {
            if items.isEmpty {
                Section { Text("没有附件。").foregroundStyle(Palette.secondary) }
            } else {
                Section {
                    ForEach(items) { item in
                        HStack(spacing: 12) {
                            Image(systemName: item.kind.symbol)
                                .font(.callout)
                                .foregroundStyle(Palette.secondary)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Group {
                                    if let name = item.name { Text(verbatim: name) } else { Text(item.kind.title) }
                                }
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                Text(item.stored, format: .dateTime.year().month().day())
                                    .font(.caption2)
                                    .foregroundStyle(Palette.faint)
                            }
                            Spacer(minLength: 8)
                            Text(StorageFootprint.text(item.size))
                                .foregroundStyle(Palette.secondary)
                                .monospacedDigit()
                        }
                    }
                } footer: {
                    Text("图片在库里不保留文件名，只显示类型。同一个文件发过多次只存一份。")
                }
            }
        }
        .navigationTitle("按文件大小排序")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Every conversation's records, biggest first. Attachments are counted on the other page.
/// An archived conversation of the user's own can be deleted here for good: the same
/// `SessionDeletion` the conversation list uses, so the same rules and the same warning.
struct ConversationSizesPage: View {
    @Environment(AppModel.self) private var app
    @State private var rows: [DataPage.StoredConversation]
    @State private var pending: DataPage.StoredConversation?
    @State private var deleting = false
    private let reload: () async -> Void

    init(rows: [DataPage.StoredConversation], reload: @escaping () async -> Void) {
        _rows = State(initialValue: rows)
        self.reload = reload
    }

    var body: some View {
        List {
            if rows.isEmpty {
                Section { Text("没有对话。").foregroundStyle(Palette.secondary) }
            } else {
                Section {
                    ForEach(rows) { row in
                        HStack(spacing: 8) {
                            Text(row.title)
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(StorageFootprint.text(row.size))
                                .foregroundStyle(Palette.secondary)
                                .monospacedDigit()
                        }
                        .swipeActions(edge: .trailing) {
                            if canDelete(row) {
                                Button(role: .destructive) { pending = row } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                } footer: {
                    Text("只算对话记录，附件在「按文件大小排序」里。只有已归档的会话可以删除，删掉后只被它用过的图片也会一起清掉。")
                }
            }
        }
        .navigationTitle("按对话大小排序")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            pending.map { String(localized: "永久删除「\($0.title)」？") } ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            Button("永久删除", role: .destructive) {
                if let row = pending { Task { await delete(row) } }
            }
            Button("取消", role: .cancel) {}
        } message: {
            SessionDeletion.warning
        }
    }

    /// Only a conversation of the user's own that they archived: the plugin would delete any
    /// session, so what may go in is decided here.
    private func canDelete(_ row: DataPage.StoredConversation) -> Bool {
        guard let root = row.root else { return false }
        return app.isArchived(root)
    }

    private func delete(_ row: DataPage.StoredConversation) async {
        guard let root = row.root, !deleting else { return }
        deleting = true
        defer { deleting = false; pending = nil }
        Haptics.firm()
        let deletion = SessionDeletion(app: app)
        do {
            let own = try await deletion.ownArchived([root])
            let outcome = try await deletion.delete(own)
            if let failure = outcome.failed.values.first {
                app.showToast(failure, tone: .warning)
            } else if !outcome.running.isEmpty {
                app.showToast(String(localized: "\(outcome.running.count) 个会话还在运行，没有删除"), tone: .warning)
            } else if own.isEmpty {
                app.showToast(String(localized: "只有已归档的会话可以删除"), tone: .warning)
            } else if outcome.deleted.isEmpty {
                app.showToast(String(localized: "没有删除"), tone: .warning)
            } else {
                Haptics.success()
                app.showToast(String(localized: "已永久删除"), tone: .success)
                rows.removeAll { $0.id == row.id }
                await reload()
            }
        } catch {
            app.showToast(error.localizedDescription, tone: .warning)
        }
    }
}
