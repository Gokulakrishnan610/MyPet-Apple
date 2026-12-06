#if os(iOS)
import ActivityKit
import AppIntents
import Foundation

struct RovaActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var detail: String
        var symbol: String
    }
    var pet: String
}

extension Notification.Name {
    static let rovaStop = Notification.Name("local.rova.stop")
}

/// Tapped from the Live Activity. It runs inside the Rova app, even when the app is in the background.
struct StopRovaIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Rova"
    static let description = IntentDescription("Stops Rova listening in the background.")

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set(false, forKey: "rova.wake")
        NotificationCenter.default.post(name: .rovaStop, object: nil)
        for activity in Activity<RovaActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}
#endif
