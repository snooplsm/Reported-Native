import SwiftUI
import UIKit
import SharedCore

private struct ReviewMaskImage {
    let candidate: MaskReviewCandidate
    let overlay: UIImage
    let alpha: [UInt8]
    let width: Int
    let height: Int
}

private struct MaskReviewState {
    var photos: [MaskReviewPhoto] = []
    var thumbnails: [String: UIImage] = [:]
    var cursor = ""
    var photo: MaskReviewPhoto?
    var image: UIImage?
    var masks: [ReviewMaskImage] = []
    var selected: Set<String> = []
    var complaint = "blocked_crosswalk"
    var loading = false
    var error: String?
}

private enum MaskReviewAction {
    case load, more, back, save
    case open(String), toggle(String), complaint(String)
    case tap(CGPoint, CGSize)
}

@MainActor
private final class MaskReviewViewModel: ObservableObject, UdfStore {
    @Published private(set) var state = MaskReviewState()
    private let client = SharedBridge.shared.container.maskReview

    func onAction(_ action: MaskReviewAction) {
        switch action {
        case .tap(let point, let size): tap(point, in: size)
        case .toggle(let id):
            if state.selected.contains(id) { state.selected.remove(id) } else { state.selected.insert(id) }
        case .complaint(let label): state.complaint = label
        case .back:
            state.photo = nil; state.image = nil; state.masks = []; state.selected = []; state.error = nil
        default:
            guard !state.loading else { return }
            state.loading = true; state.error = nil
            Task {
                defer { state.loading = false }
                do {
                    switch action {
                    case .load, .more:
                        let cursor: String
                        if case .more = action { cursor = state.cursor } else { cursor = "" }
                        let feed = try await client.feed(cursor: cursor)
                        if cursor.isEmpty { state.photos = feed.items } else { state.photos += feed.items }
                        state.cursor = feed.nextCursor.map { String($0.int64Value) } ?? ""
                        for photo in feed.items {
                            let bytes = try await client.asset(path: "/v1/review/items/\(photo.id)/thumbnail")
                            state.thumbnails[photo.id] = UIImage(data: data(bytes))
                        }
                    case .open(let id):
                        let photo = try await client.photo(id: id)
                        let bytes = try await client.asset(path: photo.imageUrl)
                        guard let image = UIImage(data: data(bytes)) else { throw CocoaError(.fileReadCorruptFile) }
                        var masks: [ReviewMaskImage] = []
                        for candidate in photo.masks {
                            let bytes = try await client.asset(path: candidate.maskUrl)
                            if let mask = makeMask(candidate, data: data(bytes)) { masks.append(mask) }
                        }
                        state.photo = photo; state.image = image; state.masks = masks; state.selected = []
                        state.complaint = photo.scores.max { $0.value.doubleValue < $1.value.doubleValue }?.key ?? "blocked_crosswalk"
                    case .save:
                        guard let photo = state.photo else { return }
                        _ = try await client.save(id: photo.id, complaint: state.complaint, maskIds: Array(state.selected))
                        state.photos.removeAll { $0.id == photo.id }
                        state.photo = nil; state.image = nil; state.masks = []; state.selected = []
                    default: break
                    }
                } catch { state.error = error.localizedDescription }
            }
        }
    }

    private func tap(_ point: CGPoint, in size: CGSize) {
        guard let image = state.image else { return }
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        let x = Int((point.x - (size.width - image.size.width * scale) / 2) / scale)
        let y = Int((point.y - (size.height - image.size.height * scale) / 2) / scale)
        let hits = state.masks.filter { x >= 0 && y >= 0 && x < $0.width && y < $0.height && $0.alpha[y * $0.width + x] > 127 }
        let selected = hits.first { state.selected.contains($0.candidate.id) }
        if let hit = selected ?? hits.max(by: { $0.candidate.confidence < $1.candidate.confidence }) {
            onAction(.toggle(hit.candidate.id))
        }
    }

