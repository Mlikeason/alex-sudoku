import SwiftUI

#if DEBUG
enum GhostDemoMode: String {
    case play, pip, win
}
#endif

private enum PipCorner: CaseIterable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing
}

struct GhostDuelScreen: View {
    let match: GhostMatch
    var game: Game
    let foldable: Bool
    var forceDuoLayout: Bool = false
    #if DEBUG
    var demoMode: GhostDemoMode? = nil
    #endif

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var puzzle: Puzzle?
    @State private var round: Round?
    @State private var elapsed: TimeInterval = 0
    @State private var started: TimeInterval?
    @State private var paused = false
    @State private var clearPrompt = false
    @State private var lockedDigit: Int?
    @State private var hoveredCell: Int?
    @State private var lastPlacedCell: Int?
    @State private var lastPlacedNonce = 0
    @State private var comboCount = 0
    @State private var lastComboAt: TimeInterval = 0
    @State private var lastKeyTap: (digit: Int, at: TimeInterval, mutated: Bool)?

    @State private var pipExpanded = false
    @State private var pipCorner: PipCorner = .topTrailing
    @State private var pipDragOffset: CGSize = .zero
    @State private var ghostLifted = false
    @State private var wasTrailing: Bool?
    @State private var overtakeBanner: String?
    @State private var shareImage: UIImage?
    @State private var recordedOutcome = false

    private var level: Level { match.replay.level }
    private var style: PlayStyle { PlayStyle(level, scheme) }
    private var ghostTint: Color {
        (scheme == .dark || level == .hard)
            ? Color(red: 96 / 255, green: 214 / 255, blue: 200 / 255)
            : Color(red: 28 / 255, green: 132 / 255, blue: 124 / 255)
    }

    private var currentTime: TimeInterval {
        elapsed + (started.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0)
    }

    private var running: Bool {
        !paused && phase == .active && round != nil && round?.solved == false
    }

    private var pastDateFormatted: String {
        match.replay.completedAt.formatted(.dateTime.month(.abbreviated).day().year().hour().minute())
    }

