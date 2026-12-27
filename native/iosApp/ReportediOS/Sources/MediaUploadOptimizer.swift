import AVFoundation
import Foundation
import ImageIO
import SharedCore
import UIKit
import UniformTypeIdentifiers

enum MediaUploadOptimizer {
    static func jpeg(_ original: Data, limit: Int) throws -> Data {
        try CompressionStorage.requireSpace(inputBytes: Int64(original.count))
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

    static func video(_ url: URL, limit: Int64, onPhase: @escaping @Sendable (String) async -> Void = { _ in }, onProgress: @escaping @Sendable (Double, String) async -> Void = { _, _ in }) async throws -> Data {
        try CompressionStorage.requireSpace(for: url)
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw URLError(.cannotDecodeContentData) }
        let size = try await track.load(.naturalSize)
        let longSide = max(abs(size.width), abs(size.height))
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        guard duration.isFinite && duration > 0 else { throw URLError(.cannotDecodeContentData) }
        let steps: [Int] = longSide > 2560 ? [2560, 1920] : (longSide > 1920 ? [1920] : [])
        let maxPasses = steps.count + 4
        for (index, side) in steps.enumerated() {
            let message = "Compressing video: \(side == 2560 ? "4K → 1440p" : "→ 1080p")"
            await onPhase(message)
            let result = try await encodeVideo(url, longSide: side, bitrate: nil) { fraction in
                await onProgress((Double(index) + fraction) / Double(maxPasses), message)
            }
            if result.count <= limit { await onProgress(1, message); return result }
        }
        await onPhase("Compressing video: reducing bitrate at \(longSide >= 1920 ? "1080p" : "original resolution")")
        var low = 150_000
        var high = min(20_000_000, Int(Double(limit) * 8 / duration * 0.90) - 128_000)
        var best: Data?
        for index in 0..<4 where low <= high {
            let bitrate = low + (high - low) / 2
            let result = try await encodeVideo(url, longSide: Int(min(longSide, 1920)), bitrate: bitrate) { fraction in
                await onProgress((Double(steps.count + index) + fraction) / Double(maxPasses), "Compressing video: reducing bitrate")
            }
            if result.count <= limit { best = result; low = bitrate + 1 } else { high = bitrate - 1 }
        }
        guard let best else {
            throw ReportedSubmissionValidationError(message: "This video cannot fit the upload limit without trimming. Please choose a shorter clip. Your original has been kept.")
        }
        await onProgress(1, "Compression complete")
        return best
    }

