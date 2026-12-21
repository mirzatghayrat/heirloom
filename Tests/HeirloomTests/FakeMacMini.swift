import Foundation
import Network

/// A stand-in for the Mac mini on this Mac, for what only shows over several requests.
final class FakeMacMini: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-mac-mini")
    /// Called on one queue, with the method and the path; gives the status and the body.
    private let reply: (String, String) -> (Int, String)
    /// A file it hands out in pieces, by path.
    private let file: (String) -> (type: String, data: Data)?

    init(file: @escaping (String) -> (type: String, data: Data)? = { _ in nil }, _ reply: @escaping (String, String) -> (Int, String)) throws {
        self.reply = reply
        self.file = file
        let only = NWParameters.tcp
        only.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: only)
    }

    /// Its address, once it listens.
    func start() async throws -> String {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.read(connection, Data())
        }
        return try await withCheckedThrowingContinuation { ready in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: listener.stateUpdateHandler = nil; ready.resume(returning: "http://127.0.0.1:\(listener.port!.rawValue)")
                case .failed(let error): listener.stateUpdateHandler = nil; ready.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            guard let self, error == nil else { connection.cancel(); return }
            let all = before + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                if done { connection.cancel() } else { self.read(connection, all) }
                return
            }
            let lines = String(decoding: all[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
            let length = lines.first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
            guard all.count - end.upperBound >= length || done else { self.read(connection, all); return }
            let words = lines[0].split(separator: " ").map(String.init)
            if let file = self.file(words[1]) {
                let range = lines.first { $0.lowercased().hasPrefix("range: bytes=") }?.dropFirst(13).split(separator: "-").compactMap { Int($0) } ?? []
                let first = range.first ?? 0, last = min(range.count > 1 ? range[1] : file.data.count - 1, file.data.count - 1)
                let head = range.isEmpty ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial\r\nContent-Range: bytes \(first)-\(last)/\(file.data.count)\r\n"
                let body = file.data[first...last]
                let all = Data((head + "Content-Type: \(file.type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n").utf8) + body
                connection.send(content: all, completion: .contentProcessed { _ in connection.cancel() })
                return
            }
            let (status, body) = self.reply(words[0], words[1])
            let head = "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
