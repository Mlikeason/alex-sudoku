import Foundation
import Observation

enum GhostEventKind: UInt8, Codable {
    case placeCorrect = 1
    case placeWrong = 2
    case erase = 3
}

struct GhostEvent: Codable, Equatable {
    let dtDecis: UInt16
    let cell: UInt8
    let kind: GhostEventKind
}

enum GhostPuzzleSource: Codable, Equatable {
    case daily(dayID: Int)
    case free(packedClues: Data)
}

/// 某日某难度的最佳通关录像（不含具体填入数字，彻底防剧透）。
struct GhostReplay: Codable, Equatable, Identifiable {
    let dayID: Int
    let level: Level
    let completedAt: Date
    let durationDecis: UInt16
    let totalBlanks: UInt8
    let source: GhostPuzzleSource
    let events: [GhostEvent]

    var id: String { "\(dayID)_\(level.rawValue)" }
    var durationSeconds: TimeInterval { TimeInterval(durationDecis) / 10.0 }

    static func packClues(_ clues: [Int]) -> Data {
        var data = Data(capacity: 41)
        var i = 0
        while i < 81 {
            let hi = UInt8(max(0, min(9, clues[i]))) & 0x0F
            let lo = i + 1 < 81 ? (UInt8(max(0, min(9, clues[i + 1]))) & 0x0F) : 0
            data.append((hi << 4) | lo)
            i += 2
        }
        return data
    }

    static func unpackClues(_ data: Data) -> [Int] {
        guard data.count >= 41 else { return Array(repeating: 0, count: 81) }
        var clues = [Int]()
        clues.reserveCapacity(81)
        for idx in 0..<41 {
            let byte = data[data.startIndex + idx]
            clues.append(Int((byte >> 4) & 0x0F))
            if clues.count < 81 {
                clues.append(Int(byte & 0x0F))
            }
        }
        return clues
    }

    func reconstructPuzzle() -> Puzzle? {
        switch source {
        case .daily(let targetDay):
            return DailyChallenge.puzzle(day: targetDay, level: level)
        case .free(let packedClues):
            let clues = Self.unpackClues(packedClues)
            return Puzzle.solveUnique(clues, level: level)
        }
    }

    func compressedData() -> Data? {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let raw = try? encoder.encode(self) else { return nil }
        return try? (raw as NSData).compressed(using: .lzfse) as Data
    }

    static func decompress(_ data: Data) -> GhostReplay? {
        guard let raw = try? (data as NSData).decompressed(using: .lzfse) as Data else { return nil }
        return try? PropertyListDecoder().decode(GhostReplay.self, from: raw)
    }
}

enum GhostMilestone: String, CaseIterable, Codable, Identifiable {
    case oneYear, deepPast, midPast, recent

    var id: String { rawValue }

    var window: ClosedRange<Int> {
        switch self {
        case .oneYear: 363...368
        case .deepPast: 61...362
        case .midPast: 14...60
        case .recent: 1...13
        }
    }

    static func forDaysAgo(_ daysAgo: Int) -> GhostMilestone {
        if (363...368).contains(daysAgo) { return .oneYear }
        if (61...362).contains(daysAgo) { return .deepPast }
        if (14...60).contains(daysAgo) { return .midPast }
        return .recent
    }

    func label(daysAgo: Int) -> String {
        if self == .oneYear {
            return String(localized: "1 year ago")
        }
        if daysAgo == 1 {
            return String(localized: "Yesterday")
        }
        return String(localized: "\(daysAgo) days ago")
    }

    func shortLabel(daysAgo: Int) -> String {
        if self == .oneYear { return String(localized: "1Y") }
        return String(localized: "\(daysAgo)d")
    }
}

struct GhostMatch: Identifiable, Equatable {
    let milestone: GhostMilestone
    let replay: GhostReplay
    let daysAgo: Int

    var id: String { "\(milestone.rawValue)_\(replay.id)" }
    var milestoneTitle: String { milestone.label(daysAgo: daysAgo) }
    var shortChipTitle: String { milestone.shortLabel(daysAgo: daysAgo) }
}

