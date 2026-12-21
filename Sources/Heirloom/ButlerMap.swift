import CoreGraphics
import MapLayout

/// Where everything on the butler's page rests: the butler, the places around it and every
/// single thing in them. Worked out once per change; the motion then carries things there.
struct ButlerMap: Equatable {
    /// A cell's source: a round pebble of its own, or a share of the map between neighbours.
    struct Site: Equatable {
        var center: CGPoint
        /// The radius of a pebble, or the pull of a share.
        var size: CGFloat
        var round: Bool
    }

    struct Spot: Equatable {
        var point: CGPoint
        var scale: CGFloat
    }

    var size: CGSize
    var butler = Site(center: .zero, size: 0, round: true)
    var sites: [String: Site] = [:]
    var outlines: [String: Polygon] = [:]
    /// The middle of each cell's name.
    var labels: [String: CGPoint] = [:]
    /// Where the things of a pile go; a pile can have fewer places than things.
    var spots: [String: [Spot]] = [:]
    /// The batches of a place seen from close by: where each can be pressed, and its name.
    var batches: [String: CGRect] = [:]
    var captions: [String: CGPoint] = [:]
    var ring: [CGPoint] = []
    /// The last tile of a grid that cannot show everything: how many more there are. By cell,
    /// or by batch for a place seen from close by.
    var more: [String: More] = [:]

    struct More: Equatable {
        var spot: Spot
        var slot: CGSize
        var count: Int
    }

    /// Pebbles are a little wider than tall.
    static let wide: CGFloat = 1.1
    /// Space between two cells.
    static let gap: CGFloat = 10

