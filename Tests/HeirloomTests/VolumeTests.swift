import Foundation
import Testing
@testable import Heirloom

struct VolumeTests {
    @Test func shareNameAndHostFromTheMountList() {
        let a = Volume.share("//someone@home-mini.local/%E6%90%AC%E5%AE%B6%E4%B8%AD%E8%BD%AC")
        #expect(a?.host == "home-mini.local")
        #expect(a?.share == "搬家中转")
        let b = Volume.share("//guest:x@100.64.0.9/Family/")
        #expect(b?.host == "100.64.0.9")
        #expect(b?.share == "Family")
        #expect(Volume.share("/dev/disk3s1") == nil)
        #expect(Volume.share("//host-only") == nil)
        #expect(Volume.bare("Home-Mini.local.") == "home-mini.local")
    }

    /// The list comes from the kernel, without asking any volume: it has the start-up disk
    /// and answers at once.
    @Test func listingTouchesNoVolume() {
        let start = Date()
        let all = Volume.all()
        #expect(Date().timeIntervalSince(start) < 0.5)
        #expect(all.contains { $0.point.path == "/" && $0.local })
    }

    @Test func aReadableFileAnswers() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "volume-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await Volume.answers(file, within: 2))
        #expect(await !Volume.answers(file.appending(path: "missing"), within: 2))
    }
}