private struct SeededRandom {
    private var state: UInt64

    init(today: Int, salt: Int) {
        let a = UInt64(bitPattern: Int64(today)) &* 0x9E37_79B9_7F4A_7C15
        let b = UInt64(bitPattern: Int64(salt &+ 1)) &* 0xBF58_476D_1CE4_E5B9
        state = a ^ b ^ 0x94D0_49BB_1331_11EB
        if state == 0 { state = 0x5EED_CAFE_1234_5678 }
    }

    mutating func nextInt(upperBound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Int(z % UInt64(max(1, upperBound)))
    }
}

enum GhostMatcher {
    static let maxMatchDaysAgo = 368

    static func availableMatches(from replays: [GhostReplay], today: Int, salt: Int = 0) -> [GhostMatch] {
        let valid = replays.filter {
            let ago = today - $0.dayID
            return ago >= 1 && ago <= maxMatchDaysAgo && !$0.events.isEmpty
        }
        guard !valid.isEmpty else { return [] }

        var rng = SeededRandom(today: today, salt: salt)
        var matches: [GhostMatch] = []
        var usedIDs = Set<String>()

        // 1. 满一年仪式感窗口：严格落在 363~368 天前
        let yearCandidates = valid
            .filter { GhostMilestone.oneYear.window.contains(today - $0.dayID) }
            .sorted { $0.id < $1.id }
        if !yearCandidates.isEmpty {
            let picked = yearCandidates[rng.nextInt(upperBound: yearCandidates.count)]
            usedIDs.insert(picked.id)
            matches.append(GhostMatch(milestone: .oneYear, replay: picked, daysAgo: today - picked.dayID))
        }

        // 2. 其他区间自由随机抽取（不需要凑整周/整月）
        for bucket in [GhostMilestone.deepPast, .midPast, .recent] {
            var bucketCandidates = valid
                .filter { bucket.window.contains(today - $0.dayID) && !usedIDs.contains($0.id) }
                .sorted { $0.id < $1.id }
            if bucket == .recent {
                let twoDaysPlus = bucketCandidates.filter { today - $0.dayID >= 2 }
                if !twoDaysPlus.isEmpty {
                    bucketCandidates = twoDaysPlus
                }
            }
            if !bucketCandidates.isEmpty {
                let picked = bucketCandidates[rng.nextInt(upperBound: bucketCandidates.count)]
                usedIDs.insert(picked.id)
                matches.append(GhostMatch(milestone: bucket, replay: picked, daysAgo: today - picked.dayID))
            }
        }

        return matches
    }

    static func featuredMatch(from replays: [GhostReplay], today: Int, salt: Int = 0) -> GhostMatch? {
        let matches = availableMatches(from: replays, today: today, salt: salt)
        if let yearMatch = matches.first(where: { $0.milestone == .oneYear }) {
            return yearMatch
        }
        let valid = replays.filter {
            let ago = today - $0.dayID
            return ago >= 1 && ago <= maxMatchDaysAgo && !$0.events.isEmpty
        }.sorted { $0.id < $1.id }
        guard !valid.isEmpty else { return nil }

        let preferTwoPlus = valid.filter { today - $0.dayID >= 2 }
        let pool = preferTwoPlus.isEmpty ? valid : preferTwoPlus
        var rng = SeededRandom(today: today, salt: salt &+ 17)
        let picked = pool[rng.nextInt(upperBound: pool.count)]
        let ago = today - picked.dayID
        return GhostMatch(milestone: GhostMilestone.forDaysAgo(ago), replay: picked, daysAgo: ago)
    }
}

enum GhostCellState: Equatable {
    case clue, empty, filled, wrong
}

struct GhostSnapshot: Equatable {
    let cells: [GhostCellState]
    let remainingCount: Int
    let totalBlanks: Int
    let lastActiveCell: Int?
    let lastActiveKind: GhostEventKind?
    let lastActiveAge: TimeInterval
    let finished: Bool
}

