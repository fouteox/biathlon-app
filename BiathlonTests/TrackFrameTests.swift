import CoreGraphics
import Testing

@testable import Biathlon

/// The track's layout: folded, dots stacked three rows high at most, packs in numbered pills; unfolded, a
/// line for each lap, its own packs; names that never cover nor touch one another, and the glide from one
/// estimate to the next.
struct TrackFrameTests {
    static func dot(_ id: String, x: CGFloat, row: Int = 0, favorite: Bool = false) -> TrackDot {
        TrackDot(
            id: id, point: CGPoint(x: x, y: TrackGeometry.lineY - CGFloat(row) * TrackGeometry.rowSpacing),
            favorite: favorite, leader: false, estimated: true)
    }

    /// Dots that would overlap stack, three rows at most, the favourites on top of their stack.
    @Test func stacksDotsThreeRowsHighTheFavouritesOnTop() {
        let rows = TrackFrame.rows([("1", 100, false), ("2", 101, true), ("3", 102, false), ("4", 103, false)])
        #expect(rows["1"] == 0)
        #expect(rows["3"] == 1)
        #expect(rows["4"] == 2)
        // The favourite last, on top, where the rows end.
        #expect(rows["2"] == 2)
        #expect(TrackFrame.rows([("1", 100, false), ("2", 120, false)]) == ["1": 0, "2": 0])
    }

    /// More dots within a dot's width than its three rows hold make a pack; three stay dots. A pack
    /// spread over two dots' widths stays one while it was one already, until clearly apart. The
    /// favourites and the athlete tapped stay dots on it.
    @Test func packsMoreThanTheRowsHoldAndKeepsAPackUntilItClearlyBreaksUp() throws {
        let six = (1...6).map { Self.dot(String($0), x: 100 + CGFloat($0), favorite: $0 == 2) }
        let pack = try #require(TrackFrame.packs(of: six, selection: "3", previous: []).first)
        #expect(pack.members.count == 6)
        #expect(pack.hidden == ["1", "4", "5", "6"])
        #expect(TrackFrame.packs(of: Array(six.prefix(3)), selection: nil, previous: []).isEmpty)

        let spread = (0..<5).map { Self.dot(String($0 + 1), x: 100 + CGFloat($0) * 3) }
        #expect(TrackFrame.packs(of: spread, selection: nil, previous: []).isEmpty)
        #expect(TrackFrame.packs(of: spread, selection: nil, previous: [pack.members]).count == 1)
        let apart = spread.enumerated().map { Self.dot($1.id, x: 100 + CGFloat($0) * 20) }
        #expect(TrackFrame.packs(of: apart, selection: nil, previous: [pack.members]).isEmpty)
    }

    /// Four on one range, where three rows would put the fourth on the third: a pill of four, the
    /// favourite and the athlete tapped on it a dot's width apart rather than on one another. Three
    /// there stay three dots, one above the other.
    @Test func foldsFourOnOneRangeAndSpreadsThoseOnTheirPill() throws {
        let four = (1...4).map { Self.dot(String($0), x: 150, favorite: $0 == 2) }
        let packs = TrackFrame.packs(of: four, selection: "3", previous: [])
        let pack = try #require(packs.first)
        #expect(packs.count == 1)
        #expect(pack.members == ["1", "2", "3", "4"])
        #expect(pack.hidden == ["1", "4"])
        let drawn = Dictionary(TrackFrame.dots(four, on: packs).map { ($0.id, $0) }) { first, _ in first }
        let favorite = try #require(drawn["2"]?.point)
        let tapped = try #require(drawn["3"]?.point)
        #expect(abs(favorite.x - tapped.x) >= TrackGeometry.rowSpacing)
        #expect((favorite.x + tapped.x) / 2 == 150)
        #expect(favorite.y == tapped.y)

        let rows = TrackFrame.rows((1...3).map { (String($0), CGFloat(150), false) })
        #expect(Set(rows.values) == [0, 1, 2])
        #expect(TrackFrame.packs(of: Array(four.prefix(3)), selection: nil, previous: []).isEmpty)
    }

