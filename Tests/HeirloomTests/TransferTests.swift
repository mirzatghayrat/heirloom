import Foundation
import Testing
@testable import Heirloom

struct TransferTests {
    @Test func freeNameKeepsBoth() {
        #expect(ConflictRule.freeName("a.jpg", taken: []) == "a.jpg")
        #expect(ConflictRule.freeName("a.jpg", taken: ["a.jpg"]) == "a (2).jpg")
        #expect(ConflictRule.freeName("a.jpg", taken: ["a.jpg", "a (2).jpg"]) == "a (3).jpg")
        #expect(ConflictRule.freeName("README", taken: ["README"]) == "README (2)")
    }

    @Test func freeNameFolders() {
        #expect(ConflictRule.freeName("DJI", taken: ["DJI"], isDir: true) == "DJI (2)")
        #expect(ConflictRule.freeName("v1.2", taken: ["v1.2"], isDir: true) == "v1.2 (2)")
    }

    @Test func verifyMismatchFails() {
        #expect(Verify.outcome(localHash: "abc", remoteHash: "abd") == .failed("拷过去的文件和原件不一致"))
        #expect(Verify.outcome(localHash: "ABC", remoteHash: "abc") == .verified)
    }

    @Test func verifyMissingRemoteFails() {
        #expect(!Verify.outcome(localHash: "abc", remoteHash: nil).isGood)
    }

    @Test func batchNotSafeWithOneFailure() {
        var b = BatchReport()
        b.files = [FileResult(local: URL(filePath: "/a"), remote: "x/a", outcome: .verified),
                   FileResult(local: URL(filePath: "/b"), remote: "x/b", outcome: .failed("x"))]
        #expect(!b.safeToDeleteOriginals)
        #expect(b.failures.count == 1)
        #expect(b.text.contains("失败：x"))
    }

    @Test func batchSafeWhenAllVerifiedOrAlreadyThere() {
        var b = BatchReport()
        b.files = [FileResult(local: URL(filePath: "/a"), remote: "x/a", outcome: .verified),
                   FileResult(local: URL(filePath: "/b"), remote: "x/b", outcome: .alreadyThere)]
        #expect(b.safeToDeleteOriginals)
    }

    @Test func emptyBatchNotSafe() {
        #expect(!BatchReport().safeToDeleteOriginals)
    }

    @Test func shareMapPicksLongestPrefix() {
        #expect(ShareMap.share(for: "Family/搬家中转/Drop-off/a.jpg")! == ("搬家中转", "Drop-off/a.jpg"))
        #expect(ShareMap.share(for: "Family/旧电脑归档/x")! == ("Family", "旧电脑归档/x"))
        #expect(ShareMap.share(for: "Photos")! == ("Photos", ""))
        #expect(ShareMap.share(for: "Elsewhere/x") == nil)
        #expect(ShareMap.candidates(for: "Family/搬家中转/a").map(\.share) == ["搬家中转", "Family"])
    }
}
