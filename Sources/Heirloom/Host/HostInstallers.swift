import AppKit
import CryptoKit
import Foundation

// What Heirloom installs or starts on the home host. Third-party installers are pinned by
// version and SHA-256 and only opened: their own installer asks the owner for what it needs.

struct PinnedDownload: Sendable, Equatable {
    let name: String
    let version: String
    let url: URL
    let sha256: String

    struct Mismatch: Error, LocalizedError {
        let name: String
        var errorDescription: String? { String(localized: "下载的 \(name) 和应有的文件对不上，已经删掉，没有打开。") }
    }

    /// Tailscale's own .sha256 matches; signed "Developer ID Installer: Tailscale Inc. (W5364U7YZB)".
    static let tailscale = PinnedDownload(
        name: "Tailscale", version: "1.106.7",
        url: URL(string: "https://pkgs.tailscale.com/stable/Tailscale-1.106.7-macos.pkg")!,
        sha256: "f780fb344d96867fea5ba880237c632748454b100d13ac0fe8785d7fedb6859d")
    /// OrbStack publishes no hash: taken at pinning time from a disk image signed
    /// "Developer ID Application: Orbital Labs, LLC (U.S.) (HUAQ24HBR6)".
    static let orbstack = PinnedDownload(
        name: "OrbStack", version: "2.2.5",
        url: URL(string: "https://cdn-updates.orbstack.dev/arm64/OrbStack_v2.2.5_21124_arm64.dmg")!,
        sha256: "f2b887d26a21e0a12147eb005297782794b26f461f77c6b9cdfb57f576ad5e6d")

    static func named(_ key: String) -> PinnedDownload? {
        ["tailscale": tailscale, "orbstack": orbstack][key]
    }

    /// Throws `Mismatch` and removes the file unless its SHA-256 is the pinned one.
    func verify(_ file: URL) throws {
        let digest = try SHA256.hash(data: Data(contentsOf: file, options: .mappedIfSafe))
            .map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else {
            try? FileManager.default.removeItem(at: file)
            throw Mismatch(name: name)
        }
    }

    /// Downloads into Heirloom's cache (reusing a checked earlier download) and returns the file.
    func fetch() async throws -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "Heirloom/Installers", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appending(path: url.lastPathComponent)
        if FileManager.default.fileExists(atPath: file.path), (try? verify(file)) != nil { return file }
        let (temp, response) = try await URLSession.shared.download(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: temp, to: file)
        try verify(file)
        return file
    }

    /// Fetches, checks and opens the installer; the owner finishes in it.
    func install() async throws {
        let file = try await fetch()
        NSWorkspace.shared.open(file)
    }
}

/// The host's power settings: never sleep, start again after a power cut.
enum EnergySettings {
    static let command = "/usr/bin/pmset -a sleep 0 autorestart 1"

    /// Runs the command through macOS's own administrator prompt. Returns false if the owner
    /// cancelled it.
    @MainActor static func apply() -> Bool {
        var error: NSDictionary?
        let script = NSAppleScript(source: "do shell script \"\(command)\" with administrator privileges")
        script?.executeAndReturnError(&error)
        return error == nil
    }
}

/// Immich, the photo library: its compose file and settings, written by Heirloom.
enum ImmichSetup {
    static let version = "v3.4.2"
    /// From Immich's own v3.4.2 docker-compose.yml (redis, database) and the registry (server, ML).
    static let images = [
        "server": "ghcr.io/immich-app/immich-server:v3.4.2@sha256:fc880c1bf665b4aab1e74c15e56ab871225989cd546536e6b77e771869af06bd",
        "ml": "ghcr.io/immich-app/immich-machine-learning:v3.4.2@sha256:739405742a79bd7447227c553bb62ed5491aa36acf00bc667af7f9c93b6fae91",
        "redis": "docker.io/valkey/valkey:9@sha256:418652cfb58ef879d4978c33553735d7147016032d5aefaa14c828e611eb9dfd",
        "database": "ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvectors0.2.0@sha256:bcf63357191b76a916ae5eb93464d65c07511da41e3bf7a8416db519b40b1c23",
    ]

