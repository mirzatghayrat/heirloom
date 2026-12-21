import MapLayout
import SwiftUI

/// The moving part of the butler's page. The map says where everything belongs; this carries
/// it there on springs that keep their speed when the goal changes halfway, so a click in the
/// middle of a movement never makes anything jump. Read while drawing; never observed.
@MainActor
final class ButlerMotion {
    /// The spring of the big shapes. The words over them use the same one (see `words`), which
    /// keeps the two together.
    static let shape = SwiftUI.Spring(response: 0.58, dampingRatio: 0.82)
    /// Looking for something and showing it: one long, even movement without a bounce.
    nonisolated static let soft = SwiftUI.Spring(response: 0.9, dampingRatio: 1)
    private nonisolated static let veil = SwiftUI.Spring(response: 0.62, dampingRatio: 1)
    /// How far a cell moves out of the way for what was found.
    static let drift: CGFloat = 70
    /// How far of that, and how much paler, while the butler is looking.
    static let aside = 0.28, pale = 0.5
    private nonisolated static let quick = SwiftUI.Spring(response: 0.32, dampingRatio: 0.9)
    private nonisolated static let touch = SwiftUI.Spring(response: 0.26, dampingRatio: 0.62)

    struct Glide {
        var value: Double
        var velocity = 0.0
        var target: Double

        init(_ value: Double) { self.value = value; target = value }

        /// True while it moves.
        mutating func step(_ spring: SwiftUI.Spring, _ dt: Double, rest: Double = 0.05) -> Bool {
            if abs(target - value) < rest, abs(velocity) < rest * 8 {
                value = target
                velocity = 0
                return false
            }
            spring.update(value: &value, velocity: &velocity, target: target, deltaTime: dt)
            return true
        }

        mutating func settle() { value = target; velocity = 0 }
    }

    private struct Body {
        var x: Glide, y: Glide, size: Glide
        var round: Bool
        /// 1 while it belongs to the picture, 0 once it has left.
        var here = Glide(0)
        var hover = Glide(0)
        var press = Glide(0)
        /// A short swell when something arrives in it.
        var swell = Glide(0)
        var leaving = false
        /// 1 once it has moved out of the way, and the direction it does that in.
        var out = Glide(0)
        var way = CGVector.zero
        var fades = ButlerMotion.quick
        /// A share of the map moves as its outline, point by point, so it grows from the shape
        /// it has into the one it gets.
        var points: [(x: Glide, y: Glide)] = []
        var site: ButlerMap.Site {
            ButlerMap.Site(center: CGPoint(x: x.value, y: y.value), size: max(0, size.value), round: round)
        }
    }

    private struct Thing {
        var pile: String
        var kind: ThingKind
        var index: Int
        var x = Glide(0), y = Glide(0), scale = Glide(0.2), alpha = Glide(0)
        /// Waits this long before it leaves, so that a pile goes one by one.
        var wait = 0.0
        var flies: SwiftUI.Spring
        var fades = ButlerMotion.quick
        var held = false
        /// On its way into a place, or just put down there.
        var landing = false
        /// Its size before the pointer makes it a little larger.
        var base = 1.0
        /// Removed once invisible.
        var leaving = false
        var photo: String?
        /// A found file comes out from behind the butler in a curve: the angle still to go, and
        /// the part of the way it has behind it. Then it floats, with its name.
        var name: String?
        var orbit = Glide(0), reach = Glide(1)
        var seed = 0.0
    }

    private var butler = Body(x: Glide(0), y: Glide(0), size: Glide(0), round: true)
    private var bodies: [String: Body] = [:]
    private var tones: [String: Tone] = [:]
    private var things: [Thing] = []
    private var delivering: (pile: String, cell: String)?
    private var stage: ButlerStage?
    private(set) var map: ButlerMap?

    private var last: Date?
    /// These only ever grow at a steady pace. Speeding them up by what is going on would make
    /// the butler spin through everything it has done since it appeared.
    private var breath = 0.0
    private var wave = 0.0
    private var busy = Glide(0), seek = Glide(0)
    /// The spring of the movement that is under way.
    private var pace = ButlerMotion.shape
    private var back = false
    /// The cell each pile lies in, so that they move out of the way together.
    private var homes: [String: String] = [:]
    private var leanX = Glide(0), leanY = Glide(0)
    /// Photos from the Mac mini that took the place of a drawing, and how far each has faded in.
    private var photos: [String: (image: Image, size: CGSize, shown: Glide)] = [:]

