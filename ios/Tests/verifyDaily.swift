import Foundation

@MainActor
func verifyDaily() async throws {
    let day = DailyChallenge.dayID()
    precondition(DailyChallenge.streak(through: day, checked: [day - 4, day - 2]) == 0)
    precondition(DailyChallenge.streak(through: day, checked: [day - 3, day - 2, day - 1]) == 3)
    precondition(DailyChallenge.streak(through: day, checked: [day - 3, day - 1, day]) == 2)

    let formatter = ISO8601DateFormatter()
    let zone = TimeZone(identifier: "America/New_York")!
    let dst = formatter.date(from: "2026-03-08T05:00:00Z")!
    let next = formatter.date(from: "2026-03-09T04:00:00Z")!
    precondition(DailyChallenge.dayID(now: next, timeZone: zone) - DailyChallenge.dayID(now: dst, timeZone: zone) == 1)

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
    precondition(game.round?.puzzle.clues == free.puzzle.clues && game.records["easy"] == [123, 456])
    precondition(game.dailyTime == 0)
    game.checkIn()
    precondition(!game.checkedIn)

    await game.openPreferredMode()
    precondition(game.isDaily && game.round?.puzzle.level == .easy)
    await game.resumeFree()
    precondition(!game.isDaily && game.round?.puzzle.clues == free.puzzle.clues)

    for level in Level.allCases {
        let first = DailyChallenge.puzzle(day: day, level: level)
        let same = DailyChallenge.puzzle(day: day, level: level)
        let tomorrow = DailyChallenge.puzzle(day: day + 1, level: level)
        precondition(first.clues == same.clues && first.clues != tomorrow.clues)
        precondition(solutions(first.clues) == [first.solution])
        await game.playDaily(level)
        guard let round = game.round else { preconditionFailure("Missing daily round") }
        precondition(round.puzzle.clues == first.clues)
        try await Task.sleep(for: .milliseconds(420))
        for i in round.puzzle.clues.indices where round.puzzle.clues[i] == 0 {
            game.select(i)
            game.enter(round.puzzle.solution[i])
        }
        precondition(game.round?.solved == true)
        if level != .hard {
            game.checkIn()
            precondition(!game.checkedIn)
        }
        await game.resumeFree()
        precondition(game.round?.puzzle.clues == free.puzzle.clues && game.time >= free.elapsed)
    }

    precondition((1..<10).contains(game.dailyTime))
    precondition(game.daily.completed == 3 && game.streak == 0)
    game.checkIn()
    game.checkIn()
    game.scene(active: false)
    let reopened = Game(file: file)
    precondition(reopened.checkedIn && reopened.streak == 1 && reopened.dailyTime == game.dailyTime)
    precondition(reopened.records["easy"] == [0, 123, 456])
    await reopened.openPreferredMode()
    precondition(!reopened.isDaily && reopened.round?.puzzle.clues == free.puzzle.clues)

    // Verify paused guards and startOver leaderboard protection
    reopened.scene(active: true)
    let firstEmpty = free.puzzle.clues.firstIndex(of: 0)!
    reopened.write(free.puzzle.solution[firstEmpty], at: firstEmpty)
    precondition(reopened.round?.marks.values[firstEmpty] == free.puzzle.solution[firstEmpty])
    reopened.togglePause()
    reopened.undo()
    precondition(reopened.round?.marks.values[firstEmpty] == free.puzzle.solution[firstEmpty], "undo must be ignored while paused")
    let mediumBefore = reopened.records["medium"] ?? []
    reopened.startOver()
    precondition(reopened.round?.restarted == true && reopened.round?.marks.values[firstEmpty] == 0)
    for i in free.puzzle.clues.indices where free.puzzle.clues[i] == 0 {
        reopened.write(free.puzzle.solution[i], at: i)
    }
    precondition(reopened.round?.solved == true)
    precondition(reopened.round?.personalBest == nil && (reopened.records["medium"] ?? []) == mediumBefore, "restarted round must not record top scores")

    print("Daily puzzles, legacy save, separate clocks, check-in, rollover, restart protection and streak rules passed")
}
