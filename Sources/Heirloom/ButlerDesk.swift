import SwiftUI

/// The butler on the Mac mini puts what is copied in where it belongs. This shows what it
/// did and passes on answers; every decision it may take alone can be undone.
@MainActor
final class ButlerDesk: ObservableObject {
    struct Found: Identifiable, Equatable {
        let name: String
        let path: String
        /// What the Mac mini says it is; without that the name tells.
        var kind: ThingKind?
        /// How many more that match lie in this folder.
        var inside = 0
        /// A name too long is cut in the middle, so the number stays.
        var label: String { inside > 0 ? String(localized: "\(name)（\(Format.count(inside)) 个）") : name }
        var id: String { path }
        var drawn: ThingKind { kind ?? ThingKind.of(file: name) }
    }

    /// What the Mac mini last said; nil while its service has no butler.
    @Published private(set) var butler: Butler?
    /// False until it is clear whether there is a butler to show.
    @Published private(set) var known = false
    @Published private(set) var scene = ButlerStage.Scene.rest
    @Published var settingsOpen = false
    /// Looking at one of the plain lists behind the butler's page instead.
    @Published var away = false
    @Published var words = ""
    @Published private(set) var reply: String?
    @Published private(set) var found: [Found] = []
    @Published private(set) var busy = false
    @Published var keyMessage: String?

    /// Kept between visits: only what is new flies out of the butler's hands.
    let motion = ButlerMotion()
    lazy var clock = ButlerClock(motion: motion)

    private weak var model: AppModel?
    private var watching: Task<Void, Never>?
    /// Questions put off on this visit; they are not asked again until the user wants them.
    private var later: Set<String> = []
    private var pause: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var waiting = 0
    /// Counts the changes made here. An answer that set out before one of them is out of date.
    private var changes = 0
    private var search = 0
    /// The newest photos in the photo library, asked for once each time the page opens.
    private var library: [RecentAsset] = []
    private var libraryAsked = false

    init(model: AppModel) { self.model = model }

    /// Shows what the butler has done, and leaves a question or a place that is no longer there.
    func show(_ new: Butler) {
        butler = new
        butler?.show(library: library)
        recount()
        known = true
        switch scene {
        case .ask(let id) where !new.asks.contains { $0.id == id }: next()
        case .place(let name, let id):
            guard let place = new.places.first(where: { $0.name == name }) else { go(.rest); return }
            guard let newest = place.done.first else { go(place.stock == nil ? .rest : .place(name, done: "")); return }
            if !place.done.contains(where: { $0.id == id }) { go(.place(name, done: newest.id)) }
        default: break
        }
    }

    /// Called too when the photos page has counted anew.
    func recount() {
        if let total = model?.photos.total, total > 0 { butler?.count(photos: total) }
    }

    var stage: ButlerStage? {
        butler.map { ButlerStage($0, scene: scene, reply: reply, found: found) }
    }

    func watch() {
        go(.rest)
        later = []
        libraryAsked = false
        guard let model, !model.isDemo else {
            if butler == nil { show(DemoDisk.butler) }
            return
        }
        follow()
        if model.photos.ready { model.photos.appear() }
    }

    /// Gets the butler's page ready before anybody opens it, so it is there at once.
    func prepare() {
        guard butler == nil, watching == nil, let model, !model.isDemo else { return }
        Task { _ = await read() }
    }

    /// Asks now, and again as often as what it heard calls for.
    private func follow() {
        watching?.cancel()
        watching = Task { [weak self] in
            while !Task.isCancelled {
                // A missed answer is not the end, only a service that has no butler is.
                guard let self else { return }
                let answered = await self.read()
                self.known = true
                guard answered || self.butler != nil else { return }
                try? await Task.sleep(for: .seconds(self.butler?.working == true ? 2 : 30))
            }
        }
    }

    func stopWatching() {
        watching?.cancel()
        watching = nil
        pause?.cancel()
        away = false
    }

    /// False when there is nothing to keep asking: an older service, or no answer.
    private func read() async -> Bool {
        let before = changes
        guard let client = model?.client,
              let version = try? await client.json("/api/v1/health")["version"].string,
              DropOffDesk.atLeast(version, "0.6.0"),
              let json = try? await client.json("/api/v1/butler", slow: true), !Task.isCancelled else { return false }
        // Something was answered or put back meanwhile; the answer after that one counts.
        if before == changes { show(Butler(json)) }
        await readLibrary(client)
        return true
    }

    private func readLibrary(_ client: HeirloomClient) async {
        guard !libraryAsked, butler?.stock.contains(where: { $0.name == "照片" && ($0.previews.isEmpty || !library.isEmpty) }) == true,
              let json = try? await client.json("/api/v1/photos/recent?size=\(ButlerStage.drawn)"), !Task.isCancelled else { return }
        libraryAsked = true
        library = json["items"].array.map(RecentAsset.init).filter { RecentAsset.smallPath($0.butlerPreview) != nil }
        butler?.show(library: library)
    }

