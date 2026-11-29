import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct DailyShareSnapshot {
    let date: Date
    let streak: Int
    let checkedIn: Bool
    let dailySeconds: Int
    let items: [(level: Level, solved: Bool, seconds: Int?)]
}

/// 极简黑金纸感每日战绩分享卡（可直接导出高清 PNG 用于社交分享）
struct DailyShareCard: View {
    let snapshot: DailyShareSnapshot

    private let bg = Color(red: 12 / 255, green: 5 / 255, blue: 3 / 255)
    private let surface = Color(red: 25 / 255, green: 20 / 255, blue: 17 / 255)
    private let ink = Color(red: 247 / 255, green: 235 / 255, blue: 205 / 255)
    private let gold = Color(red: 240 / 255, green: 192 / 255, blue: 86 / 255)
    private let line = Color(red: 168 / 255, green: 132 / 255, blue: 62 / 255)

    var body: some View {
        ZStack {
            bg
            RadialGradient(
                colors: [gold.opacity(0.22), .clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: 340
            )
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sudoku Duo")
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .tracking(-0.8)
                            .foregroundStyle(ink)
                        Text(snapshot.date.formatted(.dateTime.month(.abbreviated).day().year()))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(gold.opacity(0.85))
                    }
                    Spacer()
                    miniGrid
                }

                HStack(spacing: 12) {
                    statPill(
                        icon: "flame.fill",
                        value: "\(snapshot.streak)",
                        label: String(localized: "Day streak")
                    )
                    statPill(
                        icon: "timer",
                        value: duration(snapshot.dailySeconds),
                        label: String(localized: "Today's total")
                    )
                }

                VStack(spacing: 10) {
                    ForEach(snapshot.items, id: \.level) { item in
                        let style = PlayStyle(item.level, .dark)
                        HStack(spacing: 12) {
                            LevelMark(level: item.level, color: style.face)
                                .frame(width: 30, height: 30)
                            Text(item.level.title)
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .foregroundStyle(ink)
                            Spacer()
                            Text(item.seconds.map(duration) ?? "—")
                                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                                .foregroundStyle(item.solved ? gold : ink.opacity(0.45))
                            Image(systemName: item.solved ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(item.solved ? gold : line.opacity(0.5))
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 52)
                        .background(surface, in: RoundedRectangle(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(line.opacity(item.solved ? 0.55 : 0.22), lineWidth: 1)
                        }
                    }
                }

                Spacer(minLength: 4)

                HStack {
                    Text(snapshot.checkedIn ? String(localized: "Daily challenge complete") : String(localized: "Daily challenge"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(gold.opacity(0.9))
                    Spacer()
                    Text("zhuhong.me/sudoku")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(ink.opacity(0.55))
                }
            }
            .padding(26)
        }
        .frame(width: 360, height: 450)
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(line.opacity(0.45), lineWidth: 1.5)
        }
    }

    private var miniGrid: some View {
        let solvedCount = snapshot.items.filter(\.solved).count
        let litPattern: Set<Int> = switch solvedCount {
        case 3: Set(0..<9)
        case 2: [0, 2, 4, 6, 8, 1]
        case 1: [4, 0, 8]
        default: [4]
        }
        return VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { col in
                        let idx = row * 3 + col
                        let lit = litPattern.contains(idx)
                        Circle()
                            .fill(lit ? (idx == 4 ? ink : gold) : line.opacity(0.22))
                            .frame(width: 9, height: 9)
                            .shadow(color: lit ? gold.opacity(0.6) : .clear, radius: 4)
                    }
                }
            }
        }
    }

    private func statPill(icon: String, value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(gold)
                Text(value)
                    .font(.system(size: 22, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(ink)
            }
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ink.opacity(0.65))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(line.opacity(0.3), lineWidth: 1) }
    }
}

struct GhostShareSnapshot {
    let level: Level
    let milestoneTitle: String
    let pastDate: Date
    let mySeconds: Int
    let ghostSeconds: Int
    var won: Bool { mySeconds < ghostSeconds }
}

/// 时光对战对比战绩分享卡
struct GhostDuelShareCard: View {
    let snapshot: GhostShareSnapshot