enum GhostPlayback {
    static func snapshot(replay: GhostReplay, clues: [Int], at elapsed: TimeInterval) -> GhostSnapshot {
        var cells = clues.map { $0 != 0 ? GhostCellState.clue : GhostCellState.empty }
        let targetDecis = max(0, Int(floor(elapsed * 10.0)))
        var lastCell: Int?
        var lastKind: GhostEventKind?
        var lastEventDecis = 0

        for event in replay.events {
            let dt = Int(event.dtDecis)
            guard dt <= targetDecis else { break }
            let idx = Int(event.cell)
            guard (0..<81).contains(idx), clues[idx] == 0 else { continue }
            switch event.kind {
            case .placeCorrect:
                cells[idx] = .filled
            case .placeWrong:
                cells[idx] = .wrong
            case .erase:
                cells[idx] = .empty
            }
            lastCell = idx
            lastKind = event.kind
            lastEventDecis = dt
        }

        let finished = elapsed >= replay.durationSeconds
        if finished {
            for i in 0..<81 where clues[i] == 0 {
                cells[i] = .filled
            }
        }

        let remaining = cells.reduce(0) { $0 + ($1 == .empty || $1 == .wrong ? 1 : 0) }
        let age = lastCell != nil ? max(0, elapsed - TimeInterval(lastEventDecis) / 10.0) : 999
        return GhostSnapshot(
            cells: cells,
            remainingCount: remaining,
            totalBlanks: Int(replay.totalBlanks),
            lastActiveCell: finished ? nil : lastCell,
            lastActiveKind: finished ? nil : lastKind,
            lastActiveAge: age,
            finished: finished
        )
    }
}

struct GhostDuelOutcome: Codable, Equatable {
    let matchID: String
    let mySeconds: Int
    let ghostSeconds: Int
    var won: Bool { mySeconds < ghostSeconds }
}

private struct GhostStoreArchive: Codable {
    var replays: [String: GhostReplay] = [:]
    var outcomes: [Int: GhostDuelOutcome] = [:]
    var pendingUploadIDs: Set<String> = []
}

@MainActor
@Observable
final class GhostStore {
    private var archive: GhostStoreArchive
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let saveQueue = DispatchQueue(label: "com.mlikeason.AlexSudoku.ghostSave", qos: .utility)
    @ObservationIgnored private var pendingSave: DispatchWorkItem?

    static let retentionDays = 400

    init(file: URL = URL.applicationSupportDirectory.appending(path: "ghost-replays-v1.bin")) {
        self.file = file
        archive = (try? Data(contentsOf: file)).flatMap {
            try? PropertyListDecoder().decode(GhostStoreArchive.self, from: $0)
        } ?? GhostStoreArchive()
    }

    var allReplays: [GhostReplay] { Array(archive.replays.values) }
    var hasAnyReplay: Bool { !archive.replays.isEmpty }
    var pendingUploads: [GhostReplay] {
        archive.pendingUploadIDs.compactMap { archive.replays[$0] }
    }

    func replay(dayID: Int, level: Level) -> GhostReplay? {
        archive.replays["\(dayID)_\(level.rawValue)"]
    }

    func dailyMatches(today: Int = DailyChallenge.dayID(), salt: Int = 0) -> [GhostMatch] {
        GhostMatcher.availableMatches(from: allReplays, today: today, salt: salt)
    }

    func featuredMatch(today: Int = DailyChallenge.dayID(), salt: Int = 0) -> GhostMatch? {
        GhostMatcher.featuredMatch(from: allReplays, today: today, salt: salt)
    }

    func outcome(on dayID: Int) -> GhostDuelOutcome? {
        archive.outcomes[dayID]
    }

    func hasPlayedToday(today: Int = DailyChallenge.dayID()) -> Bool {
        archive.outcomes[today] != nil
    }

