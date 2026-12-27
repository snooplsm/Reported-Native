import AVFoundation
import XCTest
@testable import ReportediOS

final class VideoThumbnailTests: XCTestCase {
    func testVideoWithoutPlateDetectionProducesThumbnail() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 96
        ])
        input.transform = CGAffineTransform(rotationAngle: .pi / 2)
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let deadline = Date().addingTimeInterval(10)
        while !input.isReadyForMoreMediaData {
            guard Date() < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(10))
        }
        var pixelBuffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 160, 96, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        let pixels = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        memset(CVPixelBufferGetBaseAddress(pixels), 120, CVPixelBufferGetBytesPerRow(pixels) * 96)
        CVPixelBufferUnlockBaseAddress(pixels, [])
        XCTAssertTrue(adapter.append(pixels, withPresentationTime: .zero))
        XCTAssertTrue(adapter.append(pixels, withPresentationTime: CMTime(value: 1, timescale: 30)))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        let image = try await VideoThumbnailLoader.load(url: url)
        XCTAssertEqual(image.size.width, 96)
        XCTAssertEqual(image.size.height, 160)
    }

    func testMissingVideoFailsSafely() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        do {
            _ = try await VideoThumbnailLoader.load(url: url)
            XCTFail("Missing file must not produce a thumbnail")
        } catch {}
    }
}