    /// On a pack, the leader and the favourites ride its top row, over its count rather than across it,
    /// wherever they were in the stack; the others are the pill.
    @Test func raisesTheLeaderAndTheFavouritesOnAPackOverItsCount() throws {
        var dots = (1...6).map { Self.dot(String($0), x: 100 + CGFloat($0), favorite: $0 == 2) }
        // The leader a little ahead, alone on the line where it is.
        dots.append(
            TrackDot(
                id: "7", point: CGPoint(x: 112, y: TrackGeometry.lineY), favorite: false, leader: true, estimated: true)
        )
        let packs = TrackFrame.packs(of: dots, selection: nil, previous: [])
        #expect(try #require(packs.first).members.count == 7)
        let drawn = Dictionary(TrackFrame.dots(dots, on: packs).map { ($0.id, $0) }) { first, _ in first }
        let topRow = TrackGeometry.lineY - 2 * TrackGeometry.rowSpacing
        #expect(drawn["7"]?.point == CGPoint(x: 112, y: topRow))
        #expect(drawn["2"]?.point.y == topRow)
        #expect(drawn["7"]?.opacity == 1)
        #expect(drawn["1"]?.opacity == 0)
        #expect(drawn["1"]?.point.y == TrackGeometry.lineY)
    }

    /// Halfway to the next estimate, a dot is halfway there, one coming half shown, one going half gone.
    @Test func glidesHalfwayAtHalfTheInterval() {
        var before = TrackFrame()
        before.dots = [Self.dot("1", x: 100), Self.dot("2", x: 50)]
        var after = TrackFrame()
        after.dots = [Self.dot("1", x: 110), Self.dot("3", x: 10)]
        let halfway = after.glided(from: before, share: 0.5)
        let dots = Dictionary(halfway.dots.map { ($0.id, $0) }) { first, _ in first }
        #expect(dots["1"]?.point.x == 105)
        #expect(dots["1"]?.opacity == 1)
        #expect(dots["3"]?.opacity == 0.5)
        #expect(dots["2"]?.opacity == 0.5)
        #expect(after.glided(from: before, share: 1) == after)
    }

    /// The names of dots side by side stand apart, within the room above the dots, the one that was
    /// there before kept there.
    @Test func placesNamesApartAboveTheDots() {
        let geometry = TrackGeometry(width: 360, totalKm: 10)
        let dots = [Self.dot("1", x: 180), Self.dot("2", x: 184, row: 1, favorite: true)]
        let memory = TrackLabelMemory()
        func place() -> [TrackLabel] {
            TrackLabelPlacer.labels(
                for: dots.map { ($0, TrackLabelText(name: "NAME \($0.id).", favorite: $0.favorite, leader: false)) },
                among: dots, in: geometry.labelBounds, memory: memory
            ) { _ in CGSize(width: 70, height: 16) }
        }
        let labels = place()
        #expect(labels.count == 2)
        #expect(!TrackLabelPlacer.crowds(labels[0].frame, labels[1].frame))
        #expect(labels.allSatisfy { geometry.labelBounds.contains($0.frame) })
        #expect(place() == labels)
    }

    /// A name placed first never keeps the only place left to the next: the athlete tapped just behind
    /// the leader, whose name runs to the end of the track, both names stand clear, each still tied to
    /// its dot without crossing the other.
    @Test func keepsTheNameTappedClearOfTheLeadersAtTheEnd() {
        let geometry = TrackGeometry(width: 330, totalKm: 10)
        let tapped = Self.dot("1", x: 216)
        let leader = TrackDot(
            id: "2", point: CGPoint(x: 245, y: TrackGeometry.lineY - TrackGeometry.rowSpacing), favorite: false,
            leader: true, estimated: true)
        let dots = [
            tapped, leader, Self.dot("3", x: 212, row: 2), Self.dot("4", x: 224, row: 2), Self.dot("5", x: 230, row: 1),
            Self.dot("6", x: 236),
        ]
        let labels = TrackLabelPlacer.labels(
            for: [
                (tapped, TrackLabelText(name: "DUVERNAY L.", favorite: false, leader: false)),
                (leader, TrackLabelText(name: "VANGEN A.", favorite: false, leader: true)),
            ],
            among: dots, in: geometry.labelBounds, memory: TrackLabelMemory()
        ) { $0.leader ? CGSize(width: 81, height: 14) : CGSize(width: 74, height: 14) }
        Self.expectClear(labels, tiedTo: dots)
    }

