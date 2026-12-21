import Foundation

/// What a thing on the butler's map looks like.
enum ThingKind: String, CaseIterable, Sendable {
    case photo, video, film, episode, document, card, installer, folder

    /// The size of its drawing at scale 1.
    var size: CGSize {
        switch self {
        case .photo, .video, .episode: CGSize(width: 34, height: 26)
        case .film: CGSize(width: 18, height: 26)
        case .document: CGSize(width: 24, height: 31)
        case .card: CGSize(width: 44, height: 29)
        case .installer: CGSize(width: 28, height: 28)
        case .folder: CGSize(width: 48, height: 39)
        }
    }

    /// The kind of a file, from its name.
    static func of(file name: String) -> ThingKind {
        switch (name as NSString).pathExtension.lowercased() {
        case "": .folder
        case "jpg", "jpeg", "heic", "png", "gif", "webp", "tif", "tiff", "dng", "cr2", "cr3", "arw", "nef", "raf": .photo
        case "mov", "mp4", "m4v", "avi", "mkv", "mts", "m2ts", "rmvb", "rm", "wmv", "flv", "webm", "mpg", "mpeg", "3gp", "vob": .video
        case "zip", "rar", "7z", "tar", "gz", "dmg", "pkg", "iso", "exe", "apk": .installer
        default: .document
        }
    }
}

/// Everything the butler's page shows at one moment, worked out from what the Mac mini said
/// and where the user is. The map, the motion and the words are all drawn from this.
struct ButlerStage: Equatable {
    /// Where the user is on the page.
    enum Scene: Equatable {
        case rest
        case ask(String)
        /// Answered a moment ago; the thing is on its way.
        case told(Butler.Ask, Butler.Choice?)
        /// One place seen from close by, with the batch the butler is talking about.
        case place(String, done: String)
        case thinking(String)
        case heard
    }

    enum Shape: Equatable { case map, choices, close, ring, alone }

    /// Things drawn together: one batch, one question, one answer.
    struct Pile: Equatable {
        let id: String
        let kinds: [ThingKind]
        /// How many are drawn, which can be fewer than there are.
        var count: Int
        /// How many there really are.
        var of = 0
        var previews: [String] = []
        var dim = false
        /// Taken out again: these fly back to the butler.
        var gone = false
        var title = ""
        var detail = ""

        func kind(_ index: Int) -> ThingKind { kinds.isEmpty ? .document : kinds[index % kinds.count] }
    }

    struct Cell: Equatable, Identifiable {
        let id: String
        let title: String
        let detail: String
        let tone: Tone
        let piles: [Pile]
        /// An answer keeps its side when the others leave.
        var side = 0
        var sides = 1
        var spoken: String { detail.isEmpty ? title : title + Format.comma + detail }
    }

    /// Something the butler holds, or hands over to one of the cells.
    struct Held: Equatable {
        let pile: Pile
        var to: String?
        /// It takes the last spot of the batch it goes to. A folder swallows it instead.
        var stays = false
    }

    enum Action: Equatable {
        case nextAsk(Int), skip, undo(Butler.Done), older(String), accept(Butler.Notice), dismiss(Butler.Notice), settings, photos, back

        var title: String {
            switch self {
            case .nextAsk(let count): count == 0 ? String(localized: "看看是什么") : String(localized: "还有 \(count) 样想问你")
            case .skip: String(localized: "先放着")
            case .undo(let done): done.undone ? String(localized: "重新放好") : String(localized: "放回去")
            case .older: String(localized: "看别的")
            case .accept(let notice): notice.action == .habit ? String(localized: "以后都这样") : String(localized: "去看看")
            case .dismiss(let notice): notice.action == nil ? String(localized: "知道了") : String(localized: "不用")
            case .settings: String(localized: "去看看")
            case .photos: String(localized: "看照片")
            case .back: String(localized: "好")
            }
        }
    }