    /// Immich's compose file with the library on the photos volume. The database lives in a
    /// Docker volume (inside OrbStack, on the internal disk), as on the current host.
    static func compose(photosMount: String) -> String {
        let library = (photosMount as NSString).appendingPathComponent("immich")
        return """
        # Written by Heirloom. Immich \(version), images pinned by digest.
        name: immich

        services:
          immich-server:
            container_name: immich_server
            image: \(images["server"]!)
            volumes:
              - type: bind
                source: "\(library)"
                target: /data
                bind:
                  create_host_path: false
              - /etc/localtime:/etc/localtime:ro
            env_file:
              - .env
            ports:
              - '2283:2283'
            depends_on:
              - redis
              - database
            restart: always
            healthcheck:
              disable: false

          immich-machine-learning:
            container_name: immich_machine_learning
            image: \(images["ml"]!)
            volumes:
              - model-cache:/cache
            env_file:
              - .env
            environment:
              MACHINE_LEARNING_MODEL_REVISION: v2
            restart: always
            healthcheck:
              disable: false

          redis:
            container_name: immich_redis
            image: \(images["redis"]!)
            healthcheck:
              test: redis-cli ping | grep -q PONG || exit 1
            restart: always

          database:
            container_name: immich_postgres
            image: \(images["database"]!)
            environment:
              POSTGRES_PASSWORD: ${DB_PASSWORD}
              POSTGRES_USER: ${DB_USERNAME}
              POSTGRES_DB: ${DB_DATABASE_NAME}
              POSTGRES_INITDB_ARGS: '--data-checksums'
            volumes:
              - pgdata:/var/lib/postgresql/data
            shm_size: 128mb
            restart: always
            healthcheck:
              disable: false

        volumes:
          model-cache:
          pgdata:

        """
    }

    static func env(password: String) -> String {
        """
        # Written by Heirloom. Keep this file private.
        TZ=\(TimeZone.current.identifier)
        DB_PASSWORD=\(password)
        DB_USERNAME=postgres
        DB_DATABASE_NAME=immich

        """
    }

    /// Writes the compose file (always, so a new Heirloom brings its pinned images) and the
    /// `.env` (only once: the database keeps the password it was created with), private to
    /// this account.
    static func write(to folder: URL, photosMount: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try compose(photosMount: photosMount).write(to: folder.appending(path: "docker-compose.yml"), atomically: true, encoding: .utf8)
        let env = folder.appending(path: ".env")
        if !fm.fileExists(atPath: env.path) {
            fm.createFile(atPath: env.path, contents: Data(Self.env(password: newPassword()).utf8), attributes: [.posixPermissions: 0o600])
        }
    }

    /// 40 letters and digits.
    static func newPassword() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<40).map { _ in alphabet.randomElement(using: &rng)! })
    }
}

/// The part of Immich's API that sets up a fresh server.
protocol ImmichAPI: Sendable {
    func isInitialized() async throws -> Bool
    func signUp(email: String, password: String, name: String) async throws
    func login(email: String, password: String) async throws -> String
    func createKey(token: String, name: String) async throws -> String
}

/// Creates the admin account and Heirloom's API key on a fresh Immich. Never touches one that
/// already has an admin (the current host's Immich keeps its own account and key).
struct ImmichBootstrap {
    static let adminEmail = "admin@heirloom.local"
    let api: ImmichAPI

    enum Result: Equatable {
        case created(email: String, password: String, apiKey: String)
        case alreadySetUp
    }

    func run() async throws -> Result {
        if try await api.isInitialized() { return .alreadySetUp }
        let password = ImmichSetup.newPassword()
        try await api.signUp(email: Self.adminEmail, password: password, name: "Heirloom")
        let token = try await api.login(email: Self.adminEmail, password: password)
        let key = try await api.createKey(token: token, name: "Heirloom")
        return .created(email: Self.adminEmail, password: password, apiKey: key)
    }
}