    /// No breathing and no flying: things are simply where they belong.
    var still = false
    /// Told when something has landed in its place.
    var landed: () -> Void = {}

    // MARK: New goals

    /// The spring that will take the page to `new`, for the words that go along.
    func pace(to new: ButlerStage) -> SwiftUI.Spring {
        guard let stage, stage != new else { return pace }
        return stage.searching || new.searching ? Self.soft : Self.shape
    }

    /// True on the way back from what was found.
    func returns(to new: ButlerStage) -> Bool {
        guard let stage, stage != new else { return back }
        return !stage.ring.isEmpty && new.ring.isEmpty
    }

    /// - Parameter speechHeight: how tall the butler's words are; what it holds sits above them.
    func show(_ new: ButlerStage, _ map: ButlerMap, speechHeight: CGFloat, animated: Bool) {
        let first = self.stage == nil || self.map == nil || self.map?.size.width ?? 0 < 2
        let before = stage?.held
        pace = pace(to: new)
        back = returns(to: new)
        let soft = pace == Self.soft, fades = soft ? Self.veil : Self.quick
        self.map = map
        stage = new
        busy.target = new.thinking ? 1 : 0
        if seek.value < 0.01, new.seeking { wave = 0 }
        seek.target = new.seeking ? 1 : 0
        aim(&butler, at: map.butler)
        butler.here.target = 1
        if first { butler.x.settle(); butler.y.settle(); butler.size.settle(); butler.here.settle() }

        for (id, site) in map.sites {
            if bodies[id] == nil || bodies[id]!.leaving && bodies[id]!.here.value < 0.02 {
                var body = Body(x: Glide(site.center.x), y: Glide(site.center.y), size: Glide(site.round ? site.size * 0.6 : site.size * 0.9), round: site.round)
                if first || back { body.size.value = site.size }
                if back { body.out.value = 1 }
                // An answer grows out from beside the butler.
                if site.round, !first { body.x.value += (butler.x.value - body.x.value) * 0.25 }
                bodies[id] = body
            }
            aim(&bodies[id]!, at: site)
            if !site.round, let outline = map.outlines[id] { trace(&bodies[id]!, outline, first: first || back) }
            bodies[id]!.here.target = 1
            bodies[id]!.fades = fades
            bodies[id]!.way = map.way(id)
            bodies[id]!.out.target = new.seeking ? Self.aside : 0
            bodies[id]!.leaving = false
        }
        for id in bodies.keys where map.sites[id] == nil {
            bodies[id]!.leaving = true
            bodies[id]!.here.target = 0
            bodies[id]!.fades = fades
            if new.searching { bodies[id]!.out.target = 1 }
            bodies[id]!.hover.target = 0
            bodies[id]!.press.target = 0
            if bodies[id]!.round { bodies[id]!.size.target = bodies[id]!.size.value * 0.82 }
        }
        for cell in new.cells { tones[cell.id] = cell.tone }

        var seen = Set<String>()
        for cell in new.cells {
            for (order, pile) in cell.piles.enumerated() {
                seen.insert(pile.id)
                homes[pile.id] = cell.id
                var pile = pile, spots = map.spots[pile.id] ?? []
                // The last spot is for what is on its way there.
                if new.held.contains(where: { $0.to == cell.id && $0.stays }), pile.count > 1, !spots.isEmpty {
                    pile.count -= 1
                    spots.removeLast()
                }
                let middle = map.labels[cell.id] ?? map.butler.center
                // Answers show what is there already; batches come from the butler's hands.
                let start = new.shape == .choices ? middle : butlerPoint
                carry(pile, to: spots, from: start, order: order, first: first, fades: fades)
            }
        }
        for (order, held) in new.held.enumerated() {
            seen.insert(held.pile.id)
            let big = new.shape == .choices
            let goal: CGPoint
            var lands: CGFloat?
            if let cell = held.to, let site = map.sites[cell] {
                let spot = new.cells.first { $0.id == cell }?.piles.first.flatMap { map.spots[$0.id]?.last }
                goal = spot?.point ?? site.center
                if held.stays { lands = spot?.scale }
            } else {
                let count = CGFloat(new.held.count)
                goal = CGPoint(x: map.butler.center.x + (CGFloat(order) - (count - 1) / 2) * 52,
                               y: map.butler.center.y - speechHeight / 2 + Self.room(for: new) / 2)
            }
            let scale = big ? (held.pile.kind(0) == .folder ? 1.5 : 1.9) : (held.pile.kind(0) == .folder ? 0.95 : 1.15)
            carryHeld(held, to: goal, scale: scale, lands: lands)
        }
        for (index, file) in new.ring.enumerated() where index < map.ring.count {
            let pile = ButlerStage.Pile(id: "found:" + file.path, kinds: [file.drawn], count: 1)
            seen.insert(pile.id)
            let comes = !things.contains { $0.pile == pile.id && $0.alpha.value > 0.02 }
            if comes { things.removeAll { $0.pile == pile.id } }
            carry(pile, to: [ButlerMap.Spot(point: map.ring[index], scale: 1.45)], from: map.ring[index], order: 0, first: first, fades: Self.veil, wait: Double(index) * 0.04)
            let i = things.firstIndex { $0.pile == pile.id }!
            if comes {
                things[i].orbit.value = -0.95
                things[i].reach.value = 0.4
                things[i].scale.value = 0.8
                things[i].flies = SwiftUI.Spring(response: 1.15, dampingRatio: 0.9)
            }
            things[i].orbit.target = 0
            things[i].reach.target = 1
            things[i].name = file.label
            things[i].seed = Double(index) * 2.4
        }
        if new.held != before { delivering = new.held.first { $0.to != nil }.flatMap { held in held.to.map { (held.pile.id, $0) } } }
        for i in things.indices where !seen.contains(things[i].pile) {
            things[i].alpha.target = 0
            things[i].wait = 0
            things[i].fades = things[i].held ? Self.quick : fades
            things[i].held = false
            if things[i].name != nil {
                // Back behind the butler, the way it came.
                things[i].orbit.target = 0.6
                things[i].reach.target = 0.35
                things[i].fades = SwiftUI.Spring(response: 0.34, dampingRatio: 1)
            }
            // Batches stay known, so coming back does not send them out again.
            things[i].leaving = !things[i].pile.hasPrefix("done:") && !things[i].pile.hasPrefix("stock:")
        }
        if !animated || still { settle() }
    }