    struct Speech: Equatable {
        var title: String
        var detail = ""
        var actions: [Action] = []
        /// Changes whenever anything that is said does.
        var key: String { ([title, detail] + actions.map(\.title)).joined(separator: "\n") }
    }

    var shape: Shape
    var cells: [Cell] = []
    var held: [Held] = []
    var ring: [ButlerDesk.Found] = []
    var speech: Speech
    var thinking = false
    /// Looking for what the user asked about, and the answer to it.
    var seeking = false
    var heard = false
    var searching: Bool { seeking || heard }

    /// How many batches one look at a place shows.
    static let batches = 6
    /// How many found things fit around the butler with their names.
    static let around = 12
    /// How many things one cell draws at most. The number beside it is always the real one.
    static let drawn = 60
    /// How many of a batch are drawn beside others, when a place has too many to show.
    static let sample = 10
}

extension ButlerStage {
    init(_ butler: Butler, scene: Scene, reply: String? = nil, found: [ButlerDesk.Found] = [], now: Date = Date()) {
        switch scene {
        case .rest:
            self = .rest(butler, now: now)
        case .ask(let id):
            guard let ask = butler.asks.first(where: { $0.id == id }) else { self = .rest(butler, now: now); return }
            self.init(shape: .choices, cells: Self.choices(ask), held: [Held(pile: Self.pile(ask))],
                      speech: Speech(title: String(localized: "\(Self.short(ask.name))，放哪边？"), detail: ask.why, actions: [.skip]))
        case .told(let ask, let choice):
            let cells = Self.choices(ask, chosen: choice?.id).filter { $0.id == choice.map { "choice:" + $0.id } }
            self.init(shape: .choices, cells: cells,
                      held: [Held(pile: Self.pile(ask), to: cells.first?.id, stays: choice?.kinds.isEmpty == false)],
                      speech: Speech(title: choice.map { String(localized: "好，这就放进「\(Self.last($0.label))」") }
                                     ?? String(localized: "好，先放着")))
        case .place(let name, let id):
            let here = butler.places.first { $0.name == name }, all = here?.done ?? []
            if all.isEmpty, let here, let stock = here.stock {
                self.init(shape: .close, cells: [Cell(id: "place:" + name, title: Butler.shown(name), detail: Self.amount(here), tone: Self.tone(name), piles: Self.piles(here))],
                          speech: Speech(title: String(localized: "盘里有 \(Format.count(stock.count)) 样\(Butler.shown(name))"),
                                         detail: String(localized: "一共 \(Format.size(stock.bytes))。我最近没往里放过东西。"), actions: name == "照片" ? [.photos, .back] : [.back]))
                return
            }
            guard let index = all.firstIndex(where: { $0.id == id }) else { self = .rest(butler, now: now); return }
            let done = all[index], first = index / Self.batches * Self.batches
            let shown = Array(all[first..<min(first + Self.batches, all.count)])
            var actions: [Action] = done.canUndo ? [.undo(done)] : name == "照片" ? [.photos] : []
            if all.count > Self.batches {
                let next = first + Self.batches < all.count ? first + Self.batches : 0
                actions.append(.older(all[next].id))
            }
            let piles = shown.map { batch in
                // Side by side every batch shows about as much, however large it is.
                Self.pile(batch, in: name, share: Self.share(all), dim: batch.id != id && shown.count > 1,
                          most: all.count > 1 && Self.share(all) < 1 ? Self.sample : nil)
            }
            self.init(shape: .close, cells: [Cell(id: "place:" + name, title: Butler.shown(name),
                                                  detail: here?.stock == nil ? Self.amount(all) : String(localized: "最近放进来 \(Format.count(Self.kept(all))) 样"),
                                                  tone: Self.tone(name), piles: piles)],
                      speech: done.undone
                        ? Speech(title: String(localized: "已经放回 Drop-off"), detail: String(localized: "下次我会先问你。"), actions: actions + [.back])
                        : Speech(title: done.name, detail: done.why.isEmpty ? done.place : done.why, actions: actions + [.back]))
        case .thinking(let words):
            // Asked again: what was found stays until the next answer is there.
            if found.isEmpty { self = .rest(butler, now: now) } else { self.init(shape: .ring, ring: Array(found.prefix(Self.around)), speech: Speech(title: "")) }
            held = []
            speech = Speech(title: String(localized: "我找找…"), detail: "“" + words + "”")
            thinking = true
            seeking = true
        case .heard:
            let shown = Array(found.prefix(Self.around))
            var detail = ""
            if !shown.isEmpty {
                detail = found.count > shown.count
                    ? String(localized: "先把最像的 \(shown.count) 个放在这儿，点一个就打开。")
                    : String(localized: "点一个就打开。")
            }
            self.init(shape: shown.isEmpty ? .alone : .ring, ring: shown,
                      speech: Speech(title: reply ?? String(localized: "没听明白，换个说法试试。"), detail: detail, actions: [.back]))
            heard = true
        }
    }