/// Immich on this Mac, over HTTP, never through a proxy.
struct ImmichHTTP: ImmichAPI {
    var base = URL(string: "http://127.0.0.1:2283/api/")!

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    private func call(_ path: String, _ body: [String: Any]? = nil, token: String? = nil) async throws -> [String: Any] {
        var request = URLRequest(url: base.appending(path: path))
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    func isInitialized() async throws -> Bool {
        try await call("server/config")["isInitialized"] as? Bool ?? true
    }
    func signUp(email: String, password: String, name: String) async throws {
        _ = try await call("auth/admin-sign-up", ["email": email, "password": password, "name": name])
    }
    func login(email: String, password: String) async throws -> String {
        guard let token = try await call("auth/login", ["email": email, "password": password])["accessToken"] as? String else {
            throw URLError(.userAuthenticationRequired)
        }
        return token
    }
    func createKey(token: String, name: String) async throws -> String {
        guard let secret = try await call("api-keys", ["name": name, "permissions": ["all"]], token: token)["secret"] as? String else {
            throw URLError(.cannotParseResponse)
        }
        return secret
    }
}

/// What an Immich upgrade asks of Docker.
protocol ImmichDocker: Sendable {
    /// `pg_dumpall` of Immich's database into `file`.
    func dumpDatabase(to file: URL) async throws
    /// `docker compose <arguments>` in the compose folder.
    func compose(_ arguments: [String], in folder: URL) async throws
}

/// Moves Immich to the images in its compose file. Immich's database changes cannot be undone,
/// so a full database dump is written first, and nothing is pulled unless it exists and is not
/// empty. Runs only when the owner pressed the button for it.
struct ImmichUpgrade {
    let composeFolder: URL
    let backups: URL
    let docker: ImmichDocker
    /// Runs after the dump and before the pull (writes the new compose file).
    var beforePull: () throws -> Void = {}

    struct NoBackup: Error, LocalizedError {
        var errorDescription: String? { String(localized: "没能先备份照片库的数据库，所以没有升级。") }
    }

    @discardableResult
    func run() async throws -> URL {
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime])
        let dump = backups.appending(path: "immich-db-before-upgrade-\(stamp).sql")
        try await docker.dumpDatabase(to: dump)
        let size = (try? FileManager.default.attributesOfItem(atPath: dump.path)[.size] as? Int) ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: dump)
            throw NoBackup()
        }
        try beforePull()
        try await docker.compose(["pull"], in: composeFolder)
        try await docker.compose(["up", "-d"], in: composeFolder)
        return dump
    }
}

/// Docker through OrbStack's command line.
struct OrbDocker: ImmichDocker {
    var docker: String { HostShell.first(DockerProbe.candidates) ?? "/usr/local/bin/docker" }

    func dumpDatabase(to file: URL) async throws {
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let out = try FileHandle(forWritingTo: file)
        defer { try? out.close() }
        try await run(["exec", "immich_postgres", "pg_dumpall", "--clean", "--if-exists", "--username=postgres"], output: out)
    }

    func compose(_ arguments: [String], in folder: URL) async throws {
        try await run(["compose"] + arguments, in: folder)
    }

    private func run(_ arguments: [String], in folder: URL? = nil, output: FileHandle? = nil) async throws {
        let p = Process()
        p.executableURL = URL(filePath: docker)
        p.arguments = arguments
        p.currentDirectoryURL = folder
        p.standardOutput = output ?? FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            p.terminationHandler = { p in
                p.terminationStatus == 0 ? done.resume() : done.resume(throwing: CocoaError(.executableLoad))
            }
            do { try p.run() } catch { done.resume(throwing: error) }
        }
    }
}

/// Secrets the service reads (Immich's API key, the pairing code): files under the host
/// folder, readable by this account only. Never in the config, the code or the repository.
struct HostSecrets {
    let root: URL
    var folder: URL { root.appending(path: "secrets", directoryHint: .isDirectory) }

    func write(_ name: String, _ value: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let file = folder.appending(path: name)
        try? fm.removeItem(at: file)
        guard fm.createFile(atPath: file.path, contents: Data(value.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    func read(_ name: String) -> String? {
        (try? String(contentsOf: folder.appending(path: name), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
