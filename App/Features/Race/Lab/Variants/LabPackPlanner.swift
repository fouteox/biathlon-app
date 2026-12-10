#if DEBUG
    import BiathlonKit
    import Foundation

    // The « Pelotons »: head to head, a pack's passing or a range's exit can move many rows of the
    // standings in the same update, far more than the four or so objects the eye tracks at once
    // (Pylyshyn & Storm 1988), fewer still when they look alike and pass close (Alvarez & Franconeri
    // 2007). Each mockup is the « repli »'s board, `croisements-marques`' motion and marks, with one
    // rule of its own for an update that moves more.

    /// How a « Pelotons » mockup brings the board to the race's order.
    enum LabPackStyle: String, CaseIterable {
        /// `croisements-marques` on the board, the reference: every row moved travels, all at once.
        case reference
        /// At most `LabPackPlanner.cap` rows travel to their new place, the reader's first; the others
        /// fade out of theirs and in at the new one, the rows between closing up.
        case cap
        /// The rows on screen travel, however many; a row that comes from or goes off screen fades.
        case screen
        /// Packs as cycling shows them, a header over each with its gap; a move inside a pack is no
        /// news, unmarked, a change of pack marked.
        case groups
        /// Past `LabPackPlanner.cap` rows moved, none travels: the board fades to its new order and a
        /// line over it says what changed.
        case summary
    }

    /// One update of the board in a « Pelotons » mockup.
    struct LabPackMove: Equatable {
        let order: [String]
        /// The rows that slide to their new place, across the others.
        let travelling: [String]
        /// The rows that fade out of their place and in at the new one, the others closing up.
        let fading: [String]
        /// The rows whose place on screen changes, those moved and those that make room.
        let sliding: Int

        /// Every row taken out of its place and put back elsewhere.
        var moved: [String] { travelling + fading }
    }

    enum LabPackPlanner {
        /// The most rows an update sets travelling: under the four or so the eye tracks, since the
        /// rows look alike, pass close and fast.
        static let cap = 3

        /// The move from `old` to `new` in `style`. `favorites` travel first, then the rows whose two
        /// places are within `visible`, then the highest; `visible` is where the reader looks, by place.
        static func move(
            from old: [String], to new: [String], style: LabPackStyle, favorites: Set<String> = [],
            visible: Range<Int>
        ) -> LabPackMove {
            let moved = LabCrossingPlanner.moved(from: old, to: new)
            let sliding = LabCrossingPlanner.sliding(from: old, to: new).count
            let before = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1, $0) })
            let after = Dictionary(uniqueKeysWithValues: new.enumerated().map { ($1, $0) })
            func seen(_ bib: String) -> Bool {
                guard let from = before[bib], let to = after[bib] else { return false }
                return visible.contains(from) && visible.contains(to)
            }
            switch style {
            case .reference, .groups:
                return LabPackMove(order: new, travelling: moved, fading: [], sliding: sliding)
            case .summary:
                let many = moved.count > cap
                return LabPackMove(
                    order: new, travelling: many ? [] : moved, fading: many ? moved : [], sliding: sliding)
            case .screen:
                let travelling = moved.filter { seen($0) || favorites.contains($0) }
                return LabPackMove(
                    order: new, travelling: travelling, fading: moved.filter { !travelling.contains($0) },
                    sliding: sliding)
            case .cap:
                let ranked = moved.enumerated().sorted { a, b in
                    let keyA = (favorites.contains(a.element) ? 0 : 1, seen(a.element) ? 0 : 1, a.offset)
                    let keyB = (favorites.contains(b.element) ? 0 : 1, seen(b.element) ? 0 : 1, b.offset)
                    return keyA < keyB
                }
                .map(\.element)
                let travelling = Set(ranked.prefix(cap))
                return LabPackMove(
                    order: new, travelling: moved.filter { travelling.contains($0) },
                    fading: moved.filter { !travelling.contains($0) }, sliding: sliding)
            }
        }

        // MARK: - Packs

        /// A row as the packs read it: the last point its team passed, its time there and at the
        /// points before, and whether its athlete is on the range or the penalty loop.
        struct Row {
            let bib: String
            /// The index of the last point passed, in the race's.
            let point: Int?
            /// The team's time at each point passed, by index.
            let times: [Int: Duration]
            /// Between the range's arrival and the way out past the penalty loop.
            let shooting: Bool
            let out: Bool
        }

        /// A pack of the board: consecutive rows a few seconds apart at the last point they share.
        struct Pack: Equatable {
            enum Kind: Equatable {
                /// On the course; its first row's gap to the leader there, the leader's pack's `nil`.
                case course(gap: Duration?)
                /// On the range or the penalty loop.
                case range
                case out
            }

            let kind: Kind
            let bibs: [String]
        }

        /// Within this of the row ahead at the last point both passed, a row is in its pack: about
        /// ten metres, a ski's length or two behind.
        static let packGap = Duration.seconds(2)

        /// The board's rows, in order, cut into packs.
        static func packs(of rows: [Row]) -> [Pack] {
            var packs: [Pack] = []
            var leaderTimes: [Int: Duration] = [:]
            for row in rows {
                for (point, time) in row.times where leaderTimes[point].map({ time < $0 }) ?? true {
                    leaderTimes[point] = time
                }
            }
            var previous: Row?
            for row in rows {
                let kind: Pack.Kind
                if row.out {
                    kind = .out
                } else if row.shooting {
                    kind = .range
                } else {
                    let gap = row.point.flatMap { point in
                        row.times[point].flatMap { time in leaderTimes[point].map { time - $0 } }
                    }
                    kind = .course(gap: gap.flatMap { $0 > .zero ? $0 : nil })
                }
                let joins: Bool
                switch (packs.last?.kind, kind) {
                case (.out, .out), (.range, .range):
                    joins = true
                case (.course, .course):
                    // The gap at the last point the row passed, which the one ahead passed too.
                    joins =
                        previous.flatMap { ahead in
                            row.point.flatMap { point in
                                guard let mine = row.times[point], let theirs = ahead.times[point] else { return nil }
                                return mine - theirs <= packGap
                            }
                        } ?? false
                default:
                    joins = false
                }
                if joins, let last = packs.popLast() {
                    packs.append(Pack(kind: last.kind, bibs: last.bibs + [row.bib]))
                } else {
                    packs.append(Pack(kind: kind, bibs: [row.bib]))
                }
                previous = row
            }
            return packs
        }

        /// Whether a row left its pack: for one of another kind, or for one without any of its rows.
        static func changesPack(from old: Set<String>, to new: Set<String>) -> Bool {
            let kinds = Set(["#course", "#range", "#out"])
            return old.intersection(kinds) != new.intersection(kinds)
                || old.subtracting(kinds).isDisjoint(with: new.subtracting(kinds))
        }

        /// Each row's pack: its kind, « range », « out » or « course », then its other rows; two rows
        /// share a pack while they share one of these.
        static func mates(_ packs: [LabPackPlanner.Pack]) -> [String: Set<String>] {
            var mates: [String: Set<String>] = [:]
            for pack in packs {
                let kind =
                    switch pack.kind {
                    case .course: "#course"
                    case .range: "#range"
                    case .out: "#out"
                    }
                for bib in pack.bibs { mates[bib] = Set(pack.bibs).subtracting([bib]).union([kind]) }
            }
            return mates
        }

        /// The rows of `race`, by bib, as `packs` reads them: a relay team's legs together.
        static func rows(of race: LiveRace, order: [String], course: LabCourse) -> [Row] {
            let pointIndex = Dictionary(uniqueKeysWithValues: race.points.enumerated().map { ($1.id, $0) })
            let teams = Dictionary(grouping: race.athletes) { course.team(of: $0) }
            return order.map { bib in
                let athletes = teams[bib] ?? []
                var times: [Int: Duration] = [:]
                for athlete in athletes {
                    for passing in athlete.passings {
                        if let index = pointIndex[passing.point] { times[index] = passing.time }
                    }
                }
                // The leg under way: its shootings begun against the ranges it passed.
                let shooting = athletes.contains { athlete in
                    athlete.irm == nil
                        && athlete.shootings.count
                            > athlete.passings.count { passing in
                                race.points.first { $0.id == passing.point }?.kind == .shooting
                            }
                }
                return Row(
                    bib: bib, point: times.keys.max(), times: times, shooting: shooting,
                    out: athletes.contains { $0.irm != nil })
            }
        }
    }
#endif