    // MARK: Moving about

    private func go(_ new: ButlerStage.Scene) {
        pause?.cancel()
        if scene != new { scene = new }
    }

    func rest() { go(.rest) }

    /// The next question that was not put off, or back to the map.
    func next() {
        go(butler?.asks.first { !later.contains($0.id) }.map { .ask($0.id) } ?? .rest)
    }

    func open(_ place: String, done: String? = nil) {
        guard let here = butler?.places.first(where: { $0.name == place }), !here.done.isEmpty || here.stock != nil else { return }
        // Without a batch of the butler's own there is still what was there before.
        go(.place(place, done: done ?? here.done.first?.id ?? ""))
    }

    /// Esc: closes what is open on the page. False when there is nothing left to close.
    func escape() -> Bool {
        if away { away = false; return true }
        guard butler != nil else { return false }
        if !words.isEmpty { words = ""; return true }
        if clock.choice != nil { clock.choose(nil); return true }
        guard scene != .rest else { return false }
        go(.rest)
        return true
    }

    /// A press on a cell, by the pointer or the keyboard.
    func press(_ id: String) {
        clock.choose(nil)
        if let place = id.after("place:") {
            if case .place = scene { return }
            open(place)
        } else if let choice = id.after("choice:"), case .ask(let ask) = scene,
                  let question = butler?.asks.first(where: { $0.id == ask }) {
            answer(question, question.choices.first { $0.id == choice })
        } else if let batch = id.after("done:"), case .place(let place, _) = scene {
            go(.place(place, done: batch))
        } else if let path = id.after("found:"), let file = found.first(where: { $0.path == path }) {
            open(file)
        }
    }

    /// A press on the butler itself: on with it, or back.
    func pressButler() {
        if case .rest = scene { if butler?.asks.isEmpty == false { act(.nextAsk(0)) } } else { pressAside() }
    }

    /// A press on nothing goes back one step, like closing a menu.
    func pressAside() {
        // Whoever was in the middle of typing only stops doing so.
        if !words.isEmpty, let window = NSApp.keyWindow, window.firstResponder is NSTextView {
            window.makeFirstResponder(nil)
            return
        }
        if clock.choice != nil { clock.choose(nil); return }
        switch scene {
        case .rest: model?.closeDropOffPage()
        case .told: next()
        default: go(.rest)
        }
    }

    func act(_ action: ButlerStage.Action) {
        switch action {
        case .nextAsk:
            later = []
            next()
        case .skip:
            if case .ask(let id) = scene, let ask = butler?.asks.first(where: { $0.id == id }) { answer(ask, nil) }
        case .undo(let done): undoOrRedo(done)
        case .older(let id): if case .place(let place, _) = scene { go(.place(place, done: id)) }
        case .accept(let notice): accept(notice)
        case .dismiss(let notice): dismiss(notice)
        case .settings: settingsOpen = true
        case .photos: model?.openPhotos()
        case .back: go(.rest)
        }
    }

    /// What the arrow keys go through, in reading order.
    var reachable: [String] {
        switch scene {
        case .told, .thinking: []
        case .place(let name, _): butler?.places.first { $0.name == name }?.done.map { "done:" + $0.id } ?? []
        case .heard: found.prefix(ButlerStage.around).map { "found:" + $0.path }
        default: stage?.cells.map(\.id) ?? []
        }
    }

    /// Arrows and Return, while nothing is being typed. False leaves the key to others.
    func key(_ code: UInt16) -> Bool {
        guard words.isEmpty, !away, !settingsOpen else { return false }
        let ids = reachable
        guard !ids.isEmpty else { return false }
        switch code {
        case 123, 126, 124, 125:
            let step = code == 123 || code == 126 ? -1 : 1
            if case .place(let name, let id) = scene {
                guard let at = ids.firstIndex(of: "done:" + id), ids.indices.contains(at + step) else { return ids.count > 1 }
                go(.place(name, done: String(ids[at + step].dropFirst(5))))
                return true
            }
            let at = clock.choice.flatMap(ids.firstIndex)
            // With two answers, one on either side, an arrow picks the side it points to.
            if case .ask = scene, ids.count == 2 {
                clock.choose(ids[step > 0 ? 1 : 0])
                return true
            }
            clock.choose(ids[at.map { ($0 + step + ids.count) % ids.count } ?? (step > 0 ? 0 : ids.count - 1)])
            return true
        case 36, 76:
            guard let choice = clock.choice, ids.contains(choice) else { return false }
            press(choice)
            return true
        default: return false
        }
    }

    // MARK: Asking the Mac mini

