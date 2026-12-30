import SwiftUI

struct ChatsSheetView: View {
    @EnvironmentObject private var store: ChatStore
    @EnvironmentObject private var engine: InferenceEngine
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var renameTarget: Conversation? = nil
    @State private var renameText = ""

    private var filtered: [Conversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let list = store.sortedConversations
        guard !query.isEmpty else { return list }
        return list.filter { convo in
            convo.title.lowercased().contains(query) ||
            convo.messages.contains { $0.content.lowercased().contains(query) }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if filtered.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "No Chats Yet" : "No Matches",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text(searchText.isEmpty ? "Your private on-device chats live here." : "Try a different search term.")
                    )
                } else {
                    List {
                        ForEach(filtered) { convo in
                            Button {
                                engine.resetSession()
                                store.selectConversation(convo.id)
                                dismiss()
                                Haptics.light()
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            if convo.isPinned {
                                                Image(systemName: "pin.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(LocallyTheme.accent)
                                            }
                                            Text(convo.title)
                                                .font(.system(size: 15, weight: .semibold))
                                                .foregroundStyle(LocallyTheme.textPrimary)
                                                .lineLimit(1)
                                        }
                                        Text("\(convo.messages.count) messages • \(convo.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.system(size: 12))
                                            .foregroundStyle(LocallyTheme.textMuted)
                                    }
                                    Spacer()
                                    if store.activeConversationID == convo.id {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(LocallyTheme.accent)
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    store.togglePin(convo.id)
                                    Haptics.light()
                                } label: {
                                    Label(convo.isPinned ? "Unpin" : "Pin", systemImage: convo.isPinned ? "pin.slash" : "pin")
                                }
                                .tint(LocallyTheme.accent)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    store.delete(convo.id)
                                    Haptics.medium()
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    store.togglePin(convo.id)
                                } label: {
                                    Label(convo.isPinned ? "Unpin" : "Pin", systemImage: "pin")
                                }
                                Button {
                                    renameTarget = convo
                                    renameText = convo.title
                                } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                ShareLink(item: store.exportMarkdown(convo)) {
                                    Label("Export Markdown", systemImage: "square.and.arrow.up")
                                }
                                Button(role: .destructive) {
                                    store.delete(convo.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(LocallyTheme.bg)
            .searchable(text: $searchText, prompt: "Search chats")
            .navigationTitle("Chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        engine.resetSession()
                        store.startNewChat(modelID: engine.loadedModelID)
                        dismiss()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
            .alert(
                "Rename Chat",
                isPresented: Binding(
                    get: { renameTarget != nil },
                    set: { if !$0 { renameTarget = nil } }
                ),
                presenting: renameTarget
            ) { convo in
                TextField("Title", text: $renameText)
                Button("Save") { store.rename(convo.id, title: renameText) }
                Button("Cancel", role: .cancel) {}
            }
        }
        .preferredColorScheme(.dark)
    }
}
