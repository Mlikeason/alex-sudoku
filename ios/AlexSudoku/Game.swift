import Observation
import SwiftUI

enum MoveFeedback: Equatable {
    case none, placed, note, erased, wrong, solved
}

struct LatestScore: Codable {
    let level: Level
    let seconds: Int
    let rankIndex: Int?
}

private struct Archive: Codable {
    var round: Round?
    var records: [String: [Int]] = [:]
    var latestScore: LatestScore?
    var daily: DailyChallenge?
    var dailyLevel: Level?
    var checkIns: Set<Int>?
    var pastDaily: [Int: DailyChallenge]?
    var activeDailyDay: Int?
    var lastOpenedDay: Int?
    var pendingPastDailyKeys: Set<String>?

    var current: Round? {
        get {
            guard let level = dailyLevel else { return round }
            if let pastDay = activeDailyDay {
                return pastDaily?[pastDay]?.rounds[level.rawValue]
            }
            return daily?.rounds[level.rawValue]
        }
        set {
            if let level = dailyLevel {
                if let pastDay = activeDailyDay {
                    pastDaily?[pastDay]?.rounds[level.rawValue] = newValue
                } else {
                    daily?.rounds[level.rawValue] = newValue
                }
            } else {
                round = newValue
            }
        }
    }
}

@MainActor
@Observable
final class Game {
    private var archive: Archive
    private(set) var loading = false
    private(set) var paused = false
    private(set) var saveFailed = false
    private(set) var clockRunning = false
    private(set) var feedbackNonce = 0
    private(set) var lastFeedback: MoveFeedback = .none
    private(set) var lockedDigit: Int?
    private(set) var comboCount = 0
    private(set) var lastPlacedCell: Int?
    private(set) var lastPlacedNonce = 0
    private(set) var lastSolveAutoCheckedIn = false

    let ghostStore: GhostStore

    @ObservationIgnored var onFeedback: ((MoveFeedback, Int, Bool) -> Void)?
    @ObservationIgnored var onLockChanged: ((Bool) -> Void)?
    @ObservationIgnored var onCellSelected: (() -> Void)?

