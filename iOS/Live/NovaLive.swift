import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct NovaLiveBundle: WidgetBundle {
    var body: some Widget { NovaLiveActivity() }
}

struct NovaLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NovaActivityAttributes.self) { context in
            HStack(spacing: 12) {
                Image(context.attributes.pet).resizable().scaledToFit().frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title).font(.headline)
                    Text(context.state.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(intent: StopNovaIntent()) { Label("Stop", systemImage: "xmark.circle.fill") }
                    .buttonStyle(.bordered).tint(.red)
            }
            .padding(14)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(context.attributes.pet).resizable().scaledToFit().frame(width: 44, height: 44)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(context.state.title).font(.headline)
                        Text(context.state.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Button(intent: StopNovaIntent()) { Image(systemName: "xmark.circle.fill") }.tint(.red)
                }
            } compactLeading: {
                Image(context.attributes.pet).resizable().scaledToFit().frame(width: 22, height: 22)
            } compactTrailing: {
                Image(systemName: context.state.symbol)
            } minimal: {
                Image(context.attributes.pet).resizable().scaledToFit()
            }
        }
    }
}
