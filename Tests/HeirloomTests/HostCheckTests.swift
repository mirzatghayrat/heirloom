import Foundation
import Testing
@testable import Heirloom

/// A probe that answers what it is told.
struct FixedProbe: HostProbe {
    let answer: HostState
    func check() async -> HostState { answer }
}

struct HostCheckTests {
    /// Every part done except the ones given.
    func list(allDoneBut open: Set<HostPart>) async -> HostChecklist {
        var list = HostChecklist()
        for part in HostPart.allCases where !open.contains(part) {
            await list.record(FixedProbe(answer: .done).run(for: part))
        }
        return list
    }

    @Test func laterPartsWaitForEarlier() async {
        var list = await list(allDoneBut: [.docker, .immich])
        // Immich's own probe says fine, but without Docker the line still waits.
        await list.record(FixedProbe(answer: .done).run(for: .immich))
        #expect(list.state(.immich) == .waiting)
        await list.record(FixedProbe(answer: .done).run(for: .docker))
        #expect(list.state(.immich) == .done)
    }

    @Test func doneOnlyFromProbe() async {
        var list = HostChecklist()
        list.update(.disk, .done)
        #expect(list.state(.disk) != .done)
        list.update(.disk, .working("正在找硬盘"))
        #expect(list.state(.disk) == .working("正在找硬盘"))
        await list.record(FixedProbe(answer: .done).run(for: .disk))
        #expect(list.state(.disk) == .done)
    }

    @Test func revokedAccessGoesBack() async {
        var list = await list(allDoneBut: [])
        #expect(list.state(.readDisk) == .done)
        let denied = HostState.owner("让 Heirloom 读大硬盘", action: .openSettings(.fullDiskAccess))
        await list.record(FixedProbe(answer: denied).run(for: .readDisk))
        #expect(list.state(.readDisk) == denied)
        // What needs the disk read waits again.
        #expect(list.state(.converter) == .waiting)
        #expect(list.isReady == false)
    }

    @Test func recommendedNotBlocking() async {
        var list = await list(allDoneBut: [.autoLogin, .pairing])
        await list.record(FixedProbe(answer: .owner("开机后自动登录", action: .openSettings(.users))).run(for: .autoLogin))
        #expect(list.next() == .pairing)
        await list.record(FixedProbe(answer: .done).run(for: .pairing))
        #expect(list.isReady)
        // Left over, and still offered.
        #expect(list.next() == .autoLogin)
    }

    @Test func freshHostStartsAtTheDisk() {
        #expect(HostChecklist().next() == .disk)
    }
}

struct HostProbeParsingTests {
    @Test func energySettingsFromPmset() {
        let good = """
        System-wide power settings:
        Currently in use:
         standby              1
         autorestart          1
         sleep                0 (sleep prevented by powerd)
         disksleep            10
        """
        #expect(EnergyProbe.state(pmset: good) == .done)
        let sleeps = good.replacingOccurrences(of: "sleep                0", with: "sleep                1")
        if case .owner = EnergyProbe.state(pmset: sleeps) {} else { Issue.record("sleeping Mac not flagged") }
        let noRestart = good.replacingOccurrences(of: "autorestart          1", with: "autorestart          0")
        if case .owner = EnergyProbe.state(pmset: noRestart) {} else { Issue.record("no restart not flagged") }
    }

    @Test func sharesFromSharingList() {
        let text = """
        \t\t\tList of Share Points
        name:\t\tPhotos
        path:\t\t/Volumes/Photos
        \tsmb:\t{
        \t\tname:\tPhotos
        \t\tshared:\t1
        \t\tguest access:\t0
        \t\tread-only:\t0
        \t}

        name:\t\tOpen
        path:\t\t/Volumes/Family/Open
        \tsmb:\t{
        \t\tname:\tOpen
        \t\tshared:\t1
        \t\tguest access:\t1
        \t}
        """
        let shares = SharingProbe.shares(text)
        #expect(shares.map(\.path) == ["/Volumes/Photos", "/Volumes/Family/Open"])
        #expect(shares.map(\.guest) == [false, true])
        #expect(SharingProbe.state(shares: shares, wanted: ["/Volumes/Photos"]) == .done)
        if case .owner = SharingProbe.state(shares: shares, wanted: ["/Volumes/Photos", "/Volumes/Arslan"]) {} else {
            Issue.record("missing share not flagged")
        }
    }

    @Test func tailscaleStatus() {
        let running = #"{"BackendState":"Running","Self":{"DNSName":"home-mac.tail0000.ts.net.","Online":true}}"#
        #expect(TailscaleProbe.state(json: Data(running.utf8)) == .done)
        let login = #"{"BackendState":"NeedsLogin","Self":{"DNSName":""}}"#
        if case .owner = TailscaleProbe.state(json: Data(login.utf8)) {} else { Issue.record("login not asked") }
    }

    @Test func serviceReportDrivesItsLines() throws {
        let json = #"{"version":"1.0.0","disk":{"photos":"ok","family":"missing"},"disk_access":"denied","finder":"untried","converter":"ok","immich":"ok","paired":0}"#
        let report = try JSONDecoder().decode(HostReport.self, from: Data(json.utf8))
        #expect(report.state(for: .disk) != .done)            // one volume missing
        if case .owner(_, .openSettings(.fullDiskAccess)) = report.state(for: .readDisk) {} else { Issue.record("access not asked") }
        #expect(report.state(for: .converter) == .done)
        if case .owner = report.state(for: .pairing) {} else { Issue.record("pairing not shown") }
    }
}
