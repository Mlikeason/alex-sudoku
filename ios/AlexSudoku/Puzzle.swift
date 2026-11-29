import Foundation

enum Level: String, Codable, CaseIterable, Identifiable {
    case easy, medium, hard
    var id: Self { self }
    var title: String {
        switch self {
        case .easy: return String(localized: "Easy")
        case .medium: return String(localized: "Medium")
        case .hard: return String(localized: "Hard")
        }
    }
    var blanks: Int {
        switch self {
        case .easy: return 30
        case .medium: return 45
        case .hard: return 58
        }
    }
}

struct Puzzle: Codable {
    let clues: [Int]
    let solution: [Int]
    let level: Level

    static func box(_ i: Int) -> Int { i / 27 * 3 + i % 9 / 3 }
    static func peers(_ i: Int, _ j: Int) -> Bool {
        i / 9 == j / 9 || i % 9 == j % 9 || box(i) == box(j)
    }

    static func generate(_ level: Level) -> Puzzle {
        var random = SystemRandomNumberGenerator()
        return generate(level, using: &random)
    }

    static func generate<R: RandomNumberGenerator>(_ level: Level, using random: inout R) -> Puzzle {
        // Randomized backtracking creates a new full grid, then removes clues
        // only when all remaining clues still determine a single solution.
        // For medium/hard, sample a small candidate budget to prefer genuinely
        // harder logical tiers and closer-to-target blank counts.
        let attempts = level == .easy ? 1 : (level == .medium ? 3 : 5)
        var best: (puzzle: Puzzle, tier: Int, blanks: Int)?
        for _ in 0..<attempts {
            var solver = Solver(Array(repeating: 0, count: 81))
            _ = solver.search(limit: 1, randomize: true, using: &random)
            let solution = solver.first
            var clues = solution
            var removed = 0
            for i in clues.indices.shuffled(using: &random) {
                clues[i] = 0
                var checker = Solver(clues)
                if checker.search(limit: 2, using: &random) == 1 {
                    removed += 1
                    if removed == level.blanks { break }
                } else {
                    clues[i] = solution[i]
                }
            }
            let puzzle = Puzzle(clues: clues, solution: solution, level: level)
            let tier = logicTier(clues)
            let targetTier = level == .easy ? 1 : (level == .medium ? 2 : 3)
            if best == nil || (tier >= targetTier && best!.tier < targetTier)
                || (tier == best!.tier && removed > best!.blanks)
                || (best!.tier < targetTier && tier > best!.tier) {
                best = (puzzle, tier, removed)
            }
            if tier >= targetTier && removed >= level.blanks - (level == .hard ? 2 : 0) {
                break
            }
        }
        return best!.puzzle
    }

    static func solveUnique(_ clues: [Int], level: Level) -> Puzzle? {
        guard clues.count == 81 else { return nil }
        var solver = Solver(clues)
        var rng = SystemRandomNumberGenerator()
        guard solver.search(limit: 2, randomize: false, using: &rng) == 1,
              solver.first.count == 81 else { return nil }
        return Puzzle(clues: clues, solution: solver.first, level: level)
    }

    /// Estimates logical difficulty using fast human-style propagation:
    /// 1 = Naked Singles only, 2 = requires Hidden Singles, 3 = requires deeper techniques.
    private static func logicTier(_ input: [Int]) -> Int {
        var board = input
        var rows = Array(repeating: 0, count: 9)
        var cols = Array(repeating: 0, count: 9)
        var boxes = Array(repeating: 0, count: 9)
        var empty = 0
        for i in board.indices {
            let d = board[i]
            if d != 0 {
                let bit = 1 << d
                rows[i / 9] |= bit
                cols[i % 9] |= bit
                boxes[box(i)] |= bit
            } else {
                empty += 1
            }
        }
        var usedHidden = false
        while empty > 0 {
            var progressed = false
            // Pass 1: Naked Singles
            for i in 0..<81 where board[i] == 0 {
                let avail = 0x3fe & ~(rows[i / 9] | cols[i % 9] | boxes[box(i)])
                if avail == 0 { return 3 }
                if avail & (avail - 1) == 0 {
                    let d = avail.trailingZeroBitCount
                    board[i] = d
                    rows[i / 9] |= avail
                    cols[i % 9] |= avail
                    boxes[box(i)] |= avail
                    empty -= 1
                    progressed = true
                }
            }
            if progressed { continue }
            // Pass 2: Hidden Singles across rows, columns, and boxes
            func placeHidden(_ cells: [Int]) -> Bool {
                for d in 1...9 {
                    let bit = 1 << d
                    var target = -1
                    var count = 0
                    for i in cells where board[i] == 0 {
                        if (rows[i / 9] | cols[i % 9] | boxes[box(i)]) & bit == 0 {
                            target = i
                            count += 1
                            if count > 1 { break }
                        }
                    }
                    if count == 1 {
                        board[target] = d
                        rows[target / 9] |= bit
                        cols[target % 9] |= bit
                        boxes[box(target)] |= bit
                        empty -= 1
                        usedHidden = true
                        return true
                    }
                }
                return false
            }
            for u in 0..<9 {
                let rCells = (0..<9).map { u * 9 + $0 }
                if placeHidden(rCells) { progressed = true; break }
                let cCells = (0..<9).map { $0 * 9 + u }
                if placeHidden(cCells) { progressed = true; break }
                let br = (u / 3) * 3, bc = (u % 3) * 3
                let bCells = (0..<9).map { (br + $0 / 3) * 9 + (bc + $0 % 3) }
                if placeHidden(bCells) { progressed = true; break }
            }
            if !progressed { return 3 }
        }
        return usedHidden ? 2 : 1
    }