    /// The room above the words for what the butler holds.
    static func room(for stage: ButlerStage) -> CGFloat {
        guard stage.held.contains(where: { $0.to == nil }) else { return 0 }
        return stage.shape == .choices ? 72 : 46
    }

    private var butlerPoint: CGPoint { CGPoint(x: butler.x.value, y: butler.y.value) }

    private func aim(_ body: inout Body, at site: ButlerMap.Site) {
        body.x.target = site.center.x
        body.y.target = site.center.y
        body.size.target = site.size
    }

    private func trace(_ body: inout Body, _ outline: MapLayout.Polygon, first: Bool) {
        let goal = Self.sample(outline, corner: 34)
        if body.points.count != goal.count {
            let middle = Geometry.centroid(outline), start = first ? 1 : 0.95
            body.points = goal.map { (Glide(middle.x + ($0.x - middle.x) * start), Glide(middle.y + ($0.y - middle.y) * start)) }
        }
        for i in goal.indices {
            body.points[i].x.target = goal[i].x
            body.points[i].y.target = goal[i].y
        }
    }

    /// The rounded outline as the same number of points for every shape.
    nonisolated static func sample(_ p: MapLayout.Polygon, corner: CGFloat, count: Int = 120) -> [CGPoint] {
        var line: [CGPoint] = []
        for i in p.indices {
            let a = p[(i + p.count - 1) % p.count], b = p[i], c = p[(i + 1) % p.count]
            let la = max(0.001, hypot(a.x - b.x, a.y - b.y)), lc = max(0.001, hypot(c.x - b.x, c.y - b.y))
            let ra = min(corner, la / 2) / la, rc = min(corner, lc / 2) / lc
            let from = CGPoint(x: b.x + (a.x - b.x) * ra, y: b.y + (a.y - b.y) * ra)
            let to = CGPoint(x: b.x + (c.x - b.x) * rc, y: b.y + (c.y - b.y) * rc)
            for step in 0...8 {
                let t = CGFloat(step) / 8, u = 1 - t
                line.append(CGPoint(x: u * u * from.x + 2 * u * t * b.x + t * t * to.x, y: u * u * from.y + 2 * u * t * b.y + t * t * to.y))
            }
        }
        guard line.count > 2 else { return [] }
        // One point per direction from the middle: point 10 is in the same direction in every
        // shape, so nothing turns while one becomes the other.
        let middle = Geometry.centroid(p)
        return (0..<count).map { i in
            let angle = Double(i) / Double(count) * 2 * .pi, dx = cos(angle), dy = sin(angle)
            for j in line.indices {
                let a = line[j], b = line[(j + 1) % line.count]
                let ax = a.x - middle.x, ay = a.y - middle.y, bx = b.x - middle.x, by = b.y - middle.y
                let sa = dx * ay - dy * ax, sb = dx * by - dy * bx
                guard (sa <= 0) != (sb <= 0) else { continue }
                let t = sa / (sa - sb), x = ax + (bx - ax) * t, y = ay + (by - ay) * t
                if x * dx + y * dy > 0 { return CGPoint(x: middle.x + x, y: middle.y + y) }
            }
            return middle
        }
    }

