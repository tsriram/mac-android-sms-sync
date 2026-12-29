import SwiftUI

struct SetupWelcomePanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(spacing: 10) {
                BrandMark(size: 34)
                Text("SMSync").font(.title2.bold())
            }
            Spacer(minLength: 20)
            ZStack {
                RoundedRectangle(cornerRadius: 26)
                    .fill(.white.opacity(0.08))
                    .frame(width: 190, height: 160)
                    .rotationEffect(.degrees(-8))
                VStack(spacing: 18) {
                    HStack(spacing: 20) {
                        Image(systemName: "iphone").font(.system(size: 36, weight: .light))
                        Image(systemName: "arrow.right").font(.title3)
                        Image(systemName: "laptopcomputer").font(.system(size: 38, weight: .light))
                    }
                    Label("Connected locally", systemImage: "checkmark.shield")
                        .font(.callout)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .accessibilityHidden(true)
            Text("Your messages.\nWithin reach.")
                .font(.largeTitle.bold()).tracking(-0.7)
                .fixedSize(horizontal: false, vertical: true)
            Text("Your Android messages and verification codes, right where you work.")
                .font(.title3).lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 20)
            Label("Direct from your phone", systemImage: "wifi")
                .font(.callout)
        }
        .padding(30)
        .frame(width: 280)
        .foregroundStyle(.white)
        .background(ReaderTheme.outgoing)
    }
}
