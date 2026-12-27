import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LetrasWidgetBundle: WidgetBundle {
    var body: some Widget {
        LyricsLiveActivity()
    }
}

struct LyricsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricsAttributes.self) { context in
            LyricsCard(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(.black)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        Text(context.state.current)
                            .font(.headline)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                        Text(context.state.next)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .multilineTextAlignment(.center)
                }
            } compactLeading: {
                Image(systemName: "music.mic")
            } compactTrailing: {
                Text(context.state.current)
                    .font(.caption2)
                    .lineLimit(1)
                    .frame(maxWidth: 70)
            } minimal: {
                Image(systemName: "music.mic")
            }
        }
        // Esta línea hace que CarPlay use el diseño pequeño.
        .supplementalActivityFamilies([.small])
    }
}

struct LyricsCard: View {
    @Environment(\.activityFamily) private var family
    let state: LyricsAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if family != .small {
                Text("\(state.title) · \(state.artist)")
                    .font(.caption)
                    .foregroundStyle(.gray)
                    .lineLimit(1)
            }
            Text(isStale ? "Letras en pausa" : state.current)
                .font(family == .small ? .headline : .title3.bold())
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            if !isStale && !state.next.isEmpty {
                Text(state.next)
                    .font(family == .small ? .caption : .subheadline)
                    .foregroundStyle(.gray)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(family == .small ? 8 : 16)
        .opacity(state.isPlaying ? 1 : 0.6)
    }
}
