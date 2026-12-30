import Foundation

@main
struct SupportCheck {
    @MainActor static func main() {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func launch() -> SupportSchedule { SupportSchedule(defaults: defaults) }
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        let first = launch()
        precondition(first.reserve(idle: true) == nil)
        precondition(first.reserve(idle: true) == nil)
        let busy = launch()
        precondition(busy.reserve(idle: false) == nil)
        precondition(busy.reserve(idle: true) == nil)
        let interrupted = launch()
        let unseen = interrupted.reserve(idle: true)!
        interrupted.interrupted(unseen)
        interrupted.displayed(unseen)
        precondition(defaults.object(forKey: "coffee.first") == nil)
        precondition(interrupted.reserve(idle: true) == nil)

        let second = launch()
        let offer = second.reserve(idle: true)!
        precondition(!offer.isFinal)
        precondition(second.reserve(idle: true) == nil)
        second.displayed(offer, now: now)
        second.displayed(offer, now: now.addingTimeInterval(1))
        precondition(!defaults.bool(forKey: "coffee.stopped"))
        precondition(launch().reserve(idle: true, now: now.addingTimeInterval(-1)) == nil)
        precondition(launch().reserve(idle: true, now: now.addingTimeInterval(2_591_999)) == nil)
        let later = launch()
        let final = later.reserve(idle: true, now: now.addingTimeInterval(2_592_000))!
        precondition(final.isFinal)
        later.displayed(final)
        precondition(final.isFinal)
        // Not Now does not need to call stop() to retire the final reminder.
        precondition(launch().reserve(idle: true, now: now.addingTimeInterval(9_000_000)) == nil)
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "coffee.opened")
        defaults.set(true, forKey: "coffee.stopped")
        precondition(launch().reserve(idle: true) == nil)
        defaults.set(false, forKey: "coffee.stopped")
        let disabled = launch()
        let pending = disabled.reserve(idle: true)!
        disabled.stop()
        disabled.displayed(pending)
        precondition(defaults.object(forKey: "coffee.first") == nil)
        precondition(launch().reserve(idle: true) == nil)
        print("Support schedule passed")
    }
}
