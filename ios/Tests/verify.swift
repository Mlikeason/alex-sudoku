import Foundation

// Independent solver used to check that the generated clues determine exactly
// the stored answer without relying on the app's bit-mask solver.
func solutions(_ clues: [Int]) -> [[Int]] {
    var board = clues
    var found: [[Int]] = []
    func visit() {
        var next: Int?
        var best = Array(1...9)
        for i in board.indices where board[i] == 0 {
            let row = i / 9, column = i % 9
            let boxStart = row / 3 * 27 + column / 3 * 3
            var options = Set(1...9)
            for j in 0..<9 {
                options.remove(board[row * 9 + j])
                options.remove(board[j * 9 + column])
                options.remove(board[boxStart + j / 3 * 9 + j % 3])
            }
            if options.isEmpty { return }
            if next == nil || options.count < best.count {
                next = i
                best = Array(options)
            }
        }
        guard let i = next else { found.append(board); return }
        for n in best {
            board[i] = n
            visit()
            board[i] = 0
            if found.count == 2 { return }
        }
    }
    visit()
    return found
}

@main struct Verify {
    @MainActor static func main() async throws {
        for level in Level.allCases {
            for _ in 0..<24 {
                let puzzle = Puzzle.generate(level)
                precondition(solutions(puzzle.clues) == [puzzle.solution])
                let empties = puzzle.clues.indices.filter { puzzle.clues[$0] == 0 }
                precondition(empties.count <= level.blanks && !empties.isEmpty)
                var game = Round(puzzle)
                let index = empties.first { i in empties.contains { $0 != i && Puzzle.peers(i, $0) } }!
                let peer = empties.first { $0 != index && Puzzle.peers(index, $0) }!
                let n = puzzle.solution[index]
                game.selected = peer
                game.pencil = true
                game.enter(n)
                precondition(game.marks.notes[peer] == 1 << n)
                game.pencil = false
                game.selected = index
                let original = game.marks
                game.enter(n)
                precondition(game.marks.notes[peer] == 0)
                game.undo()
                precondition(game.marks == original)
                let data = try PropertyListEncoder().encode(game)
                game = try PropertyListDecoder().decode(Round.self, from: data)
                precondition(game.marks == original && game.selected == index)
                for i in empties {
                    game.selected = i
                    game.enter(puzzle.solution[i])
                }
                precondition(game.solved)
            }
        }
        try await verifyDaily()
        print("72 unique puzzles, note pruning, undo, restore and completion passed")
    }
}