    private func carry(_ pile: ButlerStage.Pile, to spots: [ButlerMap.Spot], from start: CGPoint, order: Int, first: Bool, fades: SwiftUI.Spring, wait: Double = 0) {
        // Those without a place this time only fade; the next look may need them again.
        var mine = things.indices.filter { things[$0].pile == pile.id }
        // More of a batch than before: they come out of those that are there.
        let known = mine.first.map { CGPoint(x: things[$0].x.value, y: things[$0].y.value) }
        // Taken out before this page was opened: there is nothing to show flying back.
        if pile.gone, mine.isEmpty { return }
        for index in mine.count..<max(mine.count, pile.count) {
            var thing = Thing(pile: pile.id, kind: pile.kind(index), index: index,
                              flies: SwiftUI.Spring(response: 0.62 + Double(index * 37 % 11) * 0.018, dampingRatio: 0.84))
            thing.x = Glide((known ?? start).x)
            thing.y = Glide((known ?? start).y)
            thing.wait = known != nil ? 0 : wait + (pile.id.hasPrefix("done:") ? (first ? 0.3 : 0.05) + Double(order) * 0.08 + Double(index % 45) * 0.014 : Double(index) * 0.008)
            mine.append(things.count)
            things.append(thing)
        }
        for (order, i) in mine.enumerated() {
            let index = things[i].index
            things[i].leaving = false
            things[i].held = false
            things[i].photo = index < pile.previews.count ? pile.previews[index] : nil
            if pile.gone {
                // Back into the butler's hands, one after the other.
                things[i].x.target = butler.x.target
                things[i].y.target = butler.y.target
                things[i].scale.target = 0.25
                things[i].fades = SwiftUI.Spring(response: 0.9, dampingRatio: 1)
                if things[i].alpha.target > 0 { things[i].wait = Double(order % 30) * 0.01 }
                things[i].alpha.target = 0
            } else if index < spots.count {
                let hidden = things[i].alpha.value < 0.02
                things[i].x.target = spots[index].point.x
                things[i].y.target = spots[index].point.y
                things[i].scale.target = spots[index].scale
                things[i].base = spots[index].scale
                things[i].alpha.target = pile.dim ? 0.38 : 1
                things[i].fades = fades
                // Seen before and only out of view: it is simply there again.
                if hidden, things[i].wait == 0, things[i].scale.value > 0.3, !pile.id.hasPrefix("found:") {
                    things[i].x.settle()
                    things[i].y.settle()
                    things[i].scale.settle()
                }
            } else {
                things[i].alpha.target = 0
                things[i].fades = Self.quick
            }
        }
    }

    private func carryHeld(_ held: ButlerStage.Held, to goal: CGPoint, scale: CGFloat, lands: CGFloat?) {
        let id = held.pile.id
        if !things.contains(where: { $0.pile == id }) {
            var thing = Thing(pile: id, kind: held.pile.kind(0), index: 0, flies: SwiftUI.Spring(response: 0.5, dampingRatio: 0.78))
            thing.x = Glide(goal.x)
            thing.y = Glide(goal.y + 14)
            thing.scale = Glide(scale * 0.6)
            things.append(thing)
        }
        let i = things.firstIndex { $0.pile == id }!
        things[i].held = true
        things[i].leaving = held.to != nil && lands == nil
        things[i].landing = held.to != nil
        things[i].x.target = goal.x
        things[i].y.target = goal.y
        things[i].scale.target = held.to == nil ? scale : lands ?? scale * 0.45
        things[i].alpha.target = held.to == nil || lands != nil ? 1 : 0
        things[i].fades = held.to == nil || lands != nil ? Self.quick : SwiftUI.Spring(response: 0.8, dampingRatio: 1)
    }

