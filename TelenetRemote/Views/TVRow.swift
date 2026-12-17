import SwiftUI

/// Rij met bediening van de TV zelf (alle merken): aan/uit, volume en dempen.
struct TVRow: View {
    @EnvironmentObject var tv: TVController

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Button { tv.togglePower() } label: {
                    Label("TV", systemImage: "power")
                        .font(.headline)
                        .padding(.horizontal, 18)
                        .frame(height: 50)
                        .foregroundStyle(.white)
                        .background(powerTint, in: Capsule())
                }
                .accessibilityLabel("TV aan of uit")

                Spacer()

                circle("speaker.slash.fill", "Dempen") { tv.toggleMute() }
                circle("speaker.minus.fill", "Volume lager") { tv.volumeDown() }
                circle("speaker.plus.fill", "Volume hoger") { tv.volumeUp() }
            }
            .buttonStyle(PressableStyle())

            if let error = tv.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
        .task { await tv.refreshStatus() }
    }

    private var powerTint: Color {
        switch tv.isOn {
        case .some(true): return .green.opacity(0.75)
        case .some(false): return .red.opacity(0.85)
        default: return Color(.tertiarySystemBackground)
        }
    }

    private func circle(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 50, height: 50)
                .foregroundStyle(.primary)
                .background(Color(.tertiarySystemBackground), in: Circle())
        }
        .accessibilityLabel(label)
    }
}
