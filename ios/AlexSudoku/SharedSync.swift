import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// 主 App 与桌面小组件共享的每日挑战快照（通过 App Group 读写）
struct WidgetSnapshot: Codable, Equatable {
    let day: Int
    let streak: Int
    let checkedIn: Bool
    let completedLevels: [String]
    let dailySeconds: Int

    static let appGroupID = "group.com.mlikeason.AlexSudoku"
    private static let fileName = "widget-snapshot.json"

    static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)?
            .appending(path: fileName)
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let url = fileURL, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

/// 零账号 iCloud Key-Value 静默同步：合并打卡连胜、历史 Top 5 成绩与当日已完成进度。
enum CloudSync {
    private static let checkInsKey = "sudoku.v1.checkIns"
    private static let recordsKey = "sudoku.v1.records"
    private static let dailyKey = "sudoku.v1.daily"

    struct DailyProgress: Codable {
        let day: Int
        var solvedTimes: [String: TimeInterval]
    }

    struct RemoteState {
        let checkIns: Set<Int>
        let records: [String: [Int]]
        let daily: DailyProgress?
    }

    static func startObserving(onChange: @escaping @Sendable () -> Void) -> NSObjectProtocol {
        let store = NSUbiquitousKeyValueStore.default
        store.synchronize()
        return NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: store,
            queue: .main
        ) { _ in
            onChange()
        }
    }

    static func pull() -> RemoteState {
        let store = NSUbiquitousKeyValueStore.default
        let rawCheckIns = (store.array(forKey: checkInsKey) as? [NSNumber])?.map(\.intValue) ?? []
        var records: [String: [Int]] = [:]
        if let rawRecords = store.dictionary(forKey: recordsKey) {
            for (k, v) in rawRecords {
                if let nums = v as? [NSNumber] {
                    records[k] = nums.map(\.intValue)
                }
            }
        }
        let daily = store.data(forKey: dailyKey).flatMap {
            try? JSONDecoder().decode(DailyProgress.self, from: $0)
        }
        return RemoteState(checkIns: Set(rawCheckIns), records: records, daily: daily)
    }

    static func push(checkIns: Set<Int>, records: [String: [Int]], daily: DailyProgress) {
        let store = NSUbiquitousKeyValueStore.default
        store.set(Array(checkIns).sorted(), forKey: checkInsKey)
        store.set(records, forKey: recordsKey)
        if let data = try? JSONEncoder().encode(daily) {
            store.set(data, forKey: dailyKey)
        }
        store.synchronize()
    }

    /// 幂等、可交换的 Top 5 成绩合并（对每个分数取两设备出现次数的较大值，避免重复叠加）
    static func mergeTopScores(_ a: [Int], _ b: [Int], limit: Int = 5) -> [Int] {
        var freqA: [Int: Int] = [:]
        var freqB: [Int: Int] = [:]
        for s in a { freqA[s, default: 0] += 1 }
        for s in b { freqB[s, default: 0] += 1 }
        var combined: [Int] = []
        for score in Set(freqA.keys).union(freqB.keys).sorted() {
            let count = max(freqA[score] ?? 0, freqB[score] ?? 0)
            combined.append(contentsOf: repeatElement(score, count: count))
            if combined.count >= limit { break }
        }
        return Array(combined.prefix(limit))
    }
}