    /// One after the other, in the order they were made. The page shows the result at once; if
    /// the Mac mini refuses, the next answer from it puts the page right again.
    private func send(_ path: String, _ body: [String: Any], failed: @escaping () -> Void = {}, then: @escaping (JSON) -> Void = { _ in }) {
        changes += 1
        guard let model, !model.isDemo, let client = model.client else { return }
        let before = sending
        waiting += 1
        busy = true
        sending = Task {
            await before?.value
            do {
                then(try await client.post("/api/v1/butler/" + path, body))
            } catch {
                model.flash(Self.refusal(error))
                failed()
            }
            waiting -= 1
            guard waiting == 0 else { return }
            busy = false
            // The long wait that was running began before there was anything to follow.
            if watching != nil { follow() } else { _ = await read() }
        }
    }

    /// Why the Mac mini did not do it, in words.
    static func refusal(_ error: Error) -> String {
        guard let error = error as? HeirloomError else { return String(localized: "没有成功，什么都没动") }
        guard case .server(_, let code) = error else { return error.title }
        return switch code {
        // The service can look but not move anything yet.
        case "not_ready": String(localized: "管家现在只能看，还不能动东西。什么都没动")
        case "name_taken": String(localized: "那边已经有同名的，我没动它。这样还在 Drop-off 里")
        case "same_there": String(localized: "那边已经有一份一样的，什么都没动")
        case "changed": String(localized: "挪过去以后被改过，放不回去了。什么都没动")
        case "gone": String(localized: "这些文件刚刚变了，什么都没动。等它们不变了我再问你")
        case "finder_not_allowed": String(localized: "Mac mini 上的访达还没允许我挪东西，什么都没动")
        default: error.title
        }
    }

    func answer(_ ask: Butler.Ask, _ choice: Butler.Choice?) {
        go(.told(ask, choice))
        if choice == nil {
            later.insert(ask.id)
        } else {
            butler?.asks.removeAll { $0.id == ask.id }
        }
        send("answer", ["id": ask.id, "choice": choice?.id as Any? ?? NSNull()]) { [weak self] in
            guard let self, choice != nil else { return }
            // Back into the butler's hands, and the question with it.
            if self.butler?.asks.contains(where: { $0.id == ask.id }) == false { self.butler?.asks.insert(ask, at: 0) }
            if case .told(ask, _) = self.scene { self.go(.ask(ask.id)) }
        }
        pause = Task {
            // Long enough to see it land and to read the line.
            try? await Task.sleep(for: .milliseconds(choice == nil ? 450 : 1700))
            if !Task.isCancelled { next() }
        }
    }

    func undoOrRedo(_ done: Butler.Done) {
        if let index = butler?.done.firstIndex(where: { $0.id == done.id }) { butler?.done[index].undone = !done.undone }
        send(done.undone ? "redo" : "undo", ["id": done.id])
    }

    func forget(_ habit: Butler.Habit) {
        butler?.habits.removeAll { $0.id == habit.id }
        send("habits/delete", ["id": habit.id])
    }

    /// "去看看" opens the list it is about and leaves the notice; only a habit is settled by a yes.
    func accept(_ notice: Butler.Notice) {
        switch notice.action {
        case .duplicates: model?.tidy.tab = .duplicates; away = true
        case .photos: model?.tidy.tab = .photos; away = true
        case .habit, nil: settle(notice, true)
        }
    }

    func dismiss(_ notice: Butler.Notice) { settle(notice, false) }

    private func settle(_ notice: Butler.Notice, _ accept: Bool) {
        butler?.notices.removeAll { $0.id == notice.id }
        send("notice", ["id": notice.id, "accept": accept])
    }

    /// How long looking for something is shown at least, in seconds.
    private static let look = 1.3

    func say() {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        words = ""
        search += 1
        let mine = search, began = Date()
        if scene != .heard { found = [] }
        go(.thinking(text))
        // Whoever left this question behind does not want its answer on top of something else.
        func stillWanted() -> Bool { mine == search && scene == .thinking(text) }
        guard model?.isDemo == false else {
            pause = Task {
                try? await Task.sleep(for: .seconds(Self.look))
                if !Task.isCancelled, stillWanted() { hear(DemoDisk.heard(text)) }
            }
            return
        }
        send("say", ["text": text], failed: { [weak self] in
            guard let self, stillWanted() else { return }
            if self.words.isEmpty { self.words = text }
            self.go(.rest)
        }) { [weak self] json in
            // An answer that comes at once would cut the movement off in the middle.
            self?.pause = Task {
                try? await Task.sleep(for: .seconds(max(0, Self.look - Date().timeIntervalSince(began))))
                if !Task.isCancelled, stillWanted() { self?.hear(json) }
            }
        }
    }

    /// For still pictures: looking, without an answer on its way.
    func look(for text: String) { go(.thinking(text)) }

