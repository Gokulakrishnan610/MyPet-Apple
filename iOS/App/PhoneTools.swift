import AlarmKit
import EventKit
import FoundationModels
import SwiftUI

/// Records what Rova actually did, so the chat can show it under the reply.
final class ActionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func add(_ text: String) { lock.lock(); entries.append(text); lock.unlock() }
    var items: [String] { lock.lock(); defer { lock.unlock() }; return entries }
}

struct RovaAlarmMetadata: AlarmMetadata {}

enum PhoneAutomation {
    static let store = EKEventStore()

    static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func instructions() -> String {
        let now = Date()
        let weekday = now.formatted(.dateTime.weekday(.wide))
        return """
        You can act on this iPhone with tools: setAlarm, setTimer, addReminder, addEvent and checkSchedule.
        Only call a tool when the user asks for that action. Never invent times: if a time is missing, ask for it.
        Dates and times you pass to tools use the local format yyyy-MM-dd HH:mm.
        The current local time is \(stamp.string(from: now)) (\(weekday)).
        After a tool succeeds, confirm in one short sentence what was done. If a tool reports a problem, tell the user plainly.
        """
    }

    static func tools(log: ActionLog) -> [any Tool] {
        [SetAlarmTool(log: log), SetTimerTool(log: log), AddReminderTool(log: log), AddEventTool(log: log),
         CheckScheduleTool(log: log)]
    }