    @ObservationIgnored private var active = false
    @ObservationIgnored private var sheetOpen = false
    @ObservationIgnored private var started: TimeInterval?
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "com.mlikeason.AlexSudoku.save", qos: .utility)
    @ObservationIgnored private var pendingSaveWork: DispatchWorkItem?
    @ObservationIgnored private var lastComboAt: TimeInterval = 0
    @ObservationIgnored private let cloudEnabled: Bool
    @ObservationIgnored private var cloudObserver: NSObjectProtocol?
    @ObservationIgnored private let cloudHistory: CloudKitHistorySync?
    @ObservationIgnored private var historySyncInFlight = false

    var round: Round? { archive.current }
    var freeRound: Round? { archive.round }
    var records: [String: [Int]] { archive.records }
    var latestScore: LatestScore? { archive.latestScore }
    var isDaily: Bool { archive.dailyLevel != nil }
    var activeDailyDay: Int? { archive.dailyLevel != nil ? (archive.activeDailyDay ?? daily.day) : nil }
    var isPlayingPastDaily: Bool {
        guard let active = activeDailyDay else { return false }
        return active < daily.day
    }
    var daily: DailyChallenge { archive.daily ?? DailyChallenge(day: DailyChallenge.dayID()) }
    func dailyChallenge(for day: Int) -> DailyChallenge {
        if day == daily.day { return daily }
        return archive.pastDaily?[day] ?? DailyChallenge(day: day)
    }

    func nextUnsolvedDailyLevel(after current: Level) -> Level? {
        guard isDaily else { return nil }
        let targetDay = activeDailyDay ?? daily.day
        let challenge = dailyChallenge(for: targetDay)
        let all = Level.allCases
        guard let idx = all.firstIndex(of: current) else { return nil }
        let ordered = Array(all[(idx + 1)...]) + Array(all[..<idx])
        return ordered.first { challenge.rounds[$0.rawValue]?.solved != true }
    }
    func checked(on day: Int) -> Bool { archive.checkIns?.contains(day) == true }
    func dailyCompletedCount(on day: Int) -> Int {
        if day == daily.day { return daily.completed }
        if let past = archive.pastDaily?[day] { return past.completed }
        return checked(on: day) ? Level.allCases.count : 0
    }
    var checkedIn: Bool { archive.checkIns?.contains(daily.day) == true }
    var streak: Int { DailyChallenge.streak(through: daily.day, checked: archive.checkIns ?? []) }
    var dailyTime: Int { Int(daily.totalTime + (isDaily && !isPlayingPastDaily ? liveTime : 0)) }
    func totalTime(for day: Int) -> Int {
        let base = dailyChallenge(for: day).totalTime
        let live = (activeDailyDay == day) ? liveTime : 0
        return Int(base + live)
    }
    var time: TimeInterval { (round?.elapsed ?? 0) + liveTime }

    private var liveTime: TimeInterval {
        started.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0
    }

    init(file: URL = URL.applicationSupportDirectory.appending(path: "alex-sudoku-v1.plist"), enableCloud: Bool = false) {
        self.file = file
        self.cloudEnabled = enableCloud
        let ghostURL = file.deletingLastPathComponent().appending(path: "ghost-replays-v1.bin")
        self.ghostStore = GhostStore(file: ghostURL)
        self.cloudHistory = enableCloud ? CloudKitHistorySync(tokenDirectory: file.deletingLastPathComponent()) : nil
        archive = (try? Data(contentsOf: file)).flatMap {
            try? PropertyListDecoder().decode(Archive.self, from: $0)
        } ?? Archive()
        refreshDay()
        if enableCloud {
            pullCloud()
            cloudObserver = CloudSync.startObserving { [weak self] in
                Task { @MainActor [weak self] in self?.pullCloud() }
            }
            Task { @MainActor [weak self] in
                await self?.syncCloudHistory()
            }
        }
    }

    deinit {
        if let cloudObserver { NotificationCenter.default.removeObserver(cloudObserver) }
    }

    func openPreferredMode() async {
        refreshDay()
        let isNewDay = archive.lastOpenedDay != daily.day
        archive.lastOpenedDay = daily.day
        if !isNewDay && !isDaily, let savedFree = freeRound, !savedFree.solved {
            save()
            return
        }
        if let next = Level.allCases.first(where: { daily.rounds[$0.rawValue]?.solved != true }) {
            let resume = archive.dailyLevel.flatMap { daily.rounds[$0.rawValue]?.solved == false ? $0 : nil }
            await playDaily(resume ?? next)
        } else if isDaily {
            await resumeFree()
        } else if freeRound == nil {
            await newGame(.medium)
        } else {
            save()
        }
    }

    func newGame(_ level: Level) async {
        guard !loading else { return }
        loading = true
        lockedDigit = nil
        lastSolveAutoCheckedIn = false
        syncClock()
        let puzzle = await Task.detached(priority: .userInitiated) { Puzzle.generate(level) }.value
        archive.round = Round(puzzle)
        archive.dailyLevel = nil
        archive.activeDailyDay = nil
        paused = false
        loading = false
        syncClock()
        save(immediate: true)
    }

    func playDaily(_ level: Level, on requestedDay: Int? = nil) async {
        guard !loading else { return }
        refreshDay()
        let today = daily.day
        let targetDay = min(requestedDay ?? today, today)
        loading = true
        lockedDigit = nil
        lastSolveAutoCheckedIn = false
        syncClock()
        let isPast = targetDay < today
        let existingRound = isPast
            ? archive.pastDaily?[targetDay]?.rounds[level.rawValue]
            : daily.rounds[level.rawValue]

        if existingRound == nil {
            let puzzle = await Task.detached(priority: .userInitiated) {
                DailyChallenge.puzzle(day: targetDay, level: level)
            }.value
            refreshDay()
            guard isPast || daily.day == targetDay else {
                loading = false
                syncClock()
                return
            }
            if isPast {
                var store = archive.pastDaily ?? [:]
                var challenge = store[targetDay] ?? DailyChallenge(day: targetDay)
                challenge.rounds[level.rawValue] = Round(puzzle)
                store[targetDay] = challenge
                archive.pastDaily = store
            } else {
                archive.daily?.rounds[level.rawValue] = Round(puzzle)
            }
        }
        archive.activeDailyDay = isPast ? targetDay : nil
        archive.dailyLevel = level
        paused = false
        loading = false
        syncClock()
        save()
    }

    func resumeFree() async {
        guard !loading, isDaily else { return }
        guard freeRound != nil else {
            await newGame(.medium)
            return
        }
        stopClock()
        lockedDigit = nil
        lastSolveAutoCheckedIn = false
        archive.dailyLevel = nil
        archive.activeDailyDay = nil
        paused = false
        syncClock()
        save()
    }

    func checkIn() {
        refreshDay()
        guard let challenge = archive.daily else { return }
        var checked = archive.checkIns ?? []
        guard challenge.checkIn(on: DailyChallenge.dayID(), checked: &checked) else { return }
        archive.checkIns = checked
        save(syncCloud: true)
    }

    func refreshDay() {
        let today = DailyChallenge.dayID()
        guard archive.daily?.day != today else { return }
        if let previous = archive.daily, !previous.rounds.isEmpty {
            var store = archive.pastDaily ?? [:]
            store[previous.day] = previous
            archive.pastDaily = store
        }
        if isDaily && !isPlayingPastDaily {
            stopClock()
            archive.dailyLevel = nil
            archive.activeDailyDay = nil
            paused = false
        }
        archive.daily = DailyChallenge(day: today)
        syncClock()
        save(syncCloud: true)
    }

    func scene(active: Bool) {
        self.active = active
        if active {
            refreshDay()
            if cloudEnabled {
                Task { @MainActor [weak self] in await self?.syncCloudHistory() }
            }
        }
        syncClock()
        if !active { save(sync: true, syncCloud: true) }
    }

    func cover(_ visible: Bool) {
        if visible { refreshDay() }
        sheetOpen = visible
        syncClock()
        save()
    }

    func togglePause() {
        paused.toggle()
        if paused { lockedDigit = nil }
        syncClock()
        save()
    }

    func startOver() {
        refreshDay()
        guard paused, let current = round, !current.solved else { return }
        var fresh = Round(current.puzzle)
        fresh.restarted = true
        fresh.replayEvents = []
        archive.current = fresh
        lockedDigit = nil
        lastSolveAutoCheckedIn = false
        paused = false
        syncClock()
        save()
    }

    /// 双击数字锁定前，悄无声息撤回第一下误触填入的一步（避免报错声/污染撤回历史）
    func revertLastStepForLock() {
        guard var current = round, !current.solved, !paused, !loading, !current.history.isEmpty else { return }
        let beforeValues = current.marks.values
        current.undo()
        if current.marks.values != beforeValues, var events = current.replayEvents {
            for i in 0..<81 where beforeValues[i] != current.marks.values[i] {
                if let idx = events.lastIndex(where: { Int($0.cell) == i }) {
                    events.remove(at: idx)
                }
            }
            current.replayEvents = events
        }
        archive.current = current
        comboCount = 0
        save()
    }

    func select(_ i: Int) {
        guard (0..<81).contains(i), archive.current?.selected != i else { return }
        archive.current?.selected = i
        if lockedDigit == nil { onCellSelected?() }
    }

    /// 格子点击：若开启了数字锁定连填，点空白格直接填入锁定的数字（笔记模式下则切换笔记），填完保持无选框焦点
    func tapCell(_ i: Int) {
        if let digit = lockedDigit, let current = round, !paused, !loading, !current.solved,
           current.puzzle.clues.indices.contains(i), current.puzzle.clues[i] == 0 {
            archive.current?.selected = i
            enter(digit)
            if lockedDigit != nil {
                archive.current?.selected = nil
            }
            return
        }
        select(i)
    }

    func toggleLock(_ digit: Int) {
        guard (1...9).contains(digit), let current = round, !paused, !loading, !current.solved else { return }
        if lockedDigit == digit {
            lockedDigit = nil
            comboCount = 0
            onLockChanged?(false)
            return
        }
        let placed = current.marks.values.indices.filter {
            current.marks.values[$0] == digit && current.puzzle.solution[$0] == digit
        }.count
        guard placed < 9 else { return }
        lockedDigit = digit
        archive.current?.selected = nil
        comboCount = 0
        onLockChanged?(true)
    }

    func clearLock() {
        guard lockedDigit != nil else { return }
        lockedDigit = nil
        comboCount = 0
        onLockChanged?(false)
    }

    func moveSelection(rowDelta: Int, colDelta: Int) {
        guard let current = round, !paused, !loading, !current.solved else { return }
        let base = current.selected ?? 40
        let r = (base / 9 + rowDelta + 9) % 9
        let c = (base % 9 + colDelta + 9) % 9
        select(r * 9 + c)
    }

    func togglePencil() {
        guard let current = round, !paused, !loading, !current.solved else { return }
        archive.current?.pencil.toggle()
        save()
    }

    func enter(_ digit: Int) {
        let wasDaily = isDaily
        refreshDay()
        guard wasDaily == isDaily, var current = round, !current.solved, !paused, !loading else { return }
        let before = current.marks
        let selectedIndex = current.selected
        let wasPencil = current.pencil
        current.enter(digit)
        guard before != current.marks else { return }
        let stepElapsed = time
        recordDiffEvents(from: before.values, to: current.marks.values, solution: current.puzzle.solution, in: &current, at: stepElapsed)
        archive.current = current
        var shouldSyncCloud = false
        if current.solved {
            lockedDigit = nil
            comboCount = 0
            syncClock()
            let finishSeconds = Int(time)
            if current.restarted != true {
                let level = current.puzzle.level
                var scores = archive.records[level.rawValue] ?? []
                archive.current?.personalBest = scores.first.map { finishSeconds < $0 } ?? true
                let index = scores.firstIndex { $0 >= finishSeconds } ?? scores.endIndex
                scores.insert(finishSeconds, at: index)
                archive.records[level.rawValue] = Array(scores.prefix(5))
                archive.latestScore = LatestScore(level: level, seconds: finishSeconds, rankIndex: index < 5 ? index : nil)

                let blanks = current.puzzle.clues.filter { $0 == 0 }.count
                let source: GhostPuzzleSource = if let day = activeDailyDay {
                    .daily(dayID: day)
                } else {
                    .free(packedClues: GhostReplay.packClues(current.puzzle.clues))
                }
                let durationDecis = UInt16(min(Double(UInt16.max), max(1, (time * 10.0).rounded())))
                let replay = GhostReplay(
                    dayID: daily.day,
                    level: level,
                    completedAt: Date(),
                    durationDecis: durationDecis,
                    totalBlanks: UInt8(blanks),
                    source: source,
                    events: current.replayEvents ?? []
                )
                ghostStore.recordIfBest(replay, today: daily.day)
            }
            if isDaily && !isPlayingPastDaily && daily.canCheckIn && !checkedIn {
                var checked = archive.checkIns ?? []
                if daily.checkIn(on: daily.day, checked: &checked) {
                    archive.checkIns = checked
                    lastSolveAutoCheckedIn = true
                }
            } else if isPlayingPastDaily, let pastDay = activeDailyDay {
                var pending = archive.pendingPastDailyKeys ?? []
                pending.insert("\(pastDay)_\(current.puzzle.level.rawValue)")
                archive.pendingPastDailyKeys = pending
            }
            shouldSyncCloud = true
            if let i = selectedIndex {
                lastPlacedCell = i
                lastPlacedNonce &+= 1
            }
            emit(.solved)
            if cloudEnabled {
                Task { @MainActor [weak self] in await self?.syncCloudHistory() }
            }
        } else if digit == 0 {
            comboCount = 0
            emit(.erased)
        } else if wasPencil {
            emit(.note)
        } else if let i = selectedIndex, current.marks.values[i] != current.puzzle.solution[i] {
            comboCount = 0
            emit(.wrong)
        } else {
            let now = ProcessInfo.processInfo.systemUptime
            if lockedDigit != nil || (now - lastComboAt < 1.8) {
                comboCount += 1
            } else {
                comboCount = 1
            }
            lastComboAt = now

            var unitCompleted = false
            if let i = selectedIndex {
                lastPlacedCell = i
                lastPlacedNonce &+= 1
                unitCompleted = completedAnyUnit(at: i, digit: digit, in: current)
            }
            if let locked = lockedDigit {
                let count = current.marks.values.indices.filter {
                    current.marks.values[$0] == locked && current.puzzle.solution[$0] == locked
                }.count
                if count == 9 {
                    unitCompleted = true
                    lockedDigit = nil
                }
            }
            emit(.placed, combo: lockedDigit != nil ? comboCount : 0, unitCompleted: unitCompleted)
        }
        save(syncCloud: shouldSyncCloud)
    }

    private func completedAnyUnit(at index: Int, digit: Int, in round: Round) -> Bool {
        let r = index / 9, c = index % 9, b = Puzzle.box(index)
        let vals = round.marks.values
        let sol = round.puzzle.solution
        let rowDone = (0..<9).allSatisfy { let k = r * 9 + $0; return vals[k] == sol[k] }
        if rowDone { return true }
        let colDone = (0..<9).allSatisfy { let k = $0 * 9 + c; return vals[k] == sol[k] }
        if colDone { return true }
        let br = (b / 3) * 3, bc = (b % 3) * 3
        let boxDone = (0..<9).allSatisfy { let k = (br + $0 / 3) * 9 + (bc + $0 % 3); return vals[k] == sol[k] }
        if boxDone { return true }
        let digitCount = (0..<81).reduce(0) { $0 + (vals[$1] == digit && sol[$1] == digit ? 1 : 0) }
        return digitCount == 9
    }

    func write(_ digit: Int, at index: Int) {
        let wasDaily = isDaily
        refreshDay()
        guard wasDaily == isDaily, let current = round, !paused, !loading, !current.solved,
              current.puzzle.clues.indices.contains(index), current.puzzle.clues[index] == 0 else { return }
        select(index)
        // 笔记开着时写成小字（同一个数字再写一遍就去掉）；涂抹 = 0，清掉这一格的数字和小字
        enter(digit)
    }

    func clearEntries() {
        let wasDaily = isDaily
        refreshDay()
        guard wasDaily == isDaily, var current = round, !current.solved, !paused, !loading else { return }
        let empty = Marks(values: current.puzzle.clues)
        guard current.marks != empty else { return }
        let beforeValues = current.marks.values
        current.history = Array((current.history + [current.marks]).suffix(64))
        current.marks = empty
        recordDiffEvents(from: beforeValues, to: empty.values, solution: current.puzzle.solution, in: &current, at: time)
        archive.current = current
        emit(.erased)
        save()
    }

    func undo() {
        let wasDaily = isDaily
        refreshDay()
        guard wasDaily == isDaily, var current = round, !current.solved, !paused, !loading,
              !current.history.isEmpty else { return }
        let beforeValues = current.marks.values
        current.undo()
        recordDiffEvents(from: beforeValues, to: current.marks.values, solution: current.puzzle.solution, in: &current, at: time)
        archive.current = current
        emit(.erased)
        save()
    }

    private func recordDiffEvents(from oldValues: [Int], to newValues: [Int], solution: [Int], in round: inout Round, at elapsed: TimeInterval) {
        var events = round.replayEvents ?? []
        let dt = UInt16(min(Double(UInt16.max), max(0, (elapsed * 10.0).rounded())))
        var changed = false
        for i in 0..<81 where oldValues[i] != newValues[i] {
            let kind: GhostEventKind = if newValues[i] == 0 {
                .erase
            } else if newValues[i] == solution[i] {
                .placeCorrect
            } else {
                .placeWrong
            }
            events.append(GhostEvent(dtDecis: dt, cell: UInt8(i), kind: kind))
            changed = true
        }
        if changed {
            round.replayEvents = events
        }
    }

    private func emit(_ feedback: MoveFeedback, combo: Int = 0, unitCompleted: Bool = false) {
        lastFeedback = feedback
        feedbackNonce &+= 1
        onFeedback?(feedback, combo, unitCompleted)
    }

    #if DEBUG
    /// 模拟器截 App Store 宣传图用：构造真实可玩的中等难度锁定局面 / 每日日历打卡记录
    func stageScreenshotDemo(_ mode: String) async {
        refreshDay()
        let today = daily.day
        if mode == "mediumLocked" {
            let puzzle = DailyChallenge.puzzle(day: today, level: .medium)
            var r = Round(puzzle)
            r.elapsed = 194
            // 填入部分正确数字（并让其中一个数字满 9 个展示对勾，另一个数字剩 3 个并锁定）
            var counts = Array(repeating: 0, count: 10)
            for v in puzzle.clues where v != 0 { counts[v] += 1 }
            let completeDigit = (1...9).max(by: { counts[$0] < counts[$1] }) ?? 9
            let lockTarget = (1...9).first(where: { $0 != completeDigit && counts[$0] <= 5 }) ?? 4
            for i in 0..<81 where puzzle.clues[i] == 0 {
                let sol = puzzle.solution[i]
                if sol == completeDigit {
                    r.marks.values[i] = sol
                } else if sol == lockTarget && counts[lockTarget] < 6 {
                    r.marks.values[i] = sol
                    counts[lockTarget] += 1
                } else if i % 4 == 0 && sol != lockTarget {
                    r.marks.values[i] = sol
                }
            }
            archive.round = r
            archive.dailyLevel = nil
            archive.activeDailyDay = nil
            paused = false
            loading = false
            lockedDigit = lockTarget
            archive.current?.selected = nil
            syncClock()
        } else if mode == "calendar" {
            var checked: Set<Int> = []
            for offset in 1...5 { checked.insert(today - offset) }
            checked.insert(today - 8)
            checked.insert(today - 9)
            archive.checkIns = checked
            // 给昨天和前两天加一些存档进度，让月历显示完整打卡点与部分进度点
            var past: [Int: DailyChallenge] = [:]
            let partialDay = today - 7
            var partial = DailyChallenge(day: partialDay)
            var pEasy = Round(DailyChallenge.puzzle(day: partialDay, level: .easy))
            pEasy.marks.values = pEasy.puzzle.solution
            pEasy.elapsed = 148
            partial.rounds["easy"] = pEasy
            var pMed = Round(DailyChallenge.puzzle(day: partialDay, level: .medium))
            pMed.marks.values = pMed.puzzle.solution
            pMed.elapsed = 274
            partial.rounds["medium"] = pMed
            past[partialDay] = partial
            archive.pastDaily = past

            var todayChallenge = DailyChallenge(day: today)
            var easyR = Round(DailyChallenge.puzzle(day: today, level: .easy))
            easyR.marks.values = easyR.puzzle.solution
            easyR.elapsed = 138
            todayChallenge.rounds["easy"] = easyR
            var medR = Round(DailyChallenge.puzzle(day: today, level: .medium))
            medR.elapsed = 245
            todayChallenge.rounds["medium"] = medR
            archive.daily = todayChallenge
            archive.dailyLevel = .medium
            archive.activeDailyDay = nil
            paused = false
            loading = false
            syncClock()
        } else if mode == "dailyDone" || mode == "dailyDonePanel" {
            // 今日三关全部完成（刚做完 Hard）、尚未打卡
            var checked: Set<Int> = []
            for offset in 1...3 { checked.insert(today - offset) }
            archive.checkIns = checked
            var todayChallenge = DailyChallenge(day: today)
            for (level, secs) in [(Level.easy, 138.0), (.medium, 274.0), (.hard, 512.0)] {
                var r = Round(DailyChallenge.puzzle(day: today, level: level))
                r.marks.values = r.puzzle.solution
                r.elapsed = secs
                todayChallenge.rounds[level.rawValue] = r
            }
            archive.daily = todayChallenge
            archive.dailyLevel = .hard
            archive.activeDailyDay = nil
            paused = false
            loading = false
            syncClock()
        }
    }
    #endif

    private func stopClock() {
        guard started != nil else { return }
        archive.current?.elapsed += liveTime
        started = nil
        clockRunning = false
    }

    private func syncClock() {
        let running = active && !sheetOpen && !paused && !loading && round?.solved == false
        if running {
            started = started ?? ProcessInfo.processInfo.systemUptime
            clockRunning = true
        } else {
            stopClock()
        }
    }

    func pullCloud() {
        guard cloudEnabled else { return }
        refreshDay()
        let remote = CloudSync.pull()
        var changed = false

        let mergedCheckIns = (archive.checkIns ?? []).union(remote.checkIns)
        if mergedCheckIns != (archive.checkIns ?? []) {
            archive.checkIns = mergedCheckIns
            changed = true
        }

        for level in Level.allCases {
            let key = level.rawValue
            let merged = CloudSync.mergeTopScores(archive.records[key] ?? [], remote.records[key] ?? [])
            if merged != (archive.records[key] ?? []) {
                archive.records[key] = merged
                changed = true
            }
        }

        if let remoteDaily = remote.daily, remoteDaily.day == daily.day {
            for (levelKey, elapsed) in remoteDaily.solvedTimes {
                guard let level = Level(rawValue: levelKey) else { continue }
                if archive.daily?.rounds[levelKey]?.solved != true {
                    let puzzle = DailyChallenge.puzzle(day: daily.day, level: level)
                    var solvedRound = Round(puzzle)
                    solvedRound.marks.values = puzzle.solution
                    solvedRound.elapsed = elapsed
                    archive.daily?.rounds[levelKey] = solvedRound
                    changed = true
                }
            }
        }

        if changed {
            syncClock()
            save()
        }
    }

    func mergeRemotePastDaily(_ solves: [(dayID: Int, level: Level, elapsed: TimeInterval)]) {
        refreshDay()
        var changed = false
        for solve in solves {
            if solve.dayID == daily.day {
                let key = solve.level.rawValue
                if archive.daily?.rounds[key]?.solved != true {
                    let puzzle = DailyChallenge.puzzle(day: daily.day, level: solve.level)
                    var r = Round(puzzle)
                    r.marks.values = puzzle.solution
                    r.elapsed = solve.elapsed
                    archive.daily?.rounds[key] = r
                    changed = true
                }
            } else if solve.dayID < daily.day {
                let key = solve.level.rawValue
                if archive.pastDaily?[solve.dayID]?.rounds[key]?.solved != true {
                    let puzzle = DailyChallenge.puzzle(day: solve.dayID, level: solve.level)
                    var r = Round(puzzle)
                    r.marks.values = puzzle.solution
                    r.elapsed = solve.elapsed
                    var store = archive.pastDaily ?? [:]
                    var challenge = store[solve.dayID] ?? DailyChallenge(day: solve.dayID)
                    challenge.rounds[key] = r
                    store[solve.dayID] = challenge
                    archive.pastDaily = store
                    changed = true
                }
            }
        }
        if changed {
            syncClock()
            save()
        }
    }

    func syncCloudHistory() async {
        guard cloudEnabled, let cloudHistory, !historySyncInFlight else { return }
        historySyncInFlight = true
        defer { historySyncInFlight = false }

        let pendingReplays = ghostStore.pendingUploads
        let pendingPast: [CloudKitHistorySync.PastDailySolve] = (archive.pendingPastDailyKeys ?? []).compactMap { key in
            let parts = key.split(separator: "_", maxSplits: 1)
            guard parts.count == 2,
                  let dayID = Int(parts[0]),
                  let level = Level(rawValue: String(parts[1])),
                  let elapsed = archive.pastDaily?[dayID]?.rounds[level.rawValue]?.elapsed else { return nil }
            return CloudKitHistorySync.PastDailySolve(dayID: dayID, level: level, elapsed: elapsed)
        }

        let result = await cloudHistory.sync(pendingReplays: pendingReplays, pendingPastDaily: pendingPast)
        ghostStore.markUploaded(result.uploadedReplayIDs)
        _ = ghostStore.mergeRemote(result.remoteReplays, today: daily.day)

        if !result.uploadedPastDailyKeys.isEmpty {
            var remaining = archive.pendingPastDailyKeys ?? []
            for key in result.uploadedPastDailyKeys { remaining.remove(key) }
            archive.pendingPastDailyKeys = remaining.isEmpty ? nil : remaining
            save()
        }
        if !result.remotePastDaily.isEmpty {
            mergeRemotePastDaily(result.remotePastDaily.map { ($0.dayID, $0.level, $0.elapsed) })
        }
    }

    private func save(sync: Bool = false, syncCloud: Bool = false, immediate: Bool = false) {
        var snapshot = archive
        snapshot.current?.elapsed = time
        let targetFile = file
        let shouldPushCloud = syncCloud && cloudEnabled

        pendingSaveWork?.cancel()
        pendingSaveWork = nil

        let writeDisk = {
            var failed = false
            do {
                let dir = targetFile.deletingLastPathComponent()
                if !FileManager.default.fileExists(atPath: dir.path) {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                }
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                try encoder.encode(snapshot).write(to: targetFile, options: .atomic)
            } catch {
                failed = true
            }
            return failed
        }

        let pushExternal = {
            if syncCloud {
                let day = snapshot.daily?.day ?? DailyChallenge.dayID()
                let checkIns = snapshot.checkIns ?? []
                let solvedLevels = Level.allCases.compactMap { level -> String? in
                    snapshot.daily?.rounds[level.rawValue]?.solved == true ? level.rawValue : nil
                }
                let dailySeconds = Int(snapshot.daily?.totalTime ?? 0)
                WidgetSnapshot.save(WidgetSnapshot(
                    day: day,
                    streak: DailyChallenge.streak(through: day, checked: checkIns),
                    checkedIn: checkIns.contains(day),
                    completedLevels: solvedLevels,
                    dailySeconds: dailySeconds
                ))
            }
            if shouldPushCloud {
                let day = snapshot.daily?.day ?? DailyChallenge.dayID()
                let checkIns = snapshot.checkIns ?? []
                var solvedTimes: [String: TimeInterval] = [:]
                if let rounds = snapshot.daily?.rounds {
                    for (key, round) in rounds where round.solved {
                        solvedTimes[key] = round.elapsed
                    }
                }
                CloudSync.push(
                    checkIns: checkIns,
                    records: snapshot.records,
                    daily: CloudSync.DailyProgress(day: day, solvedTimes: solvedTimes)
                )
            }
        }

        if sync {
            let failed = saveQueue.sync {
                let f = writeDisk()
                pushExternal()
                return f
            }
            if saveFailed != failed { saveFailed = failed }
        } else {
            let item = DispatchWorkItem { [weak self] in
                let failed = writeDisk()
                pushExternal()
                Task { @MainActor [weak self] in
                    guard let self, self.saveFailed != failed else { return }
                    self.saveFailed = failed
                }
            }
            pendingSaveWork = item
            // 连续快点时合并写盘（60ms 节流），避免高频磁盘 I/O；关键同步立即执行
            saveQueue.asyncAfter(deadline: .now() + ((syncCloud || immediate) ? 0 : 0.06), execute: item)
        }
    }
}

func duration(_ seconds: Int) -> String {
    if seconds >= 3600 {
        return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
}
