import Foundation
import EventKit

/// One Calendar event, reduced to what Hush uses.
public struct CalendarEvent: Equatable {
    public var title: String
    public var start: Date
    public var end: Date
    /// Display names of the other people invited (not the user).
    public var attendees: [String]
    public init(title: String, start: Date, end: Date, attendees: [String]) {
        self.title = title; self.start = start; self.end = end; self.attendees = attendees
    }
}

/// Reads the user's Calendar (EventKit) for the setting "Suggest speaker names from Calendar".
/// Callers check `Config.calendarNames` first. Access is asked for only by `requestAccess`, which Settings calls when the
/// user turns the setting on. Without access every read returns nothing.
/// QA: with `--qa` and HUSH_QA_FAKE_CALENDAR=1, fixed fake events are used and EventKit is never called.
public final class CalendarService {
    public static let shared = CalendarService(fake: fakeOn(qa: QA.on, env: ProcessInfo.processInfo.environment))

    public enum Access: Equatable { case notAsked, allowed, denied }

    let fake: Bool
    private lazy var store = EKEventStore()

    init(fake: Bool) { self.fake = fake }

    static func fakeOn(qa: Bool, env: [String: String]) -> Bool { qa && env["HUSH_QA_FAKE_CALENDAR"] == "1" }

    /// The permission state. Never asks.
    public var access: Access {
        if fake { return .allowed }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied   // denied, restricted, or write-only (cannot read attendees)
        }
    }

    /// Shows the macOS Calendar prompt if the user was never asked. `done` runs on the main queue.
    public func requestAccess(_ done: @escaping (Access) -> Void) {
        if fake || access != .notAsked { let a = access; DispatchQueue.main.async { done(a) }; return }
        store.requestFullAccessToEvents { _, _ in DispatchQueue.main.async { done(self.access) } }
    }

    /// Events today and tomorrow that have not ended yet, soonest first.
    public func upcoming(now: Date = Date()) -> [CalendarEvent] {
        let cal = Calendar.current
        let endOfTomorrow = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) ?? now
        return events(from: now, to: endOfTomorrow).filter { $0.end > now }.sorted { $0.start < $1.start }
    }

    /// The attendees of the event that overlaps a recording the most; empty when none does.
    public func attendees(from start: Date, to end: Date) -> [String] { event(from: start, to: end)?.attendees ?? [] }

    /// The event that overlaps a recording the most, or nil.
    public func event(from start: Date, to end: Date) -> CalendarEvent? {
        Self.bestOverlap(events(from: start.addingTimeInterval(-3600), to: end.addingTimeInterval(3600)), start: start, end: end)
    }

    /// The event that shares the most time with start…end, or nil when none overlaps.
    public static func bestOverlap(_ events: [CalendarEvent], start: Date, end: Date) -> CalendarEvent? {
        func shared(_ e: CalendarEvent) -> TimeInterval { min(e.end, end).timeIntervalSince(max(e.start, start)) }
        return events.filter { shared($0) > 0 }.max { shared($0) < shared($1) }
    }

    /// QA: two meetings today and one tomorrow, at fixed times of day.
    public static func fakeEvents(now: Date = Date()) -> [CalendarEvent] {
        let day = Calendar.current.startOfDay(for: now)
        func at(_ dayOffset: Int, _ h: Int, _ m: Int) -> Date { day.addingTimeInterval(TimeInterval(dayOffset * 86400 + h * 3600 + m * 60)) }
        return [
            CalendarEvent(title: "Campaign kickoff", start: at(0, 10, 0), end: at(0, 11, 0), attendees: ["Rina Wijaya", "Daniel Hart"]),
            CalendarEvent(title: "Weekly sync", start: at(0, 15, 30), end: at(0, 16, 0), attendees: ["Sari Putri", "Budi Santoso", "Daniel Hart"]),
            CalendarEvent(title: "Tokobaru demo", start: at(1, 9, 0), end: at(1, 9, 45), attendees: ["Kartika Dewi"]),
        ]
    }

    private func events(from: Date, to: Date) -> [CalendarEvent] {
        if fake { return Self.fakeEvents(now: from).filter { $0.end > from && $0.start < to } }
        guard access == .allowed else { return [] }
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: pred).filter { !$0.isAllDay }.map { e in
            let people = (e.attendees ?? []).filter { !$0.isCurrentUser }.compactMap { p -> String? in
                if let n = p.name, !n.isEmpty { return n }
                let s = p.url.absoluteString
                return s.hasPrefix("mailto:") ? String(s.dropFirst(7)) : nil
            }
            return CalendarEvent(title: e.title ?? "", start: e.startDate, end: e.endDate, attendees: people)
        }
    }
}
