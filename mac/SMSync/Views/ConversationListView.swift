import SwiftUI

struct ConversationListView: View {
    @Binding var selectedThreadHash: String?
    @ObservedObject private var database = SMSDatabase.shared
    @ObservedObject private var contacts = ContactResolver.shared
    @Binding var searchText: String
    let pairedDeviceID: String?

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.periodic(from: .now, by: 60)) { timeline in
                List(selection: $selectedThreadHash) {
                    ForEach(filteredConversations) { conversation in
                        ConversationRow(conversation: conversation, now: timeline.date, pairedDeviceID: pairedDeviceID)
                            .tag(conversation.id)
                    }
                }
                .listStyle(.plain)
                .accessibilityLabel("Conversations")
                .overlay {
                    if !searchText.isEmpty && filteredConversations.isEmpty {
                        VStack(spacing: 10) {
                            Text("No conversations match").font(.headline)
                            Text("Try another name, number, or latest-message text.")
                                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("Clear Filter") { searchText = "" }
                        }.padding()
                    }
                }
            }
        }
    }

    private var filteredConversations: [Conversation] {
        let contacts = ContactResolver.shared
        if searchText.isEmpty {
            return database.conversations
        }
        return database.conversations.filter {
            let name = contacts.displayName(for: $0.contactName, deviceID: $0.deviceID)
            return name.localizedCaseInsensitiveContains(searchText)
                || $0.contactName.localizedCaseInsensitiveContains(searchText)
                || $0.preview.localizedCaseInsensitiveContains(searchText)
        }
    }
}
