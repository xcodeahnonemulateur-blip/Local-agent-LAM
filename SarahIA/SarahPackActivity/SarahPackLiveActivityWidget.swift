import ActivityKit
import SwiftUI
import WidgetKit

@main
struct SarahPackLiveActivityWidget: Widget {
    private let detailsURL = URL(string: "localagentllm://engine")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SarahPackActivityAttributes.self) { context in
            LockScreenPackCard(state: context.state)
                .accessibilityElement(children: .combine)
                .activityBackgroundTint(Color(red: 0.13, green: 0.17, blue: 0.25))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(detailsURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PackMark(percent: context.state.percent, side: 42)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    PackProgress(state: context.state)
                        .padding(.top, 4)
                }
            } compactLeading: {
                PackMark(percent: context.state.percent, side: 20)
            } compactTrailing: {
                Text("\(max(0, min(100, context.state.percent))) %")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            } minimal: {
                PackMark(percent: context.state.percent, side: 18)
            }
            .widgetURL(detailsURL)
        }
    }
}

/// A system Live Activity, separate from iOS's own allow/deny prompt.
private struct LockScreenPackCard: View {
    let state: SarahPackActivityAttributes.ContentState
    private var percent: Int { max(0, min(100, state.percent)) }
    private let blush = Color(red: 0.94, green: 0.73, blue: 0.86)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PackMark(percent: percent, side: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Local Agent").font(.headline)
                    Text("Sarah Engine").font(.caption).foregroundStyle(Color.white.opacity(0.78))
                }
                Spacer(minLength: 8)
                if percent == 100 {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(blush).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 11)
            .background(LinearGradient(colors: [Color(red: 0.12, green: 0.26, blue: 0.42), .clear],
                                       startPoint: .top, endPoint: .bottom))
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(state.phase).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(percent) %").monospacedDigit().fontWeight(.semibold)
                }.font(.subheadline)
                ProgressView(value: Double(percent), total: 100)
                    .tint(blush)
                    .accessibilityLabel("Progression du pack Sarah Engine")
                    .accessibilityValue("\(percent) pour cent")
            }
            .padding(.horizontal, 15).padding(.vertical, 10)
            .background(Color(red: 0.27, green: 0.28, blue: 0.34))
        }
        .foregroundStyle(.white)
    }
}

private struct PackProgress: View {
    let state: SarahPackActivityAttributes.ContentState
    private var percent: Int { max(0, min(100, state.percent)) }
    private var accent: Color { Color(red: 0.91, green: 0.65, blue: 0.86) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Local Agent").font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                Text("\(percent) %").monospacedDigit().font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            Text(state.phase)
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.82))
                .lineLimit(1)
            ProgressView(value: Double(percent), total: 100)
                .tint(accent)
                .accessibilityLabel("Progression du pack Sarah Engine")
                .accessibilityValue("\(percent) pour cent")
        }
    }
}

private struct PackMark: View {
    let percent: Int
    let side: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var blur: CGFloat {
        (1 - CGFloat(max(0, min(100, percent))) / 100) * side * 0.155
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: side * 0.23)
                .fill(Color(red: 0.26, green: 0.20, blue: 0.45))
            if let image = SarahPackMark.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: blur)
            } else {
                Image(systemName: "sparkles")
                    .font(.system(size: side * 0.46))
                    .foregroundStyle(.white)
                    .blur(radius: blur)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.23))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: percent)
        .accessibilityHidden(true)
    }
}
