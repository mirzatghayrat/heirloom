import Foundation
import Testing
@testable import Heirloom

struct HostConfigTests {
    @Test func configUsesServiceKeys() throws {
        let config = HostConfig(port: 8091, volumes: ["photos": "/Volumes/Photos"], transferFolder: "Drop", convertDir: "/Volumes/Family/Films")
        let json = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        for key in ["\"port\"", "\"volumes\"", "\"transfer_folder\"", "\"convert_dir\""] {
            #expect(json.contains(key), "missing \(key)")
        }
        #expect(try JSONDecoder().decode(HostConfig.self, from: Data(json.utf8)) == config)
    }

    @Test func volumesGuessedByName() {
        let found = [HostDisk.Candidate(name: "Macintosh HD", path: "/", capacity: 500_000_000_000),
                     HostDisk.Candidate(name: "Photos", path: "/Volumes/Photos", capacity: 22_000_000_000_000),
                     HostDisk.Candidate(name: "family", path: "/Volumes/family", capacity: 22_000_000_000_000),
                     HostDisk.Candidate(name: "Arslan Data", path: "/Volumes/Arslan Data", capacity: 22_000_000_000_000),
                     HostDisk.Candidate(name: "USB stick", path: "/Volumes/USB stick", capacity: 32_000_000_000)]
        #expect(HostDisk.guess(found) == ["photos": "/Volumes/Photos", "family": "/Volumes/family", "arslan": "/Volumes/Arslan Data"])
        // Nothing named like a role: nothing guessed; the owner picks.
        #expect(HostDisk.guess([found[4]]) == [:])
    }

    @Test func bigLocalDiskMakesAHostCandidate() {
        #expect(HostDisk.looksLikeHost([HostDisk.Candidate(name: "Photos", path: "/Volumes/Photos", capacity: 22_000_000_000_000)]))
        #expect(!HostDisk.looksLikeHost([HostDisk.Candidate(name: "USB stick", path: "/Volumes/USB stick", capacity: 32_000_000_000)]))
    }
}

struct HostRestartTests {
    @Test func restartsOnlyAfterAnUpdateOnTheHost() {
        #expect(HostAgent.needsRestart(last: "1.0.0-10", current: "1.0.1-11", enabled: true))
        #expect(HostAgent.needsRestart(last: nil, current: "1.0.1-11", enabled: true))
        #expect(!HostAgent.needsRestart(last: "1.0.1-11", current: "1.0.1-11", enabled: true))
        // A MacBook (no host service) never touches launchd.
        #expect(!HostAgent.needsRestart(last: "1.0.0-10", current: "1.0.1-11", enabled: false))
    }
}

struct ConvertedCopiesReportTests {
    @Test func convertedCopiesRead() throws {
        let json = try JSON.parse(Data(#"{"converted": {"count": 3, "bytes": 12000000000}}"#.utf8))
        #expect(HomeReport(json).converted == HomeReport.Converted(count: 3, bytes: 12_000_000_000))
        // An older service says nothing: no row, not "0 GB".
        #expect(HomeReport(.null).converted == nil)
    }
}
