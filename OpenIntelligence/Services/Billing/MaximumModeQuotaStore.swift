import Foundation

struct MaximumModeQuotaState: Sendable {
    let dayKey: String
    let usedCount: Int
    let dailyLimit: Int

    var remainingUses: Int {
        max(dailyLimit - usedCount, 0)
    }
}

/// Counts the free plan's Maximum runs, each on the day its question was asked.
///
/// Every day keeps its own count (5.9.1). Through 5.9 any change of day started the count again, so setting the clock
/// back a day, and then forward again, gave three more runs each time.
final class MaximumModeQuotaStore {
    private let defaults: UserDefaults
    private var calendar: Calendar

    private enum Keys {
        static let dayKey = "entitlement.maximumMode.dayKey"
        static let usedCount = "entitlement.maximumMode.usedCount"
        static let days = "entitlement.maximumMode.days"
    }

    /// One day's count. For the day in `Keys.dayKey`, `Keys.usedCount` is the count.
    private nonisolated struct Day: Codable {
        var used = 0
        /// When the clock first reached this day.
        var seenAt: Date
        /// The later day the clock was set back from. A run asked for on this day counts for that one too. A flight west
        /// goes back a day and not back in time, so it leaves this empty.
        var setBackFrom: String?
    }

    /// How many days are kept, the latest ones.
    private static let keptDays = 14
    /// How far behind the later day a clock set back still shares its count. A clock that was once months ahead by
    /// mistake shares it for one day only.
    private static let setBackWindow: TimeInterval = 14 * 24 * 60 * 60

    init(defaults: UserDefaults = .standard, calendar: Calendar = .autoupdatingCurrent) {
        self.defaults = defaults
        self.calendar = calendar
    }

    func currentState(limit: Int, now: Date = Date()) -> MaximumModeQuotaState {
        let activeDayKey = dayKey(for: now)
        if defaults.string(forKey: Keys.dayKey) != activeDayKey { startDay(activeDayKey, now: now) }

        let storedCount = defaults.integer(forKey: Keys.usedCount)
        return MaximumModeQuotaState(
            dayKey: activeDayKey,
            usedCount: min(max(storedCount, 0), limit),
            dailyLimit: limit
        )
    }

    /// Counts one run on the day its question was asked. An answer that comes back after midnight takes nothing from the
    /// new day (5.9.1).
    /// - Parameter askedAt: when the question was asked, or nil for now.
    func consumeIfAllowed(limit: Int, now: Date = Date(), askedAt: Date? = nil) -> MaximumModeExecutionDecision {
        let state = currentState(limit: limit, now: now)
        let askedDay = dayKey(for: askedAt ?? now)
        guard state.remainingUses > 0 || askedDay != state.dayKey else {
            return .blocked(remaining: 0, dailyLimit: limit, resetsAt: nextResetDate(after: now))
        }

        var days = savedDays
        var counted: Set<String> = [askedDay]
        if let later = days[askedDay]?.setBackFrom { counted.insert(later) }
        // The clock was set back while the answer was being written.
        if days[state.dayKey]?.setBackFrom == askedDay { counted.insert(state.dayKey) }

        var usedToday = state.usedCount
        for day in counted {
            if day == state.dayKey {
                usedToday = min(usedToday + 1, limit)
            } else {
                var other = days[day] ?? Day(seenAt: askedAt ?? now)
                other.used = min(other.used + 1, limit)
                days[day] = other
            }
        }
        savedDays = days
        defaults.set(usedToday, forKey: Keys.usedCount)
        return .allowedMetered(remaining: max(limit - usedToday, 0), dailyLimit: limit)
    }

    /// Puts away the count of the day that was open and takes out this one's. A clock set back keeps what was used.
    private func startDay(_ day: String, now: Date) {
        var days = savedDays
        var next = days[day] ?? Day(seenAt: now)
        next.seenAt = min(next.seenAt, now)
        next.setBackFrom = nil
        if let last = defaults.string(forKey: Keys.dayKey) {
            // A day counted by 5.9 has no time with it, so there its date decides.
            let isSetBack = days[last].map { $0.seenAt > now } ?? (last > day)
            var left = days[last] ?? Day(seenAt: isSetBack ? .distantFuture : now)
            left.used = max(defaults.integer(forKey: Keys.usedCount), 0)
            days[last] = left
            if isSetBack { next.used = max(next.used, left.used) }
            // Until the day it was first set back from, the days between share that day's count.
            if let later = left.setBackFrom ?? (isSetBack ? last : nil), later > day, let ahead = days[later],
                isSetBack || ahead.seenAt.timeIntervalSince(now) < Self.setBackWindow
            {
                next.used = max(next.used, ahead.used)
                next.setBackFrom = later
            }
        }
        days[day] = next
        savedDays = days
        defaults.set(day, forKey: Keys.dayKey)
        defaults.set(next.used, forKey: Keys.usedCount)
    }

    private var savedDays: [String: Day] {
        get {
            guard let data = defaults.data(forKey: Keys.days) else { return [:] }
            return (try? JSONDecoder().decode([String: Day].self, from: data)) ?? [:]
        }
        set {
            let latest = Set(newValue.keys.sorted().suffix(Self.keptDays))
            guard let data = try? JSONEncoder().encode(newValue.filter { latest.contains($0.key) }) else { return }
            defaults.set(data, forKey: Keys.days)
        }
    }

    func nextResetDate(after date: Date = Date()) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? date
    }

    private func dayKey(for date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 0
        let month = components.month ?? 0
        let day = components.day ?? 0
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