    private static func rest(_ butler: Butler, now: Date) -> ButlerStage {
        let places = butler.places
        let cells = places.map { place in
            Cell(id: "place:" + place.name, title: Butler.shown(place.name), detail: amount(place), tone: tone(place.name), piles: piles(place))
        }
        var speech = Speech(title: headline(butler, now: now))
        if !butler.disk {
            speech.detail = String(localized: "Mac mini 读到它之前，我什么都不动。")
        } else if butler.arriving > 0 {
            speech.detail = String(localized: "还有 \(butler.arriving) 样正在拷进来，拷完再放。")
        }
        if !butler.disk {
            // Nothing else it could say is sure now.
        } else if !butler.asks.isEmpty {
            // The title already says how many, unless it tells what was put away.
            speech.actions = [.nextAsk(butler.done.contains { !$0.undone } || butler.working ? butler.asks.count : 0)]
            // What went wrong is not kept back until every question is answered.
            if speech.detail.isEmpty, let notice = butler.notices.first(where: { $0.action == nil }) {
                speech.detail = notice.text
                speech.actions.append(.dismiss(notice))
            }
        } else if butler.settings.ai, butler.settings.keyError != nil {
            speech.detail = String(localized: "API 钥匙现在用不了，我先按规则放。")
            speech.actions = [.settings]
        } else if butler.arriving == 0, let notice = butler.notices.first {
            speech.detail = notice.text
            speech.actions = (notice.action == nil ? [] : [.accept(notice)]) + [.dismiss(notice)]
        } else if butler.done.isEmpty, butler.arriving == 0, !butler.working {
            speech.detail = butler.stock.isEmpty ? String(localized: "往 Drop-off 里拷点东西，我来放。")
                : String(localized: "\(places.filter { $0.stock != nil }.map { Butler.shown($0.name) }.joined(separator: Format.listComma))一共 \(Format.count(butler.stock.reduce(0) { $0 + $1.count })) 样。往 Drop-off 里拷点东西，我来放。")
        }
        return ButlerStage(shape: cells.isEmpty ? .alone : .map, cells: cells,
                           held: butler.asks.prefix(3).map { Held(pile: pile($0)) }, speech: speech, thinking: butler.working)
    }