    /// 每天每个难度仅保留耗时最短的一份完整记录
    @discardableResult
    func recordIfBest(_ replay: GhostReplay, today: Int = DailyChallenge.dayID()) -> Bool {
        guard !replay.events.isEmpty else { return false }
        let key = replay.id
        if let existing = archive.replays[key], existing.durationDecis <= replay.durationDecis {
            return false
        }
        archive.replays[key] = replay
        archive.pendingUploadIDs.insert(key)
        pruneOldEntries(today: today)
        save()
        return true
    }

    func recordOutcome(_ outcome: GhostDuelOutcome, on dayID: Int) {
        archive.outcomes[dayID] = outcome
        let cutoff = dayID - 60
        archive.outcomes = archive.outcomes.filter { $0.key >= cutoff }
        save()
    }

    @discardableResult
    func mergeRemote(_ remotes: [GhostReplay], today: Int = DailyChallenge.dayID()) -> Bool {
        var changed = false
        for remote in remotes where !remote.events.isEmpty && remote.dayID >= today - Self.retentionDays {
            let key = remote.id
            if let existing = archive.replays[key], existing.durationDecis <= remote.durationDecis {
                continue
            }
            archive.replays[key] = remote
            archive.pendingUploadIDs.remove(key)
            changed = true
        }
        if changed {
            pruneOldEntries(today: today)
            save()
        }
        return changed
    }

    func markUploaded(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        var changed = false
        for id in ids where archive.pendingUploadIDs.remove(id) != nil {
            changed = true
        }
        if changed { save() }
    }

    private func pruneOldEntries(today: Int) {
        let cutoff = today - Self.retentionDays
        archive.replays = archive.replays.filter { $0.value.dayID >= cutoff }
        archive.pendingUploadIDs = archive.pendingUploadIDs.filter { archive.replays[$0] != nil }
    }

    private func save(sync: Bool = false) {
        let snapshot = archive
        let targetFile = file
        pendingSave?.cancel()
        pendingSave = nil

        let writeBlock = {
            let dir = targetFile.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: targetFile, options: .atomic)
            }
        }

        if sync {
            saveQueue.sync(execute: writeBlock)
        } else {
            let item = DispatchWorkItem(block: writeBlock)
            pendingSave = item
            saveQueue.asyncAfter(deadline: .now() + 0.12, execute: item)
        }
    }

    #if DEBUG
    static func demoMatch(level: Level = .medium, daysAgo: Int = 27, today: Int = DailyChallenge.dayID()) -> GhostMatch {
        let pastDay = today - daysAgo
        let puzzle = DailyChallenge.puzzle(day: pastDay, level: level)
        let blanks = puzzle.clues.indices.filter { puzzle.clues[$0] == 0 }
        let stepSec = 4.6
        var events: [GhostEvent] = []
        var elapsed = 5.0
        for (idx, cell) in blanks.enumerated() {
            if idx == 12 {
                events.append(GhostEvent(
                    dtDecis: UInt16(elapsed * 10),
                    cell: UInt8(cell),
                    kind: .placeWrong
                ))
                elapsed += 3.2
                events.append(GhostEvent(
                    dtDecis: UInt16(elapsed * 10),
                    cell: UInt8(cell),
                    kind: .erase
                ))
                elapsed += 2.0
            }
            events.append(GhostEvent(
                dtDecis: UInt16(elapsed * 10),
                cell: UInt8(cell),
                kind: .placeCorrect
            ))
            elapsed += stepSec + Double(idx % 3) * 0.7
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let baseDate = DailyChallenge.date(for: pastDay)
        let exactDate = cal.date(bySettingHour: 21, minute: 42, second: 15, of: baseDate) ?? baseDate
        let totalDecis = UInt16(min(Double(UInt16.max), (elapsed + 4.0) * 10))
        let replay = GhostReplay(
            dayID: pastDay,
            level: level,
            completedAt: exactDate,
            durationDecis: totalDecis,
            totalBlanks: UInt8(blanks.count),
            source: .daily(dayID: pastDay),
            events: events
        )
        return GhostMatch(milestone: GhostMilestone.forDaysAgo(daysAgo), replay: replay, daysAgo: daysAgo)
    }
    #endif
}