    private func data(_ bytes: KotlinByteArray) -> Data {
        Data((0..<Int(bytes.size)).map { UInt8(bitPattern: bytes.get(index: Int32($0))) })
    }

    private func makeMask(_ candidate: MaskReviewCandidate, data: Data) -> ReviewMaskImage? {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        let width = image.width, height = image.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var alpha = [UInt8](repeating: 0, count: width * height)
        let color: [UInt8] = candidate.label == "vehicle" ? [245, 110, 170] : [50, 210, 165]
        for index in alpha.indices {
            let active = rgba[index * 4] > 127
            alpha[index] = active ? 255 : 0
            for channel in 0..<3 { rgba[index * 4 + channel] = active ? color[channel] : 0 }
            rgba[index * 4 + 3] = alpha[index]
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
            let overlay = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: width * 4, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return ReviewMaskImage(candidate: candidate, overlay: UIImage(cgImage: overlay), alpha: alpha, width: width, height: height)
    }
}

struct MaskReviewScreen: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = MaskReviewViewModel()

    var body: some View {
        let state = viewModel.state
        NavigationStack {
            VStack(spacing: 8) {
                if state.loading { ProgressView().frame(maxWidth: .infinity) }
                if let error = state.error { Text(error).foregroundStyle(.red) }
                if let image = state.image, state.photo != nil {
                    GeometryReader { geometry in
                        ZStack {
                            Image(uiImage: image).resizable().scaledToFit()
                            ForEach(state.masks, id: \.candidate.id) { mask in
                                Image(uiImage: mask.overlay).resizable().scaledToFit()
                                    .opacity(state.selected.contains(mask.candidate.id) ? 0.65 : 0.12)
                            }
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .contentShape(Rectangle())
                        .gesture(SpatialTapGesture().onEnded { viewModel.onAction(.tap($0.location, geometry.size)) })
                    }
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(state.masks, id: \.candidate.id) { mask in
                                Button { viewModel.onAction(.toggle(mask.candidate.id)) } label: {
                                    Text("\(mask.candidate.prompt) \(Int(mask.candidate.confidence * 100))%")
                                        .padding(8)
                                        .background(state.selected.contains(mask.candidate.id) ? Color.accentColor.opacity(0.25) : Color.secondary.opacity(0.1), in: Capsule())
                                }
                            }
                        }
                    }
                    Picker("Infraction", selection: Binding(get: { state.complaint }, set: { viewModel.onAction(.complaint($0)) })) {
                        Text("Blocked bike lane").tag("blocked_bike_lane")
                        Text("Blocked crosswalk").tag("blocked_crosswalk")
                    }.pickerStyle(.segmented)
                    Button("Save annotation") { viewModel.onAction(.save) }
                        .buttonStyle(.borderedProminent)
                        .disabled(state.loading || !canSave(state))
                } else {
                    ScrollView {
                        LazyVStack {
                            if state.photos.isEmpty && !state.loading { Text("No photos ready for review.") }
                            ForEach(state.photos, id: \.id) { photo in
                                if let image = state.thumbnails[photo.id] {
                                    Button { viewModel.onAction(.open(photo.id)) } label: {
                                        Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                                    }.disabled(state.loading)
                                }
                            }
                            if !state.cursor.isEmpty { Button("More photos") { viewModel.onAction(.more) }.disabled(state.loading) }
                        }
                    }
                }
            }
            .padding(12)
            .navigationTitle("Review public photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(state.photo == nil ? "Close" : "Back") {
                        if state.photo == nil { dismiss() } else { viewModel.onAction(.back) }
                    }.disabled(state.loading)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if state.photo == nil { Button("Refresh") { viewModel.onAction(.load) }.disabled(state.loading) }
                }
            }
            .task { viewModel.onAction(.load) }
        }
    }

    private func canSave(_ state: MaskReviewState) -> Bool {
        let roles = Set(state.masks.filter { state.selected.contains($0.candidate.id) }.map { $0.candidate.label })
        return roles.contains("vehicle") && roles.contains(state.complaint == "blocked_bike_lane" ? "bike_lane" : "crosswalk")
    }
}