    /// "昨天来的 260 样，都放好了": the number is counted from the batches, never guessed.
    static func headline(_ butler: Butler, now: Date = Date()) -> String {
        if !butler.disk { return String(localized: "大硬盘现在读不到") }
        if butler.working { return String(localized: "正在放…") }
        let kept = butler.done.filter { !$0.undone }
        guard !kept.isEmpty else {
            return butler.asks.isEmpty ? String(localized: "现在没有要放的") : String(localized: "有 \(butler.asks.count) 样想问问你")
        }
        let count = kept.reduce(0) { $0 + $1.count }
        if !butler.asks.isEmpty, kept.contains(where: \.partial) { return String(localized: "放好了 \(Format.count(count)) 样，有些没挪成") }
        let days = Set(kept.map { $0.at.map { Calendar.current.startOfDay(for: $0) } })
        guard days.count == 1, let day = days.first ?? nil else { return String(localized: "最近来的 \(Format.count(count)) 样，都放好了") }
        if Calendar.current.isDate(day, inSameDayAs: now) { return String(localized: "今天来的 \(Format.count(count)) 样，都放好了") }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now), Calendar.current.isDate(day, inSameDayAs: yesterday) {
            return String(localized: "昨天来的 \(Format.count(count)) 样，都放好了")
        }
        return String(localized: "最近来的 \(Format.count(count)) 样，都放好了")
    }

    /// How many drawings stand for one thing, so that a batch looks the same wherever it is shown.
    private static func share(_ done: [Butler.Done]) -> Double {
        min(1, Double(drawn) / Double(max(1, done.reduce(0) { $0 + $1.count })))
    }

    private static func kept(_ done: [Butler.Done]) -> Int { done.filter { !$0.undone }.reduce(0) { $0 + $1.count } }

    /// All there is of a kind when that was counted, or else what the butler put there.
    private static func amount(_ place: Butler.Place) -> String {
        guard let stock = place.stock else { return amount(place.done) }
        return String(localized: "\(Format.count(max(stock.count, kept(place.done)))) 样")
    }

    /// What the butler put there lately, and behind it what was there already.
    private static func piles(_ place: Butler.Place) -> [Pile] {
        let shown = place.done.prefix(40), all = max(place.stock?.count ?? 0, place.done.reduce(0) { $0 + $1.count })
        var piles = shown.map { pile($0, in: place.name, share: min(1, Double(drawn) / Double(max(1, all)))) }
        guard let stock = place.stock else { return piles }
        let rest = stock.count - kept(place.done), room = drawn - piles.filter { !$0.gone }.reduce(0) { $0 + $1.count }
        if rest > 0 {
            piles.append(Pile(id: "stock:" + place.name, kinds: stock.kinds.isEmpty ? [fallback(place.name)] : stock.kinds,
                              count: max(1, min(rest, room)), of: rest, previews: stock.previews, title: Butler.shown(place.name)))
        }
        return piles
    }

    private static func fallback(_ place: String) -> ThingKind {
        switch place {
        case "照片": .photo
        case "影音": .episode
        case "文档": .document
        default: .installer
        }
    }

    private static func amount(_ done: [Butler.Done]) -> String {
        let count = kept(done)
        return count == 0 ? String(localized: "已经放回去") : String(localized: "\(Format.count(count)) 样")
    }

    private static func pile(_ done: Butler.Done, in place: String, share: Double, dim: Bool = false, most: Int? = nil) -> Pile {
        let drawn = most.map { max(1, min($0, done.count)) } ?? max(1, min(Self.drawn, Int((Double(done.count) * share).rounded())))
        return Pile(id: "done:" + done.id, kinds: done.kinds.isEmpty ? [fallback(place)] : done.kinds, count: drawn, of: done.count,
                    previews: done.previews, dim: dim, gone: done.undone, title: done.name,
                    detail: done.undone ? String(localized: "已经放回去") : last(done.place))
    }

    private static func pile(_ ask: Butler.Ask) -> Pile {
        Pile(id: "ask:" + ask.id, kinds: [ask.kind ?? (ask.count > 1 ? .folder : .document)], count: 1)
    }

    /// `chosen` is the answer that was given: what was asked about already counts there.
    private static func choices(_ ask: Butler.Ask, chosen: String? = nil) -> [Cell] {
        let tones = [tone("文档"), tone("照片"), tone("影音"), tone("归档")]
        // Answers that are places keep the colours those have on the map, if that tells them apart.
        let places = ask.choices.prefix(4).map { Butler.place($0.label) }
        let known = places.allSatisfy { Butler.order.contains($0) } && Set(places).count == places.count
        return ask.choices.prefix(4).enumerated().map { index, choice in
            let kinds = choice.kinds.isEmpty && known ? [fallback(places[index])] : choice.kinds
            let parent = choice.label.components(separatedBy: " / ").dropLast().map(Butler.shown).joined(separator: " / ")
            let more = choice.id == chosen ? 1 : 0
            return Cell(id: "choice:" + choice.id, title: last(choice.label),
                        detail: choice.note ?? choice.count.map { String(localized: "已有 \(Format.count($0 + more * ask.count)) 份") } ?? parent,
                        tone: known ? tone(places[index]) : tones[index],
                        piles: [Pile(id: "choice:\(ask.id):\(choice.id)", kinds: kinds.isEmpty ? [.folder] : kinds,
                                     count: kinds.isEmpty ? 1 : max(1, min(30, choice.count ?? 1)) + more,
                                     of: kinds.isEmpty ? 1 : max(1, choice.count ?? 1) + more)],
                        side: index, sides: min(4, ask.choices.count))
        }
    }

    static func tone(_ place: String) -> Tone {
        switch place {
        case "照片": Tone(role: .family(3), lightness: 0.02)
        case "影音": Tone(role: .family(5), lightness: -0.06)
        case "文档": Tone(role: .family(2), lightness: -0.08)
        default: Tone(role: .family(3), lightness: -0.04, chroma: 0.8)
        }
    }

    /// A long file name keeps its beginning and its end.
    static func short(_ name: String) -> String {
        name.count <= 30 ? name : name.prefix(17) + "…" + name.suffix(11)
    }

    static func last(_ path: String) -> String { Butler.shown(path.components(separatedBy: " / ").last ?? path) }
}

