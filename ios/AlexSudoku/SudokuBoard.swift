import SwiftUI

struct SudokuBoard: View {
    let round: Round
    let ink: PlayStyle
    var hovered: Int? = nil
    var lockedDigit: Int? = nil
    var popCell: Int? = nil
    var popNonce: Int = 0
    let select: (Int) -> Void

    private var completion: CompletionState { CompletionState(round: round) }

    var body: some View {
        let state = completion
        let selectedValue = round.selected.map { round.marks.values[$0] } ?? 0
        let focusValue = lockedDigit ?? selectedValue
        let rapidMode = lockedDigit != nil
        GeometryReader { g in
            let cell = g.size.width / 9
            VStack(spacing: 0) {
                ForEach(0..<9, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<9, id: \.self) { col in
                            let i = row * 9 + col
                            let value = round.marks.values[i]
                            let wrong = value != 0 && value != round.puzzle.solution[i]
                            CellView(
                                index: i,
                                size: cell,
                                value: value,
                                notes: round.marks.notes[i],
                                fixed: round.puzzle.clues[i] != 0,
                                wrong: wrong,
                                selected: round.selected == i,
                                hovered: hovered == i,
                                related: round.selected.map { Puzzle.peers(i, $0) } ?? false,
                                matched: value != 0 && focusValue != 0 && value == focusValue,
                                completedGroup: state.isGroupComplete(row: row, col: col),
                                completedDigit: value != 0 && !wrong && state.isDigitComplete(value),
                                rapidTouchDown: rapidMode && round.puzzle.clues[i] == 0,
                                popToken: popCell == i ? popNonce : 0,
                                ink: ink,
                                select: select
                            )
                            .equatable()
                        }
                    }
                }
            }.overlay {
                Canvas { ctx, size in
                    for n in 1..<9 {
                        let x = CGFloat(n) * cell
                        var path = Path()
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: size.height))
                        path.move(to: CGPoint(x: 0, y: x))
                        path.addLine(to: CGPoint(x: size.width, y: x))
                        ctx.stroke(path, with: .color(ink.line.opacity(n % 3 == 0 ? 1 : 0.48)), lineWidth: n % 3 == 0 ? 2.0 : 0.8)
                    }
                }.allowsHitTesting(false)
            }.clipped()
        }.aspectRatio(1, contentMode: .fit)
    }
}

private struct CompletionState {
    private let rowMask: Int
    private let colMask: Int
    private let boxMask: Int
    private let digitMask: Int

    init(round: Round) {
        var rows = Array(repeating: 0, count: 9)
        var cols = Array(repeating: 0, count: 9)
        var boxes = Array(repeating: 0, count: 9)
        var digits = Array(repeating: 0, count: 10)
        for i in 0..<81 {
            let v = round.marks.values[i]
            if v != 0 && v == round.puzzle.solution[i] {
                rows[i / 9] += 1
                cols[i % 9] += 1
                boxes[Puzzle.box(i)] += 1
                digits[v] += 1
            }
        }
        var rm = 0, cm = 0, bm = 0, dm = 0
        for u in 0..<9 {
            if rows[u] == 9 { rm |= 1 << u }
            if cols[u] == 9 { cm |= 1 << u }
            if boxes[u] == 9 { bm |= 1 << u }
        }
        for d in 1...9 where digits[d] == 9 { dm |= 1 << d }
        rowMask = rm; colMask = cm; boxMask = bm; digitMask = dm
    }

    func isGroupComplete(row: Int, col: Int) -> Bool {
        let box = (row / 3) * 3 + (col / 3)
        return (rowMask & (1 << row)) != 0 || (colMask & (1 << col)) != 0 || (boxMask & (1 << box)) != 0
    }

    func isDigitComplete(_ digit: Int) -> Bool {
        (digitMask & (1 << digit)) != 0
    }
}

private struct CellView: View, Equatable {
    let index: Int
    let size: CGFloat
    let value: Int
    let notes: Int
    let fixed: Bool
    let wrong: Bool
    let selected: Bool
    let hovered: Bool
    let related: Bool
    let matched: Bool
    let completedGroup: Bool
    let completedDigit: Bool
    let rapidTouchDown: Bool
    let popToken: Int
    let ink: PlayStyle
    let select: (Int) -> Void

    @State private var popScale: CGFloat = 1
    @State private var downFired = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (lhs: CellView, rhs: CellView) -> Bool {
        lhs.index == rhs.index &&
        lhs.size == rhs.size &&
        lhs.value == rhs.value &&
        lhs.notes == rhs.notes &&
        lhs.fixed == rhs.fixed &&
        lhs.wrong == rhs.wrong &&
        lhs.selected == rhs.selected &&
        lhs.hovered == rhs.hovered &&
        lhs.related == rhs.related &&
        lhs.matched == rhs.matched &&
        lhs.completedGroup == rhs.completedGroup &&
        lhs.completedDigit == rhs.completedDigit &&
        lhs.rapidTouchDown == rhs.rapidTouchDown &&
        lhs.popToken == rhs.popToken &&
        lhs.ink == rhs.ink
    }

    var body: some View {
        Button {
            if !rapidTouchDown { select(index) }
        } label: {
            ZStack {
                ink.board
                if selected { ink.highlight }
                else if matched { ink.highlight.opacity(0.72) }
                else if hovered { ink.highlight.opacity(0.42) }
                else if related { ink.line.opacity(0.13) }
                else if completedGroup { ink.accent.opacity(0.08) }
                if value != 0 {
                    Text(String(value))
                        .font(.system(size: size * 0.55, weight: fixed || completedDigit ? .bold : .medium, design: .rounded))
                        .foregroundStyle(wrong ? ink.error : fixed ? ink.ink : ink.accent)
                        .underline(wrong)
                        .scaleEffect(popScale)
                } else if notes != 0 {
                    Canvas { ctx, canvasSize in
                        let step = canvasSize.width / 3
                        let font = Font.system(size: canvasSize.width * 0.25, weight: .medium)
                        for n in 1...9 where (notes & (1 << n)) != 0 {
                            let resolved = ctx.resolve(Text(String(n)).font(font).foregroundStyle(ink.ink))
                            let x = (CGFloat((n - 1) % 3) + 0.5) * step
                            let y = (CGFloat((n - 1) / 3) + 0.5) * step
                            ctx.draw(resolved, at: CGPoint(x: x, y: y), anchor: .center)
                        }
                    }
                    .allowsHitTesting(false)
                }
                if selected { Rectangle().strokeBorder(ink.accent, lineWidth: 2.5) }
                else if hovered { Rectangle().strokeBorder(ink.accent.opacity(0.55), lineWidth: 1.5) }
            }.frame(width: size, height: size).contentShape(Rectangle())
        }
        // 锁定连击模式下在“按下瞬间（touch-down）”立即触发，跳过抬手延迟
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard rapidTouchDown, !downFired else { return }
                    downFired = true
                    select(index)
                }
                .onEnded { _ in
                    downFired = false
                }
        )
        .onChange(of: popToken) { _, token in
            guard token != 0, !reduceMotion else { return }
            popScale = 1.24
            withAnimation(.spring(response: 0.16, dampingFraction: 0.58)) {
                popScale = 1.0
            }
        }
        .accessibilityLabel("Row \(index / 9 + 1), column \(index % 9 + 1)")
        .accessibilityValue(value == 0 ? (notes == 0 ? "Empty" : "Notes " + (1...9).filter { notes & (1 << $0) != 0 }.map(String.init).joined(separator: " ")) : "\(value); \(fixed ? "given" : wrong ? "incorrect" : "entered")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("cell-\(index)")
    }
}