    func settle() {
        func rest(_ body: inout Body) {
            body.x.settle(); body.y.settle(); body.size.settle(); body.here.settle()
            body.hover.settle(); body.press.settle(); body.swell.settle(); body.out.settle()
            for i in body.points.indices { body.points[i].x.settle(); body.points[i].y.settle() }
        }
        rest(&butler)
        for id in bodies.keys { rest(&bodies[id]!) }
        bodies = bodies.filter { !$0.value.leaving }
        for i in things.indices {
            things[i].wait = 0
            things[i].x.settle(); things[i].y.settle(); things[i].scale.settle(); things[i].alpha.settle()
            things[i].orbit.settle(); things[i].reach.settle()
        }
        things.removeAll { $0.leaving }
        busy.settle()
        seek.settle()
    }

    /// What is visible but not where the map wants it. For tests.
    func misplaced(for stage: ButlerStage, _ map: ButlerMap) -> [String] {
        var wrong: [String] = []
        for cell in stage.cells {
            if bodies[cell.id]?.here.value != 1 { wrong.append(cell.id) }
            for pile in cell.piles {
                let shown = things.filter { $0.pile == pile.id && $0.alpha.value > 0.02 }
                var spots = pile.gone ? [] : map.spots[pile.id] ?? []
                if let held = stage.held.first(where: { $0.to == cell.id && $0.stays }), let last = spots.popLast() {
                    let there = things.contains { $0.pile == held.pile.id && $0.alpha.value > 0.98 && hypot(last.point.x - $0.x.value, last.point.y - $0.y.value) < 0.2 }
                    if !there { wrong.append("not landed: \(held.pile.id)") }
                }
                if shown.count != spots.count { wrong.append("\(pile.id): \(shown.count) of \(spots.count)") }
                for thing in shown where thing.index < spots.count {
                    let spot = spots[thing.index]
                    if hypot(spot.point.x - thing.x.value, spot.point.y - thing.y.value) > 0.2 { wrong.append("\(pile.id) \(thing.index)") }
                }
            }
        }
        let known = Set(stage.cells.flatMap(\.piles).map(\.id) + stage.held.filter { $0.to == nil || $0.stays }.map(\.pile.id) + stage.ring.map { "found:" + $0.path })
        wrong += things.filter { $0.alpha.value > 0.02 && !known.contains($0.pile) }.map { "left over: " + $0.pile }
        if bodies.count != stage.cells.count { wrong.append("cells: \(bodies.keys.sorted())") }
        return wrong
    }

    // MARK: The pointer

    /// The cell under the pointer or the keyboard's choice, and the one being pressed.
    func touch(hover: String?, press: String?) {
        for id in bodies.keys {
            bodies[id]!.hover.target = id == hover && !bodies[id]!.leaving ? 1 : 0
            bodies[id]!.press.target = id == press && !bodies[id]!.leaving ? 1 : 0
        }
        for i in things.indices where things[i].pile.hasPrefix("found:") && !things[i].leaving {
            things[i].scale.target = things[i].base * (things[i].pile == press ? 1.04 : things[i].pile == hover ? 1.14 : 1)
        }
    }

    /// The butler turns a little towards the pointer.
    func look(at point: CGPoint?) {
        guard let point, !still else {
            leanX.target = 0; leanY.target = 0
            return
        }
        let dx = point.x - butler.x.target, dy = point.y - butler.y.target, d = max(1, hypot(dx, dy))
        let pull = min(6, d / 45)
        leanX.target = dx / d * pull
        leanY.target = dy / d * pull
    }

    // MARK: Photos

    func add(_ photo: CGImage, for path: String) {
        photos[path] = (Image(decorative: photo, scale: 2), CGSize(width: photo.width, height: photo.height), Glide(still ? 1 : 0))
        photos[path]!.shown.target = 1
    }

