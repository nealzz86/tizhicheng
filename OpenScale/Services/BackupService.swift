import Foundation
import SwiftData
import CoreTransferable
import UniformTypeIdentifiers
import OpenScaleCore

enum BackupService {
    struct ImportSummary: Equatable {
        var users = 0
        var measurements = 0
        var skipped = 0

        var description: String {
            "新增 \(users) 个用户、\(measurements) 条记录" + (skipped > 0 ? "，跳过 \(skipped) 条重复数据" : "")
        }
    }

    static func makeBackup(
        users: [UserProfile],
        records: [MeasurementRecord],
        now: Date = .now
    ) -> BackupFile {
        let grouped = Dictionary(grouping: records, by: \.userID)
        let entries = users.map { user in
            UserBackup(
                user: user.sample,
                measurements: (grouped[user.id] ?? [])
                    .map(\.sample)
                    .sorted { $0.date < $1.date }
            )
        }
        return BackupFile(exportedAt: now, users: entries)
    }

    static func exportJSON(users: [UserProfile], records: [MeasurementRecord]) throws -> Data {
        try BackupCodec.encode(makeBackup(users: users, records: records))
    }

    static func exportCSV(records: [MeasurementRecord]) -> String {
        CSVCodec.encode(records.map(\.sample).sorted { $0.date < $1.date })
    }

    @discardableResult
    static func importBackup(_ data: Data, into context: ModelContext) throws -> ImportSummary {
        let backup = try BackupCodec.decode(data)
        var summary = ImportSummary()

        let existingUsers = (try? context.fetch(FetchDescriptor<UserProfile>())) ?? []
        var localIDForBackupUser: [UUID: UUID] = [:]

        for entry in backup.users {
            if let existing = existingUsers.first(where: { $0.id == entry.user.id }) {
                localIDForBackupUser[entry.user.id] = existing.id
                summary.skipped += 1
            } else {
                let user = UserProfile(
                    id: entry.user.id,
                    name: entry.user.name,
                    gender: entry.user.gender,
                    birthDate: entry.user.birthDate,
                    heightCm: entry.user.heightCm,
                    goalWeightKg: entry.user.goalWeightKg,
                    unitSystem: entry.user.unitSystem,
                    createdAt: entry.user.createdAt
                )
                context.insert(user)
                localIDForBackupUser[entry.user.id] = user.id
                summary.users += 1
            }
        }

        let existingRecords = (try? context.fetch(FetchDescriptor<MeasurementRecord>())) ?? []
        var seen = Set(existingRecords.map(\.id))

        for entry in backup.users {
            guard let localUserID = localIDForBackupUser[entry.user.id] else { continue }
            for sample in entry.measurements {
                if seen.contains(sample.id) {
                    summary.skipped += 1
                    continue
                }
                context.insert(MeasurementRecord(sample: sample, userID: localUserID))
                seen.insert(sample.id)
                summary.measurements += 1
            }
        }

        try context.save()
        return summary
    }

    @discardableResult
    static func importCSV(_ text: String, into user: UserProfile, context: ModelContext) -> Int {
        let samples = CSVCodec.decode(text)
        let existing = (try? context.fetch(FetchDescriptor<MeasurementRecord>())) ?? []
        var seen = Set(existing.map(\.id))
        var inserted = 0
        for sample in samples where !seen.contains(sample.id) {
            context.insert(MeasurementRecord(sample: sample, userID: user.id))
            seen.insert(sample.id)
            inserted += 1
        }
        try? context.save()
        return inserted
    }
}

// MARK: - Share sheet payloads

struct JSONBackupDocument: Transferable {
    let data: Data
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { document in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(document.filename)
            try document.data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

struct CSVExportDocument: Transferable {
    let text: String
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { document in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(document.filename)
            try document.text.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
