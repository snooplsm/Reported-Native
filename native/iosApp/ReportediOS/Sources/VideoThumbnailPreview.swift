import AVFoundation
import SwiftUI
import UIKit

enum VideoThumbnailLoader {
    static func load(url: URL) async throws -> UIImage {
        if url.isFileURL && !FileManager.default.fileExists(atPath: url.path) {
            throw URLError(.fileDoesNotExist)
        }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1200, height: 1200)
        return try await withTaskCancellationHandler {
            let frame = try await generator.image(at: .zero)
            try Task.checkCancellation()
            return UIImage(cgImage: frame.image)
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
    }
}

struct VideoThumbnailPreview<Placeholder: View>: View {
    let url: URL
    let height: CGFloat
    @ViewBuilder let placeholder: () -> Placeholder
    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack {
            if let thumbnail {
                Color.black
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 5)
            } else {
                placeholder()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .task(id: url) {
            thumbnail = nil
            do {
                let image = try await VideoThumbnailLoader.load(url: url)
                guard !Task.isCancelled else { return }
                thumbnail = image
            } catch {
                // Keep the video placeholder if decoding fails; tapping still opens playback.
            }
        }
    }
}
