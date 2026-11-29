import SwiftUI

enum PlayPanel: String, Identifiable {
    case newGame, records, daily
    var id: Self { self }
}

struct GameScreen: View {
    var game: Game
    let launching: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @State private var panel: PlayPanel?
    @State private var clearPrompt = false
    @State private var duel = false
    @State private var hinge: Bool?
    @State private var duelNotice = false
    @State private var ghostMatch: GhostMatch?
    @State private var ghostEmptyNotice = false
    @State private var hoveredCell: Int?
    @State private var lastKeyTap: (digit: Int, at: TimeInterval, mutated: Bool)?
    @AppStorage("sudoku.landscapeBoardRight") private var landscapeBoardRight = false
    private var level: Level { game.round?.puzzle.level ?? .medium }
    private var style: PlayStyle { PlayStyle(level, scheme) }
    private var interactive: Bool {
        !launching && panel == nil && !duel && ghostMatch == nil && !clearPrompt && !duelNotice && !ghostEmptyNotice && phase == .active
    }

    var body: some View {
        rootContent
            .foregroundStyle(style.ink).tint(style.accent).buttonStyle(.plain)
            .background { style.field.ignoresSafeArea() }
            .background { keyboardShortcuts }
            .onAppear {
                HapticEngine.shared.prepareAll()
                SoundEngine.shared.warmUp()
                game.onFeedback = { feedback, combo, unitCompleted in
                    HapticEngine.shared.play(feedback, combo: combo, unitCompleted: unitCompleted)
                    SoundEngine.shared.play(feedback, combo: combo, unitCompleted: unitCompleted)
                }
                game.onLockChanged = { locked in
                    HapticEngine.shared.playLock(locked: locked)
                    SoundEngine.shared.play(.note)
                }
                game.onCellSelected = {
                    HapticEngine.shared.playCellSelect()
                }
            }
            .task {
                #if DEBUG
                if let shot = UserDefaults.standard.string(forKey: "shotMode") {
                    await game.stageScreenshotDemo(shot)
                    if shot == "calendar" || shot == "dailyDonePanel" {
                        try? await Task.sleep(for: .milliseconds(400))
                        panel = .daily
                    }
                    return
                }
                #endif
                await game.openPreferredMode()
            }
            .onChange(of: !launching && phase == .active, initial: true) { _, active in game.scene(active: active) }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in game.refreshDay() }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in game.refreshDay() }
            .onChange(of: panel) { _, value in game.cover(value != nil || duel || ghostMatch != nil) }
            .background { HingeMonitor(state: $hinge) }
            .alert("Clear all entries?", isPresented: $clearPrompt) {
                Button("Cancel", role: .cancel) {}
                Button("Clear All", role: .destructive) { game.clearEntries() }
            } message: { Text("Your entries and notes will be cleared. The timer will keep running.") }
            .alert(hinge == nil ? "Head-to-head mode is only supported on iPhone Duo." : "Unfold your iPhone Duo to play.", isPresented: $duelNotice) { Button("OK") {} }
            .alert("No past records yet", isPresented: $ghostEmptyNotice) { Button("OK") {} } message: {
                Text("Finish any puzzle today to archive your fastest run — race your past self from earlier days up to 1 year ago.")
            }
            .fullScreenCover(isPresented: $duel, onDismiss: { game.cover(panel != nil || ghostMatch != nil) }) {
                DuelScreen(level: level)
            }
            .fullScreenCover(item: $ghostMatch, onDismiss: { game.cover(panel != nil || duel) }) { match in
                GhostDuelScreen(match: match, game: game, foldable: hinge == true)
            }
            .sheet(item: $panel) { item in
                GameDrawer(game: game, initial: item, current: level) { action in
                    panel = nil
                    Task {
                        switch action {
                        case .free(let next): await game.newGame(next)
                        case .daily(let next, let day): await game.playDaily(next, on: day)
                        case .resumeFree: await game.resumeFree()
                        case .ghostDuel(let match):
                            game.cover(true)
                            ghostMatch = match
                        }
                    }
                }
            }
    }

    private var rootContent: some View {
        NavigationStack {
            if #available(iOS 27.1, *) {
                ToolbarEdgeReader { vertical in surface(vertical: vertical) }
            } else {
                surface(vertical: false)
            }
        }
    }

    private var paperBackground: some View {
        PaperBackground(field: style.field, line: style.line)
            .equatable()
    }

    @ViewBuilder
    private var keyboardShortcuts: some View {
        if interactive, let r = game.round, !r.solved {
            Group {
                ForEach(1...9, id: \.self) { digit in
                    Button("") { game.enter(digit) }
                        .keyboardShortcut(KeyEquivalent(Character("\(digit)")), modifiers: [])
                }
                Button("") { game.enter(0) }.keyboardShortcut(.delete, modifiers: [])
                Button("") { game.enter(0) }.keyboardShortcut("0", modifiers: [])
                Button("") { game.togglePencil() }.keyboardShortcut("n", modifiers: [])
                Button("") { game.undo() }.keyboardShortcut("z", modifiers: .command)
                Button("") { game.moveSelection(rowDelta: -1, colDelta: 0) }.keyboardShortcut(.upArrow, modifiers: [])
                Button("") { game.moveSelection(rowDelta: 1, colDelta: 0) }.keyboardShortcut(.downArrow, modifiers: [])
                Button("") { game.moveSelection(rowDelta: 0, colDelta: -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { game.moveSelection(rowDelta: 0, colDelta: 1) }.keyboardShortcut(.rightArrow, modifiers: [])
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func surface(vertical: Bool) -> some View {
        // iPhone Duo 外屏/展开横屏（vertical == true）以及展开竖屏（hinge == true）均使用系统工具栏分组放置
        let useSystemToolbar = vertical || hinge == true
        return GeometryReader { geo in
            let size = geo.size
            let wide = size.width > size.height
            if let r = game.round, !game.loading {
                VStack(spacing: 4) {
                    header(r).padding(.horizontal, 14)
                    if wide {
                        HStack(spacing: 18) {
                            let boardWidth = max(1, min(size.width * 0.57, size.height - 100))
                            let dockHeight = max(42, min(84, (size.height - (vertical ? 112 : 141)) / 4))
                            if landscapeBoardRight {
                                VStack {
                                    Spacer(minLength: 0)
                                    dock(r, rail: useSystemToolbar, wide: true, keyHeight: dockHeight)
                                }
                                .padding(.bottom, vertical ? 24 : 0)
                                playfield(r).frame(width: boardWidth)
                            } else {
                                playfield(r).frame(width: boardWidth)
                                VStack {
                                    Spacer(minLength: 0)
                                    dock(r, rail: useSystemToolbar, wide: true, keyHeight: dockHeight)
                                }
                                .padding(.bottom, vertical ? 24 : 0)
                            }
                        }.padding(.horizontal, 14).frame(maxHeight: .infinity)
                    } else {
                        let reserved: CGFloat = useSystemToolbar ? 216 : 312
                        let maxBoard: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 620 : 540
                        Spacer(minLength: 0)
                        playfield(r).frame(width: max(1, min(maxBoard, size.width - 24, size.height - reserved)))
                        Spacer(minLength: 0)
                        dock(r, rail: useSystemToolbar, wide: false, keyHeight: 50)
                    }
                    if game.saveFailed { Text("Progress could not be saved.").font(.caption) }
                }.padding(.top, 4)
            } else {
                ProgressView("Making your puzzle…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background { paperBackground }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(useSystemToolbar ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            if #available(iOS 27.1, *), useSystemToolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { game.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .disabled(game.paused || game.round?.history.isEmpty != false || game.round?.solved == true)
                }.axisBehavior(.verticalPreferred)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { game.togglePencil() } label: { Label("Notes", systemImage: game.round?.pencil == true ? "pencil.circle.fill" : "pencil") }
                        .disabled(game.paused || game.round == nil || game.round?.solved == true)
                }.axisBehavior(.verticalPreferred)
                ToolbarItem(placement: .topBarTrailing) {
                    clearButton
                }.axisBehavior(.verticalPreferred)
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { panel = .newGame } label: { Label("Free play", systemImage: "square.grid.3x3") }
                }.axisBehavior(.verticalPreferred)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { panel = .daily } label: { Label("Daily challenge", systemImage: "calendar") }
                }.axisBehavior(.verticalPreferred)
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: startGhostDuel) { Label("Past Self", systemImage: "clock.arrow.circlepath") }
                }.axisBehavior(.verticalPreferred)
                if foldable {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: startDuel) { Label("Head to head", systemImage: "square.split.1x2") }
                    }.axisBehavior(.verticalPreferred)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { panel = .records } label: { Label("Top scores", systemImage: "trophy") }
                }.axisBehavior(.verticalPreferred)
            }
        }
    }

    private func header(_ r: Round) -> some View {
        HStack(spacing: 8) {
            if game.isDaily {
                headerTitle
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Daily challenge")
                    .accessibilityValue(level.title)
                    .accessibilityIdentifier("new-game")
            } else {
                Button { panel = .newGame } label: {
                    headerTitle
                }
                .accessibilityLabel("Choose difficulty")
                .accessibilityValue(level.title)
                .accessibilityIdentifier("new-game")
            }
            Spacer(minLength: 4)

            // 普通 iPhone：时光对战与每日挑战挪到计时左边（无边框）
            if !foldable {
                ghostDuelHeaderButton
                Button { panel = .daily } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "calendar").font(.system(size: 21, weight: .medium))
                            .foregroundStyle(style.accent)
                        HStack(spacing: 3) {
                            ForEach(Level.allCases) { lvl in
                                let solved = game.daily.rounds[lvl.rawValue]?.solved == true
                                Circle()
                                    .fill(solved ? PlayStyle(lvl, scheme).face : style.line.opacity(0.28))
                                    .frame(width: 4, height: 4)
                            }
                        }
                    }
                    .frame(width: 42, height: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Daily challenge")
            }
            if !r.solved {
                Button { game.togglePause() } label: {
                    HStack(spacing: 9) {
                        timer
                        Rectangle().fill(style.line.opacity(0.6)).frame(width: 1, height: 17)
                        Image(systemName: game.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 17)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 44)
                    .background(game.paused ? style.highlight : style.board, in: RoundedRectangle(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(style.line.opacity(0.65)) }
                }
                .accessibilityLabel(game.paused ? "Resume timer" : "Pause")
                .accessibilityValue(duration(Int(game.time)))
            }
        }
    }

    private var headerTitle: some View {
        HStack(spacing: 9) {
            LevelMark(level: level, color: style.face).frame(width: 39, height: 39)
            VStack(alignment: .leading, spacing: 1) {
                if let activeDay = game.activeDailyDay {
                    if activeDay < game.daily.day {
                        Text(DailyChallenge.date(for: activeDay).formatted(.dateTime.month(.abbreviated).day()))
                            .font(.caption.weight(.semibold)).foregroundStyle(style.accent)
                    } else {
                        Text("Daily challenge").font(.caption.weight(.semibold)).foregroundStyle(style.accent)
                    }
                }
                Text(level.title).font(.system(size: 31, weight: .heavy, design: .rounded)).tracking(-1)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if !game.isDaily {
                Image(systemName: "chevron.down").font(.caption.bold())
            }
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private var timer: some View {
        if game.clockRunning {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(duration(Int(game.time))).font(.system(.subheadline, design: .monospaced).weight(.semibold))
            }
        } else {
            Text(duration(Int(game.time))).font(.system(.subheadline, design: .monospaced).weight(.semibold))
        }
    }

    private func playfield(_ r: Round) -> some View {
        let correct = r.marks.values.indices.filter { r.marks.values[$0] == r.puzzle.solution[$0] }.count
        let given = r.puzzle.clues.filter { $0 != 0 }.count
        let total = max(1, 81 - given)
        return VStack(spacing: 9) {
            HStack(spacing: 10) {
                Text(r.solved ? "Puzzle complete!" : "\(81 - correct) to go")
                    .font(.system(.subheadline, design: .rounded, weight: .bold)).fixedSize()
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(style.line.opacity(0.23))
                        Capsule().fill(style.accent)
                            .frame(width: geo.size.width * CGFloat(max(0, correct - given)) / CGFloat(total))
                    }
                }.frame(height: 5).accessibilityHidden(true)
            }.padding(.horizontal, 4)
            ZStack {
                SudokuBoard(
                    round: r,
                    ink: style,
                    hovered: hoveredCell,
                    lockedDigit: game.lockedDigit,
                    popCell: game.lastPlacedCell,
                    popNonce: game.lastPlacedNonce,
                    select: game.tapCell
                )
                    .overlay {
                        if !game.paused && !r.solved && interactive {
                            PencilPad(
                                clues: r.puzzle.clues,
                                write: game.write,
                                notes: r.pencil,
                                inkColor: UIColor(style.accent),
                                onHover: { hoveredCell = $0 },
                                onToggleNotes: game.togglePencil
                            )
                            .id(r.puzzle.clues)
                        }
                    }
                    .opacity(game.paused ? 0 : 1).accessibilityHidden(game.paused)
                    .allowsHitTesting(!game.paused && !r.solved)
                if game.paused {
                    VStack(spacing: 16) {
                        LevelMark(level: level, color: style.face).frame(width: 70, height: 70)
                        Text("Paused").font(.system(.largeTitle, design: .rounded, weight: .heavy))
                        HStack(spacing: 10) {
                            Button("Resume") { game.togglePause() }
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(style.board).background(style.ink, in: Capsule())
                            Button("Start Over") { game.startOver() }
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(style.ink).background(style.highlight, in: Capsule())
                        }.font(.subheadline.bold())
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .background(style.board).clipShape(RoundedRectangle(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(style.line, lineWidth: 2) }
            .background { RoundedRectangle(cornerRadius: 13).fill(style.line.opacity(0.65)).offset(y: 4) }
        }
    }

    private func dock(_ r: Round, rail: Bool, wide: Bool, keyHeight: CGFloat = 44) -> some View {
        VStack(spacing: 6) {
            if r.solved {
                HStack(spacing: 8) {
                    LevelMark(level: level, color: style.face).frame(width: 34, height: 34)
                    Text(duration(Int(r.elapsed))).font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit())
                }
                .padding(.horizontal, 15).padding(.vertical, 6)
                .background(style.highlight, in: Capsule())
                .overlay { if r.personalBest == true { RecordBurst() } }
                if let nextDaily = game.nextUnsolvedDailyLevel(after: r.puzzle.level) {
                    Button {
                        let targetDay = game.activeDailyDay ?? game.daily.day
                        Task { await game.playDaily(nextDaily, on: targetDay) }
                    } label: {
                        Text("Next: \(nextDaily.title)")
                    }.font(.title2.bold()).frame(minHeight: 44)
                } else if game.isDaily {
                    if !game.isPlayingPastDaily && game.checkedIn {
                        Label(String(localized: "Checked in · \(game.streak)d"), systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(style.accent)
                    }
                    Button(!game.isPlayingPastDaily && game.daily.canCheckIn && !game.checkedIn ? LocalizedStringKey("Go check in") : LocalizedStringKey("Daily challenge")) {
                        panel = .daily
                    }.font(.title2.bold()).frame(minHeight: 44)
                } else {
                    Button("Next Round") {
                        panel = .newGame
                    }.font(.title2.bold()).frame(minHeight: 44)
                }
            } else {
                if !rail {
                    HStack(spacing: 4) {
                        tool("Undo", "arrow.uturn.backward", active: false, action: game.undo)
                            .disabled(r.history.isEmpty || game.paused).opacity(r.history.isEmpty || game.paused ? 0.45 : 1)
                        tool("Notes", "pencil", active: r.pencil, action: game.togglePencil)
                            .accessibilityValue(r.pencil ? "On" : "Off").disabled(game.paused).opacity(game.paused ? 0.45 : 1)
                        clearButton.opacity(game.paused ? 0.45 : 1)
                        Divider().frame(height: 20)
                        freePlayButton
                        if foldable {
                            tool("Daily", "calendar", active: game.isDaily) { panel = .daily }
                                .accessibilityLabel("Daily challenge")
                            ghostDuelDockButton
                            duelButton
                        }
                        rankingsButton
                    }
                }
                let columns = wide ? 3 : 5
                ForEach(0..<(wide ? 4 : 2), id: \.self) { row in
                    HStack(spacing: 7) {
                        ForEach(1...columns, id: \.self) { column in
                            let digit = row * columns + column
                            if digit <= 10 {
                                keypadButton(digit: digit, round: r, keyHeight: keyHeight)
                            }
                        }
                    }.padding(.bottom, 3)
                }
            }
        }
        .frame(maxWidth: 490)
        .padding(.horizontal, 16).padding(.bottom, 9)
        .frame(maxWidth: .infinity)
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            if drag.translation.height < -32 && abs(drag.translation.width) < -drag.translation.height {
                panel = game.isDaily ? .daily : .newGame
            }
        })
    }

    private func keypadButton(digit: Int, round r: Round, keyHeight: CGFloat) -> some View {
        let count = digit == 10 ? 0 : r.marks.values.indices.filter {
            r.marks.values[$0] == digit && r.puzzle.solution[$0] == digit
        }.count
        let remaining = max(0, 9 - count)
        let isLocked = digit < 10 && game.lockedDigit == digit
        let digitSize: CGFloat = keyHeight >= 58 ? 26 : 22
        return Button {
            handleKeyTap(digit: digit, isLocked: isLocked)
        } label: {
            Group {
                if digit == 10 {
                    Image(systemName: "delete.left").font(.title3.bold())
                } else {
                    VStack(spacing: 0) {
                        Text(String(digit))
                            .font(.system(size: digitSize, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        if remaining > 0 {
                            Text("\(remaining)")
                                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(
                                    isLocked
                                        ? style.board.opacity(0.78)
                                        : (remaining == 1 ? style.accent.opacity(0.92) : style.ink.opacity(0.42))
                                )
                                .lineLimit(1)
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(style.ink.opacity(0.45))
                                .frame(height: 12)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: keyHeight)
            .overlay(alignment: .topTrailing) {
                if isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .bold))
                        .padding(5)
                }
            }
            .foregroundStyle(isLocked ? style.board : style.ink)
        }
        .buttonStyle(KeyStyle(style: style, locked: isLocked))
        .highPriorityGesture(
            LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                if digit < 10 && count < 9 && !game.paused {
                    lastKeyTap = nil
                    game.toggleLock(digit)
                }
            }
        )
        .disabled(count == 9 || game.paused)
        .opacity(count == 9 || game.paused ? 0.4 : 1)
        .accessibilityLabel(digit == 10 ? "Erase" : "Digit \(digit)")
        .accessibilityValue(isLocked ? "Locked" : (digit < 10 ? "\(remaining) left" : ""))
        .accessibilityHint(digit < 10 ? "Double-tap or hold to lock for rapid fill" : "")
        .accessibilityIdentifier("key-\(digit)")
    }

    private func handleKeyTap(digit: Int, isLocked: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if digit == 10 {
            lastKeyTap = nil
            if game.lockedDigit != nil { game.clearLock() }
            else { game.enter(0) }
        } else if isLocked {
            lastKeyTap = nil
            game.clearLock()
        } else if game.lockedDigit != nil {
            lastKeyTap = nil
            game.toggleLock(digit)
        } else if let prev = lastKeyTap, prev.digit == digit, now - prev.at < 0.48 {
            lastKeyTap = nil
            if prev.mutated {
                game.revertLastStepForLock()
            }
            game.toggleLock(digit)
        } else {
            let before = game.round?.marks
            game.enter(digit)
            let mutated = game.round?.marks != before && game.round?.solved != true
            lastKeyTap = (digit, now, mutated)
        }
    }

    private var freePlayButton: some View {
        Button { panel = .newGame } label: {
            Image(systemName: "square.grid.3x3").font(.body.weight(.medium))
                .foregroundStyle(game.isDaily ? style.ink : style.accent)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Free play")
    }

    private var clearButton: some View {
        Button { clearPrompt = true } label: {
            Label("Clear", systemImage: "arrow.counterclockwise")
                .labelStyle(.iconOnly)
                .frame(minWidth: 32, minHeight: 44)
        }
        .accessibilityLabel("Clear all entries")
        .disabled(game.paused || game.round?.solved != false)
    }

    /// 只有 iPhone Duo 这类带铰链的机器显示对战；普通 iPhone 读不到铰链
    private var foldable: Bool { hinge != nil }

    private func startDuel() {
        if hinge == true { game.cover(true); duel = true } else { duelNotice = true }
    }

    private func startGhostDuel() {
        if let match = game.ghostStore.featuredMatch(today: game.daily.day) {
            game.cover(true)
            ghostMatch = match
        } else {
            ghostEmptyNotice = true
        }
    }

    private var ghostDuelHeaderButton: some View {
        let available = game.ghostStore.featuredMatch(today: game.daily.day) != nil
        let unplayed = available && !game.ghostStore.hasPlayedToday(today: game.daily.day)
        return Button(action: startGhostDuel) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(available ? style.accent : style.ink.opacity(0.45))
                if unplayed {
                    Circle()
                        .fill(style.accent)
                        .frame(width: 6, height: 6)
                        .offset(x: 2, y: -2)
                }
            }
            .frame(width: 38, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Past Self Duel")
        .accessibilityIdentifier("ghost-duel")
    }

    private var ghostDuelDockButton: some View {
        Button(action: startGhostDuel) {
            Image(systemName: "clock.arrow.circlepath").font(.body.weight(.medium))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Past Self Duel")
        .accessibilityIdentifier("ghost-duel")
    }

    private var duelButton: some View {
        Button(action: startDuel) {
            Image(systemName: "square.split.1x2").font(.body.weight(.medium))
                .frame(width: 46, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Head to head")
    }

    private var rankingsButton: some View {
        Button { panel = .records } label: {
            Image(systemName: "trophy").font(.body.weight(.medium))
                .frame(width: 50, height: 44).contentShape(Rectangle())
        }.accessibilityLabel("Top scores")
    }

    private func tool(_ name: LocalizedStringKey, _ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon).font(.system(.subheadline, design: .rounded, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.78).frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? style.highlight : .clear, in: Capsule())
        }
    }
}

@available(iOS 27.1, *)
private struct ToolbarEdgeReader<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) var edge
    @ViewBuilder var content: (Bool) -> Content
    var body: some View { content(edge != nil) }
}

struct PaperBackground: View, Equatable {
    let field: Color
    let line: Color

    var body: some View {
        ZStack {
            field
            Canvas { context, size in
                var dots = Path()
                for y in stride(from: 5.0, to: size.height, by: 16) {
                    for x in stride(from: 5.0, to: size.width, by: 16) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.4, height: 1.4))
                    }
                }
                context.fill(dots, with: .color(line.opacity(0.23)))
            }
            .drawingGroup()
            .accessibilityHidden(true)
        }
        .ignoresSafeArea()
    }
}

