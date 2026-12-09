import AVFoundation
import Foundation
import ImageIO
import SharedCore
import UIKit
import UniformTypeIdentifiers

enum MediaUploadOptimizer {
    static func jpeg(_ original: Data, limit: Int) throws -> Data {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw ReportedSubmissionValidationError(message: "This photo could not be resized. Your original has been kept.")
        }
        let metadata = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        var image = decoded
        while true {
            var low = 45, high = 95
            var best: Data?
            while low <= high {
                let quality = (low + high) / 2
                let output = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                    throw ReportedSubmissionValidationError(message: "Unable to prepare photo.")
                }
                var properties = metadata
                properties[kCGImageDestinationLossyCompressionQuality] = Double(quality) / 100
                properties[kCGImagePropertyPixelWidth] = image.width
                properties[kCGImagePropertyPixelHeight] = image.height
                // Capture EXIF/GPS/orientation remain intact; only pixel dimensions change.
                var exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
                exif[kCGImagePropertyExifPixelXDimension] = image.width
                exif[kCGImagePropertyExifPixelYDimension] = image.height
                properties[kCGImagePropertyExifDictionary] = exif
                CGImageDestinationAddImage(destination, image, properties as CFDictionary)
                guard CGImageDestinationFinalize(destination) else {
                    throw ReportedSubmissionValidationError(message: "Unable to encode photo.")
                }
                if output.length <= limit { best = output as Data; low = quality + 1 }
                else { high = quality - 1 }
            }
            if let best { return best }
            guard max(image.width, image.height) > 320 else {
                throw ReportedSubmissionValidationError(message: "Photo cannot fit the upload limit while retaining metadata. Your original has been kept.")
            }
            let width = max(1, Int(Double(image.width) * 0.75))
            let height = max(1, Int(Double(image.height) * 0.75))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw ReportedSubmissionValidationError(message: "Unable to resize photo.")
            }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let resized = context.makeImage() else { throw URLError(.cannotDecodeContentData) }
            image = resized
        }
    }

    static func video(_ url: URL, limit: Int64) async throws -> Data {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let metadata = try await asset.load(.metadata)
        let compatible = AVAssetExportSession.exportPresets(compatibleWith: asset)
        let presets = [AVAssetExportPreset640x480, AVAssetExportPreset960x540,
                       AVAssetExportPreset1280x720, AVAssetExportPreset1920x1080, AVAssetExportPresetHighestQuality]
            .filter { compatible.contains($0) }
        var low = 0, high = presets.count - 1
        var best: Data?
        // Binary search compatible resolution presets; always re-encode the original.
        while low <= high {
            try Task.checkCancellation()
            let middle = (low + high) / 2
            guard let session = AVAssetExportSession(asset: asset, presetName: presets[middle]) else { break }
            let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
            defer { try? FileManager.default.removeItem(at: output) }
            session.metadata = metadata
            session.shouldOptimizeForNetworkUse = true
            session.outputURL = output
            session.outputFileType = .mov
            // Do not use a file-length cap that could produce an incomplete clip.
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    session.exportAsynchronously { continuation.resume() }
                }
            } onCancel: { session.cancelExport() }
            try Task.checkCancellation()
            if session.status == .completed {
                let result = try Data(contentsOf: output)
                let resultDuration = try await AVURLAsset(url: output).load(.duration)
                guard abs(CMTimeGetSeconds(duration) - CMTimeGetSeconds(resultDuration)) < 0.2 else {
                    throw ReportedSubmissionValidationError(message: "Video compression did not preserve the full clip. Your original has been kept.")
                }
                if result.count <= limit { best = result; low = middle + 1 }
                else { high = middle - 1 }
            } else { high = middle - 1 }
        }
        guard let best else {
            throw ReportedSubmissionValidationError(message: "This video cannot fit the upload limit without trimming. Please choose a shorter clip. Your original has been kept.")
        }
        return best
    }
}