    private let bg = Color(red: 12 / 255, green: 5 / 255, blue: 3 / 255)
    private let surface = Color(red: 25 / 255, green: 20 / 255, blue: 17 / 255)
    private let ink = Color(red: 247 / 255, green: 235 / 255, blue: 205 / 255)
    private let gold = Color(red: 240 / 255, green: 192 / 255, blue: 86 / 255)
    private let teal = Color(red: 90 / 255, green: 184 / 255, blue: 174 / 255)
    private let line = Color(red: 168 / 255, green: 132 / 255, blue: 62 / 255)

    var body: some View {
        let delta = abs(snapshot.ghostSeconds - snapshot.mySeconds)
        ZStack {
            bg
            RadialGradient(
                colors: [(snapshot.won ? gold : teal).opacity(0.22), .clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: 340
            )
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Sudoku Duo")
                            .font(.system(size: 27, weight: .heavy, design: .rounded))
                            .tracking(-0.8)
                            .foregroundStyle(ink)
                        Text(String(localized: "Past Self Duel") + " · " + snapshot.level.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(gold.opacity(0.9))
                    }
                    Spacer()
                    LevelMark(level: snapshot.level, color: PlayStyle(snapshot.level, .dark).face)
                        .frame(width: 38, height: 38)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.won ? String(localized: "Faster than past self") : String(localized: "Chased past self"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink.opacity(0.68))
                    Text(snapshot.won
                         ? String(localized: "Faster by \(duration(delta))")
                         : (delta == 0 ? String(localized: "Tied") : String(localized: "Slower by \(duration(delta))")))
                        .font(.system(size: 32, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(snapshot.won ? gold : teal)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder((snapshot.won ? gold : teal).opacity(0.42), lineWidth: 1.2)
                }

                HStack(spacing: 10) {
                    compareColumn(
                        title: String(localized: "Today"),
                        subtitle: Date().formatted(.dateTime.month(.abbreviated).day().hour().minute()),
                        time: duration(snapshot.mySeconds),
                        accent: gold
                    )
                    compareColumn(
                        title: snapshot.milestoneTitle,
                        subtitle: snapshot.pastDate.formatted(.dateTime.month(.abbreviated).day().year().hour().minute()),
                        time: duration(snapshot.ghostSeconds),
                        accent: teal
                    )
                }

                Spacer(minLength: 4)

                HStack {
                    Text(snapshot.won ? String(localized: "You win!") : String(localized: "Rematch anytime"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(gold.opacity(0.9))
                    Spacer()
                    Text("zhuhong.me/sudoku")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(ink.opacity(0.55))
                }
            }
            .padding(26)
        }
        .frame(width: 360, height: 420)
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay {
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(line.opacity(0.45), lineWidth: 1.5)
        }
    }

    private func compareColumn(title: String, subtitle: String, time: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
                .lineLimit(1)
            Text(time)
                .font(.system(size: 24, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(ink)
            Text(subtitle)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(ink.opacity(0.6))
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(line.opacity(0.28), lineWidth: 1) }
    }
}

#if canImport(UIKit)
@MainActor
enum ShareCardRenderer {
    static func image(for game: Game, day: Int? = nil) -> UIImage? {
        let targetDay = day ?? game.daily.day
        let challenge = game.dailyChallenge(for: targetDay)
        let isToday = targetDay == game.daily.day
        let snapshot = DailyShareSnapshot(
            date: DailyChallenge.date(for: targetDay),
            streak: game.streak,
            checkedIn: isToday ? game.checkedIn : (challenge.completed == Level.allCases.count || game.checked(on: targetDay)),
            dailySeconds: game.totalTime(for: targetDay),
            items: Level.allCases.map { level in
                let r = challenge.rounds[level.rawValue]
                return (level, r?.solved == true, r.map { Int($0.elapsed) })
            }
        )
        let renderer = ImageRenderer(content: DailyShareCard(snapshot: snapshot))
        renderer.scale = 3
        return renderer.uiImage
    }

    static func ghostImage(_ snapshot: GhostShareSnapshot) -> UIImage? {
        let renderer = ImageRenderer(content: GhostDuelShareCard(snapshot: snapshot))
        renderer.scale = 3
        return renderer.uiImage
    }
}
#endif