    /// Two names over dots side by side on a pack's top row stand either side, apart rather than end to
    /// end, which would read as one, nor one over the other, tied across it.
    @Test func setsTwoNamesOverOnePlaceEitherSide() {
        let geometry = TrackGeometry(width: 360, totalKm: 10)
        let top = TrackGeometry.lineY - 2 * TrackGeometry.rowSpacing
        let leader = TrackDot(id: "1", point: CGPoint(x: 180, y: top), favorite: false, leader: true, estimated: true)
        let favorite = TrackDot(id: "2", point: CGPoint(x: 178, y: top), favorite: true, leader: false, estimated: true)
        let labels = TrackLabelPlacer.labels(
            for: [
                (leader, TrackLabelText(name: "MARTEL H.", favorite: false, leader: true)),
                (favorite, TrackLabelText(name: "VANGEN A.", favorite: true, leader: false)),
            ],
            among: [leader, favorite], in: geometry.labelBounds, memory: TrackLabelMemory()
        ) { _ in CGSize(width: 80, height: 14) }
        Self.expectClear(labels, tiedTo: [leader, favorite])
    }

    /// Unfolded, a dot that changes lap fades out of the one line and into the other, rather than glide
    /// back across the card; along its line, it glides.
    @Test func fadesADotOntoTheNextLapRatherThanGlideAcross() {
        let geometry = TrackLapsGeometry(width: 330, lead: 40, laps: 3, lapKm: 3.3)
        func dot(_ id: String, km: Double, lap: Int) -> TrackDot {
            TrackDot(
                id: id, point: CGPoint(x: geometry.x(inLap: km), y: geometry.baseline(lap)), favorite: false,
                leader: false, estimated: true, radius: TrackLapsGeometry.radius, line: lap)
        }
        var before = TrackFrame()
        before.dots = [dot("1", km: 3.2, lap: 1), dot("2", km: 1, lap: 2)]
        var after = TrackFrame()
        after.dots = [dot("1", km: 0.1, lap: 2), dot("2", km: 1.2, lap: 2)]
        let halfway = after.glided(from: before, share: 0.5)
        let one = halfway.dots.filter { $0.id == "1" }
        #expect(one.count == 2)
        #expect(one.allSatisfy { $0.opacity == 0.5 })
        #expect(Set(one.map(\.point)) == Set([before.dots[0].point, after.dots[0].point]))
        let two = halfway.dots.filter { $0.id == "2" }
        #expect(two.map(\.point.x) == [(before.dots[1].point.x + after.dots[1].point.x) / 2])
        #expect(two.map(\.opacity) == [1])
    }

    /// Unfolded, a pack belongs to its lap's line: the same group a lap on is a new pack there, fading
    /// in rather than gliding down from the line above, where the one it was fades out.
    @Test func keepsAPackToItsLapsLine() throws {
        let geometry = TrackLapsGeometry(width: 330, lead: 40, laps: 3, lapKm: 3.3)
        func packs(lap: Int, km: Double) -> [TrackPack] {
            let group = (1...6).map { id in
                TrackDot(
                    id: String(id), point: CGPoint(x: geometry.x(inLap: km) + CGFloat(id), y: geometry.baseline(lap)),
                    favorite: false, leader: false, estimated: true, radius: TrackLapsGeometry.radius, line: lap)
            }
            return TrackFrame.packs(of: group, on: geometry.line(lap), selection: nil, previous: [])
        }
        var before = TrackFrame()
        before.packs = packs(lap: 1, km: 3.2)
        var after = TrackFrame()
        after.packs = packs(lap: 2, km: 0.1)
        let was = try #require(before.packs.first)
        let now = try #require(after.packs.first)
        #expect(was.line.lap == 1)
        #expect(now.line.lap == 2)
        let halfway = after.glided(from: before, share: 0.5)
        #expect(halfway.packs.count == 2)
        let coming = try #require(halfway.packs.first { $0.line.lap == 2 })
        #expect(coming.minX == now.minX)
        #expect(coming.opacity == 0.5)
        let going = try #require(halfway.packs.first { $0.line.lap == 1 })
        #expect(going.minX == was.minX)
        #expect(going.opacity == 0.5)
    }

