import SwiftUI

/// "Listen to the story" — the full-width control on the place screen.
///
/// Only ever shown for places that have a narration; the caller checks that
/// with `NarrationService.placesWithNarration(among:)` before putting it on
/// screen, so there is no "not available" state to design for here.
struct NarrationBar: View {
    let placeID: Int
    let placeName: String
    /// Which screen this sits on, for analytics.
    let surface: String

    @ObservedObject private var player = NarrationPlayer.shared

    var body: some View {
        let phase = player.displayPhase(for: placeID)

        VStack(alignment: .leading, spacing: 6) {
            Button {
                player.toggle(placeID: placeID, title: placeName, surface: surface)
            } label: {
                HStack(spacing: 12) {
                    NarrationGlyph(phase: phase)
                        .frame(width: 36, height: 36)
                        .background(Color.accentColor, in: Circle())
                        .foregroundColor(.white)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(for: phase))
                            .font(.subheadline.bold())
                            .foregroundColor(.primary)
                        Text(subtitle(for: phase))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title(for: phase))

            if let narration = player.loadedNarration(for: placeID) {
                credit(narration)
            }
        }
    }

    private func title(for phase: NarrationPlayer.Phase) -> String {
        switch phase {
        case .idle:    return "Listen to the story"
        case .loading: return "Preparing the story…"
        case .playing: return "Pause"
        case .paused:  return "Continue listening"
        case .failed:  return "Couldn't load the story"
        }
    }

    private func subtitle(for phase: NarrationPlayer.Phase) -> String {
        switch phase {
        case .idle:    return "Audio guide · AI voice"
        // The first listener of a place waits while it is recorded. Saying so
        // beats a spinner that looks stuck.
        case .loading: return "This can take a few seconds"
        case .playing: return "Playing — you can lock the phone"
        case .paused:  return "Paused"
        case .failed:  return "Tap to try again"
        }
    }

    /// Who wrote the words and who is speaking them. The Wikipedia credit is a
    /// licence condition, not a courtesy: CC BY-SA covers a recording of the
    /// text as much as the text. Saying the voice is synthetic is honesty the
    /// listener is owed.
    @ViewBuilder
    private func credit(_ narration: Narration) -> some View {
        HStack(spacing: 4) {
            if narration.isEditorial {
                Text("Written by Tropka")
            } else if let attribution = narration.attribution {
                if let url = narration.sourceURL {
                    Link(destination: url) {
                        HStack(spacing: 3) {
                            Text("Text: \(attribution)")
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 8, weight: .semibold))
                        }
                    }
                } else {
                    Text("Text: \(attribution)")
                        .lineLimit(1)
                }
            }
            Text("· AI voice")
        }
        .font(.caption2)
        .foregroundColor(.secondary)
        .padding(.horizontal, 4)
    }
}

/// The compact version for tight spots such as a stop card on the route map.
struct NarrationIconButton: View {
    let placeID: Int
    let placeName: String
    let surface: String

    @ObservedObject private var player = NarrationPlayer.shared

    var body: some View {
        let phase = player.displayPhase(for: placeID)

        Button {
            player.toggle(placeID: placeID, title: placeName, surface: surface)
        } label: {
            NarrationGlyph(phase: phase)
                .frame(width: 40, height: 40)
                .background(
                    phase == .idle ? Color.accentColor.opacity(0.12) : Color.accentColor,
                    in: Circle()
                )
                .foregroundColor(phase == .idle ? .accentColor : .white)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(phase == .playing ? "Pause the story" : "Listen to the story of \(placeName)")
    }
}

/// The icon both buttons share, so a given phase looks the same everywhere.
private struct NarrationGlyph: View {
    let phase: NarrationPlayer.Phase

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().tint(.white)
            case .playing:
                Image(systemName: "pause.fill")
            case .paused:
                Image(systemName: "play.fill")
            case .failed:
                Image(systemName: "arrow.clockwise")
            case .idle:
                Image(systemName: "headphones")
            }
        }
        .font(.system(size: 15, weight: .semibold))
    }
}
