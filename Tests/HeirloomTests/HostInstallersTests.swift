import Foundation
import Testing
@testable import Heirloom

/// An Immich that records what it was asked.
final class FakeImmich: ImmichAPI, @unchecked Sendable {
    var initialized: Bool
    var calls: [String] = []
    init(initialized: Bool) { self.initialized = initialized }
    func isInitialized() async throws -> Bool { calls.append("config"); return initialized }
    func signUp(email: String, password: String, name: String) async throws { calls.append("signUp"); initialized = true }
    func login(email: String, password: String) async throws -> String { calls.append("login"); return "token" }
    func createKey(token: String, name: String) async throws -> String { calls.append("key"); return "secret-key" }
}

struct ImmichSetupTests {
    let compose = ImmichSetup.compose(photosMount: "/Volumes/Photos")

    @Test func composeHasNoSecrets() {
        let fake = String(repeating: "x", count: 32)   // a stand-in, never a real password
        let env = ImmichSetup.env(password: fake)
        #expect(!compose.contains(fake))
        #expect(compose.contains("${DB_PASSWORD}"))
        #expect(env.contains("DB_PASSWORD=" + fake))
    }

    @Test func composeNeverCreatesHostPath() {
        // The library lives on the photos volume; if the disk is missing, Docker must fail
        // rather than create an empty folder on the internal disk.
        #expect(compose.contains("source: \"/Volumes/Photos/immich\""))
        #expect(compose.contains("create_host_path: false"))
    }

    @Test func composeImagesPinned() {
        let images = compose.split(separator: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("image:") }
        #expect(images.count == 4)
        for line in images {
            #expect(line.contains("@sha256:"), "not pinned: \(line)")
        }
    }

    @Test func envPasswordRandom() {
        let a = ImmichSetup.newPassword(), b = ImmichSetup.newPassword()
        #expect(a != b)
        #expect(a.count >= 32)
        #expect(a.allSatisfy { $0.isLetter || $0.isNumber })   // no quoting trouble in .env
    }

    @Test func bootstrapSkipsWhenAdminExists() async throws {
        let immich = FakeImmich(initialized: true)
        let result = try await ImmichBootstrap(api: immich).run()
        #expect(result == .alreadySetUp)
        #expect(!immich.calls.contains("signUp"))
    }

    @Test func bootstrapCreatesAdminAndKeyOnce() async throws {
        let immich = FakeImmich(initialized: false)
        let result = try await ImmichBootstrap(api: immich).run()
        guard case .created(let email, let password, let key) = result else { Issue.record("nothing created"); return }
        #expect(email == ImmichBootstrap.adminEmail)
        #expect(password.count >= 32)
        #expect(key == "secret-key")
        #expect(immich.calls == ["config", "signUp", "login", "key"])
    }
}

struct PinnedDownloadTests {
    @Test func wrongHashRefusedAndRemoved() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "x.pkg")
        try Data("hello".utf8).write(to: file)
        let good = PinnedDownload(name: "x", version: "1", url: URL(string: "https://example.invalid/x.pkg")!,
                                  sha256: "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
        #expect(throws: Never.self) { try good.verify(file) }
        let bad = PinnedDownload(name: "x", version: "1", url: good.url, sha256: String(repeating: "0", count: 64))
        #expect(throws: PinnedDownload.Mismatch.self) { try bad.verify(file) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func energySettingsAreTheHostOnes() {
        #expect(EnergySettings.command == "/usr/bin/pmset -a sleep 0 autorestart 1")
    }
}

final class FakeDocker: ImmichDocker, @unchecked Sendable {
    var writesDump: Bool
    var calls: [String] = []
    init(writesDump: Bool) { self.writesDump = writesDump }
    func dumpDatabase(to file: URL) async throws {
        calls.append("dump")
        if writesDump { try Data("-- dump".utf8).write(to: file) }
    }
    func compose(_ arguments: [String], in folder: URL) async throws {
        calls.append(arguments.joined(separator: " "))
    }
}

struct ImmichUpgradeTests {
    func folders() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let compose = root.appending(path: "immich-app"), backups = root.appending(path: "backups")
        try FileManager.default.createDirectory(at: compose, withIntermediateDirectories: true)
        return (compose, backups)
    }

    @Test func upgradeNeedsBackupFirst() async throws {
        let (compose, backups) = try folders()
        let docker = FakeDocker(writesDump: true)
        let dump = try await ImmichUpgrade(composeFolder: compose, backups: backups, docker: docker).run()
        #expect(docker.calls == ["dump", "pull", "up -d"])
        #expect(FileManager.default.fileExists(atPath: dump.path))
    }

    @Test func noPullWithoutADump() async throws {
        let (compose, backups) = try folders()
        let docker = FakeDocker(writesDump: false)
        await #expect(throws: ImmichUpgrade.NoBackup.self) {
            try await ImmichUpgrade(composeFolder: compose, backups: backups, docker: docker).run()
        }
        #expect(docker.calls == ["dump"])
    }
}

struct ImmichFilesTests {
    func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "immich") }
    func mode(_ url: URL) -> Int { (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? -1 }

    @Test func envIsPrivate() throws {
        let dir = folder()
        try ImmichSetup.write(to: dir, photosMount: "/Volumes/Photos")
        #expect(mode(dir.appending(path: ".env")) == 0o600)
        #expect(FileManager.default.fileExists(atPath: dir.appending(path: "docker-compose.yml").path))
    }

    @Test func envKeptOnRewrite() throws {
        // The database was created with the first password: writing again must not change it.
        let dir = folder()
        try ImmichSetup.write(to: dir, photosMount: "/Volumes/Photos")
        let first = try String(contentsOf: dir.appending(path: ".env"), encoding: .utf8)
        try ImmichSetup.write(to: dir, photosMount: "/Volumes/Photos")
        #expect(try String(contentsOf: dir.appending(path: ".env"), encoding: .utf8) == first)
    }
}

struct HostSecretsTests {
    @Test func secretsArePrivate() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try HostSecrets(root: root).write("immich.key", "abc")
        let dir = root.appending(path: "secrets"), file = dir.appending(path: "immich.key")
        #expect((try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int) == 0o700)
        #expect((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600)
        #expect(HostSecrets(root: root).read("immich.key") == "abc")
    }
}
