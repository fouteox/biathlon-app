import CoreGraphics
import Testing

@testable import Biathlon

/// The folded track's layout: dots stacked three rows high at most, packs in numbered pills, names that
/// never cover one another, and the glide from one estimate to the next.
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

    /// Six dots within a dot's width make a pack; five stay dots, unless they were a pack already. The
    /// favourites and the athlete tapped stay dots on it.
    @Test func packsSixTogetherAndKeepsAPackUntilItClearlyBreaksUp() throws {
        let six = (1...6).map { Self.dot(String($0), x: 100 + CGFloat($0), favorite: $0 == 2) }
        let pack = try #require(TrackFrame.packs(of: six, selection: "3", previous: []).first)
        #expect(pack.members.count == 6)
        #expect(pack.hidden == ["1", "4", "5", "6"])

        let five = Array(six.prefix(5))
        #expect(TrackFrame.packs(of: five, selection: nil, previous: []).isEmpty)
        #expect(TrackFrame.packs(of: five, selection: nil, previous: [pack.members]).count == 1)
        let apart = five.enumerated().map { Self.dot($1.id, x: 100 + CGFloat($0) * 20) }
        #expect(TrackFrame.packs(of: apart, selection: nil, previous: [pack.members]).isEmpty)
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
        #expect(!labels[0].frame.insetBy(dx: 1, dy: 1).intersects(labels[1].frame))
        #expect(labels.allSatisfy { geometry.labelBounds.contains($0.frame) })
        #expect(place() == labels)
    }
}
