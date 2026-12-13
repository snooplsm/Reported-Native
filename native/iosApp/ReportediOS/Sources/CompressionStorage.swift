import Foundation

enum CompressionStorage {
    static func requireSpace(inputBytes: Int64, availableBytes: Int64) throws {
        guard inputBytes > 0, availableBytes >= 0 else {
            throw ReportedSubmissionValidationError(message: "Could not check storage for this file. Your original and report have been kept.")
        }
        guard availableBytes >= inputBytes else {
            let missingMB = (inputBytes - availableBytes - 1) / 1_000_000 + 1
            throw ReportedSubmissionValidationError(message: "Not enough storage to compress this file. Free up at least \(missingMB) MB and retry. Your original and report have been kept.")
        }
    }

    static func requireSpace(inputBytes: Int64) throws {
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: FileManager.default.temporaryDirectory.path)
        let available = (attributes[.systemFreeSize] as? NSNumber)?.int64Value ?? -1
        try requireSpace(inputBytes: inputBytes, availableBytes: available)
    }

    static func requireSpace(for inputURL: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: inputURL.path)
        try requireSpace(inputBytes: (attributes[.size] as? NSNumber)?.int64Value ?? -1)
    }
}
