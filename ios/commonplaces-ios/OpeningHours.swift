import Foundation

// Port of web lib/hours.ts. opening_hours is Google Places "periods": day 0 = Sunday.
nonisolated struct OpeningPeriod: Decodable, Hashable {
    nonisolated struct Point: Decodable, Hashable {
        let day: Int
        let hour: Int
        let minute: Int

        enum CodingKeys: String, CodingKey { case day, hour, minute }

        // Google omits zero values (Sunday, midnight, :00), so a missing field means 0.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            day = try c.decodeIfPresent(Int.self, forKey: .day) ?? 0
            hour = try c.decodeIfPresent(Int.self, forKey: .hour) ?? 0
            minute = try c.decodeIfPresent(Int.self, forKey: .minute) ?? 0
        }
    }
    let open: Point
    let close: Point?
}

struct OpenStatus {
    enum Tone { case green, amber, red, neutral }
    let label: String
    let iconTone: Tone
    let textTone: Tone
}

enum OpeningHours {
    private static let dayAbbr = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let minutesPerDay = 24 * 60
    private static let minutesPerWeek = 7 * minutesPerDay
    private static let closingSoon = 30

    static func status(_ periods: [OpeningPeriod]?, now: Date = .now, calendar: Calendar = .current) -> OpenStatus {
        guard let periods, !periods.isEmpty else {
            return OpenStatus(label: "Hours not set", iconTone: .amber, textTone: .neutral)
        }
        // Places encodes "open 24 hours" as a period with no close.
        if periods.contains(where: { $0.close == nil }) {
            return OpenStatus(label: "Open · 24 hours", iconTone: .amber, textTone: .neutral)
        }

        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        let today = (parts.weekday ?? 1) - 1
        let nowMinutes = toMinutes(today, parts.hour ?? 0, parts.minute ?? 0)

        struct Span { let start: Int; let end: Int; let closeHour: Int; let closeMinute: Int }
        // Each period is repeated a week either side so spans that wrap Sat→Sun still match.
        let spans: [Span] = periods.flatMap { p -> [Span] in
            guard let close = p.close else { return [] }
            let start = toMinutes(p.open.day, p.open.hour, p.open.minute)
            var end = toMinutes(close.day, close.hour, close.minute)
            if end <= start { end += minutesPerWeek }
            return [-minutesPerWeek, 0, minutesPerWeek].map {
                Span(start: start + $0, end: end + $0, closeHour: close.hour, closeMinute: close.minute)
            }
        }

        if let current = spans.first(where: { nowMinutes >= $0.start && nowMinutes < $0.end }) {
            let closeLabel = clock(current.closeHour, current.closeMinute)
            if current.end - nowMinutes <= closingSoon {
                return OpenStatus(label: "Closing soon · \(closeLabel)", iconTone: .amber, textTone: .amber)
            }
            return OpenStatus(label: "Open · closes \(closeLabel)", iconTone: .green, textTone: .green)
        }

        guard let upcoming = spans.filter({ $0.start > nowMinutes }).min(by: { $0.start < $1.start }) else {
            return OpenStatus(label: "Closed", iconTone: .red, textTone: .red)
        }
        let normalized = ((upcoming.start % minutesPerWeek) + minutesPerWeek) % minutesPerWeek
        let openDay = normalized / minutesPerDay
        let minuteOfDay = normalized % minutesPerDay
        let openLabel = clock(minuteOfDay / 60, minuteOfDay % 60)
        let opensToday = upcoming.start - nowMinutes < minutesPerDay && openDay == today
        let label = opensToday ? "Closed · opens \(openLabel)" : "Closed · opens \(dayAbbr[openDay]) \(openLabel)"
        return OpenStatus(label: label, iconTone: .red, textTone: .red)
    }

    private static func toMinutes(_ day: Int, _ hour: Int, _ minute: Int) -> Int {
        day * minutesPerDay + hour * 60 + minute
    }

    static func clock(_ hour: Int, _ minute: Int) -> String {
        let meridiem = hour >= 12 ? "pm" : "am"
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        return minute == 0 ? "\(h12)\(meridiem)" : String(format: "%d:%02d%@", h12, minute, meridiem)
    }
}
