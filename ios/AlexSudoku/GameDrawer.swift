import SwiftUI

enum DrawerAction {
    case free(Level), daily(Level, day: Int?), resumeFree, ghostDuel(GhostMatch)
}

struct GameDrawer: View {
    var game: Game
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let section: PlayPanel
    @State private var selected: Level
    @State private var selectedDay: Int
    @State private var monthOffset: Int = 0
    @State private var ghostSalt: Int = 0
    @State private var selectedGhostID: String?
    @State private var soundEnabled = SoundEngine.shared.isEnabled
    @AppStorage("sudoku.landscapeBoardRight") private var landscapeBoardRight = false
    @State private var shareImage: UIImage?
    let act: (DrawerAction) -> Void

    init(game: Game, initial: PlayPanel, current: Level, act: @escaping (DrawerAction) -> Void) {
        self.game = game
        self.section = initial
        _selected = State(initialValue: initial == .records ? game.latestScore?.level ?? current : current)
        _selectedDay = State(initialValue: game.activeDailyDay ?? game.daily.day)
        self.act = act
    }

    private var theme: PlayStyle { PlayStyle.drawer(scheme) }
    private var title: String {
        switch section {
        case .newGame: return "Free play"
        case .daily: return "Daily challenge"
        case .records: return "Top scores"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(title)
                        .font(.system(size: 32, weight: .heavy, design: .rounded)).tracking(-1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.subheadline.bold()).frame(width: 44, height: 44)
                            .background(theme.board, in: Circle())
                    }.accessibilityLabel("Close")
                }
                switch section {
                case .newGame:
                    if game.isDaily, let saved = game.freeRound, !saved.solved {
                        resumeFreeCard(saved)
                    }
                    levelPicker
                    compactAction("Start") { act(.free(selected)) }
                    VStack(spacing: 6) {
                        soundRow
                        landscapeSideRow
                    }
                    reviewLinks
                case .daily:
                    dailyContent
                case .records:
                    levelPicker
                    rankings
                    reviewLinks
                }
            }.padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 18)
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(theme.ink).buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selected)
        .sensoryFeedback(.selection, trigger: selected)
        .sensoryFeedback(.success, trigger: game.checkedIn) { old, new in !old && new }
        .sheet(isPresented: Binding(get: { shareImage != nil }, set: { if !$0 { shareImage = nil } })) {
            if let image = shareImage {
                ActivitySheet(items: [image])
                    .ignoresSafeArea()
            }
        }
        .presentationDetents([.height(560), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .presentationBackground(theme.field)
    }

    private var soundRow: some View {
        Button {
            soundEnabled.toggle()
            SoundEngine.shared.isEnabled = soundEnabled
            if soundEnabled { SoundEngine.shared.play(.placed) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: soundEnabled ? "speaker.wave.2.fill" : "speaker.slash")
                    .foregroundStyle(theme.accent)
                    .frame(width: 24)
                Text("Sound effects")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(soundEnabled ? "On" : "Off")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(soundEnabled ? theme.accent : theme.ink.opacity(0.55))
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .background(theme.board, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityValue(soundEnabled ? "On" : "Off")
    }

    private var landscapeSideRow: some View {
        Button {
            landscapeBoardRight.toggle()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: landscapeBoardRight ? "rectangle.righthalf.inset.filled" : "rectangle.lefthalf.inset.filled")
                    .foregroundStyle(theme.accent)
                    .frame(width: 24)
                Text("Landscape board")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(landscapeBoardRight ? "Right" : "Left")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .background(theme.board, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityValue(landscapeBoardRight ? "Right" : "Left")
    }

    private func resumeFreeCard(_ saved: Round) -> some View {
        let style = PlayStyle(saved.puzzle.level, scheme)
        return Button { act(.resumeFree) } label: {
            HStack(spacing: 10) {
                LevelMark(level: saved.puzzle.level, color: style.face).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Resume free play").font(.headline)
                    Text("\(saved.puzzle.level.title) · \(duration(Int(saved.elapsed)))")
                        .font(.caption.monospacedDigit()).opacity(0.8)
                }
                Spacer()
                Image(systemName: "play.fill").font(.subheadline)
            }
            .padding(.horizontal, 12).frame(minHeight: 52)
            .foregroundStyle(style.ink)
            .background(style.board, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(style.line.opacity(0.65), lineWidth: 1) }
        }
        .accessibilityLabel("Resume free play")
        .accessibilityValue("\(saved.puzzle.level.title), \(duration(Int(saved.elapsed)))")
    }

    private var levelPicker: some View {
        HStack(spacing: 8) {
            ForEach(Level.allCases) { level in
                let style = PlayStyle(level, scheme)
                Button { selected = level } label: {
                    VStack(spacing: 6) {
                        LevelMark(level: level, color: style.face).frame(width: 41, height: 41)
                        Text(level.title).font(.system(.headline, design: .rounded, weight: .bold))
                    }
                    .foregroundStyle(style.ink).frame(maxWidth: .infinity).padding(.vertical, 9)
                    .background(selected == level ? style.highlight : style.board, in: RoundedRectangle(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(selected == level ? style.ink : style.line.opacity(0.65), lineWidth: selected == level ? 2 : 1)
                    }
                }.accessibilityLabel(level.title).accessibilityAddTraits(selected == level ? .isSelected : [])
            }
        }
    }

    private var rankings: some View {
        let scores = game.records[selected.rawValue] ?? []
        let latest = game.latestScore.flatMap { $0.level == selected ? $0 : nil }
        return VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { index in
                if index > 0 { Divider().overlay(theme.line.opacity(0.3)) }
                let isLatest = latest?.rankIndex == index
                scoreRow("#\(index + 1)", time: index < scores.count ? duration(scores[index]) : "—", latest: isLatest)
            }
            if let latest, latest.rankIndex == nil {
                Divider().overlay(theme.line.opacity(0.3))
                scoreRow("Latest · Outside top 5", time: duration(latest.seconds), latest: true)
            }
        }
        .background(theme.board)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func scoreRow(_ title: String, time: String, latest: Bool) -> some View {
        HStack {
            Text(title).font(.system(.subheadline, design: .monospaced))
            Spacer()
            if latest {
                Image(systemName: "clock.badge.checkmark").accessibilityLabel("Latest score")
            }
            Text(time).monospacedDigit()
        }
        .fontWeight(latest ? .heavy : .regular)
        .padding(.horizontal, 15).frame(minHeight: 39)
        .background(latest ? theme.highlight : .clear)
        .accessibilityElement(children: .combine)
    }

    private var reviewLinks: some View {
        HStack(spacing: 24) {
            Link("Privacy policy", destination: URL(string: "https://zhuhong.me/sudokuA/privacy.html")!)
            Link("Support", destination: URL(string: "https://zhuhong.me/sudokuA/")!)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(theme.accent)
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    private var dailyContent: some View {
        let today = game.daily.day
        let isToday = selectedDay == today
        let challenge = game.dailyChallenge(for: selectedDay)
        let selectedDate = DailyChallenge.date(for: selectedDay)
        return VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(game.streak) day streak")
                    .font(.title.bold())
                Spacer()
                if !isToday {
                    Button("Today") {
                        monthOffset = 0
                        selectedDay = today
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(theme.board, in: Capsule())
                }
            }

            archiveCalendar(today: today)

            HStack(spacing: 8) {
                metric(
                    isToday ? String(localized: "Total challenge time") : String(localized: "\(selectedDate.formatted(.dateTime.month(.abbreviated).day())) · Total challenge time"),
                    duration(game.totalTime(for: selectedDay)),
                    "timer"
                )
            }
            VStack(spacing: 5) {
                ForEach(Level.allCases) { level in
                    let round = challenge.rounds[level.rawValue]
                    let solved = round?.solved == true
                    let style = PlayStyle(level, scheme)
                    Button { act(.daily(level, day: selectedDay)) } label: {
                        HStack(spacing: 10) {
                            LevelMark(level: level, color: style.face).frame(width: 30, height: 30)
                            Text(level.title).font(.headline)
                            Spacer()
                            Text(round.map { $0.elapsed >= 1 || $0.solved ? duration(Int($0.elapsed)) : String(localized: "In progress") } ?? String(localized: "Play"))
                                .monospacedDigit().font(.subheadline)
                            Image(systemName: solved ? "checkmark.circle.fill" : "chevron.right").frame(width: 20)
                        }.padding(.horizontal, 10).frame(minHeight: 47)
                            .foregroundStyle(style.ink)
                            .background(style.board, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(solved)
                    .accessibilityIdentifier("daily-\(level.rawValue)")
                    .accessibilityValue(solved ? "Completed" : round != nil ? "In progress" : "Not started")
                }
            }
            if isToday {
                compactAction(game.checkedIn ? "Checked in" : "Check in", action: game.checkIn)
                    .disabled(!game.daily.canCheckIn || game.checkedIn)
                    .opacity(game.daily.canCheckIn && !game.checkedIn ? 1 : 0.6)
            }
            if challenge.completed > 0 {
                Button {
                    shareImage = ShareCardRenderer.image(for: game, day: selectedDay)
                } label: {
                    Label(isToday ? LocalizedStringKey("Share today's card") : LocalizedStringKey("Share card"), systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(theme.board, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            if isToday {
                ghostDuelCard(today: today)
            }
        }
    }

    @ViewBuilder
    private func ghostDuelCard(today: Int) -> some View {
        let matches = game.ghostStore.dailyMatches(today: today, salt: ghostSalt)
        let featured = game.ghostStore.featuredMatch(today: today, salt: ghostSalt)
        let activeMatch = matches.first(where: { $0.id == selectedGhostID }) ?? featured ?? matches.first
        let outcome = game.ghostStore.outcome(on: today)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.accent)
                Text("Past Self Duel")
                    .font(.subheadline.weight(.heavy))
                Spacer()
                if game.ghostStore.allReplays.filter({ $0.dayID < today }).count > 1 {
                    Button {
                        ghostSalt += 1
                        selectedGhostID = nil
                    } label: {
                        Image(systemName: "shuffle")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(theme.accent)
                            .frame(width: 28, height: 28)
                            .background(theme.field.opacity(0.65), in: Circle())
                    }
                    .accessibilityLabel("Shuffle past opponent")
                }
            }

            if let match = activeMatch {
                if matches.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(matches) { item in
                                let picked = item.id == match.id
                                Button {
                                    selectedGhostID = item.id
                                } label: {
                                    Text(item.shortChipTitle)
                                        .font(.system(size: 11, weight: .bold, design: .rounded))
                                        .foregroundStyle(picked ? theme.board : theme.ink.opacity(0.8))
                                        .padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(picked ? theme.accent : theme.field.opacity(0.7), in: Capsule())
                                }
                            }
                        }
                    }
                }

                let style = PlayStyle(match.replay.level, scheme)
                HStack(spacing: 10) {
                    LevelMark(level: match.replay.level, color: style.face).frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(match.milestoneTitle)
                            .font(.subheadline.weight(.bold))
                        Text("\(match.replay.completedAt.formatted(.dateTime.month(.abbreviated).day().year().hour().minute())) · \(duration(Int(match.replay.durationSeconds.rounded())))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(theme.ink.opacity(0.72))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        act(.ghostDuel(match))
                    } label: {
                        Text("Race")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(theme.board)
                            .padding(.horizontal, 14).frame(minHeight: 34)
                            .background(theme.ink, in: Capsule())
                    }
                }
                if let outcome {
                    Text(outcome.won
                         ? String(localized: "Today's match: won by \(duration(abs(outcome.ghostSeconds - outcome.mySeconds)))")
                         : String(localized: "Today's match finished · Rematch anytime"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accent)
                }
            } else {
                Text("Finish any puzzle today to archive your fastest run — race your past self from earlier days up to 1 year ago.")
                    .font(.caption)
                    .foregroundStyle(theme.ink.opacity(0.7))
            }
        }
        .padding(12)
        .background(theme.board, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line.opacity(0.35), lineWidth: 1) }
    }

    private func archiveCalendar(today: Int) -> some View {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let todayDate = DailyChallenge.date(for: today)
        let currentMonthStart = cal.date(from: cal.dateComponents([.year, .month], from: todayDate)) ?? todayDate
        let displayMonth = cal.date(byAdding: .month, value: monthOffset, to: currentMonthStart) ?? currentMonthStart
        let daysRange = cal.range(of: .day, in: .month, for: displayMonth) ?? 1..<31
        let firstWeekday = (cal.component(.weekday, from: displayMonth) - cal.firstWeekday + 7) % 7
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let rotatedSymbols = Array(symbols[(cal.firstWeekday - 1)...]) + Array(symbols[..<(cal.firstWeekday - 1)])
        let totalCells = firstWeekday + daysRange.count

        return VStack(spacing: 8) {
            HStack {
                Button { monthOffset -= 1 } label: {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.bold())
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Previous month")
                Spacer()
                Text(displayMonth.formatted(.dateTime.year().month(.wide)))
                    .font(.subheadline.weight(.bold))
                Spacer()
                Button { if monthOffset < 0 { monthOffset += 1 } } label: {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.bold())
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .disabled(monthOffset >= 0)
                .opacity(monthOffset >= 0 ? 0.3 : 1)
                .accessibilityLabel("Next month")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(rotatedSymbols.indices, id: \.self) { idx in
                    Text(rotatedSymbols[idx])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.ink.opacity(0.5))
                        .frame(height: 18)
                }
                ForEach(0..<totalCells, id: \.self) { slot in
                    if slot < firstWeekday {
                        Color.clear.frame(height: 36)
                    } else {
                        let dayNum = slot - firstWeekday + 1
                        let cellDate = cal.date(byAdding: .day, value: dayNum - 1, to: displayMonth) ?? displayMonth
                        let dayID = DailyChallenge.dayID(now: cellDate)
                        let isFuture = dayID > today
                        let isSelected = dayID == selectedDay
                        let completed = game.dailyCompletedCount(on: dayID)
                        let isComplete = completed >= 3 || game.checked(on: dayID)

                        Button {
                            selectedDay = dayID
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(dayNum)")
                                    .font(.system(size: 13, weight: isSelected || dayID == today ? .bold : .medium, design: .rounded).monospacedDigit())
                                    .foregroundStyle(
                                        isSelected ? theme.board :
                                        isFuture ? theme.ink.opacity(0.25) :
                                        dayID == today ? theme.accent : theme.ink
                                    )
                                HStack(spacing: 2) {
                                    if isComplete {
                                        Circle()
                                            .fill(isSelected ? theme.board : theme.accent)
                                            .frame(width: 5, height: 5)
                                    } else if completed > 0 {
                                        ForEach(0..<completed, id: \.self) { _ in
                                            Circle()
                                                .fill((isSelected ? theme.board : theme.accent).opacity(0.65))
                                                .frame(width: 3.5, height: 3.5)
                                        }
                                    } else {
                                        Color.clear.frame(width: 4, height: 5)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(
                                isSelected ? theme.ink :
                                (dayID == today ? theme.highlight.opacity(0.65) : .clear),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                        }
                        .disabled(isFuture)
                        .accessibilityLabel(cellDate.formatted(.dateTime.month(.wide).day()))
                        .accessibilityValue(isComplete ? "Completed" : completed > 0 ? "\(completed) of 3 complete" : "Not started")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
        .padding(12)
        .background(theme.board, in: RoundedRectangle(cornerRadius: 16))
    }

    private func metric(_ title: String, _ value: String, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(value, systemImage: icon)
                .font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
            Text(title).font(.caption)
        }
        .accessibilityElement(children: .combine)
        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
        .background(theme.board, in: RoundedRectangle(cornerRadius: 12))
    }

    private func compactAction(_ label: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
            Button(action: action) {
                Text(label).font(.headline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(theme.board)
                    .background(theme.ink, in: Capsule())
            }.frame(maxWidth: .infinity)
            Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
        }.frame(height: 46)
    }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