extension Butler {
    struct Place: Equatable {
        let name: String
        let done: [Done]
        var stock: Stock?
    }

    static let order = ["照片", "影音", "文档", "归档"]

    /// What a place is called on screen. The Mac mini names the places in Chinese; those
    /// names stay the keys, and only what is shown follows the app's language.
    static func shown(_ name: String) -> String {
        switch name {
        case "照片", "照片库": String(localized: "照片")
        case "影音": String(localized: "影音")
        case "文档": String(localized: "文档")
        case "归档": String(localized: "归档")
        case "别处": String(localized: "别处")
        default: name
        }
    }

    /// The place on the map that a path such as "影音 / 电影" lies in.
    static func place(_ path: String) -> String {
        let first = path.components(separatedBy: " / ").first ?? ""
        return first == "照片库" ? "照片" : first
    }

    /// The batches by the place they went to, newest first: photos, films and courses,
    /// documents, then the rest. At most four, so the map stays a map.
    var places: [Place] {
        let order = Self.order
        var groups = Dictionary(grouping: done.enumerated(), by: \.element.group).mapValues { rows in
            rows.sorted { ($0.element.at ?? .distantPast, -$0.offset) > ($1.element.at ?? .distantPast, -$1.offset) }.map(\.element)
        }
        func rank(_ name: String) -> Int { order.firstIndex(of: name) ?? order.count }
        var kinds = Dictionary(uniqueKeysWithValues: stock.map { ($0.name, $0) })
        var names = Set(groups.keys).union(kinds.keys).sorted { (rank($0), $0) < (rank($1), $1) }
        if names.count > 4 {
            let others = names[3...], counted = others.compactMap { kinds[$0] }
            let rest = others.flatMap { groups[$0] ?? [] }
            if !counted.isEmpty {
                kinds["别处"] = Stock(name: "别处", count: counted.reduce(0) { $0 + $1.count }, bytes: counted.reduce(0) { $0 + $1.bytes },
                                    kinds: counted.flatMap(\.kinds))
            }
            names = Array(names[..<3]) + ["别处"]
            groups["别处"] = rest
        }
        return names.map { Place(name: $0, done: groups[$0] ?? [], stock: kinds[$0]) }
    }
}
