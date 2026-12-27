import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import ReportediOS

final class MediaCompressionTests: XCTestCase {
    func testBinaryImageCompressionPreservesCaptureMetadataAndFitsLimit() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 800)).image { context in
            for y in stride(from: 0, to: 800, by: 4) {
                for x in stride(from: 0, to: 800, by: 4) {
                    UIColor(hue: CGFloat((x * 17 + y * 31) % 255) / 255, saturation: 0.9, brightness: 0.8, alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 4, height: 4))
                }
            }
        }
        let original = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(original, UTType.jpeg.identifier as CFString, 1, nil))
        let metadata: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 1,
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:09 12:34:56", kCGImagePropertyExifOffsetTimeOriginal: "-05:00", kCGImagePropertyExifSubsecTimeOriginal: "123"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.7128, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 74.006, kCGImagePropertyGPSLongitudeRef: "W"]
        ]
        CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), metadata as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let bytes = original as Data
        let output = try MediaUploadOptimizer.jpeg(bytes, limit: 100_000)
        XCTAssertLessThanOrEqual(output.count, 100_000)
        XCTAssertLessThan(output.count, bytes.count)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(output as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let exif = try XCTUnwrap(properties[kCGImagePropertyExifDictionary] as? [CFString: Any])
        let gps = try XCTUnwrap(properties[kCGImagePropertyGPSDictionary] as? [CFString: Any])
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:12:09 12:34:56")
        XCTAssertEqual(exif[kCGImagePropertyExifOffsetTimeOriginal] as? String, "-05:00")
        XCTAssertEqual(exif[kCGImagePropertyExifSubsecTimeOriginal] as? String, "123")
        XCTAssertEqual(gps[kCGImagePropertyGPSLatitude] as? Double, 40.7128)
        XCTAssertEqual(gps[kCGImagePropertyGPSLongitude] as? Double, 74.006)
        XCTAssertEqual(properties[kCGImagePropertyOrientation] as? Int, 6)
    }

    func testImpossibleImageLimitFailsRatherThanDroppingMetadata() {
        XCTAssertThrowsError(try MediaUploadOptimizer.jpeg(Data([0, 1, 2]), limit: 1))
    }

    func testVideoCompressionPreservesDurationGpsAndCaptureDate() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let compressedURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: compressedURL) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let location = AVMutableMetadataItem()
        location.identifier = .quickTimeMetadataLocationISO6709
        location.value = "+40.7128-074.0060/" as NSString
        let date = AVMutableMetadataItem()
        date.identifier = .quickTimeMetadataCreationDate
        date.value = "2026-12-09T12:34:56-05:00" as NSString
        writer.metadata = [location, date]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<5 {
            let deadline = Date().addingTimeInterval(10)
            while !input.isReadyForMoreMediaData {
                if Date() > deadline { throw URLError(.timedOut) }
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
        let progress = CompressionProgressRecorder()
        let bytes = try await MediaUploadOptimizer.video(url, limit: 1_000_000, onProgress: { fraction, _ in
            await progress.record(fraction)
        })
        let fractions = await progress.values
        XCTAssertTrue(fractions.contains { $0 > 0 && $0 < 1 })
        XCTAssertEqual(fractions.last, 1)
        XCTAssertEqual(fractions, fractions.sorted())
        XCTAssertLessThanOrEqual(bytes.count, 1_000_000)
        try bytes.write(to: compressedURL)
        let asset = AVURLAsset(url: compressedURL)
        let metadata = try await asset.load(.metadata)
        var values: [String: String] = [:]
        for item in metadata {
            if let key = item.identifier?.rawValue, let value = try await item.load(.stringValue) { values[key] = value }
        }
        XCTAssertEqual(values[AVMetadataIdentifier.quickTimeMetadataLocationISO6709.rawValue], "+40.7128-074.0060/")
        XCTAssertEqual(values[AVMetadataIdentifier.quickTimeMetadataCreationDate.rawValue], "2026-12-09T12:34:56-05:00")
        let before = try await AVURLAsset(url: url).load(.duration)
        let after = try await asset.load(.duration)
        XCTAssertEqual(CMTimeGetSeconds(before), CMTimeGetSeconds(after), accuracy: 0.2)
    }
}

private actor CompressionProgressRecorder {
    private(set) var values: [Double] = []
    func record(_ fraction: Double) { values.append(fraction) }
}
