import Foundation

/// One user together with all of their measurements.
public struct UserBackup: Codable, Equatable, Sendable {
    public var user: UserSample
    public var measurements: [MeasurementSample]

    public init(user: UserSample, measurements: [MeasurementSample]) {
        self.user = user
        self.measurements = measurements
    }
}

/// The JSON document produced by "export backup" and accepted by "import backup".
public struct BackupFile: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var app: String
    public var exportedAt: Date
    public var users: [UserBackup]

    public init(
        schemaVersion: Int = BackupFile.currentSchemaVersion,
        app: String = "体脂秤 iOS",
        exportedAt: Date = .now,
        users: [UserBackup]
    ) {
        self.schemaVersion = schemaVersion
        self.app = app
        self.exportedAt = exportedAt
        self.users = users
    }

    public var totalMeasurements: Int {
        users.reduce(0) { $0 + $1.measurements.count }
    }
}

public enum BackupError: LocalizedError, Equatable {
    case unsupportedSchema(Int)
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version):
            return "不支持的备份版本：\(version)"
        case .malformed(let detail):
            return "备份文件无法解析：\(detail)"
        }
    }
}

public enum BackupCodec {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func encode(_ backup: BackupFile) throws -> Data {
        try encoder().encode(backup)
    }

    public static func decode(_ data: Data) throws -> BackupFile {
        do {
            let backup = try decoder().decode(BackupFile.self, from: data)
            guard backup.schemaVersion <= BackupFile.currentSchemaVersion else {
                throw BackupError.unsupportedSchema(backup.schemaVersion)
            }
            return backup
        } catch let error as BackupError {
            throw error
        } catch {
            throw BackupError.malformed(error.localizedDescription)
        }
    }

    /// File name suggested by the share sheet.
    public static func suggestedFileName(now: Date = .now) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "体脂秤-备份-\(formatter.string(from: now)).json"
    }
}