    func hear(_ json: JSON) {
        // "撤销刚才那批" shows that batch, where the button to put it back is; nothing is undone by a sentence.
        if json["intent"].string == "undo", let id = json["undo_id"].string,
           let place = butler?.places.first(where: { $0.done.contains { $0.id == id && $0.canUndo } }) {
            go(.place(place.name, done: id))
            return
        }
        reply = json["reply"].string.flatMap { $0.isEmpty ? nil : $0 }
        var paths = Set<String>()
        found = json["files"].array.compactMap { row in
            guard let name = row["name"].string, let path = row["path"].string, !path.isEmpty, paths.insert(path).inserted else { return nil }
            return Found(name: name, path: path, kind: row["kind"].string.flatMap(ThingKind.init(rawValue:)),
                         inside: max(0, row["inside"].int ?? 0))
        }
        go(.heard)
    }

    /// What was found opens right here; the answer waits underneath.
    private func open(_ file: Found) {
        if file.drawn == .folder { model?.folders.open(file.path); return }
        model?.folders.look(at: file.path, among: found.prefix(ButlerStage.around).filter { $0.drawn != .folder }.map(\.path))
    }

    /// A small photo of something the butler put away.
    func preview(_ path: String) async -> NSImage? {
        guard let small = RecentAsset.smallPath(path) else { return await model?.tidy.thumbnail(path) }
        guard let model, !model.isDemo, let data = try? await model.client?.data(small) else { return nil }
        return NSImage(data: data)
    }

    // MARK: Settings

    /// A switch moves at once and does not wait for the Mac mini.
    func set(_ key: String, to value: Any) {
        switch key {
        case "auto": butler?.settings.auto = value as? Bool ?? false
        case "ai": butler?.settings.ai = value as? Bool ?? false
        case "send_text": butler?.settings.sendText = value as? Bool ?? false
        case "arslan": butler?.settings.arslan = value as? Bool ?? false
        case "limit": butler?.settings.limit = value as? Double
        case "provider": butler?.settings.provider = (value as? String).flatMap(ButlerSettings.Provider.init(rawValue:)) ?? .typesafe
        default: break
        }
        send("settings", [key: value])
    }

    func saveKey(_ key: String, for provider: ButlerSettings.Provider, done: @escaping () -> Void) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        secret { client in
            let json = try await client.saveButlerKey(key, provider: provider.rawValue)
            guard json["ok"].bool == true else { return ButlerSettings.trouble(json["error"].string) }
            done()
            return self.butler?.settings.ai == true ? String(localized: "存好了，也试过了，能用。")
                : String(localized: "存好了，也试过了，能用。打开下面的开关就开始用。")
        }
    }

    /// Copies what Arslan needs to reach the butler.
    func copyArslanLink() {
        secret { client in
            do {
                let json = try await client.secret("/api/v1/butler/arslan", nil)
                guard let url = json["url"].string, let token = json["token"].string else { return nil }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(url)\nAuthorization: Bearer \(token)", forType: .string)
                return String(localized: "复制好了。在 Arslan 里添加 MCP 服务器，把地址和下面那行粘进去。")
            } catch HeirloomError.server(403, _), HeirloomError.offline {
                return String(localized: "这个连接只走加密的线路。先连上 Tailscale，再来一次。")
            }
        }
    }

    /// Does something with a secret and shows how it went.
    private func secret(_ work: @escaping (HeirloomClient) async throws -> String?) {
        guard let model, !model.isDemo, let client = model.client, !busy else { return }
        busy = true
        keyMessage = nil
        Task {
            defer { busy = false }
            do {
                keyMessage = try await work(client)
            } catch HeirloomError.offline {
                keyMessage = String(localized: "没存进去：现在连不上 Mac mini。等主界面能看到它了再试一次。")
            } catch HeirloomError.server(404, _), HeirloomError.server(405, _), HeirloomError.server(409, "not_ready") {
                keyMessage = String(localized: "没存进去：Mac mini 上的服务要先更新。")
            } catch HeirloomError.server(_, let code) where ButlerSettings.keyTroubles.contains(code) {
                keyMessage = ButlerSettings.trouble(code)
            } catch SealedKey.Failure.notTheMacMini {
                keyMessage = String(localized: "没存进去：对面没能证明自己是你的 Mac mini，key 没有发出去。")
            } catch SealedKey.Failure.tooLong {
                keyMessage = String(localized: "没存进去：粘贴的内容太长，不像是一把 key。")
            } catch {
                keyMessage = String(localized: "没存进去：\((error as? HeirloomError)?.title ?? error.localizedDescription)")
            }
            _ = await read()
        }
    }
}

extension String {
    /// The rest of the string behind `prefix`, or nil when it starts differently.
    func after(_ prefix: String) -> String? { hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil }
}