    func has(_ path: String) -> Bool { photos[path] != nil }

    // MARK: Time

    /// Moves everything on to `date`. True while something is still on its way; breathing
    /// alone does not count.
    func advance(to date: Date) -> Bool {
        // After a pause it goes on from where it was instead of catching up.
        let dt = min(max(last.map { date.timeIntervalSince($0) } ?? 0, 0), 1.0 / 20)
        last = date
        guard dt > 0 else { return true }
        return step(dt)
    }

    func step(_ dt: Double) -> Bool {
        var moving = busy.step(Self.soft, dt, rest: 0.002)
        moving = seek.step(pace, dt, rest: 0.002) || moving
        if !still { breath += dt * 1.2 }
        if seek.value > 0, !still { wave += dt; moving = true }
        moving = leanX.step(Self.soft, dt, rest: 0.02) || moving
        moving = leanY.step(Self.soft, dt, rest: 0.02) || moving
        moving = step(&butler, dt) || moving
        for id in Array(bodies.keys) {
            moving = step(&bodies[id]!, dt) || moving
            if bodies[id]!.leaving, bodies[id]!.here.value < 0.01 { bodies[id] = nil }
        }
        for i in things.indices {
            if things[i].wait > 0 {
                things[i].wait = max(0, things[i].wait - dt)
                moving = true
                continue
            }
            let spring = things[i].flies
            moving = things[i].x.step(spring, dt) || moving
            moving = things[i].y.step(spring, dt) || moving
            moving = things[i].scale.step(spring, dt, rest: 0.002) || moving
            moving = things[i].alpha.step(things[i].fades, dt, rest: 0.004) || moving
            if things[i].name != nil {
                moving = things[i].orbit.step(spring, dt, rest: 0.001) || moving
                moving = things[i].reach.step(spring, dt, rest: 0.001) || moving
            }
            if let (pile, cell) = delivering, things[i].pile == pile,
               hypot(things[i].x.target - things[i].x.value, things[i].y.target - things[i].y.value) < 46 {
                delivering = nil
                bodies[cell]?.swell.velocity = 0.5
                landed()
            }
        }
        things.removeAll { $0.leaving && $0.alpha.value < 0.01 && $0.alpha.target == 0 }
        for path in Array(photos.keys) where photos[path]!.shown.value != photos[path]!.shown.target {
            moving = photos[path]!.shown.step(Self.quick, dt, rest: 0.004) || moving
        }
        return moving
    }

    private func step(_ body: inout Body, _ dt: Double) -> Bool {
        var moving = body.x.step(pace, dt)
        moving = body.y.step(pace, dt) || moving
        moving = body.size.step(pace, dt) || moving
        moving = body.out.step(pace, dt, rest: 0.002) || moving
        moving = body.here.step(body.fades, dt, rest: 0.004) || moving
        moving = body.hover.step(Self.quick, dt, rest: 0.004) || moving
        moving = body.press.step(Self.touch, dt, rest: 0.004) || moving
        moving = body.swell.step(Self.touch, dt, rest: 0.0005) || moving
        for i in body.points.indices {
            moving = body.points[i].x.step(pace, dt) || moving
            moving = body.points[i].y.step(pace, dt) || moving
        }
        return moving
    }

    // MARK: Drawing