    private var pastShortDateTime: String {
        match.replay.completedAt.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).hour().minute())
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: running ? 0.1 : 60)) { _ in
            let nowElapsed = (round?.solved == true ? round?.elapsed : nil) ?? currentTime
            let r = round
            let activeClues = r?.puzzle.clues ?? Array(repeating: 0, count: 81)
            let ghost = GhostPlayback.snapshot(replay: match.replay, clues: activeClues, at: nowElapsed)
            let myCorrect = r.map { rd in
                rd.marks.values.indices.filter { rd.marks.values[$0] == rd.puzzle.solution[$0] }.count
            } ?? 0
            let myRemaining = max(0, 81 - myCorrect)
            let lead = ghost.remainingCount - myRemaining

            GeometryReader { geo in
                let wide = geo.size.width > geo.size.height
                let isDuoStage = (forceDuoLayout || foldable || min(geo.size.width, geo.size.height) >= 600) && geo.size.width >= 520
                ZStack {
                    PaperBackground(field: style.field, line: style.line).equatable()
                    if let r {
                        if isDuoStage {
                            duoStage(r: r, ghost: ghost, myRemaining: myRemaining, ghostRemaining: ghost.remainingCount, lead: lead, nowElapsed: nowElapsed, size: geo.size, wide: wide)
                        } else {
                            compactStage(r: r, ghost: ghost, myRemaining: myRemaining, ghostRemaining: ghost.remainingCount, lead: lead, nowElapsed: nowElapsed, size: geo.size, wide: wide)
                        }
                    } else {
                        ProgressView("Making your puzzle…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .overlay(alignment: .top) {
                    if let banner = overtakeBanner {
                        overtakePill(banner)
                            .padding(.top, 56)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .onChange(of: lead) { _, newLead in
                    handleLeadChange(newLead, solved: round?.solved == true)
                }
            }
        }
        .foregroundStyle(style.ink)
        .tint(style.accent)
        .buttonStyle(.plain)
        .onAppear {
            HapticEngine.shared.prepareAll()
            SoundEngine.shared.warmUp()
        }
        .task { await prepareMatch() }
        .onChange(of: running, initial: true) { _, active in
            if active {
                started = started ?? ProcessInfo.processInfo.systemUptime
            } else if let s = started {
                elapsed += ProcessInfo.processInfo.systemUptime - s
                started = nil
            }
        }
        .alert("Clear all entries?", isPresented: $clearPrompt) {
            Button("Cancel", role: .cancel) {}
            Button("Clear All", role: .destructive) { clearEntries() }
        } message: {
            Text("Your entries and notes will be cleared. The timer will keep running.")
        }
        .sheet(isPresented: Binding(get: { shareImage != nil }, set: { if !$0 { shareImage = nil } })) {
            if let image = shareImage {
                ActivitySheet(items: [image])
                    .ignoresSafeArea()
            }
        }
    }

    // MARK: - Layout A: Ordinary iPhone (Zero-occlusion top PK strip + draggable corner PiP)

    @ViewBuilder
    private func compactStage(
        r: Round,
        ghost: GhostSnapshot,
        myRemaining: Int,
        ghostRemaining: Int,
        lead: Int,
        nowElapsed: TimeInterval,
        size: CGSize,
        wide: Bool
    ) -> some View {
        VStack(spacing: 6) {
            compactHeader(r: r, nowElapsed: nowElapsed)
                .padding(.horizontal, 14)

            if !r.solved {
                compactRaceBar(
                    ghost: ghost,
                    myRemaining: myRemaining,
                    ghostRemaining: ghostRemaining,
                    lead: lead
                )
                .padding(.horizontal, 14)
            }

            if wide {
                let boardWidth = max(1, min(size.width * 0.52, size.height - 134))
                HStack(spacing: 14) {
                    boardWithPiP(r: r, ghost: ghost, ghostRemaining: ghostRemaining, side: boardWidth)
                    VStack {
                        Spacer(minLength: 0)
                        dock(r: r, ghost: ghost, nowElapsed: nowElapsed, wide: true, keyHeight: max(40, min(68, (size.height - 150) / 4)))
                    }
                }
                .padding(.horizontal, 14)
                .frame(maxHeight: .infinity)
            } else {
                let reserved: CGFloat = r.solved ? 240 : 350
                let boardSide = max(1, min(520, size.width - 24, size.height - reserved))
                Spacer(minLength: 0)
                boardWithPiP(r: r, ghost: ghost, ghostRemaining: ghostRemaining, side: boardSide)
                Spacer(minLength: 0)
                dock(r: r, ghost: ghost, nowElapsed: nowElapsed, wide: false, keyHeight: 48)
            }
        }
        .padding(.top, 4)
    }

    private func compactHeader(r: Round, nowElapsed: TimeInterval) -> some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.bold())
                    .frame(width: 40, height: 40)
                    .background(style.board, in: Circle())
                    .overlay { Circle().strokeBorder(style.line.opacity(0.45), lineWidth: 1) }
            }
            .accessibilityLabel("Close")

            LevelMark(level: level, color: style.face).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(match.milestoneTitle)
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                Text("\(pastShortDateTime) · \(level.title)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ghostTint)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !r.solved {
                pauseClockPill(nowElapsed: nowElapsed)
            }
        }
    }

    private func compactRaceBar(ghost: GhostSnapshot, myRemaining: Int, ghostRemaining: Int, lead: Int) -> some View {
        let total = max(1, ghost.totalBlanks)
        let myProgress = CGFloat(max(0, total - myRemaining)) / CGFloat(total)
        let ghostProgress = CGFloat(max(0, total - ghostRemaining)) / CGFloat(total)

        return HStack(spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                    pipExpanded.toggle()
                }
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    GhostMiniGrid(
                        snapshot: ghost,
                        ink: style,
                        ghostColor: ghostTint,
                        showGridLines: false
                    )
                    .frame(width: 44, height: 44)
                    .background(style.field.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(ghostTint.opacity(0.6), lineWidth: 1.2) }

                    Image(systemName: pipExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(style.board)
                        .padding(3)
                        .background(ghostTint, in: Circle())
                        .offset(x: 3, y: 3)
                }
            }
            .accessibilityLabel(pipExpanded ? "Hide mini preview" : "Expand mini preview")

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Remaining")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(style.ink.opacity(0.5))
                    HStack(spacing: 3) {
                        Text("You")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(style.ink.opacity(0.7))
                        Text("\(myRemaining)")
                            .font(.system(size: 16, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(style.accent)
                            .contentTransition(.numericText())
                    }
                    Text("vs")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(style.ink.opacity(0.4))
                    HStack(spacing: 3) {
                        Text("Past")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(style.ink.opacity(0.7))
                        Text("\(ghostRemaining)")
                            .font(.system(size: 16, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(ghostTint)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 2)
                    leadBadge(lead: lead, ghostFinished: ghost.finished)
                }

                VStack(spacing: 3) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(style.line.opacity(0.2))
                            Capsule().fill(style.accent)
                                .frame(width: g.size.width * min(1, max(0, myProgress)))
                        }
                    }.frame(height: 4.5)

                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(style.line.opacity(0.18))
                            Capsule().fill(ghostTint.opacity(0.85))
                                .frame(width: g.size.width * min(1, max(0, ghostProgress)))
                        }
                    }.frame(height: 4.5)
                }
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(style.board, in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(style.line.opacity(0.45), lineWidth: 1) }
    }

    private func boardWithPiP(r: Round, ghost: GhostSnapshot, ghostRemaining: Int, side: CGFloat) -> some View {
        ZStack {
            activeBoardView(r: r)
                .frame(width: side, height: side)

            if pipExpanded && !r.solved && !paused {
                pipWindow(ghost: ghost, ghostRemaining: ghostRemaining, containerSide: side)
            }
        }
        .frame(width: side, height: side)
    }

    private func pipWindow(ghost: GhostSnapshot, ghostRemaining: Int, containerSide: CGFloat) -> some View {
        let cardW: CGFloat = 122
        let cardH: CGFloat = 148
        let pad: CGFloat = 8
        let maxX = max(0, (containerSide - cardW) / 2 - pad)
        let maxY = max(0, (containerSide - cardH) / 2 - pad)
        let baseX: CGFloat = (pipCorner == .topLeading || pipCorner == .bottomLeading) ? -maxX : maxX
        let baseY: CGFloat = (pipCorner == .topLeading || pipCorner == .topTrailing) ? -maxY : maxY

        return VStack(spacing: 5) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(pastShortDateTime)
                        .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(style.ink.opacity(0.65))
                        .lineLimit(1)
                    Text("\(ghostRemaining) left")
                        .font(.system(size: 11.5, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(ghostTint)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82)) {
                        pipExpanded = false
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(style.ink.opacity(0.55))
                }
                .accessibilityLabel("Hide mini preview")
            }

            GhostMiniGrid(
                snapshot: ghost,
                ink: style,
                ghostColor: ghostTint,
                showGridLines: true
            )
            .frame(width: 104, height: 104)
            .background(style.board.opacity(0.9), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(ghostTint.opacity(0.5), lineWidth: 1) }
        }
        .padding(8)
        .frame(width: cardW, height: cardH)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .background(style.board.opacity(0.75), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ghostTint.opacity(0.65), lineWidth: 1.4) }
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .offset(x: baseX + pipDragOffset.width, y: baseY + pipDragOffset.height)
        .gesture(
            DragGesture()
                .onChanged { value in
                    pipDragOffset = value.translation
                }
                .onEnded { value in
                    let finalX = baseX + value.translation.width
                    let finalY = baseY + value.translation.height
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78)) {
                        if finalX < 0 && finalY < 0 { pipCorner = .topLeading }
                        else if finalX >= 0 && finalY < 0 { pipCorner = .topTrailing }
                        else if finalX < 0 && finalY >= 0 { pipCorner = .bottomLeading }
                        else { pipCorner = .bottomTrailing }
                        pipDragOffset = .zero
                    }
                }
        )
        .transition(.scale(scale: 0.85).combined(with: .opacity))
    }

    // MARK: - Layout B: Redesigned iPhone Duo Unfolded (Upright Layered Asymmetric Paper Desk)

    @ViewBuilder
    private func duoStage(
        r: Round,
        ghost: GhostSnapshot,
        myRemaining: Int,
        ghostRemaining: Int,
        lead: Int,
        nowElapsed: TimeInterval,
        size: CGSize,
        wide: Bool
    ) -> some View {
        VStack(spacing: 8) {
            duoTopHud(r: r, ghost: ghost, myRemaining: myRemaining, ghostRemaining: ghostRemaining, lead: lead, nowElapsed: nowElapsed)
                .padding(.horizontal, 16)

            if wide {
                duoLandscapeStage(r: r, ghost: ghost, myRemaining: myRemaining, ghostRemaining: ghostRemaining, nowElapsed: nowElapsed, size: size)
                    .padding(.horizontal, 16)
            } else {
                duoPortraitStage(r: r, ghost: ghost, myRemaining: myRemaining, ghostRemaining: ghostRemaining, nowElapsed: nowElapsed, size: size)
                    .padding(.horizontal, 14)
            }
        }
        .padding(.top, 6)
    }

    private func duoTopHud(
        r: Round,
        ghost: GhostSnapshot,
        myRemaining: Int,
        ghostRemaining: Int,
        lead: Int,
        nowElapsed: TimeInterval
    ) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.bold())
                    .frame(width: 40, height: 40)
                    .background(style.board, in: Circle())
                    .overlay { Circle().strokeBorder(style.line.opacity(0.45), lineWidth: 1) }
            }
            .accessibilityLabel("Close")

            LevelMark(level: level, color: style.face).frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("vs. \(match.milestoneTitle)")
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                Text("\(pastDateFormatted) · \(level.title)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ghostTint)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            HStack(spacing: 10) {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 5) {
                        Text("You \(myRemaining)")
                            .font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(style.accent)
                        Text("·")
                            .foregroundStyle(style.ink.opacity(0.4))
                        Text("Past \(ghostRemaining)")
                            .font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(ghostTint)
                    }
                    .fixedSize()
                    leadBadge(lead: lead, ghostFinished: ghost.finished)
                        .fixedSize()
                }

                if !r.solved {
                    pauseClockPill(nowElapsed: nowElapsed)
                        .fixedSize()
                }
            }
        }
    }

    private func duoPortraitStage(
        r: Round,
        ghost: GhostSnapshot,
        myRemaining: Int,
        ghostRemaining: Int,
        nowElapsed: TimeInterval,
        size: CGSize
    ) -> some View {
        VStack(spacing: 8) {
            GeometryReader { stageGeo in
                let w = stageGeo.size.width
                let h = stageGeo.size.height
                let ghostW = max(148, min(w * 0.45, h * 0.47))
                let ghostCardH = ghostW + 40
                let mySide = max(210, min(w * 0.72, h - 22))

                ZStack(alignment: .topLeading) {
                    // 背景层（右上）：轻微斜放的老纸片历史棋盘，支持轻点翻到最前预览
                    duoGhostCard(ghost: ghost, ghostRemaining: ghostRemaining, width: ghostW)
                        .rotationEffect(.degrees(ghostLifted ? 0 : 1.8))
                        .position(x: w - ghostW / 2 - 4, y: ghostCardH / 2 + 2)
                        .zIndex(ghostLifted ? 3 : 1)
                        .onTapGesture {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                                ghostLifted.toggle()
                            }
                        }

                    // 前景层（左下）：你的主棋盘与手写板，自然压住历史棋盘左下角约 28~36pt
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("You")
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .foregroundStyle(style.board)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(style.accent, in: Capsule())
                            Text("\(myRemaining) left")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(style.ink)
                        }
                        activeBoardView(r: r)
                            .frame(width: mySide, height: mySide)
                    }
                    .frame(width: mySide, alignment: .leading)
                    .position(x: mySide / 2 + 4, y: h - mySide / 2 - 12)
                    .zIndex(2)
                }
                .frame(width: w, height: h)
            }
            .frame(maxHeight: .infinity)

            dock(r: r, ghost: ghost, nowElapsed: nowElapsed, wide: false, keyHeight: 48)
        }
    }

    private func duoLandscapeStage(
        r: Round,
        ghost: GhostSnapshot,
        myRemaining: Int,
        ghostRemaining: Int,
        nowElapsed: TimeInterval,
        size: CGSize
    ) -> some View {
        GeometryReader { stageGeo in
            let w = stageGeo.size.width
            let h = stageGeo.size.height
            let mySide = max(210, min(w * 0.57, h - 34))
            let rightW = max(180, w - mySide + 24)
            let ghostSide = max(140, min(rightW - 18, h * 0.44))

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    VStack(spacing: 10) {
                        duoGhostCard(ghost: ghost, ghostRemaining: ghostRemaining, width: ghostSide)
                            .rotationEffect(.degrees(ghostLifted ? 0 : 1.4))
                            .offset(x: -14)
                            .onTapGesture {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                                    ghostLifted.toggle()
                                }
                            }
                        Spacer(minLength: 0)
                        dock(
                            r: r,
                            ghost: ghost,
                            nowElapsed: nowElapsed,
                            wide: true,
                            keyHeight: max(38, min(54, (h - ghostSide - 120) / 4))
                        )
                        .frame(maxWidth: rightW - 8)
                    }
                    .frame(width: rightW)
                }
                .zIndex(ghostLifted ? 3 : 1)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text("You")
                            .font(.system(size: 12, weight: .heavy, design: .rounded))
                            .foregroundStyle(style.board)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(style.accent, in: Capsule())
                        Text("\(myRemaining) left")
                            .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(style.ink)
                    }
                    activeBoardView(r: r)
                        .frame(width: mySide, height: mySide)
                }
                .frame(width: mySide)
                .zIndex(2)
            }
            .frame(width: w, height: h)
        }
    }

    private func duoGhostCard(ghost: GhostSnapshot, ghostRemaining: Int, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(pastShortDateTime)
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(style.ink.opacity(0.72))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("\(ghostRemaining) left")
                    .font(.system(size: 11.5, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(style.board)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(ghostTint, in: Capsule())
            }

            GhostMiniGrid(
                snapshot: ghost,
                ink: style,
                ghostColor: ghostTint,
                showGridLines: true
            )
            .frame(width: width - 16, height: width - 16)
            .background(style.field.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(ghostTint.opacity(0.45), lineWidth: 1) }
        }
        .padding(8)
        .frame(width: width)
        .background(style.board.opacity(0.95), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(ghostTint.opacity(0.65), lineWidth: 1.5) }
        .shadow(color: .black.opacity(0.18), radius: 10, x: -2, y: 5)
    }

    // MARK: - Shared Active Board, Tools, Keypad & Overlay

    private func activeBoardView(r: Round) -> some View {
        ZStack {
            SudokuBoard(
                round: r,
                ink: style,
                hovered: hoveredCell,
                lockedDigit: lockedDigit,
                popCell: lastPlacedCell,
                popNonce: lastPlacedNonce,
                select: tapCell
            )
            .overlay {
                if !paused && !r.solved && phase == .active {
                    PencilPad(
                        clues: r.puzzle.clues,
                        write: write,
                        notes: r.pencil,
                        inkColor: UIColor(style.accent),
                        onHover: { hoveredCell = $0 },
                        onToggleNotes: togglePencil
                    )
                    .id(r.puzzle.clues)
                }
            }
            .opacity(paused ? 0 : 1)
            .allowsHitTesting(!paused && !r.solved)

            if paused {
                VStack(spacing: 14) {
                    LevelMark(level: level, color: style.face).frame(width: 62, height: 62)
                    Text("Paused").font(.system(.title, design: .rounded, weight: .heavy))
                    Button("Resume") { paused = false }
                        .font(.subheadline.bold())
                        .padding(.horizontal, 18).frame(minHeight: 42)
                        .foregroundStyle(style.board).background(style.ink, in: Capsule())
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .background(style.board).clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(style.line, lineWidth: 2) }
        .background { RoundedRectangle(cornerRadius: 13).fill(style.line.opacity(0.65)).offset(y: 4) }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
    }

    @ViewBuilder
    private func dock(r: Round, ghost: GhostSnapshot, nowElapsed: TimeInterval, wide: Bool, keyHeight: CGFloat) -> some View {
        VStack(spacing: 6) {
            if r.solved {
                winSummary(r: r, nowElapsed: nowElapsed)
            } else {
                HStack(spacing: 4) {
                    tool("Undo", "arrow.uturn.backward", active: false, action: undo)
                        .disabled(r.history.isEmpty || paused)
                        .opacity(r.history.isEmpty || paused ? 0.45 : 1)
                    tool("Notes", "pencil", active: r.pencil, action: togglePencil)
                        .disabled(paused)
                        .opacity(paused ? 0.45 : 1)
                    Button { clearPrompt = true } label: {
                        Label("Clear", systemImage: "arrow.counterclockwise")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 36, minHeight: 42)
                    }
                    .disabled(paused)
                    .opacity(paused ? 0.45 : 1)
                    .accessibilityLabel("Clear all entries")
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
                    }.padding(.bottom, 2)
                }
            }
        }
        .frame(maxWidth: 540)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func winSummary(r: Round, nowElapsed: TimeInterval) -> some View {
        let mySecs = Int(round?.elapsed ?? nowElapsed)
        let ghostSecs = Int(match.replay.durationSeconds.rounded())
        let diff = abs(ghostSecs - mySecs)
        let won = mySecs < ghostSecs
        return VStack(spacing: 10) {
            VStack(spacing: 4) {
                Text(won ? String(localized: "You win!") : (mySecs == ghostSecs ? String(localized: "Tied") : String(localized: "Rematch anytime")))
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundStyle(won ? style.accent : ghostTint)
                Text(won
                     ? String(localized: "Faster by \(duration(diff))")
                     : (diff == 0 ? String(localized: "Tied") : String(localized: "Slower by \(duration(diff))")))
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(style.ink.opacity(0.85))
            }

            HStack(spacing: 12) {
                VStack(spacing: 2) {
                    Text("Today").font(.caption2.weight(.semibold)).foregroundStyle(style.ink.opacity(0.6))
                    Text(duration(mySecs)).font(.system(.title3, design: .rounded, weight: .heavy).monospacedDigit())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(style.highlight, in: RoundedRectangle(cornerRadius: 12))

                VStack(spacing: 2) {
                    Text(match.milestoneTitle).font(.caption2.weight(.semibold)).foregroundStyle(ghostTint)
                    Text(duration(ghostSecs)).font(.system(.title3, design: .rounded, weight: .heavy).monospacedDigit())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(style.board, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(ghostTint.opacity(0.45), lineWidth: 1) }
            }

            HStack(spacing: 10) {
                Button {
                    let snap = GhostShareSnapshot(
                        level: level,
                        milestoneTitle: match.milestoneTitle,
                        pastDate: match.replay.completedAt,
                        mySeconds: mySecs,
                        ghostSeconds: ghostSecs
                    )
                    shareImage = ShareCardRenderer.ghostImage(snap)
                } label: {
                    Label("Share card", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(style.board)
                        .padding(.horizontal, 16).frame(minHeight: 42)
                        .background(style.ink, in: Capsule())
                }

                Button { Task { await startFreshRematch() } } label: {
                    Text("Rematch")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(style.ink)
                        .padding(.horizontal, 16).frame(minHeight: 42)
                        .background(style.board, in: Capsule())
                        .overlay { Capsule().strokeBorder(style.line.opacity(0.5), lineWidth: 1) }
                }

                Button("Done") { dismiss() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(style.ink.opacity(0.75))
                    .padding(.horizontal, 12).frame(minHeight: 42)
            }
        }
        .padding(14)
        .background(style.board, in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(style.line.opacity(0.45), lineWidth: 1.2) }
    }

    private func pauseClockPill(nowElapsed: TimeInterval) -> some View {
        Button { paused.toggle() } label: {
            HStack(spacing: 8) {
                Text(duration(Int(nowElapsed)))
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                Rectangle().fill(style.line.opacity(0.6)).frame(width: 1, height: 15)
                Image(systemName: paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 14)
            }
            .padding(.horizontal, 11).frame(minHeight: 38)
            .background(paused ? style.highlight : style.board, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(style.line.opacity(0.6), lineWidth: 1) }
        }
        .fixedSize()
        .accessibilityLabel(paused ? "Resume timer" : "Pause")
    }

    @ViewBuilder
    private func leadBadge(lead: Int, ghostFinished: Bool) -> some View {
        if ghostFinished && round?.solved != true {
            Text(String(localized: "Past Self finished at \(duration(Int(match.replay.durationSeconds.rounded())))"))
                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                .foregroundStyle(ghostTint)
                .lineLimit(1)
        } else if lead > 0 {
            Text(String(localized: "Ahead by \(lead)"))
                .font(.system(size: 10.5, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(style.board)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(style.accent, in: Capsule())
        } else if lead < 0 {
            Text(String(localized: "Behind by \(-lead)"))
                .font(.system(size: 10.5, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(ghostTint)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(ghostTint.opacity(0.15), in: Capsule())
        } else {
            Text("Tied")
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(style.ink.opacity(0.65))
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(style.line.opacity(0.18), in: Capsule())
        }
    }

    private func overtakePill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "bolt.fill")
                .font(.caption.bold())
            Text(text)
                .font(.system(size: 13, weight: .heavy, design: .rounded))
        }
        .foregroundStyle(style.board)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(style.accent, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }

    private func tool(_ name: LocalizedStringKey, _ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon)
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(active ? style.highlight : .clear, in: Capsule())
        }
    }

    private func keypadButton(digit: Int, round r: Round, keyHeight: CGFloat) -> some View {
        let count = digit == 10 ? 0 : r.marks.values.indices.filter {
            r.marks.values[$0] == digit && r.puzzle.solution[$0] == digit
        }.count
        let remaining = max(0, 9 - count)
        let isLocked = digit < 10 && lockedDigit == digit
        return Button {
            handleKeyTap(digit: digit, isLocked: isLocked)
        } label: {
            Group {
                if digit == 10 {
                    Image(systemName: "delete.left").font(.title3.bold())
                } else {
                    VStack(spacing: 0) {
                        Text(String(digit))
                            .font(.system(size: keyHeight >= 54 ? 24 : 21, weight: .bold, design: .rounded))
                        if remaining > 0 {
                            Text("\(remaining)")
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(
                                    isLocked
                                        ? style.board.opacity(0.78)
                                        : (remaining == 1 ? style.accent.opacity(0.92) : style.ink.opacity(0.45))
                                )
                        } else {
                            Image(systemName: "checkmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(style.ink.opacity(0.45))
                                .frame(height: 11)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: keyHeight)
            .overlay(alignment: .topTrailing) {
                if isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .padding(5)
                }
            }
            .foregroundStyle(isLocked ? style.board : style.ink)
        }
        .buttonStyle(KeyStyle(style: style, locked: isLocked))
        .highPriorityGesture(
            LongPressGesture(minimumDuration: 0.35).onEnded { _ in
                if digit < 10 && count < 9 && !paused {
                    lastKeyTap = nil
                    toggleLock(digit)
                }
            }
        )
        .disabled(count == 9 || paused)
        .opacity(count == 9 || paused ? 0.4 : 1)
    }

    // MARK: - Match Lifecycle & Local Move Logic

    private func prepareMatch() async {
        let generated: Puzzle? = await Task.detached(priority: .userInitiated) {
            match.replay.reconstructPuzzle()
        }.value
        guard let generated else { return }
        puzzle = generated
        round = Round(generated)
        #if DEBUG
        if let demoMode {
            stageDemo(demoMode, puzzle: generated)
        }
        #endif
    }

    private func startFreshRematch() async {
        guard let puzzle else { return }
        round = Round(puzzle)
        elapsed = 0
        started = ProcessInfo.processInfo.systemUptime
        paused = false
        lockedDigit = nil
        comboCount = 0
        wasTrailing = nil
        recordedOutcome = false
    }

    private func tapCell(_ i: Int) {
        if let digit = lockedDigit, var current = round, !paused, !current.solved,
           current.puzzle.clues.indices.contains(i), current.puzzle.clues[i] == 0 {
            current.selected = i
            round = current
            enter(digit)
            if lockedDigit != nil {
                round?.selected = nil
            }
            return
        }
        guard (0..<81).contains(i), round?.selected != i else { return }
        round?.selected = i
        if lockedDigit == nil { HapticEngine.shared.playCellSelect() }
    }

    private func handleKeyTap(digit: Int, isLocked: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        if digit == 10 {
            lastKeyTap = nil
            if lockedDigit != nil {
                lockedDigit = nil
                comboCount = 0
                HapticEngine.shared.playLock(locked: false)
                SoundEngine.shared.play(.note)
            } else {
                enter(0)
            }
        } else if isLocked {
            lastKeyTap = nil
            lockedDigit = nil
            comboCount = 0
            HapticEngine.shared.playLock(locked: false)
            SoundEngine.shared.play(.note)
        } else if lockedDigit != nil {
            lastKeyTap = nil
            toggleLock(digit)
        } else if let prev = lastKeyTap, prev.digit == digit, now - prev.at < 0.48 {
            lastKeyTap = nil
            if prev.mutated, var current = round, !current.solved, !current.history.isEmpty {
                current.undo()
                round = current
                comboCount = 0
            }
            toggleLock(digit)
        } else {
            let before = round?.marks
            enter(digit)
            let mutated = round?.marks != before && round?.solved != true
            lastKeyTap = (digit, now, mutated)
        }
    }

    private func toggleLock(_ digit: Int) {
        guard (1...9).contains(digit), let current = round, !paused, !current.solved else { return }
        if lockedDigit == digit {
            lockedDigit = nil
            comboCount = 0
            HapticEngine.shared.playLock(locked: false)
            SoundEngine.shared.play(.note)
            return
        }
        let placed = current.marks.values.indices.filter {
            current.marks.values[$0] == digit && current.puzzle.solution[$0] == digit
        }.count
        guard placed < 9 else { return }
        lockedDigit = digit
        round?.selected = nil
        comboCount = 0
        HapticEngine.shared.playLock(locked: true)
        SoundEngine.shared.play(.note)
    }

    private func write(_ digit: Int, at index: Int) {
        guard let current = round, !paused, !current.solved,
              current.puzzle.clues.indices.contains(index), current.puzzle.clues[index] == 0 else { return }
        if round?.selected != index {
            round?.selected = index
            if lockedDigit == nil { HapticEngine.shared.playCellSelect() }
        }
        enter(digit)
    }

    private func togglePencil() {
        guard let current = round, !paused, !current.solved else { return }
        round?.pencil.toggle()
    }

    private func undo() {
        guard var current = round, !paused, !current.solved, !current.history.isEmpty else { return }
        current.undo()
        round = current
        HapticEngine.shared.play(.erased, combo: 0, unitCompleted: false)
        SoundEngine.shared.play(.erased)
    }

    private func clearEntries() {
        guard var current = round, !paused, !current.solved else { return }
        let empty = Marks(values: current.puzzle.clues)
        guard current.marks != empty else { return }
        current.history = Array((current.history + [current.marks]).suffix(64))
        current.marks = empty
        round = current
        HapticEngine.shared.play(.erased, combo: 0, unitCompleted: false)
        SoundEngine.shared.play(.erased)
    }

    private func enter(_ digit: Int) {
        guard var current = round, !paused, !current.solved else { return }
        let before = current.marks
        let selectedIndex = current.selected
        let wasPencil = current.pencil
        current.enter(digit)
        guard before != current.marks else { return }
        if current.solved {
            let finalElapsed = currentTime
            current.elapsed = finalElapsed
            elapsed = finalElapsed
            started = nil
            lockedDigit = nil
            comboCount = 0
            round = current
            if let i = selectedIndex {
                lastPlacedCell = i
                lastPlacedNonce &+= 1
            }
            HapticEngine.shared.play(.solved, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.solved)
            if !recordedOutcome {
                recordedOutcome = true
                let outcome = GhostDuelOutcome(
                    matchID: match.id,
                    mySeconds: Int(finalElapsed),
                    ghostSeconds: Int(match.replay.durationSeconds.rounded())
                )
                game.ghostStore.recordOutcome(outcome, on: game.daily.day)
            }
            return
        }

        round = current
        if digit == 0 {
            comboCount = 0
            HapticEngine.shared.play(.erased, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.erased)
        } else if wasPencil {
            HapticEngine.shared.play(.note, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.note)
        } else if let i = selectedIndex, current.marks.values[i] != current.puzzle.solution[i] {
            comboCount = 0
            HapticEngine.shared.play(.wrong, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.wrong)
        } else {
            let now = ProcessInfo.processInfo.systemUptime
            if lockedDigit != nil || (now - lastComboAt < 1.8) {
                comboCount += 1
            } else {
                comboCount = 1
            }
            lastComboAt = now
            if let i = selectedIndex {
                lastPlacedCell = i
                lastPlacedNonce &+= 1
            }
            if let locked = lockedDigit {
                let count = current.marks.values.indices.filter {
                    current.marks.values[$0] == locked && current.puzzle.solution[$0] == locked
                }.count
                if count == 9 { lockedDigit = nil }
            }
            HapticEngine.shared.play(.placed, combo: lockedDigit != nil ? comboCount : 0, unitCompleted: false)
            SoundEngine.shared.play(.placed, combo: lockedDigit != nil ? comboCount : 0, unitCompleted: false)
        }
    }

    private func handleLeadChange(_ newLead: Int, solved: Bool) {
        if let wasTrailing, wasTrailing && newLead > 0 && !solved {
            HapticEngine.shared.playOvertake()
            SoundEngine.shared.playOvertake()
            let bannerText = String(localized: "Passed \(match.milestoneTitle)!")
            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78)) {
                overtakeBanner = bannerText
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.8))
                if overtakeBanner == bannerText {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        overtakeBanner = nil
                    }
                }
            }
        }
        wasTrailing = newLead < 0
    }

    #if DEBUG
    private func stageDemo(_ mode: GhostDemoMode, puzzle: Puzzle) {
        var r = Round(puzzle)
        let blanks = puzzle.clues.indices.filter { puzzle.clues[$0] == 0 }
        let targetElapsed: TimeInterval = 148
        elapsed = targetElapsed
        started = nil
        switch mode {
        case .play, .pip:
            let fillCount = max(0, blanks.count - 14)
            for idx in blanks.prefix(fillCount) {
                r.marks.values[idx] = puzzle.solution[idx]
            }
            r.selected = blanks.dropFirst(fillCount).first
            pipExpanded = (mode == .pip)
        case .win:
            for idx in blanks {
                r.marks.values[idx] = puzzle.solution[idx]
            }
            r.elapsed = 196
            elapsed = 196
        }
        round = r
    }
    #endif
}

/// 纯防剧透迷你九宫格（只亮色块不露具体数字），供普通 iPhone 竞速条 / 悬浮小窗与 iPhone Duo 对照棋盘复用
struct GhostMiniGrid: View {
    let snapshot: GhostSnapshot
    let ink: PlayStyle
    let ghostColor: Color
    let showGridLines: Bool

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let cell = side / 9
            Canvas { ctx, _ in
                for i in 0..<81 {
                    let row = i / 9
                    let col = i % 9
                    let rect = CGRect(
                        x: CGFloat(col) * cell + (showGridLines ? 0.9 : 0.6),
                        y: CGFloat(row) * cell + (showGridLines ? 0.9 : 0.6),
                        width: max(1, cell - (showGridLines ? 1.8 : 1.2)),
                        height: max(1, cell - (showGridLines ? 1.8 : 1.2))
                    )
                    let state = snapshot.cells[i]
                    let isRecent = snapshot.lastActiveCell == i && snapshot.lastActiveAge < 1.3
                    let radius = showGridLines ? cell * 0.18 : 1.2
                    let path = Path(roundedRect: rect, cornerRadius: radius)

                    switch state {
                    case .clue:
                        ctx.fill(path, with: .color(ink.ink.opacity(0.16)))
                    case .empty:
                        ctx.fill(path, with: .color(ink.line.opacity(0.10)))
                    case .filled:
                        ctx.fill(path, with: .color(ghostColor.opacity(isRecent ? 0.98 : 0.72)))
                    case .wrong:
                        ctx.fill(path, with: .color(ink.error.opacity(0.85)))
                    }

                    if isRecent && showGridLines {
                        ctx.stroke(path, with: .color(ink.board), lineWidth: 1.2)
                    }
                }

                if showGridLines {
                    for n in [3, 6] {
                        let pos = CGFloat(n) * cell
                        var linePath = Path()
                        linePath.move(to: CGPoint(x: pos, y: 0))
                        linePath.addLine(to: CGPoint(x: pos, y: side))
                        linePath.move(to: CGPoint(x: 0, y: pos))
                        linePath.addLine(to: CGPoint(x: side, y: pos))
                        ctx.stroke(linePath, with: .color(ink.line.opacity(0.55)), lineWidth: 1.0)
                    }
                }
            }
            .frame(width: side, height: side)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