    private struct Solver {
        var board: [Int]
        var rows = Array(repeating: 0, count: 9)
        var cols = Array(repeating: 0, count: 9)
        var boxes = Array(repeating: 0, count: 9)
        var first: [Int] = []

        init(_ input: [Int]) {
            board = input
            for i in input.indices where input[i] != 0 {
                toggle(i, 1 << input[i])
            }
        }

        mutating func toggle(_ i: Int, _ bit: Int) {
            rows[i / 9] ^= bit
            cols[i % 9] ^= bit
            boxes[Puzzle.box(i)] ^= bit
        }

        mutating func search<R: RandomNumberGenerator>(limit: Int, randomize: Bool = false, using random: inout R) -> Int {
            var best = -1
            var bestCount = 10
            var mask = 0
            for i in 0..<81 where board[i] == 0 {
                let available = 0x3fe & ~(rows[i / 9] | cols[i % 9] | boxes[Puzzle.box(i)])
                if available == 0 { return 0 }
                let count = available.nonzeroBitCount
                if count < bestCount {
                    best = i
                    bestCount = count
                    mask = available
                    if count == 1 { break }
                }
            }
            guard best >= 0 else {
                if first.isEmpty { first = board }
                return 1
            }
            var found = 0
            if randomize {
                var digits = [Int]()
                digits.reserveCapacity(bestCount)
                var m = mask
                while m != 0 {
                    let bit = m & -m
                    digits.append(bit.trailingZeroBitCount)
                    m ^= bit
                }
                digits.shuffle(using: &random)
                for digit in digits {
                    let bit = 1 << digit
                    board[best] = digit
                    toggle(best, bit)
                    found += search(limit: limit - found, randomize: true, using: &random)
                    toggle(best, bit)
                    board[best] = 0
                    if found >= limit { break }
                }
            } else {
                var m = mask
                while m != 0 {
                    let bit = m & -m
                    m ^= bit
                    board[best] = bit.trailingZeroBitCount
                    toggle(best, bit)
                    found += search(limit: limit - found, randomize: false, using: &random)
                    toggle(best, bit)
                    board[best] = 0
                    if found >= limit { break }
                }
            }
            return found
        }
    }
}

struct Marks: Codable, Equatable {
    var values: [Int]
    var notes = Array(repeating: 0, count: 81)
}

struct Round: Codable {
    let puzzle: Puzzle
    var marks: Marks
    var history: [Marks] = []
    var replayEvents: [GhostEvent]? = nil
    var personalBest: Bool?
    var restarted: Bool?
    var elapsed: TimeInterval = 0
    var selected: Int?
    var pencil = false
    var solved: Bool { marks.values == puzzle.solution }

    init(_ puzzle: Puzzle) {
        self.puzzle = puzzle
        marks = Marks(values: puzzle.clues)
    }

    mutating func enter(_ digit: Int) {
        guard let i = selected, puzzle.clues[i] == 0, !solved,
              (0...9).contains(digit) else { return }
        let before = marks
        if digit == 0 {
            marks.values[i] = 0
            marks.notes[i] = 0
        } else if pencil {
            guard marks.values[i] == 0 else { return }
            marks.notes[i] ^= 1 << digit
        } else {
            marks.values[i] = digit
            marks.notes[i] = 0
            if digit == puzzle.solution[i] {
                for j in marks.notes.indices where Puzzle.peers(i, j) {
                    marks.notes[j] &= ~(1 << digit)
                }
            }
        }
        if marks != before {
            history.append(before)
            if history.count > 64 { history.removeFirst() }
        }
    }

    mutating func undo() {
        guard !solved, let previous = history.popLast() else { return }
        marks = previous
    }
}
