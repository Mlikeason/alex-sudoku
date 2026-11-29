import SwiftUI

struct HingeMonitor: UIViewRepresentable {
    @Binding var state: Bool?
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        if #available(iOS 27.1, *) {
            view.addInteraction(UIHingeInteraction { _, update in
                state = update.hinge.map { $0.status == .fullyOpen || $0.status == .partiallyOpen }
            })
        }
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

// 记分台方向的对战专用颜色，不属于 PlayStyle。
private enum Duel {
    static func hex(_ rgb: UInt32, _ alpha: Double = 1) -> Color {
        Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
              blue: Double(rgb & 255) / 255, opacity: alpha)
    }
    static let players = [hex(0xE07A4A), hex(0x5AB8AE)]
    static let capText = hex(0x0E0D0C)
    static let mid = hex(0x0A0909)
    static let chip = hex(0x1A1918)
    static let card = hex(0x161514)
    static let veil = hex(0x080707)
    // 记分台中间和暂停卡都是深色底，Easy/Medium 的深色墨水在上面看不清，统一用 Hard 深色的浅墨。
    static let ink = hex(0xF5EBDD)
}

#if DEBUG
enum DuelDemo: String { case play, paused, win }
#endif

struct DuelScreen: View {
    let level: Level
    #if DEBUG
    var demo: DuelDemo? = nil
    #endif
    @State private var hinge: Bool? = true
    private var open: Bool {
        #if DEBUG
        if demo != nil { return true }
        #endif
        return hinge == true
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var players = [Round]()
    @State private var elapsed: TimeInterval = 0
    @State private var start: TimeInterval?
    @State private var paused = false
    /// 进对战时的界面方向和画布角度；万一系统还是转了屏，按转的方向反着转回去，两边位置不变
    @State private var startOrientation: UIInterfaceOrientation?
    @State private var startAngle: Double = 0
    @State private var orientation: UIInterfaceOrientation = .portrait
    private var time: TimeInterval { elapsed + (start.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0) }
    // Hard 对战用深色那套（定稿效果图就是深色）；Easy/Medium 保持原来的浅色。
    private var style: PlayStyle { PlayStyle(level, level == .hard ? .dark : .light) }
    private var winner: Int? { players.firstIndex(where: \.solved) }
    // 第一个人填完就停表，另一方不能再填。
    private var running: Bool { open && !paused && phase == .active && players.count == 2 && winner == nil }
    private static let bar: CGFloat = 108

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let w = min(geo.size.width, geo.size.height)
            let h = max(geo.size.width, geo.size.height)
            let seatHeight = max(1, (h - Self.bar) / 2)
            let edge = Self.canvasInsets(geo.safeAreaInsets, angle: canvasAngle(wide: wide))
            ZStack {
                VStack(spacing: 0) {
                    if !open {
                        VStack(spacing: 16) {
                            LevelMark(level: level, color: style.face).frame(width: 64, height: 64)
                            Text("Unfold your iPhone Duo to continue.")
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .multilineTextAlignment(.center)
                            Button { dismiss() } label: {
                                Text("Leave match")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(style.board)
                                    .padding(.horizontal, 20).frame(minHeight: 44)
                                    .background(style.ink, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if players.count == 2 {
                        seat(0, width: w, height: seatHeight,
                             pad: EdgeInsets(top: 0, leading: edge.trailing, bottom: edge.top, trailing: edge.leading))
                            .rotationEffect(.degrees(180))
                        scoreboard(width: w)
                        seat(1, width: w, height: seatHeight,
                             pad: EdgeInsets(top: 0, leading: edge.leading, bottom: edge.bottom, trailing: edge.trailing))
                    } else { ProgressView() }
                }
                .blur(radius: paused ? 12 : 0)
                .overlay { if paused { Duel.veil.opacity(0.34).allowsHitTesting(false) } }
                if open && players.count == 2 {
                    if paused { pauseCard }
                    else if let i = winner { banner(i) }
                }
            }.frame(width: w, height: h)
            .rotationEffect(.degrees(canvasAngle(wide: wide)))
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
            .onChange(of: geo.size, initial: true) {
                DispatchQueue.main.async {
                    orientation = OrientationLock.current
                    if startOrientation == nil {
                        startOrientation = orientation
                        startAngle = wide ? 90 : 0
                    }
                }
            }
        }
        // 铺满整块屏，包括系统留给状态栏的那一列；棋盘和数字键再按留白往里让
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            OrientationLock.hold(true)
            HapticEngine.shared.prepareAll()
            SoundEngine.shared.warmUp()
        }
        .onDisappear { OrientationLock.hold(false) }.background(style.field).foregroundStyle(style.ink)
        .background { HingeMonitor(state: $hinge) }
        .interactiveDismissDisabled()
        .task { await startMatch() }
        .onChange(of: running, initial: true) { _, active in
            if active { start = ProcessInfo.processInfo.systemUptime }
            else { elapsed = time; start = nil }
        }
        .overlay { PencilShield() }
    }

    private func startMatch() async {
        players = []
        elapsed = 0
        start = nil
        paused = false
        let puzzle = await Task.detached(priority: .userInitiated) { Puzzle.generate(level) }.value
        players = [Round(puzzle), Round(puzzle)]
        #if DEBUG
        if let demo { stage(demo) }
        #endif
    }

    /// 屏幕四边的系统留白换算到旋转后的画布四边（rotationEffect 正角度是顺时针）
    static func canvasInsets(_ e: EdgeInsets, angle: Double) -> EdgeInsets {
        switch ((Int(angle.rounded()) % 360) + 360) % 360 {
        case 90: return EdgeInsets(top: e.trailing, leading: e.top, bottom: e.leading, trailing: e.bottom)
        case 180: return EdgeInsets(top: e.bottom, leading: e.trailing, bottom: e.top, trailing: e.leading)
        case 270: return EdgeInsets(top: e.leading, leading: e.bottom, bottom: e.trailing, trailing: e.top)
        default: return e
        }
    }

    private func canvasAngle(wide: Bool) -> Double {
        guard let startOrientation else { return wide ? 90 : 0 }
        return startAngle - (OrientationLock.angle(orientation) - OrientationLock.angle(startOrientation))
    }

    // MARK: Scoreboard

    private func scoreboard(width: CGFloat) -> some View {
        // 记分台横贯整块屏，直角、无投影，两端的玩家色直接接上两边的底色
        let unit = max(1, width) / 3.2
        return HStack(spacing: 0) {
            cap(0, width: unit).rotationEffect(.degrees(180))
            VStack(spacing: 0) {
                // 两份计时：上方那份倒过来给对面的人看
                timer.rotationEffect(.degrees(180)).accessibilityHidden(true)
                HStack(spacing: 8) {
                    chip("Exit") { dismiss() }
                    if winner == nil {
                        chip(paused ? "Resume" : "Pause") { paused.toggle() }
                    }
                }
                .frame(height: 30)
                timer
            }
            .foregroundStyle(Duel.ink)
            .frame(width: unit * 1.2).frame(maxHeight: .infinity)
            .background(Duel.mid)
            cap(1, width: unit)
        }
        .frame(width: width, height: Self.bar)
        .zIndex(1)
    }

    @ViewBuilder
    private var timer: some View {
        if running {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(Self.clock(Int(time)))
                    .font(.system(size: 32, weight: .heavy, design: .rounded).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(height: 38)
            }
        } else {
            Text(Self.clock(Int(winner.map { players[$0].elapsed } ?? time)))
                .font(.system(size: 32, weight: .heavy, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.6)
                .frame(height: 38)
        }
    }

    /// 对战计时像比分：4:26，不足 10 分钟不补 0
    static func clock(_ seconds: Int) -> String {
        if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func cap(_ i: Int, width: CGFloat) -> some View {
        let r = players[i]
        let filled = r.marks.values.indices.filter { r.marks.values[$0] == r.puzzle.solution[$0] }.count
        return VStack(alignment: .leading, spacing: 0) {
            Text("Player \(i + 1)").font(.system(size: 12, weight: .bold, design: .rounded)).opacity(0.8)
            Text("\(filled)").font(.system(size: 34, weight: .heavy, design: .rounded).monospacedDigit())
                .tracking(-1).contentTransition(.numericText())
            Text("of 81 filled").font(.system(size: 11, weight: .semibold)).opacity(0.75)
        }
        .foregroundStyle(Duel.capText)
        .padding(.vertical, 8).padding(.horizontal, 12)
        .frame(width: width, alignment: .leading).frame(maxHeight: .infinity)
        .background(Duel.players[i])
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Player \(i + 1), \(filled) of 81 filled")
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 22)
                .background(Duel.chip, in: RoundedRectangle(cornerRadius: 6))
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    // MARK: Seats

    private func seat(_ i: Int, width: CGFloat, height: CGFloat, pad: EdgeInsets = EdgeInsets()) -> some View {
        let side = max(1, min(height - 10 - pad.bottom, (width - pad.leading - pad.trailing) * 0.66))
        let lost = winner != nil && winner != i
        return HStack(alignment: .bottom, spacing: 8) {
            SudokuBoard(round: players[i], ink: style) { players[i].selected = $0 }
                .frame(width: side, height: side)
                .background(style.board).clipShape(RoundedRectangle(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(style.line, lineWidth: 2) }
                .background { RoundedRectangle(cornerRadius: 13).fill(style.line.opacity(0.65)).offset(y: 4) }
                .allowsHitTesting(running)
            keypad(i, height: side)
        }
        .padding(EdgeInsets(top: 5, leading: 8 + pad.leading, bottom: 5 + pad.bottom, trailing: 8 + pad.trailing))
        .frame(width: width, height: height, alignment: .bottom)
        // 两边各铺一层自己的玩家色当底，棋盘和数字键不变
        .background(Duel.players[i].opacity(0.12))
        .opacity(lost ? 0.72 : 1)
        .accessibilityHidden(paused)
    }

    private func keypad(_ i: Int, height: CGFloat) -> some View {
        let key = max(36, min(52, (height - 28 - 40 - 6 * 4 - 12) / 3))
        let round = players[i]
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                LevelMark(level: level, color: Duel.players[i]).frame(width: 28, height: 28)
                Text("Player \(i + 1)").font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(Duel.players[i])
            }
            if round.solved {
                Text(Self.clock(Int(round.elapsed)))
                    .font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit())
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(style.highlight, in: RoundedRectangle(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(style.line.opacity(0.55), lineWidth: 1) }
                    .accessibilityLabel("Finished in \(Self.clock(Int(round.elapsed)))")
            } else {
                VStack(spacing: 6) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(1...9, id: \.self) { digit in
                            let count = round.marks.values.indices.filter {
                                round.marks.values[$0] == digit && round.puzzle.solution[$0] == digit
                            }.count
                            let remaining = max(0, 9 - count)
                            let exhausted = remaining == 0
                            Button { enter(digit, for: i) } label: {
                                VStack(spacing: 0) {
                                    Text(String(digit)).font(.system(size: 21, weight: .bold, design: .rounded))
                                    if remaining > 0 {
                                        Text("\(remaining)")
                                            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(remaining == 1 ? style.accent.opacity(0.92) : style.ink.opacity(0.45))
                                    } else {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(style.ink.opacity(0.45))
                                            .frame(height: 11)
                                    }
                                }
                                .foregroundStyle(style.ink)
                                .frame(maxWidth: .infinity, minHeight: key)
                            }.buttonStyle(KeyStyle(style: style))
                                .disabled(!running || exhausted)
                                .opacity(exhausted ? 0.4 : 1)
                                .accessibilityLabel("Digit \(digit)")
                                .accessibilityValue("\(remaining) left")
                        }
                    }
                    Button { enter(0, for: i) } label: {
                        Image(systemName: "delete.left").font(.system(size: 17, weight: .bold))
                            .foregroundStyle(style.ink).frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(KeyStyle(style: style))
                        .disabled(!running)
                        .accessibilityLabel("Erase")
                }
                .padding(.bottom, 3)
            }
        }.frame(maxWidth: .infinity)
    }

    private func enter(_ digit: Int, for i: Int) {
        let finish = time
        let selected = players[i].selected
        let before = players[i].marks
        players[i].enter(digit)
        guard players[i].marks != before else { return }
        if players[i].solved {
            players[i].elapsed = finish
            HapticEngine.shared.play(.solved, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.solved)
        } else if digit == 0 {
            HapticEngine.shared.play(.erased, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.erased)
        } else if let cell = selected, players[i].marks.values[cell] != players[i].puzzle.solution[cell] {
            HapticEngine.shared.play(.wrong, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.wrong)
        } else {
            HapticEngine.shared.play(.placed, combo: 0, unitCompleted: false)
            SoundEngine.shared.play(.placed)
        }
    }

    // MARK: Pause

    private var pauseCard: some View {
        VStack(spacing: 0) {
            pauseFace.rotationEffect(.degrees(180))
            Rectangle().fill(style.line.opacity(0.45)).frame(height: 1)
            pauseFace
        }
        .frame(width: 300)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
        .background(Duel.card.opacity(0.78), in: RoundedRectangle(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(style.line.opacity(0.45), lineWidth: 1) }
        .environment(\.colorScheme, .dark)
    }

    private var pauseFace: some View {
        VStack(spacing: 10) {
            LevelMark(level: level, color: style.face).frame(width: 44, height: 44)
            Text("Paused").font(.system(size: 28, weight: .heavy, design: .rounded))
            Button { paused = false } label: {
                Text("Resume").font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Duel.card)
                    .frame(minWidth: 148, minHeight: 44)
                    .background(Duel.ink, in: Capsule())
            }.buttonStyle(.plain)
            Button("Exit") { dismiss() }.buttonStyle(.plain)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Duel.ink.opacity(0.75))
                .frame(minWidth: 88, minHeight: 44).contentShape(Rectangle())
        }
        .foregroundStyle(Duel.ink)
        .padding(.vertical, 14).frame(maxWidth: .infinity)
    }

    // MARK: Winner

    private func banner(_ i: Int) -> some View {
        VStack(spacing: 0) {
            winFace(i).rotationEffect(.degrees(180))
            Text(Self.clock(Int(players[i].elapsed)))
                .font(.system(size: 44, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(Duel.ink)
                .padding(.vertical, 4)
            winFace(i)
        }
        .frame(width: 340)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .background(Duel.mid.opacity(0.88), in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(style.line.opacity(0.5), lineWidth: 1) }
        .environment(\.colorScheme, .dark)
        .overlay { if !reduceMotion { RecordBurst(hold: 1.6) } }
    }

    private func winFace(_ i: Int) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                LevelMark(level: level, color: Duel.players[i]).frame(width: 26, height: 26)
                Text("Player \(i + 1)").font(.system(size: 13, weight: .semibold)).foregroundStyle(Duel.ink)
                Text("Wins").font(.system(size: 18, weight: .heavy, design: .rounded)).foregroundStyle(Duel.players[i])
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Player \(i + 1) wins in \(Self.clock(Int(players[i].elapsed)))")
            HStack(spacing: 10) {
                Button { Task { await startMatch() } } label: {
                    Text("Rematch").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Duel.card)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(Duel.ink, in: Capsule())
                }.buttonStyle(.plain)
                Button { dismiss() } label: {
                    Text("Exit").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Duel.ink.opacity(0.85))
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        .background(Duel.chip, in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(.vertical, 10)
    }

    #if DEBUG
    // 只给预览和模拟器截图用：摆出对局中 / 暂停 / 获胜三种状态。
    private func stage(_ demo: DuelDemo) {
        let solution = players[0].puzzle.solution
        let blanks = solution.indices.filter { players[0].puzzle.clues[$0] == 0 }
        for (p, n) in [(0, blanks.count / 3), (1, blanks.count / 2)] {
            for j in blanks.prefix(n) { players[p].marks.values[j] = solution[j] }
        }
        players[0].selected = blanks.dropFirst(blanks.count / 3).first
        if let j = blanks.last { players[0].marks.values[j] = solution[j] % 9 + 1 }
        players[1].selected = blanks.dropFirst(blanks.count / 2).first
        elapsed = 266
        switch demo {
        case .play: break
        case .paused: paused = true
        case .win:
            for j in blanks { players[1].marks.values[j] = solution[j] }
            players[1].elapsed = 527
            elapsed = 527
        }
    }
    #endif
}

/// 对战模式只用手指点击，挂载空的 PencilSurface 吸收手写笔触摸，避免误触系统手势
private struct PencilShield: UIViewRepresentable {
    func makeUIView(context: Context) -> PencilSurface { PencilSurface() }
    func updateUIView(_ view: PencilSurface, context: Context) {}
}

struct RecordBurst: View {
    /// 炸开后停在峰值的秒数；0 表示原来的一炸就淡出。
    var hold: TimeInterval = 0
    @State private var expanded = false
    @State private var faded = false
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var body: some View {
        ZStack {
            ForEach(0..<20) { i in
                let angle = Double(i) * .pi / 10
                Capsule().fill([Color.orange, .yellow, .mint, .pink][i % 4]).frame(width: 3, height: 7)
                    .rotationEffect(.degrees(Double(i * 31)))
                    .offset(x: cos(angle) * (expanded ? 94 : 8), y: sin(angle) * (expanded ? 52 : 4))
            }
        }.opacity(reduceMotion || (hold == 0 ? expanded : faded) ? 0 : 1)
        .allowsHitTesting(false).accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeOut(duration: 1.1)) { expanded = true }
            if hold > 0 { withAnimation(.easeIn(duration: 1.2).delay(1.1 + hold)) { faded = true } }
        }
    }
}

#if DEBUG
#Preview("Duel · Hard") { DuelScreen(level: .hard, demo: .play) }
#Preview("Duel · Paused") { DuelScreen(level: .hard, demo: .paused) }
#Preview("Duel · Win") { DuelScreen(level: .hard, demo: .win) }
#Preview("Duel · Easy") { DuelScreen(level: .easy, demo: .play) }
#endif