    /// However many shoot on one range, each stands apart in its block, clear of the range's mark, of
    /// the dots riding its penalty loop beneath, of the lap above's loop or, over the first lap, of the
    /// count of those yet to start, and within the card: thirty there on a mass start's first range,
    /// and on a later one, closer to the lap above. A few as large as on the line, a column of three
    /// where there is room; past what the room holds at the smallest, each still in its own place.
    @Test func standsEveryShooterApartOnACrowdedRange() {
        let geometry = TrackLapsGeometry(width: 330, lead: 40, laps: 5, lapKm: 3)
        func expectWithinTheRoom(_ block: (radius: CGFloat, points: [CGPoint]), at lap: Int) {
            let extent = block.points.reduce(CGRect.null) { extent, point in
                extent.union(
                    CGRect(
                        x: point.x - block.radius, y: point.y - block.radius, width: 2 * block.radius,
                        height: 2 * block.radius))
            }
            let above = lap > 1 ? geometry.penaltyLoop(lap - 1).maxY : geometry.waitingFrame.maxY
            #expect(extent.minY >= above + 1, "\(extent)")
            #expect(extent.maxY <= geometry.penaltyLoop(lap).minY - TrackLapsGeometry.radius, "\(extent)")
            #expect(extent.minX >= geometry.range(lap).x + 8, "\(extent)")
            #expect(extent.maxX <= geometry.width, "\(extent)")
        }
        for lap in [1, 3] {
            let block = geometry.block(30, at: lap)
            #expect(block.points.count == 30)
            #expect(block.radius >= TrackLapsGeometry.smallest)
            for (index, point) in block.points.enumerated() {
                for other in block.points[(index + 1)...] {
                    #expect(hypot(point.x - other.x, point.y - other.y) >= 2 * block.radius, "\(point) \(other)")
                }
            }
            expectWithinTheRoom(block, at: lap)
        }

        let few = geometry.block(3, at: 3)
        #expect(few.radius == TrackLapsGeometry.radius)
        #expect(Set(few.points.map(\.x)).count == 2)
        let sprint = TrackLapsGeometry(width: 330, lead: 40, laps: 3, lapKm: 3.3)
        let column = sprint.block(3, at: 2)
        #expect(column.radius == TrackLapsGeometry.radius)
        #expect(column.points.allSatisfy { $0.x == sprint.range(2).x + 14 })
        #expect(
            column.points.map(\.y) == [0, 1, 2].map { column.points[0].y - CGFloat($0) * TrackLapsGeometry.rowSpacing })

        let past = geometry.block(60, at: 3)
        #expect(past.radius == TrackLapsGeometry.smallest)
        #expect(Set(past.points.map { [$0.x, $0.y] }).count == 60)
        expectWithinTheRoom(past, at: 3)
    }

    /// Unfolded, a name stacks over the dots of its own lap's line, not over those of the lap above,
    /// and stays clear of the course's marks.
    @Test func namesADotOverItsOwnLapsLine() throws {
        let geometry = TrackLapsGeometry(width: 330, lead: 40, laps: 3, lapKm: 3.3)
        let x = geometry.x(inLap: 1.5)
        let named = TrackDot(
            id: "1", point: CGPoint(x: x, y: geometry.baseline(2)), favorite: true, leader: false, estimated: true,
            radius: TrackLapsGeometry.radius, line: 2)
        let above = (0...3).map { row in
            TrackDot(
                id: "\(row + 10)",
                point: CGPoint(x: x, y: geometry.baseline(1) - CGFloat(row) * TrackLapsGeometry.rowSpacing),
                favorite: false, leader: false, estimated: true, radius: TrackLapsGeometry.radius, line: 1)
        }
        let labels = TrackLabelPlacer.labels(
            for: [(named, TrackLabelText(name: "MARTEL H.", favorite: true, leader: false))], among: [named] + above,
            in: CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height), avoiding: geometry.markers,
            memory: TrackLabelMemory(), stack: { geometry.stack($0.line) },
            below: { geometry.baseline($0.line) + 7 }, measure: { _ in CGSize(width: 70, height: 14) })
        let frame = try #require(labels.first).frame
        #expect(labels.count == 1)
        // Between the two lines, nearer its own: not above the first lap's stack.
        #expect(frame.minY > geometry.baseline(1), "\(frame)")
        #expect(frame.maxY < geometry.baseline(2), "\(frame)")
        #expect(!geometry.markers.contains { $0.intersects(frame) }, "\(frame)")
    }

    /// Two names, apart, neither tied to its dot across the other.
    static func expectClear(_ labels: [TrackLabel], tiedTo dots: [TrackDot]) {
        #expect(labels.count == 2)
        #expect(!TrackLabelPlacer.crowds(labels[0].frame, labels[1].frame), "\(labels.map(\.frame))")
        for label in labels {
            guard let dot = dots.first(where: { $0.id == label.id }),
                let other = labels.first(where: { $0.id != label.id }),
                let tie = TrackLabelPlacer.tie(from: dot.point, radius: TrackGeometry.radius, to: label.frame)
            else { continue }
            #expect(!TrackLabelPlacer.segment(tie, crosses: other.frame), "\(labels.map(\.frame))")
        }
    }
}