    static func parse(_ text: String) -> Date? {
        stamp.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func describe(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static let labelsKey = "rova.alarmLabels"

    static func label(for id: UUID) -> String? {
        (UserDefaults.standard.dictionary(forKey: labelsKey) as? [String: String])?[id.uuidString]
    }

    static func remember(_ label: String, for id: UUID) {
        var labels = (UserDefaults.standard.dictionary(forKey: labelsKey) as? [String: String]) ?? [:]
        labels[id.uuidString] = label
        UserDefaults.standard.set(labels, forKey: labelsKey)
    }

    static func schedule(at date: Date, label: String) async throws {
        let manager = AlarmManager.shared
        var state = manager.authorizationState
        if state == .notDetermined { state = try await manager.requestAuthorization() }
        guard state == .authorized else {
            throw NSError(domain: "Rova", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Alarms are not allowed for Rova. Turn them on in Settings → Rova."])
        }
        let alert = AlarmPresentation.Alert(
            title: LocalizedStringResource(stringLiteral: label),
            stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.circle"))
        let attributes = AlarmAttributes<RovaAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert), tintColor: .orange)
        let id = UUID()
        _ = try await manager.schedule(id: id, configuration: .alarm(schedule: .fixed(date), attributes: attributes))
        remember(label, for: id)
    }
}

struct SetAlarmTool: Tool {
    let description = "Sets an alarm that rings at a clock time."
    let log: ActionLog

    @Generable
    struct Arguments {
        @Guide(description: "Alarm time as yyyy-MM-dd HH:mm in local time, in the future")
        var time: String
        @Guide(description: "A short label such as Wake up")
        var label: String?
    }

    func call(arguments: Arguments) async throws -> String {
        guard let date = PhoneAutomation.parse(arguments.time), date > Date() else {
            return "That time is invalid or already passed. Ask the user for a future time."
        }
        let label = arguments.label?.isEmpty == false ? arguments.label! : "Alarm"
        do {
            try await PhoneAutomation.schedule(at: date, label: label)
            log.add("Alarm “\(label)” set for \(PhoneAutomation.describe(date))")
            return "Alarm set for \(PhoneAutomation.describe(date)). It will ring like a Clock alarm and is listed in Rova Settings → Alarms and timers, not in the Clock app."
        } catch {
            return "The alarm could not be set: \(error.localizedDescription)"
        }
    }
}

struct SetTimerTool: Tool {
    let description = "Starts a countdown timer that rings when it finishes."
    let log: ActionLog

    @Generable
    struct Arguments {
        @Guide(description: "Length of the timer in seconds, 5 to 86400")
        var seconds: Int
        @Guide(description: "A short label such as Tea")
        var label: String?
    }

    func call(arguments: Arguments) async throws -> String {
        guard (5...86_400).contains(arguments.seconds) else { return "Timers must be between 5 seconds and 24 hours." }
        let date = Date().addingTimeInterval(TimeInterval(arguments.seconds))
        let label = arguments.label?.isEmpty == false ? arguments.label! : "Timer"
        do {
            try await PhoneAutomation.schedule(at: date, label: label)
            let length = Duration.seconds(arguments.seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
            log.add("Timer “\(label)” for \(length)")
            return "Timer started for \(length)."
        } catch {
            return "The timer could not be started: \(error.localizedDescription)"
        }
    }
}

struct AddReminderTool: Tool {
    let description = "Adds a reminder to the Reminders app, optionally with a due time that sends a notification."
    let log: ActionLog

    @Generable
    struct Arguments {
        @Guide(description: "What to be reminded about")
        var title: String
        @Guide(description: "Due time as yyyy-MM-dd HH:mm in local time. Leave empty if the user gave no time")
        var due: String?
    }

    func call(arguments: Arguments) async throws -> String {
        do {
            guard try await PhoneAutomation.store.requestFullAccessToReminders() else {
                return "Reminders access is off. Ask the user to allow it in Settings → Rova."
            }
            let reminder = EKReminder(eventStore: PhoneAutomation.store)
            reminder.title = arguments.title
            reminder.calendar = PhoneAutomation.store.defaultCalendarForNewReminders()
            var when = ""
            if let text = arguments.due, !text.isEmpty {
                guard let date = PhoneAutomation.parse(text) else { return "That due time is invalid. Ask the user to repeat it." }
                reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                reminder.addAlarm(EKAlarm(absoluteDate: date))
                when = " for " + PhoneAutomation.describe(date)
            }
            try PhoneAutomation.store.save(reminder, commit: true)
            log.add("Reminder “\(arguments.title)”\(when)")
            return "Reminder added\(when)."
        } catch {
            return "The reminder could not be saved: \(error.localizedDescription)"
        }
    }
}

struct AddEventTool: Tool {
    let description = "Adds an event to the user's calendar."
    let log: ActionLog

    @Generable
    struct Arguments {
        @Guide(description: "Event title")
        var title: String
        @Guide(description: "Start time as yyyy-MM-dd HH:mm in local time")
        var start: String
        @Guide(description: "Length in minutes, 5 to 1440. Use 60 if the user did not say")
        var minutes: Int
        @Guide(description: "Place, if the user gave one")
        var location: String?
    }

    func call(arguments: Arguments) async throws -> String {
        guard let start = PhoneAutomation.parse(arguments.start) else { return "That start time is invalid. Ask the user to repeat it." }
        guard (5...1440).contains(arguments.minutes) else { return "The length must be between 5 and 1440 minutes." }
        do {
            guard try await PhoneAutomation.store.requestFullAccessToEvents() else {
                return "Calendar access is off. Ask the user to allow it in Settings → Rova."
            }
            let event = EKEvent(eventStore: PhoneAutomation.store)
            event.title = arguments.title
            event.startDate = start
            event.endDate = start.addingTimeInterval(TimeInterval(arguments.minutes * 60))
            event.location = arguments.location
            event.calendar = PhoneAutomation.store.defaultCalendarForNewEvents
            try PhoneAutomation.store.save(event, span: .thisEvent)
            log.add("Event “\(arguments.title)” on \(PhoneAutomation.describe(start))")
            return "Event added for \(PhoneAutomation.describe(start))."
        } catch {
            return "The event could not be saved: \(error.localizedDescription)"
        }
    }
}

struct CheckScheduleTool: Tool {
    let description = "Reads the user's upcoming calendar events and due reminders."
    let log: ActionLog

    @Generable
    struct Arguments {
        @Guide(description: "How many days ahead to look, 1 to 14")
        var days: Int
    }

    func call(arguments: Arguments) async throws -> String {
        let days = min(max(arguments.days, 1), 14)
        let end = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        var lines: [String] = []
        do {
            if try await PhoneAutomation.store.requestFullAccessToEvents() {
                let predicate = PhoneAutomation.store.predicateForEvents(withStart: Date(), end: end, calendars: nil)
                for event in PhoneAutomation.store.events(matching: predicate).prefix(10) {
                    lines.append("Event: \(event.title ?? "Untitled") — \(PhoneAutomation.describe(event.startDate))")
                }
            } else { lines.append("Calendar access is off.") }
            if try await PhoneAutomation.store.requestFullAccessToReminders() {
                let predicate = PhoneAutomation.store.predicateForIncompleteReminders(
                    withDueDateStarting: nil, ending: end, calendars: nil)
                let reminders: [EKReminder] = await withCheckedContinuation { continuation in
                    PhoneAutomation.store.fetchReminders(matching: predicate) { continuation.resume(returning: $0 ?? []) }
                }
                for reminder in reminders.prefix(10) {
                    let due = reminder.dueDateComponents?.date.map { " — " + PhoneAutomation.describe($0) } ?? ""
                    lines.append("Reminder: \(reminder.title ?? "Untitled")\(due)")
                }
            } else { lines.append("Reminders access is off.") }
        } catch {
            return "The schedule could not be read: \(error.localizedDescription)"
        }
        log.add("Checked your schedule for the next \(days) day\(days == 1 ? "" : "s")")
        return lines.isEmpty ? "Nothing is scheduled in that time." : lines.joined(separator: "\n")
    }
}
