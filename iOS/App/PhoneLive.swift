import ActivityKit
import Foundation
import SwiftUI

/// Shows Rova's session in the Dynamic Island and on the Lock Screen while it listens or works.
@MainActor
final class PhoneLive: ObservableObject {
    static let shared = PhoneLive()
    @Published private(set) var status = "Not started yet."
    private var activity: Activity<RovaActivityAttributes>?
    private var enabled = false
    private var last: RovaActivityAttributes.ContentState?

    /// Call when "Hey Rova" starts. Until then, and after Stop, no Live Activity is created.
    func begin() { enabled = true }

    func endStale() {
        for old in Activity<RovaActivityAttributes>.activities where old.id != activity?.id {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func show(pet: String, title: String, detail: String, symbol: String) {
        guard enabled else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            status = "iOS has Live Activities turned off for Rova. Open Settings → Rova → Live Activities and allow them."
            print("Rova live: activities disabled")
            return
        }
        let state = RovaActivityAttributes.ContentState(title: title, detail: detail, symbol: symbol)
        guard state != last || activity == nil else { return }
        last = state
        let content = ActivityContent(state: state, staleDate: nil)
        if let activity {
            Task { await activity.update(content) }
        } else {
            do {
                activity = try Activity.request(attributes: RovaActivityAttributes(pet: pet), content: content, pushType: nil)
                status = "Live Activity requested."
                print("Rova live: started")
                if let started = activity {
                    Task {
                        for await state in started.activityStateUpdates {
                            print("Rova live state:", state, "count:", Activity<RovaActivityAttributes>.activities.count)
                            status = "iOS says the Live Activity is: \(state)"
                        }
                    }
                }
            } catch {
                status = "iOS refused to start it: \(error.localizedDescription) [\(String(describing: error))]"
                print("Rova live: request failed", error)
                last = nil
            }
        }
    }

    /// Starts a short test activity so the Dynamic Island can be checked from Settings.
    func test(pet: String) {
        begin()
        show(pet: pet, title: "Rova test", detail: "If you can see this, Live Activities work.", symbol: "checkmark.circle")
        Task {
            try? await Task.sleep(for: .seconds(20))
            end()
        }
    }

    func end() {
        enabled = false
        last = nil
        let current = activity
        activity = nil
        Task { await current?.end(nil, dismissalPolicy: .immediate) }
    }
}
