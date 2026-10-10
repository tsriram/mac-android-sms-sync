import SwiftUI

struct ThreadDetailsPanel: View {
    let name: String
    let phone: String
    let messageCount: Int
    let lastMessageDate: Date

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    AvatarView(name: name, size: 72)
                        .padding(.top, 24)

                    Text(name)
                        .font(.title2)
                        .multilineTextAlignment(.center)

                    if !phone.isEmpty {
                        Text(phone)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.bottom, 24)

                Divider()

                VStack(alignment: .leading, spacing: 16) {
                    Label {
                        Text("\(messageCount) messages")
                    } icon: {
                        Image(systemName: "text.bubble")
                            .foregroundStyle(.secondary)
                    }

                    Label {
                        Text("Last activity \(lastMessageDate.formatted(date: .abbreviated, time: .shortened))")
                    } icon: {
                        Image(systemName: "clock")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.body)
                .padding(.horizontal, 20)
                .padding(.top, 20)

                Text("Read-only SMS. Reply from your phone’s messaging app.")
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 24)
                    .padding(.bottom, 12)
            }
        }
        .background(.background)
    }
}