    func draw(in context: GraphicsContext, theme: Theme) {
        guard let map, map.size.width > 1 else { return }
        // What leaves goes underneath what comes.
        for id in bodies.keys.sorted(by: { (bodies[$0]!.leaving ? 0 : 1, $0) < (bodies[$1]!.leaving ? 0 : 1, $1) }) {
            let body = bodies[id]!
            var outline: MapLayout.Polygon
            if body.round {
                var site = body.site
                site.size *= 1 + body.hover.value * 0.02 - body.press.value * 0.035 + body.swell.value
                outline = ButlerMap.pebble(site, turn: breath * 0.16 + Double(id.utf8.reduce(0) { $0 &+ Int($1) } % 7), stretch: stretch(body))
            } else {
                outline = body.points.map { CGPoint(x: $0.x.value, y: $0.y.value) }
                let scale = 1 - body.press.value * 0.012 + body.swell.value
                if scale != 1 {
                    let middle = Geometry.centroid(outline)
                    outline = outline.map { CGPoint(x: middle.x + ($0.x - middle.x) * scale, y: middle.y + ($0.y - middle.y) * scale) }
                }
            }
            guard outline.count > 2 else { continue }
            let fill = theme.fill(tones[id] ?? Tone(role: .neutral)).lighter(body.hover.value * 0.035 - body.press.value * 0.02)
            var layer = context
            layer.opacity = min(1, max(0, body.here.value)) * paleness
            let aside = aside(body)
            layer.translateBy(x: aside.width, y: aside.height)
            layer.fill(Self.path(outline, corner: 400), with: .color(fill.color))
        }
        for thing in things where !thing.held && thing.name == nil {
            var layer = context
            if let home = homes[thing.pile], let body = bodies[home] {
                let aside = aside(body)
                layer.translateBy(x: aside.width, y: aside.height)
                layer.opacity = paleness
            }
            draw(thing, in: layer)
        }
        drawWaves(in: context, theme: theme)
        // Found files come out from behind the butler.
        for thing in things where thing.name != nil { drawFound(thing, in: context, theme: theme) }
        drawButler(in: context, theme: theme)

        for thing in things where thing.held {
            // It loses its shadow as it is put down.
            let lift = thing.landing ? min(1, hypot(thing.x.target - thing.x.value, thing.y.target - thing.y.value) / 60) : 1
            var shadowed = context
            shadowed.addFilter(.shadow(color: Color(.sRGB, red: 0.3, green: 0.24, blue: 0.13, opacity: 0.32 * lift), radius: 5, y: 3))
            draw(thing, in: shadowed, float: thing.landing ? 0 : sin(breath * 1.3 + Double(thing.x.target)) * 1.6)
        }
    }

    private var paleness: Double { 1 - Self.pale * min(1, max(0, seek.value)) }

    private func aside(_ body: Body) -> CGSize {
        CGSize(width: body.way.dx * body.out.value * Self.drift, height: body.way.dy * body.out.value * Self.drift)
    }

    /// While it looks for something, the butler sends out soft rings of light, one after the other.
    private func drawWaves(in context: GraphicsContext, theme: Theme) {
        guard seek.value > 0.004, !still else { return }
        for k in 0..<3 {
            let began = wave / 3.3 - Double(k) / 3
            guard began > 0 else { continue }
            let p = began.truncatingRemainder(dividingBy: 1)
            var site = butler.site
            site.size *= 1 + (1 - pow(1 - p, 1.5)) * 1.5
            var layer = context
            layer.opacity = min(1, seek.value) * 0.15 * pow(1 - p, 1.6) * min(1, p / 0.1)
            layer.fill(Self.path(ButlerMap.pebble(site, turn: breath * 0.28 + Double(k)), corner: 400), with: .color(theme.butler.color))
        }
    }

    private func drawFound(_ thing: Thing, in context: GraphicsContext, theme: Theme) {
        guard thing.wait == 0, thing.alpha.value > 0.01, let name = thing.name else { return }
        let middle = butlerPoint, dx = thing.x.value - middle.x, dy = thing.y.value - middle.y
        let turn = thing.orbit.value, reach = thing.reach.value
        let there = max(0, 1 - abs(1 - reach) * 2.2 - abs(turn) * 1.2)
        // Each in its own time, so that they never move as one.
        let rise = still ? 0 : sin(breath * 0.62 + thing.seed) * 5 * there
        let sway = still ? 0 : sin(breath * 0.43 + thing.seed * 1.7) * 3.2 * there
        let tilt = still ? 0 : sin(breath * 0.37 + thing.seed * 0.8) * 0.028 * there
        var layer = context
        layer.translateBy(x: middle.x + (dx * cos(turn) - dy * sin(turn)) * reach + sway,
                          y: middle.y + (dx * sin(turn) + dy * cos(turn)) * reach + rise)
        layer.opacity = paleness
        var label = layer
        layer.rotate(by: .radians(tilt + turn * 0.25))
        var centred = thing
        centred.x.value = 0
        centred.y.value = 0
        draw(centred, in: layer)
        label.opacity = paleness * min(1, thing.alpha.value) * there
        let words = ButlerArt.label(name, theme.text)
        label.draw(words.image, in: CGRect(x: -words.size.width / 2, y: 27, width: words.size.width, height: words.size.height))
    }

