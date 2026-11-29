import SwiftUI
import WidgetKit

struct DailyEntry: TimelineEntry {
    let date: Date
    let streak: Int
    let checkedIn: Bool
    let completed: Set<String>
    let dailySeconds: Int
}

struct DailyProvider: TimelineProvider {
    private static func dayID(now: Date = .now) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let date = calendar.dateComponents([.year, .month, .day], from: now)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return Int(floor(calendar.date(from: date)!.timeIntervalSince1970 / 86_400))
    }

    func placeholder(in context: Context) -> DailyEntry {
        DailyEntry(date: .now, streak: 7, checkedIn: false, completed: ["easy", "medium"], dailySeconds: 412)
    }

    func getSnapshot(in context: Context, completion: @escaping (DailyEntry) -> Void) {
        completion(currentEntry(for: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DailyEntry>) -> Void) {
        let now = Date()
        let current = currentEntry(for: now)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let nextMidnight = calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0, second: 5), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(3600)
        let tomorrow = currentEntry(for: nextMidnight)
        completion(Timeline(entries: [current, tomorrow], policy: .atEnd))
    }

    private func currentEntry(for date: Date) -> DailyEntry {
        let today = Self.dayID(now: date)
        guard let snap = WidgetSnapshot.load() else {
            return DailyEntry(date: date, streak: 0, checkedIn: false, completed: [], dailySeconds: 0)
        }
        if snap.day == today {
            return DailyEntry(
                date: date,
                streak: snap.streak,
                checkedIn: snap.checkedIn,
                completed: Set(snap.completedLevels),
                dailySeconds: snap.dailySeconds
            )
        }
        // New day: preserve streak if user checked in yesterday, reset today's 3 dots
        let keptStreak = (snap.day == today - 1 && snap.checkedIn) ? snap.streak : 0
        return DailyEntry(date: date, streak: keptStreak, checkedIn: false, completed: [], dailySeconds: 0)
    }
}

struct SudokuWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DailyEntry

    private let bg = Color(red: 12 / 255, green: 5 / 255, blue: 3 / 255)
    private let ink = Color(red: 247 / 255, green: 235 / 255, blue: 205 / 255)
    private let gold = Color(red: 240 / 255, green: 192 / 255, blue: 86 / 255)
    private let easyGold = Color(red: 247 / 255, green: 207 / 255, blue: 107 / 255)
    private let medMint = Color(red: 148 / 255, green: 191 / 255, blue: 135 / 255)
    private let hardAmber = Color(red: 255 / 255, green: 193 / 255, blue: 77 / 255)

    private var levels: [(key: String, color: Color)] {
        [("easy", easyGold), ("medium", medMint), ("hard", hardAmber)]
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            accessoryCircular
        case .accessoryRectangular:
            accessoryRectangular
        default:
            systemSmall
        }
    }

    private var systemSmall: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Sudoku Duo")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(ink.opacity(0.9))
                    .lineLimit(1)
                Spacer()
                if entry.checkedIn {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(gold)
                }
            }
            Spacer(minLength: 6)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(entry.streak > 0 ? gold : ink.opacity(0.35))
                Text("\(entry.streak)")
                    .font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(ink)
                Text("day streak")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 12) {
                ForEach(levels, id: \.key) { item in
                    let done = entry.completed.contains(item.key)
                    Circle()
                        .fill(done ? item.color : ink.opacity(0.12))
                        .overlay {
                            Circle().strokeBorder(done ? item.color : ink.opacity(0.32), lineWidth: 1.5)
                        }
                        .shadow(color: done ? item.color.opacity(0.55) : .clear, radius: 6)
                        .frame(width: 24, height: 24)
                }
                Spacer(minLength: 0)
                Text("\(entry.completed.count)/3")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(gold.opacity(0.9))
            }
        }
        .padding(14)
        .containerBackground(for: .widget) {
            ZStack {
                bg
                RadialGradient(colors: [gold.opacity(0.18), .clear], center: .topTrailing, startRadius: 6, endRadius: 140)
            }
        }
    }

    private var accessoryCircular: some View {
        Gauge(value: Double(entry.completed.count), in: 0...3) {
            Image(systemName: "flame.fill")
        } currentValueLabel: {
            Text("\(entry.streak)")
                .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
        }
        .gaugeStyle(.accessoryCircular)
        .containerBackground(.clear, for: .widget)
    }

    private var accessoryRectangular: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                Text("Sudoku Duo · \(entry.streak)d")
                    .font(.headline.monospacedDigit())
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                ForEach(levels, id: \.key) { item in
                    Image(systemName: entry.completed.contains(item.key) ? "checkmark.circle.fill" : "circle")
                        .font(.subheadline)
                }
                Spacer()
                Text("\(entry.completed.count)/3")
                    .font(.caption.monospacedDigit())
            }
        }
        .containerBackground(.clear, for: .widget)
    }
}

@main
struct SudokuDailyWidget: Widget {
    let kind = "SudokuDailyWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: DailyProvider()) { entry in
            SudokuWidgetView(entry: entry)
        }
        .configurationDisplayName("Daily Sudoku")
        .description("Track your daily puzzles and streak at a glance.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        .contentMarginsDisabled()
    }
}