    private static func encodeVideo(_ url: URL, longSide: Int, bitrate: Int?, onProgress: @escaping @Sendable (Double) async -> Void) async throws -> Data {
        try CompressionStorage.requireSpace(for: url)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw URLError(.cannotDecodeContentData) }
        let naturalSize = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let scale = min(1, Double(longSide) / max(abs(bounds.width), abs(bounds.height)))
        let width = max(2, Int(abs(bounds.width) * scale) / 2 * 2)
        let height = max(2, Int(abs(bounds.height) * scale) / 2 * 2)
        let fps = max(1, Double(try await track.load(.nominalFrameRate)))
        var metadata = try await asset.load(.metadata)
        if !metadata.contains(where: { $0.identifier == .quickTimeMetadataCreationDate || $0.identifier == .commonIdentifierCreationDate }),
           let date = movieCreationDate(url) {
            let item = AVMutableMetadataItem()
            item.identifier = .quickTimeMetadataCreationDate
            item.value = date.ISO8601Format() as NSString
            metadata.append(item)
        }
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        let audioFormat = try await audioTrack?.load(.formatDescriptions).first
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: output) }
        let work = Task.detached(priority: .utility) {
            let reader = try AVAssetReader(asset: asset)
            let composition = AVMutableVideoComposition()
            composition.renderSize = CGSize(width: width, height: height)
            composition.frameDuration = CMTime(seconds: 1 / fps, preferredTimescale: 60000)
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            let adjusted = transform.concatenating(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            layer.setTransform(adjusted, at: .zero)
            instruction.layerInstructions = [layer]
            composition.instructions = [instruction]
            let video = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            video.videoComposition = composition
            video.alwaysCopiesSampleData = false
            reader.add(video)
            let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
            writer.metadata = metadata
            writer.shouldOptimizeForNetworkUse = true
            let qualityBitrate = min(40_000_000, Int(Double(width * height) * fps * 0.14))
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: bitrate ?? qualityBitrate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]
            ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            var audioOutput: AVAssetReaderTrackOutput?
            var audioInput: AVAssetWriterInput?
            if let audioTrack {
                audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioFormat)
                reader.add(audioOutput!)
                writer.add(audioInput!)
            }
            defer { if reader.status == .reading { reader.cancelReading() }; if writer.status == .writing { writer.cancelWriting() } }
            guard writer.startWriting(), reader.startReading() else { throw writer.error ?? reader.error ?? URLError(.cannotCreateFile) }
            writer.startSession(atSourceTime: .zero)
            var videoDone = false
            var audioDone = audioInput == nil
            var lastProgress = 0.0
            while !videoDone || !audioDone {
                try Task.checkCancellation()
                guard reader.status != .failed && writer.status == .writing else { throw writer.error ?? reader.error ?? URLError(.cannotDecodeContentData) }
                var advanced = false
                if !videoDone && input.isReadyForMoreMediaData {
                    if let sample = video.copyNextSampleBuffer() {
                        guard input.append(sample) else { throw writer.error ?? URLError(.cannotCreateFile) }
                        let fraction = min(max(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)) / CMTimeGetSeconds(duration), 0), 0.99)
                        if fraction >= lastProgress + 0.01 {
                            lastProgress = fraction
                            await onProgress(fraction)
                        }
                    } else { input.markAsFinished(); videoDone = true }
                    advanced = true
                }
                if !audioDone, let audioInput, let audioOutput, audioInput.isReadyForMoreMediaData {
                    if let sample = audioOutput.copyNextSampleBuffer() {
                        guard audioInput.append(sample) else { throw writer.error ?? URLError(.cannotCreateFile) }
                    } else { audioInput.markAsFinished(); audioDone = true }
                    advanced = true
                }
                if !advanced { try await Task.sleep(nanoseconds: 5_000_000) }
            }
            writer.endSession(atSourceTime: duration)
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? URLError(.cannotCreateFile) }
        }
        try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        let resultDuration = try await AVURLAsset(url: output).load(.duration)
        guard abs(CMTimeGetSeconds(duration) - CMTimeGetSeconds(resultDuration)) < 0.2 else {
            throw ReportedSubmissionValidationError(message: "Video compression did not preserve the full clip. Your original has been kept.")
        }
        return try Data(contentsOf: output)
    }

    // Some MP4s carry capture time only in mvhd, not AVAsset.metadata.
    static func movieCreationDate(_ url: URL) -> Date? {
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        func number(_ offset: Int, _ count: Int) -> UInt64? {
            guard offset >= 0, count <= 8, offset <= bytes.count - count else { return nil }
            return bytes[offset..<(offset + count)].reduce(0) { ($0 << 8) | UInt64($1) }
        }
        func scan(_ start: Int, _ end: Int, _ depth: Int) -> Date? {
            guard depth <= 2 else { return nil }
            var offset = start
            while offset <= end - 8 {
                guard let size = number(offset, 4) else { return nil }
                let type = String(data: bytes[(offset + 4)..<(offset + 8)], encoding: .ascii)
                let header = size == 1 ? 16 : 8
                let length = size == 1 ? number(offset + 8, 8) : (size == 0 ? UInt64(end - offset) : size)
                guard let length, length >= UInt64(header), length <= UInt64(end - offset) else { return nil }
                let payload = offset + header
                if type == "mvhd", payload + 12 <= offset + Int(length),
                   let seconds = number(payload + 4, bytes[payload] == 1 ? 8 : 4), seconds > 2_082_844_800 {
                    return Date(timeIntervalSince1970: Double(seconds) - 2_082_844_800)
                }
                if type == "moov", let date = scan(payload, offset + Int(length), depth + 1) { return date }
                offset += Int(length)
            }
            return nil
        }
        return scan(0, bytes.count, 0)
    }
}
