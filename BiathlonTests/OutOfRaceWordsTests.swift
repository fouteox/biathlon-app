import Foundation
import Testing

@testable import Biathlon

/// What VoiceOver says as the reader learns who is out of a race being run, in each language the app
/// ships, agreeing with a woman where the language needs it.
struct OutOfRaceWordsTests {
    @Test(arguments: [
        ("en", "DNF", false, "DUVERNAY L. did not finish"),
        ("fr", "DNF", false, "DUVERNAY L. abandonne"),
        ("de", "DNF", false, "DUVERNAY L. gibt auf"),
        ("en", "LAP", true, "DUVERNAY L. is lapped"),
        ("fr", "LAP", false, "DUVERNAY L. est doublé"),
        ("fr", "LAP", true, "DUVERNAY L. est doublée"),
        ("de", "LAP", true, "DUVERNAY L. ist überrundet"),
        ("fr", "DSQ", true, "DUVERNAY L. est disqualifiée"),
        ("de", "DSQ", false, "DUVERNAY L. ist disqualifiziert"),
        ("fr", "DNS", true, "DUVERNAY L. ne prend pas le départ"),
        ("fr", "DNQ", false, "DUVERNAY L. est hors course"),
    ])
    func tellsWhoIsOut(language: String, irm: String, women: Bool, words: String) {
        var resource = LocalizedStringResource.outOfRaceNews(irm, name: "DUVERNAY L.", women: women)
        resource.locale = Locale(identifier: language)
        #expect(String(localized: resource) == words)
    }

    @Test(arguments: [
        ("en", 2, false, "2 athletes out of the race"),
        ("fr", 2, true, "2 athlètes hors course"),
        ("de", 2, false, "2 Athleten ausgeschieden"),
        ("de", 3, true, "3 Athletinnen ausgeschieden"),
        ("de", 1, true, "1 Athletin ausgeschieden"),
    ])
    func countsThemWhenSeveral(language: String, count: Int, women: Bool, words: String) {
        var resource = LocalizedStringResource.outOfRaceCount(count, women: women)
        resource.locale = Locale(identifier: language)
        #expect(String(localized: resource) == words)
    }
}
