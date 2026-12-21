import Foundation
import HostCore

// HeirloomHost: the login agent inside Heirloom.app (Contents/Helpers). launchd starts it and
// keeps it alive. It copies this version's host out of the app, waits until the host has been
// set up (a config file exists), runs the service, and steps aside when the app is updated so
// launchd starts the new version's helper.

let fm = FileManager.default
let helper = Bundle.main.executableURL!.resolvingSymlinksInPath()
let app = helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let home = fm.homeDirectoryForCurrentUser

func info(_ app: URL) -> [String: Any] {
    (NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) as? [String: Any]) ?? [:]
}
let layout = HostLayout(home: home, bundle: app, version: HostProxy.version(info: info(app)))

// The log: one file, started afresh past 10 MB so it never grows without end.
try? fm.createDirectory(at: layout.logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
if let size = try? fm.attributesOfItem(atPath: layout.logFile.path)[.size] as? Int, size > 10_000_000 {
    let old = layout.logFile.appendingPathExtension("1")
    try? fm.removeItem(at: old)
    try? fm.moveItem(at: layout.logFile, to: old)
}
if !fm.fileExists(atPath: layout.logFile.path) { fm.createFile(atPath: layout.logFile.path, contents: nil) }
let log = try! FileHandle(forWritingTo: layout.logFile)
log.seekToEndOfFile()
func say(_ s: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    log.write("\(stamp) [helper \(layout.version)] \(s)\n".data(using: .utf8)!)
}

// 1. This version's runtime, copied whole before it is used.
func names(_ dir: URL) -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []) }
do {
    try fm.createDirectory(at: layout.runtimes, withIntermediateDirectories: true)
    try fm.createDirectory(at: layout.dataDir, withIntermediateDirectories: true)
    if layout.needsCopy(existing: names(layout.runtimes)) {
        try? fm.removeItem(at: layout.partialRuntime)
        try fm.copyItem(at: layout.bundled, to: layout.partialRuntime)
        try fm.moveItem(at: layout.partialRuntime, to: layout.runtime)
        say("copied the host out of the app")
    }
} catch {
    say("could not copy the host out of the app: \(error.localizedDescription)")
    sleep(60); exit(1)
}

let python = layout.runtime.appending(path: "python/bin/python3")
let service = layout.runtime.appending(path: "service/heirloom_service.py")
guard fm.fileExists(atPath: service.path) else {
    say("this version carries no service yet")
    sleep(300); exit(0)
}

// 2. Nothing runs until the host has been set up from the app.
while !fm.fileExists(atPath: layout.configFile.path) {
    sleep(10)
    if HostProxy.version(info: info(app)) != layout.version { exit(0) }
}

// 3. The service.
let proxy = (CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]).flatMap(HostProxy.url(from:))
let child = Process()
child.executableURL = python
child.arguments = ["-I", "-u", service.path]
child.currentDirectoryURL = layout.dataDir
child.environment = layout.environment(proxy: proxy)
child.standardOutput = log
child.standardError = log
child.standardInput = FileHandle.nullDevice
do { try child.run() } catch {
    say("could not start the service: \(error.localizedDescription)")
    sleep(30); exit(1)
}
say("service started, pid \(child.processIdentifier)\(proxy == nil ? "" : ", through the system proxy")")

func stopChild() {
    guard child.isRunning else { return }
    child.terminate()
    for _ in 0..<100 where child.isRunning { usleep(100_000) }
    if child.isRunning { kill(child.processIdentifier, SIGKILL) }
}
// launchd stops the agent with SIGTERM (logout, unregister): the service stops with it.
signal(SIGTERM, SIG_IGN)
let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
term.setEventHandler { say("asked to stop"); stopChild(); exit(0) }
term.resume()

// 4. Watch: the service ending, the app being updated, old runtimes to clear once this one runs.
var tidied = false
let started = Date()
let watch = DispatchSource.makeTimerSource(queue: .main)
watch.schedule(deadline: .now() + 5, repeating: 5)
watch.setEventHandler {
    if !child.isRunning {
        say("service ended with \(child.terminationStatus)")
        exit(child.terminationStatus == 0 ? 0 : 1)
    }
    if HostProxy.version(info: info(app)) != layout.version {
        say("the app was updated; stepping aside")
        stopChild(); exit(0)
    }
    if !tidied, Date().timeIntervalSince(started) > 120 {
        tidied = true
        for name in layout.oldRuntimes(existing: names(layout.runtimes)) {
            try? fm.removeItem(at: layout.runtimes.appending(path: name))
            say("removed the runtime of \(name)")
        }
    }
}
watch.resume()
dispatchMain()
