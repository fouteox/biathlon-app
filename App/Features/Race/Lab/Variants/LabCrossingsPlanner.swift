#if DEBUG
    import Foundation

    /// How a crossings mockup brings the rows on screen to the race's order when an update moves
    /// several of them at once, as a mass start's pack or a relay's does at a timing point.
    enum LabCrossingStyle: String, CaseIterable {
        /// Every move of an update in one slide.
        case together
        /// One row after the other, from the top, all set off within `budget`.
        case cascade
        /// As `together`, each row moved marked a moment with the places it gained or lost.
        case marked
        /// The order held while it keeps changing, then every move in one slide, the rows marked.
        case window
        /// `LabReorder`'s, for the measures: a single row slides, more take their places at once.
        case single
        /// `labStepped`'s, for the measures: one row after the other, up to two seconds in all.
        case stepped

        /// How long one slide lasts, in seconds of the reader's.
        var slide: TimeInterval {
            switch self {
            case .together, .marked, .window: 0.35
            case .cascade, .single: 0.3
            case .stepped: 0.25
            }
        }

        /// Whether the rows moved show the places they gained or lost a moment.
        var marks: Bool { self == .marked || self == .window }
    }

    /// One change of the rows on screen.
    struct LabCrossingPhase {
        enum Motion: Equatable {
            /// The first order, or other rows: in place at once, as a screen opens.
            case first
            /// The rows slide to their places.
            case slide(TimeInterval)
            /// Under Reduce Motion: in place at once, the rows moved fading in.
            case fade
            /// In place at once, with nothing to tell the reader: what the mockups avoid.
            case jump
        }

        /// When it begins, in seconds of the reader's clock.
        let start: TimeInterval
        let order: [String]
        /// The rows taken out of their place and put back elsewhere, the others making room.
        let moved: [String]
        let motion: Motion

        /// When its slide is over.
        var end: TimeInterval {
            if case .slide(let duration) = motion { return start + duration }
            return start
        }
    }

    /// Plans the phases that bring the rows on screen to each order the race gives, in the style
    /// asked. Its clock is the caller's: the mockups pass the reader's, the measures a simulated one.
    struct LabCrossingPlanner {
        let style: LabCrossingStyle
        /// The order the last phase begun left on screen.
        private(set) var shown: [String] = []
        /// The phases still to begin, in order.
        private(set) var pending: [LabCrossingPhase] = []
        /// When the order `window` holds first fell behind the race's.
        private var heldSince: TimeInterval?

        /// The longest a cascade takes to set off every row of an update.
        static let budget: TimeInterval = 0.6
        /// Between two rows of a cascade, at most and at least.
        static let stagger: ClosedRange<TimeInterval> = 0.05...0.12
        /// How long `window` waits for the order to stop changing, and the longest it holds it.
        static let quiet: TimeInterval = 1.2
        static let longest: TimeInterval = 2.5

        init(style: LabCrossingStyle) {
            self.style = style
        }

        /// The race's order at `now`: the phases to bring the rows there replace those pending.
        mutating func receive(_ target: [String], at now: TimeInterval, reduceMotion: Bool) {
            // At first, or for other rows: everything in place at once.
            guard !shown.isEmpty, Set(shown) == Set(target), shown.count == target.count else {
                pending = [LabCrossingPhase(start: now, order: target, moved: [], motion: .first)]
                heldSince = nil
                return
            }
            // A new update while a cascade still plays: what is left of it ends at once, in one slide, so
            // that the list is never more than an update behind.
            var from = shown
            var flushed: [LabCrossingPhase] = []
            if style == .cascade, let last = pending.last, !reduceMotion {
                let moved = Self.moved(from: shown, to: last.order)
                flushed = [LabCrossingPhase(start: now, order: last.order, moved: moved, motion: .slide(style.slide))]
                from = last.order
            }
            let steps = LabSteps.steps(from: LabShownRows(main: from), to: LabShownRows(main: target)).map(\.main)
            guard !steps.isEmpty else {
                pending = flushed
                if pending.isEmpty { heldSince = nil }
                return
            }
            let after = flushed.isEmpty ? now : now + Self.stagger.upperBound
            if reduceMotion {
                let start = style == .window ? holdUntil(now) : now
                pending = [
                    LabCrossingPhase(
                        start: start, order: target, moved: Self.moved(from: from, to: target), motion: .fade)
                ]
                return
            }
            pending = flushed + phases(steps, from: from, at: after, now: now)
        }

        /// Begins the first pending phase: the list shows its order from now on.
        mutating func begin() -> LabCrossingPhase? {
            guard !pending.isEmpty else { return nil }
            let phase = pending.removeFirst()
            shown = phase.order
            if pending.isEmpty { heldSince = nil }
            return phase
        }

        private mutating func holdUntil(_ now: TimeInterval) -> TimeInterval {
            let since = heldSince ?? now
            heldSince = since
            return min(now + Self.quiet, since + Self.longest)
        }

        /// The phases of `steps`, each a row moved, as the style plays them.
        private mutating func phases(
            _ steps: [[String]], from: [String], at start: TimeInterval, now: TimeInterval
        ) -> [LabCrossingPhase] {
            let target = steps.last ?? from
            let slide = LabCrossingPhase.Motion.slide(style.slide)
            switch style {
            case .together, .marked:
                return [
                    LabCrossingPhase(
                        start: start, order: target, moved: Self.moved(from: from, to: target), motion: slide)
                ]
            case .window:
                return [
                    LabCrossingPhase(
                        start: holdUntil(now), order: target, moved: Self.moved(from: from, to: target), motion: slide)
                ]
            case .single:
                let one = LabReorder.movesOneRow(from: from, to: target)
                return [
                    LabCrossingPhase(
                        start: start, order: target, moved: Self.moved(from: from, to: target),
                        motion: one ? slide : .jump)
                ]
            case .stepped:
                // As `LabSteppedRows` plays them: a quarter of a second apart, two seconds in all for many.
                let pause = min(0.25, max(0.06, 2 / Double(steps.count)))
                return Self.sequence(steps, from: from).enumerated().map { index, step in
                    LabCrossingPhase(
                        start: start + Double(index) * pause, order: step.order, moved: step.moved, motion: slide)
                }
            case .cascade:
                let sequence = Self.sequence(steps, from: from)
                return Self.spread(sequence, at: start, motion: slide)
            }
        }

        /// `steps` a stagger apart, the largest that sets them all off within the budget; those that
        /// don't fit join the last one.
        private static func spread(
            _ steps: [(order: [String], moved: [String])], at start: TimeInterval, motion: LabCrossingPhase.Motion
        ) -> [LabCrossingPhase] {
            guard steps.count > 1 else {
                return steps.map { LabCrossingPhase(start: start, order: $0.order, moved: $0.moved, motion: motion) }
            }
            let pause = min(stagger.upperBound, max(stagger.lowerBound, budget / Double(steps.count - 1)))
            let slots = min(steps.count, Int((budget / pause).rounded(.down)) + 1)
            return (0..<slots).map { index in
                let last = index == slots - 1
                let step = last ? steps[steps.count - 1] : steps[index]
                let moved = last ? steps[index...].flatMap(\.moved) : step.moved
                return LabCrossingPhase(
                    start: start + Double(index) * pause, order: step.order, moved: moved, motion: motion)
            }
        }

        /// Each step's order and the row it moved.
        static func sequence(_ steps: [[String]], from: [String]) -> [(order: [String], moved: [String])] {
            var previous = from
            return steps.map { step in
                defer { previous = step }
                return (step, moved(from: previous, to: step))
            }
        }

        /// The rows taken out and put back elsewhere from `old` to `new`, from the top of `new`: those
        /// out of the longest run that keeps its order.
        static func moved(from old: [String], to new: [String]) -> [String] {
            let position = Dictionary(uniqueKeysWithValues: new.enumerated().map { ($1, $0) })
            let kept = LabSteps.longestIncreasing(old.compactMap { position[$0] })
            return new.enumerated().filter { !kept.contains($0.offset) }.map(\.element)
        }

        /// The rows whose place on screen changes from `old` to `new`: those moved and those that make
        /// room for them.
        static func sliding(from old: [String], to new: [String]) -> Set<String> {
            let position = Dictionary(uniqueKeysWithValues: old.enumerated().map { ($1, $0) })
            return Set(new.enumerated().filter { position[$0.element] != $0.offset }.map(\.element))
        }
    }
#endif
