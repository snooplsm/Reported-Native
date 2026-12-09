import XCTest
import UIKit
import ImageIO
import UniformTypeIdentifiers
import SharedCore
@testable import ReportediOS

final class PhotoUploadTests: XCTestCase {
    private func fixture(type: UTType) throws -> URL {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 128, height: 128)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reported-photo-test-\(UUID().uuidString).\(type.preferredFilenameExtension!)")
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw XCTSkip("ImageIO cannot encode \(type.identifier) on this simulator")
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:08 12:00:00",
                kCGImagePropertyExifOffsetTimeOriginal: "-05:00"
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 40.7128,
                kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 74.0060,
                kCGImagePropertyGPSLongitudeRef: "W"
            ]
        ]
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func checkUpload(type: UTType) async throws {
        guard ProcessInfo.processInfo.environment["REPORTED_TEST_PARSE_UPLOADS"] == "1" else {
            throw XCTSkip("Live synthetic uploads require REPORTED_TEST_PARSE_UPLOADS=1")
        }
        let server = RemoteConfigOverrides.shared.parseServerUrl(fallback: ParseSettings.value("REPORTED_PARSE_SERVER_URL"))
        XCTAssertEqual(server, "https://testparse.rprtd.app/parse")
        guard server == "https://testparse.rprtd.app/parse" else { return }
        let original = try fixture(type: type)
        let downloaded = original.deletingPathExtension().appendingPathExtension("downloaded.jpg")
        defer {
            try? FileManager.default.removeItem(at: original)
            try? FileManager.default.removeItem(at: downloaded)
        }
        let media = ComposerState.SubmissionMedia(fileURL: original, displayName: original.lastPathComponent, isVideo: false)
        let before = await extractSubmissionMetadata(from: media)
        XCTAssertEqual(try XCTUnwrap(before.latitude), 40.7128, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(before.longitude), -74.006, accuracy: 0.00001)
        XCTAssertNotNil(before.occurredAtIso)
        let uploads = try await ParseMediaUploader.uploadAll([media])
        let uploaded = try XCTUnwrap(uploads.first)
        XCTAssertFalse(uploaded.isVideo)
        let remote = try XCTUnwrap(URL(string: uploaded.url))
        XCTAssertEqual(remote.pathExtension.lowercased(), "jpg")
        let (data, response) = try await URLSession.shared.data(from: remote)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertNotNil(UIImage(data: data))
        try data.write(to: downloaded)
        let after = await extractSubmissionMetadata(from: .init(fileURL: downloaded, displayName: "downloaded.jpg", isVideo: false))
        XCTAssertEqual(try XCTUnwrap(after.latitude), 40.7128, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(after.longitude), -74.006, accuracy: 0.00001)
        XCTAssertEqual(after.occurredAtIso, before.occurredAtIso)
        print("PHOTO_UPLOAD_METADATA_PASS input=\(type.identifier) output=JPEG bytes=\(data.count)")
    }

    func testJpegUploadPreservesGpsAndDate() async throws { try await checkUpload(type: .jpeg) }
    func testHeicUploadPreservesGpsAndDate() async throws { try await checkUpload(type: .heic) }
}
