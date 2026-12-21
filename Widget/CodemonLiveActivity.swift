import ActivityKit
import SwiftUI
import WidgetKit

struct CodemonLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: CodemonActivityAttributes.self) { context in
      HStack {
        Image(systemName: "waveform.path.ecg")
          .font(.title2).foregroundStyle(.cyan)
        VStack(alignment: .leading, spacing: 3) {
          Text(context.state.deviceName).font(.headline).lineLimit(1)
          if context.isStale {
            Text("Waiting for an update").font(.caption).foregroundStyle(.orange)
          } else {
            Text("Updated \(context.state.updated, style: .relative) ago")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        Spacer()
        counts(context.state)
      }
      .padding()
      .activityBackgroundTint(Color.black.opacity(0.88))
      .activitySystemActionForegroundColor(.white)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          Label("\(context.state.running) running", systemImage: "bolt.fill")
            .foregroundStyle(.cyan)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Label("\(context.state.unread) unread", systemImage: "bell.fill")
            .foregroundStyle(.orange)
        }
        DynamicIslandExpandedRegion(.bottom) {
          Text(context.isStale ? "Waiting for an update" : context.state.deviceName)
            .font(.caption).lineLimit(1)
        }
      } compactLeading: {
        Image(systemName: "waveform.path.ecg").foregroundStyle(.cyan)
      } compactTrailing: {
        Text("\(context.state.running)").monospacedDigit()
      } minimal: {
        Image(systemName: "waveform.path.ecg").foregroundStyle(.cyan)
      }
    }
  }

  private func counts(_ state: CodemonActivityAttributes.ContentState) -> some View {
    HStack(spacing: 12) {
      Label("\(state.running)", systemImage: "bolt.fill").foregroundStyle(.cyan)
      Label("\(state.unread)", systemImage: "bell.fill").foregroundStyle(.orange)
    }
    .font(.subheadline.bold()).monospacedDigit()
  }
}
