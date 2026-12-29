import ActivityKit
import SwiftUI
import WidgetKit

@main
struct RecordingWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingAttributes.self) { context in
            HStack(spacing: 12) {
                indicator
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("recording.").font(.headline)
                    hint
                }
                .layoutPriority(1)
                elapsed(context.attributes)
                    .font(.title2.weight(.medium))
            }
            .padding()
            .foregroundStyle(.white)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("recording.", systemImage: "waveform")
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    elapsed(context.attributes)
                        .font(.headline)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    hint.padding(.top, 4)
                }
            } compactLeading: {
                indicator
            } compactTrailing: {
                elapsed(context.attributes)
                    .font(.caption.weight(.medium))
                    .frame(width: 42)
            } minimal: {
                indicator
            }
            .keylineTint(.white)
        }
    }

    private var indicator: some View {
        Image(systemName: "waveform")
            .foregroundStyle(.white)
            .accessibilityLabel("recording.")
    }

    private var hint: some View {
        Text("tap stop on the keyboard.")
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.75))
    }

    private func elapsed(_ attributes: RecordingAttributes) -> some View {
        Text(attributes.started, style: .timer)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
    }
}
