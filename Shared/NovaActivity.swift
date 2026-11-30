#if os(iOS)
import ActivityKit
import AppIntents
import Foundation

struct NovaActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var detail: String
        var symbol: String
    }
    var pet: String
}

extension Notification.Name {
    static let novaStop = Notification.Name("local.nova.stop")
}

/// Tapped from the Live Activity. It runs inside the NOVA app, even when the app is in the background.
struct StopNovaIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop NOVA"
    static let description = IntentDescription("Stops NOVA listening in the background.")

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(false, forKey: "nova.wake")
        NotificationCenter.default.post(name: .novaStop, object: nil)
        for activity in Activity<NovaActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}
#endif
