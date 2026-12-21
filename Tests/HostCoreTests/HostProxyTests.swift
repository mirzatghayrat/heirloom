import Testing
@testable import HostCore

@Suite struct HostProxyTests {
    @Test func httpsProxyPreferred() {
        let s: [String: Any] = ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890,
                                "HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 7899]
        #expect(HostProxy.url(from: s) == "http://127.0.0.1:7899")
    }
    @Test func httpOnly() {
        let s: [String: Any] = ["HTTPEnable": 1, "HTTPProxy": "10.0.0.2", "HTTPPort": 3128]
        #expect(HostProxy.url(from: s) == "http://10.0.0.2:3128")
    }
    @Test func switchedOffMeansNone() {
        let s: [String: Any] = ["HTTPEnable": 0, "HTTPProxy": "127.0.0.1", "HTTPPort": 7899]
        #expect(HostProxy.url(from: s) == nil)
        #expect(HostProxy.url(from: [:]) == nil)
    }
    @Test func versionFromInfo() {
        #expect(HostProxy.version(info: ["CFBundleShortVersionString": "0.5.0", "CFBundleVersion": "5"]) == "0.5.0-5")
        #expect(HostProxy.version(info: [:]) == "0-0")
    }
}
