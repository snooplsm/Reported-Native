import AVFoundation
import XCTest
import SharedCore
@testable import ReportediOS

final class VideoUploadTests: XCTestCase {
    private func video(codec: AVVideoCodecType, type: AVFileType, ext: String) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reported-test-\(UUID().uuidString).\(ext)")
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
        ])
        guard writer.canAdd(input) else { throw XCTSkip("Simulator cannot encode \(codec)") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? URLError(.cannotCreateFile) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<5 {
            let deadline = Date().addingTimeInterval(10)
            while !input.isReadyForMoreMediaData {
                if Date() > deadline { throw writer.error ?? URLError(.timedOut) }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(80 + frame * 20), CVPixelBufferGetBytesPerRow(pixels) * 64)
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adapter.append(pixels, withPresentationTime: CMTime(value: Int64(frame), timescale: 5)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    private func uploadAndCheck(codec: AVVideoCodecType, type: AVFileType, ext: String, paddingBytes: Int = 0) async throws {
        guard ProcessInfo.processInfo.environment["REPORTED_TEST_PARSE_UPLOADS"] == "1" else {
            throw XCTSkip("Live synthetic uploads require REPORTED_TEST_PARSE_UPLOADS=1")
        }
        // Hard fail before any network write if a build points at production.
        let resolved = RemoteConfigOverrides.shared.parseServerUrl(fallback: ParseSettings.value("REPORTED_PARSE_SERVER_URL"))
        XCTAssertEqual(resolved, "https://testparse.rprtd.app/parse")
        guard resolved == "https://testparse.rprtd.app/parse" else { return }
        let url = try await video(codec: codec, type: type, ext: ext)
        defer { try? FileManager.default.removeItem(at: url) }
        if paddingBytes > 8 {
            // A legal QuickTime/MP4 'free' box makes a larger synthetic fixture
            // without storing or transmitting any person's video.
            let file = try FileHandle(forWritingTo: url)
            try file.seekToEnd()
            var size = UInt32(paddingBytes).bigEndian
            try withUnsafeBytes(of: &size) { try file.write(contentsOf: $0) }
            try file.write(contentsOf: Data("free".utf8))
            try file.write(contentsOf: Data(repeating: 0, count: paddingBytes - 8))
            try file.close()
        }
        let media = ComposerState.SubmissionMedia(fileURL: url, displayName: url.lastPathComponent, isVideo: true)
        let uploaded = try await ParseMediaUploader.uploadAll([media])
        XCTAssertEqual(uploaded.count, 1)
        let result = try XCTUnwrap(uploaded.first)
        XCTAssertTrue(result.isVideo)
        let remote = try XCTUnwrap(URL(string: result.url))
        let (bytes, response) = try await URLSession.shared.data(from: remote)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        XCTAssertEqual(bytes, try Data(contentsOf: url), "Uploaded video must be byte-for-byte unchanged")
        print("VIDEO_UPLOAD_PASS codec=\(codec.rawValue) ext=\(ext) bytes=\(bytes.count)")
    }

    func testH264MovUpload() async throws {
        try await uploadAndCheck(codec: .h264, type: .mov, ext: "mov")
    }

    func testHEVCMovUpload() async throws {
        try await uploadAndCheck(codec: .hevc, type: .mov, ext: "mov")
    }

    func testH264Mp4Upload() async throws {
        try await uploadAndCheck(codec: .h264, type: .mp4, ext: "mp4")
    }

    func testLargerMovUpload() async throws {
        try await uploadAndCheck(codec: .h264, type: .mov, ext: "mov", paddingBytes: 16 * 1024 * 1024)
    }
}
