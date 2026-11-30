import ActivityKit
import Foundation
import SwiftUI

/// Shows NOVA's session in the Dynamic Island and on the Lock Screen while it listens or works.
@MainActor
final class PhoneLive: ObservableObject {
    static let shared = PhoneLive()
    @Published private(set) var status = "Not started yet."
    private var activity: Activity<NovaActivityAttributes>?
    private var enabled = false
    private var last: NovaActivityAttributes.ContentState?

    /// Call when "Hey Nova" starts. Until then, and after Stop, no Live Activity is created.
    func begin() { enabled = true }

    func endStale() {
        for old in Activity<NovaActivityAttributes>.activities where old.id != activity?.id {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func show(pet: String, title: String, detail: String, symbol: String) {
        guard enabled else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            status = "iOS has Live Activities turned off for NOVA. Open Settings → NOVA → Live Activities and allow them."
            print("NOVA live: activities disabled")
            return
        }
        let state = NovaActivityAttributes.ContentState(title: title, detail: detail, symbol: symbol)
        guard state != last || activity == nil else { return }
        last = state
        let content = ActivityContent(state: state, staleDate: nil)
        if let activity {
            Task { await activity.update(content) }
        } else {
            do {
                activity = try Activity.request(attributes: NovaActivityAttributes(pet: pet), content: content, pushType: nil)
                status = "Live Activity requested."
                print("NOVA live: started")
                if let started = activity {
                    Task {
                        for await state in started.activityStateUpdates {
                            print("NOVA live state:", state, "count:", Activity<NovaActivityAttributes>.activities.count)
                            status = "iOS says the Live Activity is: \(state)"
                        }
                    }
                }
            } catch {
                status = "iOS refused to start it: \(error.localizedDescription) [\(String(describing: error))]"
                print("NOVA live: request failed", error)
                last = nil
            }
        }
    }

    /// Starts a short test activity so the Dynamic Island can be checked from Settings.
    func test(pet: String) {
        begin()
        show(pet: pet, title: "NOVA test", detail: "If you can see this, Live Activities work.", symbol: "checkmark.circle")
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
