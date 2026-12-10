import BiathlonKit
import Foundation
import SwiftData
import Testing

@testable import Biathlon

struct FavoriteTests {
    private static func container() throws -> ModelContainer {
        try ModelContainer(for: Favorite.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }

    @Test func togglingAddsTheFavoriteThenRemovesIt() throws {
        let container = try Self.container()
        let context = container.mainContext

        context.toggleFavorite(.athlete, key: "BTFRA21003199601", name: "Julia Simon", nation: "FRA")
        let added = try context.fetch(FetchDescriptor<Favorite>())
        #expect(added.map(\.key) == ["BTFRA21003199601"])
        #expect(added.map(\.kind) == [.athlete])

        context.toggleFavorite(.athlete, key: "BTFRA21003199601", name: "Julia Simon", nation: "FRA")
        #expect(try context.fetch(FetchDescriptor<Favorite>()).isEmpty)
    }

    @Test func aNationAndAnAthleteWithTheSameKeyAreDistinct() throws {
        let container = try Self.container()
        let context = container.mainContext

        context.toggleFavorite(.nation, key: "FRA", name: "France")
        context.toggleFavorite(.athlete, key: "FRA", name: "Homonym")

        let kinds = try context.fetch(FetchDescriptor<Favorite>()).compactMap(\.kind)
        #expect(Set(kinds) == [.nation, .athlete])
    }

    /// A kind saved by a newer version isn't taken for an athlete.
    @Test func aFavoriteOfAnUnknownKindIsLeftOut() {
        let favorite = Favorite(kind: .athlete, key: "BTFRA21003199601", name: "Julia Simon")
        favorite.kindRaw = "team"

        #expect(favorite.kind == nil)
        let favorites = FavoriteSet([favorite])
        #expect(favorites.athleteIDs.isEmpty)
        #expect(favorites.nations.isEmpty)
    }

    /// Julia Simon's profile, as `CISBios` gives it.
    @Test func followsTheProfileGender() throws {
        let bio = try JSONDecoder().decode(
            AthleteBio.self,
            from: Data(#"{"IBUId":"BTFRA20910199601","FullName":"Julia SIMON","NAT":"FRA","GenderId":"W"}"#.utf8))
        let favorite = Favorite(kind: .athlete, key: bio.id, name: "Julia Simon")

        favorite.update(from: bio)

        #expect(favorite.gender == .woman)
        #expect(favorite.title == "Julia SIMON")
    }

    /// Romania saved under `ROM`, from an athlete of the time, before its screen opened on `ROU`.
    @Test func aNationSavedUnderAFormerCodeMovesToTheCodeOfToday() throws {
        let container = try Self.container()
        let context = container.mainContext
        let romania = Favorite(kind: .nation, key: "ROM", name: "ROM", nation: "ROM")
        let addedAt = romania.addedAt
        context.insert(romania)
        context.insert(Favorite(kind: .nation, key: "URS", name: "URS", nation: "URS"))
        context.insert(Favorite(kind: .athlete, key: "BTROM00000000001", name: "An athlete of the time", nation: "ROM"))

        context.moveNationsToCurrentCodes()
        context.moveNationsToCurrentCodes()

        let nations = try context.fetch(FetchDescriptor<Favorite>()).filter { $0.kind == .nation }
        #expect(Set(nations.map(\.key)) == ["ROU", "URS"])
        let moved = try #require(nations.first { $0.key == "ROU" })
        #expect(moved.nation == "ROU")
        #expect(moved.addedAt == addedAt)
        #expect(FavoriteSet(try context.fetch(FetchDescriptor<Favorite>())).nations == ["ROU", "URS"])
        // An athlete keeps the nation of the profile, which `update(from:)` follows.
        let athlete = try context.fetch(FetchDescriptor<Favorite>()).first { $0.kind == .athlete }
        #expect(athlete?.key == "BTROM00000000001")
        #expect(athlete?.nation == "ROM")
    }

    /// Romania saved under both codes, the second from its screen after the first no longer showed
    /// as saved there: one favorite, at the place of the earlier.
    @Test func aNationSavedUnderBothCodesIsKeptOnce() throws {
        let container = try Self.container()
        let context = container.mainContext
        let earlier = Date(timeIntervalSinceReferenceDate: 0)
        let former = Favorite(kind: .nation, key: "ROM", name: "ROM", nation: "ROM")
        former.addedAt = earlier
        context.insert(former)
        context.insert(Favorite(kind: .nation, key: "ROU", name: "Romania", nation: "ROU"))

        context.moveNationsToCurrentCodes()

        let favorites = try context.fetch(FetchDescriptor<Favorite>())
        #expect(favorites.map(\.key) == ["ROU"])
        #expect(favorites.first?.addedAt == earlier)
    }

    /// A team added from a profile is saved under its code, from the standings under the
    /// IBU's English name: both read in the app's language.
    @Test func aNationReadsInTheAppLanguage() {
        #expect(Favorite(kind: .nation, key: "FRA", name: "FRA").title == Nation.localizedName("FRA"))
        #expect(Favorite(kind: .nation, key: "NOR", name: "Norway").title == Nation.localizedName("NOR"))
    }
}
