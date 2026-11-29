import Foundation

struct DailyChallenge: Codable {
    let day: Int
    var rounds: [String: Round] = [:]
    var completed: Int { rounds.values.filter(\.solved).count }
    var totalTime: TimeInterval { rounds.values.reduce(0) { $0 + $1.elapsed } }
    var canCheckIn: Bool { completed == Level.allCases.count }

    static func dayID(now: Date = .now, timeZone: TimeZone = .current) -> Int {
        // Encode the local Gregorian calendar date as an ordinal in UTC so
        // that consecutive days differ by one even across DST changes.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let date = calendar.dateComponents([.year, .month, .day], from: now)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return Int(floor(calendar.date(from: date)!.timeIntervalSince1970 / 86_400))
    }

    /// 将 dayID 还原为本地时区的公历日期（正午 12:00，避免夏令时边界跳变）
    static func date(for dayID: Int, timeZone: TimeZone = .current) -> Date {
        let utcDate = Date(timeIntervalSince1970: TimeInterval(dayID) * 86_400)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = utc.dateComponents([.year, .month, .day], from: utcDate)
        var local = Calendar(identifier: .gregorian)
        local.timeZone = timeZone
        var target = DateComponents()
        target.year = comps.year
        target.month = comps.month
        target.day = comps.day
        target.hour = 12
        return local.date(from: target) ?? utcDate
    }

    static func streak(through day: Int, checked: Set<Int>) -> Int {
        var date = checked.contains(day) ? day : day - 1
        while checked.contains(date) { date -= 1 }
        return (checked.contains(day) ? day : day - 1) - date
    }

    func checkIn(on today: Int, checked: inout Set<Int>) -> Bool {
        guard day == today, canCheckIn else { return false }
        return checked.insert(today).inserted
    }

    static func puzzle(day: Int, level: Level) -> Puzzle {
        let index = Level.allCases.firstIndex(of: level)!
        var random = DailyRandom(state: UInt64(bitPattern: Int64(day)) &* 3 &+ UInt64(index))
        return Puzzle.generate(level, using: &random)
    }
}

private struct DailyRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}
