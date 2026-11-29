import SwiftUI
import XCTest
@testable import AlexSudoku

final class SudokuTests: XCTestCase {
    // Independent solver to verify generated puzzles have a unique solution matching puzzle.solution.
    private func solutions(_ clues: [Int]) -> [[Int]] {
        var board = clues
        var found: [[Int]] = []
        func visit() {
            var next: Int?
            var best = Array(1...9)
            for i in board.indices where board[i] == 0 {
                let row = i / 9, col = i % 9
                let boxStart = row / 3 * 27 + col / 3 * 3
                var options = Set(1...9)
                for j in 0..<9 {
                    options.remove(board[row * 9 + j])
                    options.remove(board[j * 9 + col])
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

    func testPuzzleGenerationUniquenessAndRoundFlow() throws {
        for level in Level.allCases {
            for _ in 0..<8 {
                let puzzle = Puzzle.generate(level)
                XCTAssertEqual(solutions(puzzle.clues), [puzzle.solution])
                let empties = puzzle.clues.indices.filter { puzzle.clues[$0] == 0 }
                XCTAssertFalse(empties.isEmpty)
                XCTAssertLessThanOrEqual(empties.count, level.blanks)

                var round = Round(puzzle)
                let index = try XCTUnwrap(empties.first { i in empties.contains { $0 != i && Puzzle.peers(i, $0) } })
                let peer = try XCTUnwrap(empties.first { $0 != index && Puzzle.peers(index, $0) })
                let digit = puzzle.solution[index]

                round.selected = peer
                round.pencil = true
                round.enter(digit)
                XCTAssertEqual(round.marks.notes[peer], 1 << digit)

                round.pencil = false
                round.selected = index
                let original = round.marks
                round.enter(digit)
                XCTAssertEqual(round.marks.notes[peer], 0)

                round.undo()
                XCTAssertEqual(round.marks, original)

                let data = try PropertyListEncoder().encode(round)
                let restored = try PropertyListDecoder().decode(Round.self, from: data)
                XCTAssertEqual(restored.marks, original)
                XCTAssertEqual(restored.selected, index)
            }
        }
    }

    func testDailyChallengeDSTAndStreakRules() {
        let day = DailyChallenge.dayID()
        XCTAssertEqual(DailyChallenge.streak(through: day, checked: [day - 4, day - 2]), 0)
        XCTAssertEqual(DailyChallenge.streak(through: day, checked: [day - 3, day - 2, day - 1]), 3)
        XCTAssertEqual(DailyChallenge.streak(through: day, checked: [day - 3, day - 1, day]), 2)

        let formatter = ISO8601DateFormatter()
        let zone = TimeZone(identifier: "America/New_York")!
        let dst = formatter.date(from: "2026-03-08T05:00:00Z")!
        let next = formatter.date(from: "2026-03-09T04:00:00Z")!
        XCTAssertEqual(DailyChallenge.dayID(now: next, timeZone: zone) - DailyChallenge.dayID(now: dst, timeZone: zone), 1)

        for level in Level.allCases {
            let first = DailyChallenge.puzzle(day: day, level: level)
            let same = DailyChallenge.puzzle(day: day, level: level)
            let tomorrow = DailyChallenge.puzzle(day: day + 1, level: level)
            XCTAssertEqual(first.clues, same.clues)
            XCTAssertNotEqual(first.clues, tomorrow.clues)
            XCTAssertEqual(solutions(first.clues), [first.solution])
        }
    }

    @MainActor
    func testGameLegacyRestoreGuardsAndStartOverProtection() async throws {
        struct LegacyArchive: Encodable {
            let round: Round
            let records: [String: [Int]]
        }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "progress.plist")

        var free = Round(Puzzle.generate(.medium))
        free.elapsed = 6_000
        let old = LegacyArchive(round: free, records: ["easy": [123, 456]])
        try PropertyListEncoder().encode(old).write(to: file)

        let game = Game(file: file)
        game.scene(active: true)
        XCTAssertEqual(game.round?.puzzle.clues, free.puzzle.clues)
        XCTAssertEqual(game.records["easy"], [123, 456])

        await game.openPreferredMode()
        XCTAssertTrue(game.isDaily)
        XCTAssertEqual(game.round?.puzzle.level, .easy)

        await game.resumeFree()
        XCTAssertFalse(game.isDaily)
        XCTAssertEqual(game.round?.puzzle.clues, free.puzzle.clues)

        let firstEmpty = try XCTUnwrap(free.puzzle.clues.firstIndex(of: 0))
        game.write(free.puzzle.solution[firstEmpty], at: firstEmpty)
        XCTAssertEqual(game.round?.marks.values[firstEmpty], free.puzzle.solution[firstEmpty])

        // Undo and clearEntries must be ignored while paused
        game.togglePause()
        game.undo()
        XCTAssertEqual(game.round?.marks.values[firstEmpty], free.puzzle.solution[firstEmpty])
        game.clearEntries()
        XCTAssertEqual(game.round?.marks.values[firstEmpty], free.puzzle.solution[firstEmpty])

        // Start Over marks restarted and prevents recording into Top Scores
        let mediumBefore = game.records["medium"] ?? []
        game.startOver()
        XCTAssertEqual(game.round?.restarted, true)
        XCTAssertEqual(game.round?.marks.values[firstEmpty], 0)
        for i in free.puzzle.clues.indices where free.puzzle.clues[i] == 0 {
            game.write(free.puzzle.solution[i], at: i)
        }
        XCTAssertEqual(game.round?.solved, true)
        XCTAssertNil(game.round?.personalBest)
        XCTAssertEqual(game.records["medium"] ?? [], mediumBefore)

        game.scene(active: false)
        let reopened = Game(file: file)
        XCTAssertEqual(reopened.records["easy"], [123, 456])
    }

    func testPencilScribbleDetection() {
        // Horizontal back-and-forth scribble should erase
        let scribble: [[CGPoint]] = [[
            CGPoint(x: 0, y: 10),
            CGPoint(x: 30, y: 12),
            CGPoint(x: 2, y: 14),
            CGPoint(x: 32, y: 16),
            CGPoint(x: 0, y: 18)
        ]]
        let scribbleBox = CGRect(x: 0, y: 10, width: 32, height: 8)
        XCTAssertTrue(InkView.isScribble(scribble, scribbleBox))
        XCTAssertGreaterThanOrEqual(InkView.reversals(scribble, scribbleBox.width) { $0.x }, 2)

        // Vertical stroke for "1" must not be treated as a scribble
        let verticalOne: [[CGPoint]] = [[
            CGPoint(x: 10, y: 0),
            CGPoint(x: 10, y: 30)
        ]]
        XCTAssertFalse(InkView.isScribble(verticalOne, CGRect(x: 10, y: 0, width: 0, height: 30)))

        // Simple figure "8" has vertical movement >= horizontal movement and < 8 reversals
        let figureEight: [[CGPoint]] = [[
            CGPoint(x: 15, y: 0),
            CGPoint(x: 5, y: 8),
            CGPoint(x: 25, y: 20),
            CGPoint(x: 15, y: 30),
            CGPoint(x: 5, y: 20),
            CGPoint(x: 25, y: 8),
            CGPoint(x: 15, y: 0)
        ]]
        XCTAssertFalse(InkView.isScribble(figureEight, CGRect(x: 5, y: 0, width: 20, height: 30)))
    }

    func testDuelClockAndCanvasInsets() {
        XCTAssertEqual(DuelScreen.clock(0), "0:00")
        XCTAssertEqual(DuelScreen.clock(266), "4:26")
        XCTAssertEqual(DuelScreen.clock(3661), "1:01:01")

        let insets = EdgeInsets(top: 10, leading: 20, bottom: 30, trailing: 40)
        XCTAssertEqual(DuelScreen.canvasInsets(insets, angle: 0), insets)
        XCTAssertEqual(DuelScreen.canvasInsets(insets, angle: 90), EdgeInsets(top: 40, leading: 10, bottom: 20, trailing: 30))
        XCTAssertEqual(DuelScreen.canvasInsets(insets, angle: 180), EdgeInsets(top: 30, leading: 40, bottom: 10, trailing: 20))
        XCTAssertEqual(DuelScreen.canvasInsets(insets, angle: 270), EdgeInsets(top: 20, leading: 30, bottom: 40, trailing: 10))
        XCTAssertEqual(DuelScreen.canvasInsets(insets, angle: -90), EdgeInsets(top: 20, leading: 30, bottom: 40, trailing: 10))
    }

    @MainActor
    func testDigitLockRapidFillAndCloudScoreMerge() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let game = Game(file: folder.appending(path: "lock.plist"), enableCloud: false)
        game.scene(active: true)
        await game.newGame(.easy)
        let round = try XCTUnwrap(game.round)
        let targetCell = try XCTUnwrap(round.puzzle.clues.firstIndex(of: 0))
        let digit = round.puzzle.solution[targetCell]

        game.select(targetCell)
        XCTAssertEqual(game.round?.selected, targetCell)
        game.toggleLock(digit)
        XCTAssertEqual(game.lockedDigit, digit)
        XCTAssertNil(game.round?.selected, "locking a digit must clear active cell focus")
        game.tapCell(targetCell)
        XCTAssertEqual(game.round?.marks.values[targetCell], digit)
        XCTAssertNil(game.round?.selected)

        // Toggle same digit unlocks
        game.toggleLock(digit)
        XCTAssertNil(game.lockedDigit)

        // CloudSync CRDT score merge must be idempotent and keep fastest 5
        let local = [100, 120, 120, 200, 300]
        let remote = [90, 120, 150, 200, 400]
        let merged = CloudSync.mergeTopScores(local, remote)
        XCTAssertEqual(merged, [90, 100, 120, 120, 150])
        XCTAssertEqual(CloudSync.mergeTopScores(merged, merged), merged)

        // Past daily archive round is deterministic, isolated from today, and persists
        let yesterday = game.daily.day - 1
        await game.playDaily(.easy, on: yesterday)
        XCTAssertTrue(game.isDaily)
        XCTAssertTrue(game.isPlayingPastDaily)
        XCTAssertEqual(game.activeDailyDay, yesterday)
        let pastRound = try XCTUnwrap(game.round)
        XCTAssertEqual(pastRound.puzzle.clues, DailyChallenge.puzzle(day: yesterday, level: .easy).clues)
        for i in pastRound.puzzle.clues.indices where pastRound.puzzle.clues[i] == 0 {
            game.write(pastRound.puzzle.solution[i], at: i)
        }
        XCTAssertEqual(game.dailyCompletedCount(on: yesterday), 1)
        XCTAssertEqual(game.daily.completed, 0)

        // Daily progression: easy -> medium -> hard -> nil
        await game.playDaily(.easy)
        XCTAssertEqual(game.nextUnsolvedDailyLevel(after: .easy), .medium)
        let dailyEasy = try XCTUnwrap(game.round)
        for i in dailyEasy.puzzle.clues.indices where dailyEasy.puzzle.clues[i] == 0 {
            game.write(dailyEasy.puzzle.solution[i], at: i)
        }
        XCTAssertEqual(game.nextUnsolvedDailyLevel(after: .easy), .medium)
        await game.playDaily(.medium)
        XCTAssertEqual(game.nextUnsolvedDailyLevel(after: .medium), .hard)
    }

    func testGhostReplayCompressionMilestoneAndPlayback() throws {
        let level: Level = .medium
        let today = DailyChallenge.dayID()
        let puzzle = Puzzle.generate(level)
        let packed = GhostReplay.packClues(puzzle.clues)
        XCTAssertEqual(packed.count, 41)
        let unpacked = GhostReplay.unpackClues(packed)
        XCTAssertEqual(unpacked, puzzle.clues)

        let reconstructed = try XCTUnwrap(Puzzle.solveUnique(unpacked, level: level))
        XCTAssertEqual(reconstructed.solution, puzzle.solution)

        let blanks = puzzle.clues.indices.filter { puzzle.clues[$0] == 0 }
        let sampleReplay = GhostReplay(
            dayID: today - 19,
            level: level,
            completedAt: Date(timeIntervalSince1970: 1_780_000_000),
            durationDecis: 1200,
            totalBlanks: UInt8(blanks.count),
            source: .free(packedClues: packed),
            events: [
                GhostEvent(dtDecis: 20, cell: UInt8(blanks[0]), kind: .placeWrong),
                GhostEvent(dtDecis: 40, cell: UInt8(blanks[0]), kind: .erase),
                GhostEvent(dtDecis: 60, cell: UInt8(blanks[0]), kind: .placeCorrect),
                GhostEvent(dtDecis: 100, cell: UInt8(blanks[1]), kind: .placeCorrect)
            ]
        )
        let compressed = try XCTUnwrap(sampleReplay.compressedData())
        let restored = try XCTUnwrap(GhostReplay.decompress(compressed))
        XCTAssertEqual(restored, sampleReplay)

        // Anti-spoiler snapshot tracks remainingCount and transitions accurately
        let sWrong = GhostPlayback.snapshot(replay: restored, clues: puzzle.clues, at: 2.5)
        XCTAssertEqual(sWrong.cells[blanks[0]], .wrong)
        XCTAssertEqual(sWrong.remainingCount, blanks.count)

        let sErase = GhostPlayback.snapshot(replay: restored, clues: puzzle.clues, at: 4.5)
        XCTAssertEqual(sErase.cells[blanks[0]], .empty)
        XCTAssertEqual(sErase.remainingCount, blanks.count)

        let sPlaced = GhostPlayback.snapshot(replay: restored, clues: puzzle.clues, at: 10.5)
        XCTAssertEqual(sPlaced.cells[blanks[0]], .filled)
        XCTAssertEqual(sPlaced.cells[blanks[1]], .filled)
        XCTAssertEqual(sPlaced.remainingCount, blanks.count - 2)

        let sFinished = GhostPlayback.snapshot(replay: restored, clues: puzzle.clues, at: 125.0)
        XCTAssertTrue(sFinished.finished)
        XCTAssertEqual(sFinished.remainingCount, 0)

        // Ceremonial 1-year window strictly matches 363...368 days ago
        let replay362 = GhostReplay(dayID: today - 362, level: .easy, completedAt: .now, durationDecis: 900, totalBlanks: 30, source: .daily(dayID: today - 362), events: sampleReplay.events)
        let outsideOnly = GhostMatcher.availableMatches(from: [replay362], today: today)
        XCTAssertFalse(outsideOnly.contains(where: { $0.milestone == .oneYear }))

        let replay365 = GhostReplay(dayID: today - 365, level: .hard, completedAt: .now, durationDecis: 3100, totalBlanks: 58, source: .daily(dayID: today - 365), events: sampleReplay.events)
        let replay19 = GhostReplay(dayID: today - 19, level: .medium, completedAt: .now, durationDecis: 1800, totalBlanks: 45, source: .daily(dayID: today - 19), events: sampleReplay.events)
        let matches = GhostMatcher.availableMatches(from: [replay365, replay19, replay362], today: today)
        XCTAssertEqual(matches.first?.milestone, .oneYear)
        XCTAssertEqual(matches.first?.daysAgo, 365)
        XCTAssertEqual(GhostMatcher.featuredMatch(from: [replay365, replay19], today: today)?.milestone, .oneYear)
    }

    @MainActor
    func testGhostStorePerDayThreeDifficultiesAutoCheckInAndLockRevert() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "game.plist")
        let game = Game(file: file, enableCloud: false)
        game.scene(active: true)

        // Same-day in-progress Free Play stays open on relaunch
        await game.newGame(.easy)
        let openCheck = game.round?.puzzle.clues
        let target = try XCTUnwrap(openCheck?.firstIndex(of: 0))
        // Test tap-1 double-tap lock revert
        game.select(target)
        let wrongDigit = (game.round!.puzzle.solution[target] % 9) + 1
        game.enter(wrongDigit)
        XCTAssertEqual(game.round?.marks.values[target], wrongDigit)
        game.revertLastStepForLock()
        XCTAssertEqual(game.round?.marks.values[target], 0)
        game.toggleLock(wrongDigit)
        XCTAssertEqual(game.lockedDigit, wrongDigit)
        game.clearLock()

        await game.openPreferredMode()
        // Same-day initial launch still goes to Daily unless already marked same-day; verify second launch preserves Free Play
        await game.resumeFree()
        await game.openPreferredMode()
        XCTAssertFalse(game.isDaily)

        // Solving all 3 daily puzzles auto checks in and stores 1 replay per difficulty
        for level in Level.allCases {
            await game.playDaily(level)
            let rd = try XCTUnwrap(game.round)
            for i in rd.puzzle.clues.indices where rd.puzzle.clues[i] == 0 {
                game.write(rd.puzzle.solution[i], at: i)
            }
        }
        XCTAssertTrue(game.checkedIn)
        XCTAssertTrue(game.lastSolveAutoCheckedIn)
        let today = game.daily.day
        for level in Level.allCases {
            XCTAssertNotNil(game.ghostStore.replay(dayID: today, level: level))
        }
        // Unfinished restarted game should not overwrite valid best replay
        await game.newGame(.easy)
        game.togglePause()
        game.startOver()
        let restarted = try XCTUnwrap(game.round)
        for i in restarted.puzzle.clues.indices where restarted.puzzle.clues[i] == 0 {
            game.write(restarted.puzzle.solution[i], at: i)
        }
        XCTAssertEqual(game.ghostStore.replay(dayID: today, level: .easy)?.source, .daily(dayID: today))
    }
}