    /// The butler as it is right now, breathing and leaning.
    func butlerNow() -> (site: ButlerMap.Site, outline: MapLayout.Polygon) {
        var site = butler.site
        site.size *= 1 + sin(breath) * (0.011 + busy.value * 0.005)
        site.center.x += leanX.value
        site.center.y += leanY.value
        let pull = CGVector(dx: stretch(butler).dx, dy: stretch(butler).dy)
        return (site, ButlerMap.pebble(site, turn: breath * 0.28, stretch: pull))
    }

    private func drawButler(in context: GraphicsContext, theme: Theme) {
        let (site, outline) = butlerNow()
        let color = theme.butler, r = site.size * 1.5
        let shine = CGPoint(x: site.center.x - site.size * 0.24 + leanX.value * 6, y: site.center.y - site.size * 0.5 + leanY.value * 6)
        var layer = context
        layer.opacity = min(1, max(0, butler.here.value))
        layer.fill(Self.path(outline, corner: 400), with: .radialGradient(
            Gradient(stops: [.init(color: color.lighter(0.035).color, location: 0), .init(color: color.color, location: 0.5),
                             .init(color: OKColor(l: color.l - 0.045, c: color.c * 1.25, h: color.h).color, location: 1)]),
            center: shine, startRadius: 0, endRadius: r * 1.25))
    }

    private func draw(_ thing: Thing, in context: GraphicsContext, float: Double = 0) {
        let alpha = thing.alpha.value
        guard alpha > 0.01, thing.wait == 0 || thing.scale.value > 0.3 else { return }
        let size = thing.kind.size, scale = thing.scale.value
        let rect = CGRect(x: thing.x.value - size.width * scale / 2, y: thing.y.value + float - size.height * scale / 2,
                          width: size.width * scale, height: size.height * scale)
        var layer = context
        layer.opacity = context.opacity * min(1, alpha) * 0.96
        let photo = thing.photo.flatMap { photos[$0] }
        if (photo?.shown.value ?? 0) < 1 {
            let drawing = ButlerArt.drawing(thing.kind, thing.index)
            layer.draw(scale > 1.2 ? drawing.large : drawing.small, in: rect)
        }
        guard let photo, photo.shown.value > 0 else { return }
        layer.opacity = layer.opacity * min(1, photo.shown.value)
        layer.clip(to: Path(roundedRect: rect, cornerRadius: 4 * scale))
        // Fills the frame like a thumbnail, cut at the longer side.
        let fill = max(rect.width / photo.size.width, rect.height / photo.size.height)
        let shown = CGSize(width: photo.size.width * fill, height: photo.size.height * fill)
        layer.draw(photo.image, in: CGRect(x: rect.midX - shown.width / 2, y: rect.midY - shown.height / 2, width: shown.width, height: shown.height))
    }

    /// Something soft gets a little longer in the direction it moves.
    private func stretch(_ body: Body) -> CGVector {
        CGVector(dx: body.x.velocity / 16000, dy: body.y.velocity / 16000)
    }

    /// The outline with round corners: each corner becomes a curve that starts at most
    /// `corner` away from it.
    nonisolated static func path(_ p: MapLayout.Polygon, corner: CGFloat) -> Path {
        Path { path in
            let n = p.count
            guard n >= 3 else { return }
            path.move(to: CGPoint(x: (p[n - 1].x + p[0].x) / 2, y: (p[n - 1].y + p[0].y) / 2))
            for i in 0..<n {
                let a = p[(i + n - 1) % n], b = p[i], c = p[(i + 1) % n]
                let la = max(0.001, hypot(a.x - b.x, a.y - b.y)), lc = max(0.001, hypot(c.x - b.x, c.y - b.y))
                let ra = min(corner, la / 2) / la, rc = min(corner, lc / 2) / lc
                path.addLine(to: CGPoint(x: b.x + (a.x - b.x) * ra, y: b.y + (a.y - b.y) * ra))
                path.addQuadCurve(to: CGPoint(x: b.x + (c.x - b.x) * rc, y: b.y + (c.y - b.y) * rc), control: b)
            }
            path.closeSubpath()
        }
    }
}

extension Theme {
    /// The butler's own colour: the theme's light accent, or a soft apricot on the light theme.
    var butler: OKColor { isDark ? accent : OKColor(l: 0.82, c: 0.07, h: 62) }
}
