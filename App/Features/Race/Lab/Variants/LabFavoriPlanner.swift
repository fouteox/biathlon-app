#if DEBUG
    import BiathlonKit
    import Foundation

    // The « Favori » family: `combinaison-e`'s screen with two rules more, head to head. Its order is
    // the IBU's for a race stopped on the way (ECR 9.2.8): those still on a range stand at the point
    // before it, so those leaving it pass them one by one, and a favourite second on the range sinks
    // below the four or five rows on screen with no trace. One rule keeps the reader's athlete in
    // view; the other tells in words an update that moves more rows, or a row farther, than the eye
    // follows: about four objects at once, one when it moves fast (Pylyshyn & Storm 1988; Alvarez &
    // Franconeri 2007).

    /// How a « Favori » mockup keeps the favourite in view, and when it tells an update in words.
    enum LabFavoriStyle: String, CaseIterable {
        /// The favourite's line pinned at the edge of the list it left, top or bottom, while its row
        /// is off screen; a tap brings the row.
        case pin
        /// The favourite in the track card's line, in the room the card keeps, while its row is off
        /// screen; a tap brings the row.
        case track
        /// A bar under the list that never leaves: the favourite's line, and the last update told.
        case capsule
        /// Those on a range folded into one row « Au tir », at the place the first of them held as
        /// they came onto it; those who came after and leave it first ranked under it.
        case block

        /// The mockup's name in the lab.
        var name: String {
            switch self {
            case .pin: "favori-epingle"
            case .track: "favori-piste"
            case .capsule: "favori-capsule"
            case .block: "favori-bloc"
            }
        }

        var trigger: LabSummaryTrigger {
            switch self {
            case .pin, .capsule: .travel
            case .track, .block: .count
            }
        }

        /// Whether the board folds those on a range.
        var blocks: Bool { self == .block }
    }

    /// When an update is told in words, the board fading to its order, rather than in motion.
    enum LabSummaryTrigger: String, CaseIterable {
        /// More than `cap` rows moved.
        case count
        /// More than `cap` rows moved, or one moved farther than the rows on screen.
        case travel

        /// The most rows an update sets sliding: under the four or so the eye tracks, since the rows
        /// look alike, pass close and fast.
        static let cap = 3
        /// The rows an iPhone shows under the folded track: a row that travels farther leaves the
        /// screen on one side and comes in on the other.
        static let window = 5

        func fires(_ move: LabFavoriMove) -> Bool {
            move.moved.count > Self.cap || (self == .travel && move.farthest > Self.window)
        }
    }

    /// One update of the board: the rows moved, and how far each travels.
    struct LabFavoriMove: Equatable {
        /// The rows taken out of their place and put back elsewhere, as `LabCrossingPlanner` has them.
        let moved: [String]
        /// The rows whose place changes, those moved and those that make room.
        let sliding: Set<String>
        /// The places each row moved gained, positive, or lost.
        let places: [String: Int]
        /// The places every row whose place changed gained or lost, those passed included.
        let shifts: [String: Int]

        init(from old: [String], to new: [String]) {
            let before = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1, $0) })
            moved = LabCrossingPlanner.moved(from: old, to: new).filter { before[$0] != nil }
            sliding = LabCrossingPlanner.sliding(from: old, to: new).filter { before[$0] != nil }
            var places: [String: Int] = [:]
            var shifts: [String: Int] = [:]
            for (index, id) in new.enumerated() {
                guard let from = before[id], from != index else { continue }
                shifts[id] = from - index
                if moved.contains(id) { places[id] = from - index }
            }
            self.places = places
            self.shifts = shifts
        }

        /// The farthest a moved row travels, in places.
        var farthest: Int { places.values.map(abs).max() ?? 0 }
    }

    // MARK: - The range's blocks

    /// A range of a leg: its shooting's number in the leg, and the leg, 1 but in a relay.
    struct LabRangeKey: Hashable {
        let leg: Int
        let number: Int

        /// The block's line on the board.
        var id: String { LabRangeBlocks.prefix + "\(leg)-\(number)" }
    }

    extension LabRangeKey {
        /// The key of a block's line, `nil` for another.
        init?(id: String) {
            guard LabRangeBlocks.isBlock(id) else { return nil }
            let parts = id.dropFirst(LabRangeBlocks.prefix.count).split(separator: "-").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            self.init(leg: parts[0], number: parts[1])
        }
    }

    /// Where a team stands with a range, and when it came onto it: the feed tells no arrival, but the
    /// point before the range, which all reach in the order they come onto it.
    enum LabRangeStand: Hashable {
        /// On the range or its penalty loop, not yet timed on the way out.
        case shooting(LabRangeKey, came: Date)
        /// Timed on the way out of that range last.
        case left(LabRangeKey, came: Date)
    }

    /// The « bloc »'s order: the race order, but that those on each range are one line, at the place
    /// the first of them held as they came onto it: below those who came before, above those who came
    /// after but left it first, whom the IBU ranks ahead of them.
    enum LabRangeBlocks {
        static let prefix = "tir-"

        static func isBlock(_ id: String) -> Bool { id.hasPrefix(prefix) }

        /// Each team's stand, from the race alone; none for those out of the race or elsewhere.
        static func stands(race: LiveRace, course: LabCourse) -> [String: LabRangeStand] {
            let kinds = Dictionary(uniqueKeysWithValues: race.points.map { ($0.id, $0.kind) })
            let indices = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            var stands: [String: LabRangeStand] = [:]
            var last: [String: (index: Int, stand: LabRangeStand?)] = [:]
            var out: Set<String> = []
            for athlete in race.athletes {
                let team = course.team(of: athlete)
                if athlete.irm != nil { out.insert(team) }
                let leg = course.leg(of: athlete)
                let passed = athlete.passings.count { kinds[$0.point] == .shooting }
                // The team's last point, whether it was a range's way out, and when it reached the one
                // before.
                var exits = 0
                var came = Date.distantPast
                var reached = Date.distantPast
                for passing in athlete.passings {
                    guard let index = indices[passing.point] else { continue }
                    let exit = kinds[passing.point] == .shooting
                    if exit {
                        exits += 1
                        came = reached
                    } else {
                        reached = course.date(of: passing, by: athlete, in: race) ?? reached
                    }
                    guard index > last[team]?.index ?? -1 else { continue }
                    last[team] = (index, exit ? .left(LabRangeKey(leg: leg, number: exits), came: came) : nil)
                }
                if athlete.irm == nil, athlete.shootings.count > passed {
                    stands[team] = .shooting(LabRangeKey(leg: leg, number: athlete.shootings.count), came: reached)
                }
            }
            for (team, point) in last where stands[team] == nil {
                if let stand = point.stand { stands[team] = stand }
            }
            for team in out { stands[team] = nil }
            return stands
        }

        /// `main` with those on each range in one line, by `LabRangeKey.id`: just above the first who
        /// left it having come after the first of them, or at the first of them's place; and each
        /// line's teams, in order.
        static func lines(main: [String], stands: [String: LabRangeStand]) -> (
            lines: [String], members: [String: [String]]
        ) {
            var members: [String: [String]] = [:]
            var came: [String: Date] = [:]
            for bib in main {
                guard case .shooting(let key, let date) = stands[bib] else { continue }
                members[key.id, default: []].append(bib)
                came[key.id] = min(came[key.id] ?? date, date)
            }
            var lines: [String] = []
            var placed: Set<String> = []
            for bib in main {
                switch stands[bib] {
                case .shooting(let key, _):
                    if placed.insert(key.id).inserted { lines.append(key.id) }
                case .left(let key, let date):
                    if let first = came[key.id], date >= first, placed.insert(key.id).inserted {
                        lines.append(key.id)
                    }
                    lines.append(bib)
                case nil:
                    lines.append(bib)
                }
            }
            return (lines, members)
        }
    }
#endif