    init(_ stage: ButlerStage, size: CGSize) {
        self.size = size
        guard size.width > 1, size.height > 1 else { return }
        let tall = size.width < size.height * 1.15
        let unit = min(size.height, size.width * (tall ? 1.3 : 0.56))
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
        func pebble(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Site { Site(center: at(x, y), size: r * unit, round: true) }
        func share(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Site { Site(center: at(x, y), size: r * unit, round: false) }

        switch stage.shape {
        case .alone:
            butler = pebble(0.5, 0.5, 0.3)
        case .ring:
            let r = min(0.26 * unit, size.height / 2 - 150)
            butler = Site(center: at(0.5, 0.5), size: max(90, r), round: true)
            ring = Self.ring(stage.ring.count, around: butler, in: size)
        case .map:
            // Sites in the order of the places: the first has the most room.
            let presets: [(Site, [Site])] = tall ? [
                (pebble(0.5, 0.24, 0.24), [share(0.5, 0.78, 0.4)]),
                (pebble(0.5, 0.28, 0.25), [share(0.25, 0.8, 0.3), share(0.75, 0.8, 0.3)]),
                (pebble(0.5, 0.28, 0.25), [share(0.2, 0.74, 0.3), share(0.82, 0.88, 0.16), share(0.9, 0.6, 0.12)]),
                (pebble(0.5, 0.46, 0.2), [share(0.2, 0.82, 0.3), share(0.82, 0.84, 0.26), share(0.82, 0.1, 0.22), share(0.18, 0.08, 0.2)]),
            ] : [
                (pebble(0.8, 0.5, 0.295), [share(0.3, 0.5, 0.5)]),
                (pebble(0.5, 0.5, 0.3), [share(0.13, 0.5, 0.36), share(0.87, 0.5, 0.36)]),
                (pebble(0.5, 0.49, 0.3), [share(0.15, 0.5, 0.4), share(0.86, 0.76, 0.31), share(0.86, 0.2, 0.28)]),
                (pebble(0.5, 0.405, 0.295), [share(0.15, 0.5, 0.4), share(0.86, 0.74, 0.31), share(0.84, 0.14, 0.24), share(0.52, 1, 0.13)]),
            ]
            let preset = presets[max(0, min(stage.cells.count, 4) - 1)]
            butler = preset.0
            for (cell, site) in zip(stage.cells, preset.1) { sites[cell.id] = site }
        case .close:
            butler = tall ? pebble(0.5, 0.2, 0.17) : pebble(0.82, 0.5, 0.295)
            if let cell = stage.cells.first { sites[cell.id] = tall ? share(0.5, 0.75, 0.4) : share(0.3, 0.5, 0.55) }
        case .choices:
            let sides = max(2, stage.cells.map(\.sides).max() ?? 2)
            if sides == 2, !tall {
                butler = pebble(0.5, 0.5, 0.295)
                for cell in stage.cells { sites[cell.id] = pebble(cell.side == 0 ? 0.163 : 0.837, 0.5, 0.245) }
            } else {
                butler = pebble(0.5, tall ? 0.27 : 0.29, tall ? 0.24 : 0.25)
                let step = min(size.width / CGFloat(sides), 0.46 * unit)
                let r = min(0.185 * unit, step / 2 / Self.wide / 1.08 - 2)
                for cell in stage.cells {
                    let x = size.width / 2 + (CGFloat(cell.side) - CGFloat(sides - 1) / 2) * step
                    sites[cell.id] = Site(center: CGPoint(x: x, y: size.height * 0.77), size: r, round: true)
                }
            }
        }
        outlines = Self.outlines(sites, butler: butler, in: size)
        for cell in stage.cells {
            guard let outline = outlines[cell.id] else { continue }
            let middle = Geometry.centroid(outline)
            labels[cell.id] = middle
            if stage.shape == .close, cell.piles.count > 1 { place(cell, in: outline) } else { fill(cell, in: outline, around: middle, close: stage.shape == .close) }
        }
    }

    // MARK: Cells

    /// The cells as outlines before their corners are rounded. Two shares meet where both
    /// pull equally hard; a share stops short of a pebble.
    static func outlines(_ sites: [String: Site], butler: Site, in size: CGSize) -> [String: Polygon] {
        let frame = [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)]
        var result: [String: Polygon] = [:]
        for (id, site) in sites {
            if site.round { result[id] = pebble(site); continue }
            var cell = frame
            for other in [("", butler)] + sites.map({ ($0.key, $0.value) }) where other.0 != id {
                let q = other.1
                guard q.size > 2 else { continue }
                let dx = q.center.x - site.center.x, dy = q.center.y - site.center.y
                let d = max(1, hypot(dx, dy)), nx = dx / d, ny = dy / d
                let reach = q.round
                    ? d - q.size * hypot(nx * wide, ny) * 1.06 - gap
                    : (d * d + site.size * site.size - q.size * q.size) / (2 * d) - gap / 2
                cell = Geometry.clip(cell, nx: nx, ny: ny, c: nx * site.center.x + ny * site.center.y + reach)
                if cell.count < 3 { break }
            }
            // Very short edges would show as a nick in the rounded corner.
            let smooth = cell.indices.filter { i in
                let a = cell[i], b = cell[(i + 1) % cell.count]
                return hypot(a.x - b.x, a.y - b.y) > 3
            }.map { cell[$0] }
            if smooth.count >= 3 { result[id] = smooth }
        }
        return result
    }

    /// A pebble: not quite an ellipse. `turn` moves its unevenness around, `stretch` pulls it
    /// along a direction without changing its area.
    static func pebble(_ site: Site, turn: Double = 0, stretch: CGVector = .zero) -> Polygon {
        (0..<14).map { i in
            let t = Double(i) / 14 * 2 * .pi + 0.2
            let r = site.size * (1.05 + sin(t * 2 + turn) * 0.03 + sin(t * 3 - turn * 0.6) * 0.022)
            var x = cos(t) * r * wide, y = sin(t) * r
            let pull = min(0.12, hypot(stretch.dx, stretch.dy))
            if pull > 0.001 {
                let nx = stretch.dx / hypot(stretch.dx, stretch.dy), ny = stretch.dy / hypot(stretch.dx, stretch.dy)
                let along = x * nx + y * ny, across = -x * ny + y * nx
                let a = along * (1 + pull), b = across / (1 + pull)
                x = a * nx - b * ny; y = a * ny + b * nx
            }
            return CGPoint(x: site.center.x + x, y: site.center.y + y)
        }
    }

    // MARK: What is under the pointer

    enum Hit: Equatable {
        /// A place, an answer, a batch or a found file.
        case thing(String)
        case butler
        /// Between two shapes, too close to them to mean anything.
        case edge
        case nothing
    }

    /// Asks the shapes themselves, as they are drawn. The views over them have square frames.
    func hit(_ point: CGPoint, in stage: ButlerStage) -> Hit {
        for (file, place) in zip(stage.ring, ring) where Self.area(of: place).contains(point) { return .thing("found:" + file.path) }
        let pebble = ButlerMotion.path(Self.pebble(butler), corner: 400)
        if pebble.contains(point) { return .butler }
        if stage.shape == .close {
            return batches.first { $0.value.contains(point) }.map { .thing($0.key) } ?? .nothing
        }
        let shapes = stage.cells.compactMap { cell in
            outlines[cell.id].map { (cell.id, ButlerMotion.path($0, corner: sites[cell.id]?.round == true ? 400 : 34)) }
        }
        if let cell = shapes.first(where: { $0.1.contains(point) }) { return .thing(cell.0) }
        let near = (0..<8).map { CGPoint(x: point.x + cos(Double($0) * .pi / 4) * 9, y: point.y + sin(Double($0) * .pi / 4) * 9) }
        return near.contains { p in pebble.contains(p) || shapes.contains { $0.1.contains(p) } } ? .edge : .nothing
    }

    /// A found file with its name.
    static func area(of place: CGPoint) -> CGRect { CGRect(x: place.x - 66, y: place.y - 26, width: 132, height: 88) }

    /// Which way a cell leaves the butler, one point long.
    func way(_ id: String) -> CGVector {
        guard let cell = outlines[id].map(Geometry.centroid) else { return .zero }
        let dx = cell.x - butler.center.x, dy = cell.y - butler.center.y, d = max(1, hypot(dx, dy))
        return CGVector(dx: dx / d, dy: dy / d)
    }

    // MARK: What is in them

    /// Lays the things of a cell out as one grid under its name, like an album page.
    private mutating func fill(_ cell: ButlerStage.Cell, in outline: Polygon, around middle: CGPoint, close: Bool) {
        let piles = cell.piles.filter { !$0.gone }
        let total = piles.reduce(0) { $0 + max($1.of, $1.count) }
        guard total > 0 else { return }
        let slot = Self.slot(piles)
        var shown = piles.reduce(0) { $0 + $1.count }
        while shown > 0 {
            let rest = total - shown
            let tail = Self.tail(rest, slot: slot)
            if let grid = Self.grid(shown + tail, tail: tail, slot: slot, close: close, fits: { half, top, bottom in
                [CGPoint(x: -half, y: -top), CGPoint(x: half, y: -top), CGPoint(x: half, y: bottom), CGPoint(x: -half, y: bottom)]
                    .allSatisfy { Geometry.contains(outline, CGPoint(x: middle.x + $0.x, y: middle.y + $0.y)) }
            }) {
                labels[cell.id] = CGPoint(x: middle.x, y: middle.y - grid.height / 2 - 6)
                let top = CGPoint(x: middle.x, y: middle.y - grid.height / 2 + 28)
                var index = 0
                for (pile, count) in zip(piles, Self.portion(piles.map(\.count), shown)) {
                    spots[pile.id] = (index..<index + count).map { grid.spot($0, top: top) }
                    index += count
                }
                if rest > 0 { more[cell.id] = grid.more(rest, tail: tail, top: top) }
                return
            }
            // Too many to be recognisable here: draw fewer, and say how many more there are.
            shown = shown * 4 / 5
        }
    }

    /// `counts` made smaller to add up to `total`, each keeping its share.
    static func portion(_ counts: [Int], _ total: Int) -> [Int] {
        let sum = counts.reduce(0, +)
        guard total < sum else { return counts }
        var result = counts.map { $0 * total / sum }
        // What rounding left over goes to the batches that lost most by it.
        let order = counts.indices.sorted { (counts[$0] * total % sum, $1) > (counts[$1] * total % sum, $0) }
        for i in order.prefix(total - result.reduce(0, +)) { result[i] += 1 }
        return result
    }

    /// Several batches of one place: each has its own corner, its own name and its own grid.
    private mutating func place(_ cell: ButlerStage.Cell, in outline: Polygon) {
        let box = Geometry.bounds(outline).insetBy(dx: 34, dy: 30)
        guard box.width > 120, box.height > 120 else { return }
        labels[cell.id] = CGPoint(x: box.midX, y: box.minY + 22)
        let n = cell.piles.count, columns = n <= 3 ? n : n == 4 ? 2 : 3, rows = (n + columns - 1) / columns
        let top = box.minY + 56, width = box.width / CGFloat(columns), height = (box.maxY - top) / CGFloat(rows)
        var grids: [Grid?] = [], shows: [Int] = []
        for (index, pile) in cell.piles.enumerated() {
            let area = CGRect(x: box.minX + CGFloat(index % columns) * width, y: top + CGFloat(index / columns) * height,
                              width: width, height: height).insetBy(dx: 6, dy: 6)
            batches[pile.id] = area
            let slot = Self.slot([pile])
            let total = max(pile.of, pile.count)
            var shown = pile.gone ? 0 : pile.count, grid: Grid?
            while shown > 0, grid == nil {
                let tail = Self.tail(total - shown, slot: slot)
                // Many batches side by side look calmer when their things are about one size.
                grid = Self.grid(shown + tail, tail: tail, slot: slot, close: true, most: n > 3 ? 1.4 : nil) { half, top, bottom in
                    half - 16 <= area.width / 2 - 14 && top + bottom <= area.height - 10
                }
                if grid == nil { shown = shown * 4 / 5 }
            }
            grids.append(grid)
            shows.append(shown)
        }
        for (index, pile) in cell.piles.enumerated() {
            guard let area = batches[pile.id] else { continue }
            // Names in one row stand on one line; the tallest batch decides where.
            let row = index / columns * columns
            let tallest = grids[row..<min(row + columns, n)].compactMap { $0?.height }.max() ?? 0
            let head = area.midY - tallest / 2
            captions[pile.id] = CGPoint(x: area.midX, y: head - 4)
            if let grid = grids[index] {
                let top = CGPoint(x: area.midX, y: head + 28), rest = max(pile.of, pile.count) - shows[index]
                spots[pile.id] = (0..<shows[index]).map { grid.spot($0, top: top) }
                if rest > 0 { more[pile.id] = grid.more(rest, tail: Self.tail(rest, slot: Self.slot([pile])), top: top) }
            }
        }
    }

    struct Grid: Equatable {
        var columns: Int, count: Int, slot: CGSize, gap: CGFloat, scale: CGFloat
        var rows: Int { (count + columns - 1) / columns }
        var width: CGFloat { (CGFloat(columns) * (slot.width + gap) - gap) * scale }
        var height: CGFloat { (CGFloat(rows) * (slot.height + gap) - gap) * scale }

        /// The tile that says how many more there are, over the last `tail` places.
        func more(_ count: Int, tail: Int, top: CGPoint) -> More {
            let a = spot(self.count - tail, top: top), b = spot(self.count - 1, top: top)
            return More(spot: Spot(point: CGPoint(x: (a.point.x + b.point.x) / 2, y: a.point.y), scale: scale),
                        slot: CGSize(width: slot.width + CGFloat(tail - 1) * (slot.width + gap), height: slot.height), count: count)
        }

        /// - Parameter top: the middle of the grid's upper edge.
        func spot(_ index: Int, top: CGPoint) -> Spot {
            Spot(point: CGPoint(x: top.x - width / 2 + (CGFloat(index % columns) * (slot.width + gap) + slot.width / 2) * scale,
                                y: top.y + (CGFloat(index / columns) * (slot.height + gap) + slot.height / 2) * scale),
                 scale: scale)
        }
    }

    /// How many places the number of what is not shown takes, so that it can be read.
    private static func tail(_ rest: Int, slot: CGSize) -> Int {
        rest <= 0 ? 0 : max(1, Int(ceil((CGFloat(Format.count(rest).count + 1) * 6.8 + 8) / (slot.width * 0.95))))
    }

    private static func slot(_ piles: [ButlerStage.Pile]) -> CGSize {
        let sizes = piles.flatMap { $0.kinds.isEmpty ? [ThingKind.document] : $0.kinds }.map(\.size)
        return CGSize(width: sizes.map(\.width).max() ?? 24, height: sizes.map(\.height).max() ?? 31)
    }

    /// The largest grid that `fits(halfWidth, above, below)` the middle, name included, in a
    /// shape that looks like an album page. Nil when the things would get too small to tell.
    private static func grid(_ n: Int, tail: Int = 0, slot: CGSize, close: Bool, most cap: CGFloat? = nil,
                             fits: (CGFloat, CGFloat, CGFloat) -> Bool) -> Grid? {
        let gap: CGFloat = n > 60 ? 3 : 7, air: CGFloat = n > 60 ? 34 : 12
        let most: CGFloat = cap ?? (close ? (n < 60 ? 2.6 : 2) : 1.05), least: CGFloat = n > 40 ? 0.85 : 0.72
        let shape: CGFloat = n > 60 ? (close ? 1.2 : 0.7) : close ? 1.6 : 2.1
        var scale = most
        while scale >= least {
            var best: Grid?, score = CGFloat.infinity
            for columns in 1...n {
                let left = n % columns
                // The number stands at the end of a row, not across two.
                if tail > 0, (n - tail) % columns + tail > columns { continue }
                // A last row with only a few things in it looks like a mistake.
                if n < 60, columns < n, left != 0, left * 2 < columns, tail == 0 { continue }
                let grid = Grid(columns: columns, count: n, slot: slot, gap: gap, scale: scale)
                let reach = grid.height / 2 + 34 + air
                guard fits(max(grid.width / 2, 48) + 16, reach, reach) else { continue }
                let off = abs(log(grid.width / grid.height / shape))
                if off < score { score = off; best = grid }
            }
            if let best { return best }
            scale *= 0.95
        }
        return nil
    }

    /// Places around the butler, the same distance apart along an ellipse, from the top.
    static func ring(_ count: Int, around butler: Site, in size: CGSize) -> [CGPoint] {
        guard count > 0 else { return [] }
        let rx = min(size.width / 2 - 74, max(butler.size * wide + 150, size.height * 0.62))
        let ry = min(size.height / 2 - 64, butler.size + 112)
        let steps = 720
        var length: [CGFloat] = [0], points: [CGPoint] = []
        for i in 0...steps {
            let t = Double(i) / Double(steps) * 2 * .pi - .pi / 2
            points.append(CGPoint(x: butler.center.x + cos(t) * rx, y: butler.center.y + sin(t) * ry))
            if i > 0 { length.append(length[i - 1] + hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)) }
        }
        // Two things look better beside the butler than above and below it.
        let start = count == 2 ? 0.25 : 0.0
        return (0..<count).map { i in
            let want = (CGFloat(i) / CGFloat(count) + start).truncatingRemainder(dividingBy: 1) * length[steps]
            return points[length.firstIndex { $0 >= want } ?? 0]
        }
    }
}
