import Foundation
import Testing
@testable import HostCore

@Suite struct HostLayoutTests {
    let home = URL(filePath: "/Users/someone")
    let bundle = URL(filePath: "/Applications/Heirloom.app")

    @Test func runtimeIsVersioned() {
        let a = HostLayout(home: home, bundle: bundle, version: "0.5.0-5")
        let b = HostLayout(home: home, bundle: bundle, version: "0.5.1-6")
        #expect(a.runtime.path == "/Users/someone/Library/Application Support/Heirloom/Host/runtime/0.5.0-5")
        #expect(a.runtime != b.runtime)
        // What survives an update is shared between versions.
        #expect(a.dataDir == b.dataDir)
        #expect(a.configFile == b.configFile)
        #expect(a.dataDir.path == "/Users/someone/Library/Application Support/Heirloom/Host/data")
        #expect(a.logFile.path == "/Users/someone/Library/Logs/Heirloom/host.log")
        // The source of the copy is inside the app.
        #expect(a.bundled.path == "/Applications/Heirloom.app/Contents/Resources/Host")
    }

    @Test func environmentCarriesProxyAndConfig() {
        let l = HostLayout(home: home, bundle: bundle, version: "0.5.0-5")
        let env = l.environment(proxy: "http://127.0.0.1:7899")
        #expect(env["HEIRLOOM_CONFIG"] == l.configFile.path)
        #expect(env["HTTP_PROXY"] == "http://127.0.0.1:7899")
        #expect(env["HTTPS_PROXY"] == "http://127.0.0.1:7899")
        #expect(env["http_proxy"] == "http://127.0.0.1:7899")
        #expect(env["https_proxy"] == "http://127.0.0.1:7899")
        let noProxy = env["NO_PROXY"] ?? ""
        for host in ["localhost", "127.0.0.1", "100.64.0.0/10"] {
            #expect(noProxy.split(separator: ",").contains(Substring(host)), "NO_PROXY lacks \(host)")
        }
        #expect(env["PATH"]?.hasPrefix(l.runtime.appending(path: "bin").path + ":") == true)
        // No proxy: no proxy variables at all.
        let direct = l.environment(proxy: nil)
        #expect(direct["HTTP_PROXY"] == nil && direct["HTTPS_PROXY"] == nil)
        #expect(direct["HEIRLOOM_CONFIG"] == l.configFile.path)
    }

    @Test func copyOnlyWhenThisVersionIsMissing() {
        let l = HostLayout(home: home, bundle: bundle, version: "0.5.0-5")
        #expect(l.needsCopy(existing: []) == true)
        #expect(l.needsCopy(existing: ["0.4.0-4"]) == true)
        #expect(l.needsCopy(existing: ["0.4.0-4", "0.5.0-5"]) == false)
        // A copy that was cut short is never taken for a finished one.
        #expect(l.needsCopy(existing: ["0.5.0-5.part"]) == true)
    }

    @Test func oldRuntimesKeptUntilNewOneRuns() {
        let l = HostLayout(home: home, bundle: bundle, version: "0.5.10-12")
        let old = l.oldRuntimes(existing: ["0.5.9-11", "0.5.10-12", "0.6.0-13", "0.5.10-12.part", "notes"])
        // Older versions only (numbers compared as numbers), never the running one, never a newer
        // one (a newer app may be about to run it), never anything that is not a version.
        #expect(old == ["0.5.9-11"])
    }
}
