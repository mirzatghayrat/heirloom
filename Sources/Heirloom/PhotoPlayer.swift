import AVKit
import SwiftUI
import UniformTypeIdentifiers

/// Plays a video from the Mac mini. The player cannot send the pairing code or go around
/// a proxy by itself, so the pieces it asks for are fetched the way everything else is.
@MainActor
final class PhotoPlayer {
    private(set) var player: AVPlayer?
    private var feed: VideoFeed?
    private var playing: String?

    func play(_ photo: LibraryPhoto, _ client: HeirloomClient?) -> AVPlayer? {
        play(photo.id, at: photo.videoPath, piece: 2_000_000, client)
    }

    /// A film on this Mac or in a connected share.
    func play(_ id: String, file: URL) -> AVPlayer {
        stop()
        let player = AVPlayer(url: file)
        (self.player, playing) = (player, id)
        player.play()
        return player
    }

    func play(_ id: String, at path: String, piece: Int64, _ client: HeirloomClient?) -> AVPlayer? {
        if playing == id { return player }
        stop()
        guard let client, let address = URL(string: "heirloom-video://mini/\(id)") else { return nil }
        let feed = VideoFeed(path: path, client: client, piece: piece)
        let asset = AVURLAsset(url: address)
        asset.resourceLoader.setDelegate(feed, queue: feed.queue)
        let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
        (self.feed, self.player, playing) = (feed, player, id)
        player.play()
        return player
    }

    func toggle() {
        guard let player else { return }
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    func stop() {
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        feed?.stop()
        (feed, player, playing) = (nil, nil, nil)
    }
}

/// Hands the player the bytes it asks for, a piece at a time.
final class VideoFeed: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "heirloom.video")
    private let path: String
    private let client: HeirloomClient
    /// Only touched on `queue`.
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let piece: Int64

    init(path: String, client: HeirloomClient, piece: Int64 = 2_000_000) { (self.path, self.client, self.piece) = (path, client, piece) }

    func stop() {
        queue.async {
            self.running.values.forEach { $0.cancel() }
            self.running = [:]
        }
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        let id = ObjectIdentifier(request)
        running[id] = Task { [weak self, path, client, piece] in
            do {
                if let about = request.contentInformationRequest {
                    let first = try await Self.part(client, path, 0...1)
                    about.contentType = first.type.flatMap { UTType(mimeType: $0)?.identifier } ?? UTType.mpeg4Movie.identifier
                    about.contentLength = first.total
                    about.isByteRangeAccessSupported = true
                }
                if let wanted = request.dataRequest, request.contentInformationRequest == nil || wanted.requestedLength > 2 {
                    var at = wanted.requestedOffset
                    let end = wanted.requestsAllDataToEndOfResource ? Int64.max : at + Int64(wanted.requestedLength)
                    while at < end, !Task.isCancelled {
                        let part = try await Self.part(client, path, at...min(end - 1, at + piece - 1))
                        guard !Task.isCancelled, !part.data.isEmpty else { break }
                        wanted.respond(with: part.data)
                        at += Int64(part.data.count)
                        if at >= part.total { break }
                    }
                } else if let wanted = request.dataRequest {
                    wanted.respond(with: try await Self.part(client, path, 0...1).data)
                }
                if !Task.isCancelled { request.finishLoading() }
            } catch { if !Task.isCancelled { request.finishLoading(with: error) } }
            self?.queue.async { self?.running[id] = nil }
        }
        return true
    }

    /// One piece, asked again when the connection drops for a moment (away from home, over
    /// Tailscale, a dropped piece used to end the whole film).
    static func part(_ client: HeirloomClient, _ path: String, _ bytes: ClosedRange<Int64>) async throws -> (data: Data, total: Int64, type: String?) {
        var tries = 0
        while true {
            do { return try await client.part(path, bytes) } catch {
                tries += 1
                guard tries < 3, !Task.isCancelled, (error as? HeirloomError) == .offline else { throw error }
                try await Task.sleep(for: .milliseconds(tries == 1 ? 400 : 1500))
            }
        }
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        running.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }
}

/// The player with macOS' own controls.
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }
}
