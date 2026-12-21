import AppKit
import ImageIO
import SwiftUI

/// The pictures of the photos page: fetched once, made ready away from the screen's own
/// thread, and forgotten again when there are too many.
@MainActor
final class PictureStore {
    private weak var model: AppModel?
    private var kept = KeptPictures()
    private var coming: [String: Task<CGImage?, Never>] = [:]

    init(model: AppModel) { self.model = model }

    /// The picture if it is at hand.
    func ready(_ photo: LibraryPhoto, _ size: LibraryPhoto.Size) -> Image? {
        if model?.isDemo == true || model?.interactive == false { return ButlerArt.scene(DemoPhotos.look(photo)) }
        return kept[key(photo, size)].map { Image(decorative: $0, scale: 2) }
    }

    /// The picture, fetched when needed; nil when there is none.
    func picture(_ photo: LibraryPhoto, _ size: LibraryPhoto.Size) async -> Image? {
        if let ready = ready(photo, size) { return ready }
        // The one that is open goes first; the small ones wait their turn.
        if size == .small {
            guard await enter() else { return nil }
        }
        defer { if size == .small { leave() } }
        if let ready = ready(photo, size) { return ready }
        let key = key(photo, size)
        let task = coming[key] ?? Task { [weak model] in
            guard let data = try? await model?.client?.data(photo.picturePath(size)) else { return nil }
            return await Self.read(data, longest: size == .small ? 640 : 2200)
        }
        coming[key] = task
        let image = await task.value
        coming[key] = nil
        guard let image else { return nil }
        kept[key] = image
        return Image(decorative: image, scale: 2)
    }

    /// Any other picture of the Mac mini's, by its address. `nil` again at once when there was none.
    func ready(at path: String) -> Image? { kept[path].map { Image(decorative: $0, scale: 2) } }

    func picture(at path: String) async -> Image? {
        if let ready = ready(at: path) { return ready }
        guard !none.contains(path), await enter() else { return nil }
        defer { leave() }
        if let ready = ready(at: path) { return ready }
        let task = coming[path] ?? Task { [weak model] in
            do {
                guard let client = model?.client else { return nil }
                return await Self.read(try await client.data(path), longest: 960)
            } catch HeirloomError.server(404, _) { self.none.insert(path) } catch {}
            return nil
        }
        coming[path] = task
        let image = await task.value
        coming[path] = nil
        guard let image else { return nil }
        kept[path] = image
        return Image(decorative: image, scale: 2)
    }
    /// Asked for once and not there: a video without a frame to show.
    private var none: Set<String> = []

    /// The first of these with something to see on it: not a wall, a pocket or a blur. The
    /// clearest one when all are like that, nil when none could be fetched.
    func clearest(_ photos: [LibraryPhoto]) async -> LibraryPhoto? {
        var best: (photo: LibraryPhoto, detail: Double)?
        for photo in photos {
            guard !Task.isCancelled, await picture(photo, .small) != nil,
                  let image = kept[key(photo, .small)] else { continue }
            let detail = Self.detail(image)
            if detail >= Self.clear { return photo }
            if detail > best?.detail ?? -1 { best = (photo, detail) }
        }
        return best?.photo
    }

    /// Enough detail for a cover; a photo of a plain wall has about 2.
    nonisolated static let clear = 6.0

    /// How much the brightness changes from one spot to the next, 0 to 255.
    nonisolated static func detail(_ image: CGImage) -> Double {
        let side = 48
        var dots = [UInt8](repeating: 0, count: side * side)
        let drawn = dots.withUnsafeMutableBytes { room -> Bool in
            guard let page = CGContext(data: room.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            page.interpolationQuality = .medium
            page.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return 0 }
        var sum = 0
        for y in 0..<side - 1 {
            for x in 0..<side - 1 {
                let here = Int(dots[y * side + x])
                sum += abs(here - Int(dots[y * side + x + 1])) + abs(here - Int(dots[(y + 1) * side + x]))
            }
        }
        return Double(sum) / Double(2 * (side - 1) * (side - 1))
    }

    // A few at a time, the latest asked for first: after a quick scroll that is what is on
    // the screen. What scrolled away again gives up its place.
    private var free = 6
    private var line: [(id: UUID, go: CheckedContinuation<Bool, Never>)] = []

    private func enter() async -> Bool {
        if free > 0 { free -= 1; return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { go in
                if Task.isCancelled { go.resume(returning: false) } else { line.append((id, go)) }
            }
        } onCancel: {
            Task { @MainActor in
                guard let at = self.line.firstIndex(where: { $0.id == id }) else { return }
                self.line.remove(at: at).go.resume(returning: false)
            }
        }
    }

    private func leave() {
        if let last = line.popLast() { last.go.resume(returning: true) } else { free += 1 }
    }

    private func key(_ photo: LibraryPhoto, _ size: LibraryPhoto.Size) -> String { "\(size.rawValue) \(photo.id)" }

    /// Turned the right way up and unpacked here, so that drawing it later costs nothing.
    nonisolated private static func read(_ data: Data, longest: Int) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longest,
        ] as CFDictionary)
    }
}

/// The pictures looked at last, up to a limit. Not an NSCache: that one empties itself when
/// the Mac is short of memory, and every visit to the photos started with empty frames.
struct KeptPictures {
    var limit = 250_000_000
    private(set) var size = 0
    private var all: [String: (image: CGImage, used: Int)] = [:]
    private var clock = 0

    init(limit: Int = 250_000_000) { self.limit = limit }

    subscript(key: String) -> CGImage? {
        mutating get {
            guard let found = all[key] else { return nil }
            clock += 1
            all[key]?.used = clock
            return found.image
        }
        set {
            if let old = all.removeValue(forKey: key) { size -= Self.weight(old.image) }
            guard let newValue else { return }
            clock += 1
            all[key] = (newValue, clock)
            size += Self.weight(newValue)
            guard size > limit else { return }
            // Some room at once, so that this is not done again for the next picture.
            for (old, entry) in all.sorted(by: { $0.value.used < $1.value.used }) where old != key {
                all[old] = nil
                size -= Self.weight(entry.image)
                if size <= limit * 4 / 5 { break }
            }
        }
    }

    private static func weight(_ image: CGImage) -> Int { image.bytesPerRow * image.height }
}
