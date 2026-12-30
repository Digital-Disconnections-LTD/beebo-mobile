import Foundation

@MainActor
final class SupportSchedule {
    struct Reminder: Identifiable {
        let id = UUID()
        let isFinal: Bool
    }

    static let shared = SupportSchedule()
    private let defaults: UserDefaults
    private var counted = false
    private var pending: Reminder?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // Keep the original preference names so an upgrade never resets an opt-out or date.
    func stop() {
        pending = nil
        defaults.set(true, forKey: "coffee.stopped")
    }

    // Called on the active notebook, once per process. Returning from an editor,
    // recovery, permission prompt or import must not produce a surprise sheet.
    func reserve(idle: Bool, now: Date = .now) -> Reminder? {
        guard !counted else { return nil }
        counted = true
        guard idle, !defaults.bool(forKey: "coffee.stopped") else { return nil }
        guard defaults.bool(forKey: "coffee.opened") else {
            defaults.set(true, forKey: "coffee.opened")
            return nil
        }
        let first = defaults.object(forKey: "coffee.first") as? Date
        if let first, now.timeIntervalSince(first) < 30 * 86_400 { return nil }
        let reminder = Reminder(isFinal: first != nil)
        pending = reminder
        return reminder
    }

    func interrupted(_ reminder: Reminder) {
        if pending?.id == reminder.id { pending = nil }
    }

    // The final reminder remains identifiable after it retires itself on appearance.
    func displayed(_ reminder: Reminder, now: Date = .now) {
        guard pending?.id == reminder.id, !defaults.bool(forKey: "coffee.stopped") else { return }
        pending = nil
        if reminder.isFinal {
            stop()
        } else {
            defaults.set(now, forKey: "coffee.first")
        }
    }
}
