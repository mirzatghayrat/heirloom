import Foundation

// Heirloom: the home disk on the Mac mini, as a map of where the space went.
// Built on Strata (MIT, Glimmer-X). With --snapshot it renders one still picture
// and exits (see Snapshot.swift); otherwise it runs as the app.

let arguments = Array(CommandLine.arguments.dropFirst())

// Heirloom speaks Chinese unless another language was picked in its settings. This is set
// once, before anything reads the app's language; "跟随系统" in the settings undoes it.
if !UserDefaults.standard.bool(forKey: "languageDefaulted") {
    UserDefaults.standard.set(true, forKey: "languageDefaulted")
    if AppLanguage.saved == .system { AppLanguage.simplifiedChinese.save() }
}
if arguments.contains("--host-agent") {
    MainActor.assumeIsolated { HostAgent.command(arguments) }
} else if arguments.contains("--snapshot") {
    MainActor.assumeIsolated { Snapshot.run(arguments) }
} else {
    HeirloomApp.main()
}
