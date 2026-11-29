import CloudKit
import Foundation

/// 零账号 CloudKit Private Database 增量同步：
/// 1. 跨设备同步“时光对战”每日三难度最快录像（LZFSE 压缩，单条 ~150B）
/// 2. 跨设备同步往日每日挑战补签通关记录（pastDaily）
actor CloudKitHistorySync {
    static let containerID = "iCloud.com.mlikeason.AlexSudoku"
    private static let zoneName = "SudokuDuoHistory"
    private static let replayRecordType = "GhostReplay"
    private static let pastDailyRecordType = "PastDailySolve"

    struct PastDailySolve: Equatable {
        let dayID: Int
        let level: Level
        let elapsed: TimeInterval
    }

    struct SyncResult {
        let remoteReplays: [GhostReplay]
        let remotePastDaily: [PastDailySolve]
        let uploadedReplayIDs: [String]
        let uploadedPastDailyKeys: [String]
    }

    private let container: CKContainer
    private let database: CKDatabase
    private let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
    private let tokenFile: URL
    private var zoneCreated = false

    init(tokenDirectory: URL = URL.applicationSupportDirectory) {
        container = CKContainer(identifier: Self.containerID)
        database = container.privateCloudDatabase
        tokenFile = tokenDirectory.appending(path: "cloudkit-zone-token.bin")
    }

    func sync(pendingReplays: [GhostReplay], pendingPastDaily: [PastDailySolve]) async -> SyncResult {
        do {
            let status = try await container.accountStatus()
            guard status == .available else {
                return SyncResult(remoteReplays: [], remotePastDaily: [], uploadedReplayIDs: [], uploadedPastDailyKeys: [])
            }
            try await ensureZone()

            var uploadedReplays: [String] = []
            var uploadedPastKeys: [String] = []
            var recordsToSave: [CKRecord] = []
            var recordMeta: [(recordID: CKRecord.ID, isReplay: Bool, key: String)] = []

            for replay in pendingReplays {
                guard let payload = replay.compressedData() else { continue }
                let recordID = CKRecord.ID(recordName: "ghost_\(replay.id)", zoneID: zoneID)
                let record = CKRecord(recordType: Self.replayRecordType, recordID: recordID)
                record["dayID"] = replay.dayID as NSNumber
                record["level"] = replay.level.rawValue as NSString
                record["completedAt"] = replay.completedAt as NSDate
                record["durationDecis"] = Int(replay.durationDecis) as NSNumber
                record["payload"] = payload as NSData
                recordsToSave.append(record)
                recordMeta.append((recordID, true, replay.id))
            }

            for item in pendingPastDaily {
                let key = "\(item.dayID)_\(item.level.rawValue)"
                let recordID = CKRecord.ID(recordName: "daily_\(key)", zoneID: zoneID)
                let record = CKRecord(recordType: Self.pastDailyRecordType, recordID: recordID)
                record["dayID"] = item.dayID as NSNumber
                record["level"] = item.level.rawValue as NSString
                record["elapsed"] = item.elapsed as NSNumber
                recordsToSave.append(record)
                recordMeta.append((recordID, false, key))
            }

            if !recordsToSave.isEmpty {
                let savedIDs = try await pushInBatches(recordsToSave)
                for meta in recordMeta where savedIDs.contains(meta.recordID) {
                    if meta.isReplay {
                        uploadedReplays.append(meta.key)
                    } else {
                        uploadedPastKeys.append(meta.key)
                    }
                }
            }

            let pulled = try await pullChanges()
            return SyncResult(
                remoteReplays: pulled.replays,
                remotePastDaily: pulled.pastDaily,
                uploadedReplayIDs: uploadedReplays,
                uploadedPastDailyKeys: uploadedPastKeys
            )
        } catch {
            return SyncResult(remoteReplays: [], remotePastDaily: [], uploadedReplayIDs: [], uploadedPastDailyKeys: [])
        }
    }

    private func ensureZone() async throws {
        guard !zoneCreated else { return }
        let zone = CKRecordZone(zoneID: zoneID)
        _ = try await database.modifyRecordZones(saving: [zone], deleting: [])
        zoneCreated = true
    }

    private func pushInBatches(_ records: [CKRecord]) async throws -> Set<CKRecord.ID> {
        var saved = Set<CKRecord.ID>()
        let chunkSize = 40
        var start = 0
        while start < records.count {
            let end = min(start + chunkSize, records.count)
            let batch = Array(records[start..<end])
            let result = try await database.modifyRecords(saving: batch, deleting: [], savePolicy: .changedKeys)
            for (recordID, outcome) in result.saveResults {
                if case .success = outcome {
                    saved.insert(recordID)
                }
            }
            start = end
        }
        return saved
    }

    private func pullChanges() async throws -> (replays: [GhostReplay], pastDaily: [PastDailySolve]) {
        var token = loadToken()
        var replays: [GhostReplay] = []
        var pastDaily: [PastDailySolve] = []
        var moreComing = true
        var retriedExpired = false

        while moreComing {
            do {
                let page = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
                for (_, result) in page.modificationResultsByID {
                    guard case .success(let mod) = result else { continue }
                    let record = mod.record
                    switch record.recordType {
                    case Self.replayRecordType:
                        if let data = record["payload"] as? Data,
                           let replay = GhostReplay.decompress(data) {
                            replays.append(replay)
                        }
                    case Self.pastDailyRecordType:
                        if let day = (record["dayID"] as? NSNumber)?.intValue,
                           let rawLevel = record["level"] as? String,
                           let level = Level(rawValue: rawLevel),
                           let elapsed = (record["elapsed"] as? NSNumber)?.doubleValue {
                            pastDaily.append(PastDailySolve(dayID: day, level: level, elapsed: elapsed))
                        }
                    default:
                        break
                    }
                }
                token = page.changeToken
                saveToken(token)
                moreComing = page.moreComing
            } catch let error as CKError where error.code == .changeTokenExpired || error.code == .zoneNotFound {
                guard !retriedExpired else { throw error }
                retriedExpired = true
                token = nil
                saveToken(nil)
                if error.code == .zoneNotFound {
                    zoneCreated = false
                    try await ensureZone()
                }
            }
        }
        return (replays, pastDaily)
    }

    private func loadToken() -> CKServerChangeToken? {
        guard let data = try? Data(contentsOf: tokenFile) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    private func saveToken(_ token: CKServerChangeToken?) {
        guard let token else {
            try? FileManager.default.removeItem(at: tokenFile)
            return
        }
        let dir = tokenFile.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) {
            try? data.write(to: tokenFile, options: .atomic)
        }
    }
}
