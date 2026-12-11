import Foundation
import Testing

@testable import Biathlon

/// What VoiceOver says of an interval start's standings at the point held, in each language the app
/// ships: a later point with times, and new times told in words.
struct HeldPointWordsTests {
    @Test(arguments: [
        ("en", "New times: Shooting 2"),
        ("fr", "Nouveaux temps : Shooting 2"),
        ("de", "Neue Zeiten: Shooting 2"),
    ])
    func tellsALaterPointWithTimes(language: String, words: String) {
        var resource = LocalizedStringResource.newTimes(at: "Shooting 2")
        resource.locale = Locale(identifier: language)
        #expect(String(localized: resource) == words)
    }

    /// After a silence of the feed, how long it was, as the system says a duration: "1 minute, 5
    /// seconds", its spaces as the language has them.
    @Test(
        arguments: [
            ("en", 1, nil, "Shooting 2: 1 new time"),
            ("en", 4, 30, "Shooting 2: 4 new times in "),
            ("fr", 1, nil, "Shooting 2 : 1 nouveau temps"),
            ("fr", 6, 65, "Shooting 2 : 6 nouveaux temps en "),
            ("de", 1, nil, "Shooting 2: 1 neue Zeit"),
            ("de", 4, 30, "Shooting 2: 4 neue Zeiten in "),
        ] as [(String, Int, TimeInterval?, String)])
    func tellsNewTimesInWords(language: String, count: Int, silence: TimeInterval?, words: String) {
        let locale = Locale(identifier: language)
        let resource = LocalizedStringResource.newTimes(count, at: "Shooting 2", after: silence, locale: locale)
        let spoken = silence.map {
            Duration.seconds($0).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
        }
        #expect(String(localized: resource) == words + (spoken ?? ""))
    }

    @Test(arguments: [
        ("en", "BØ J., rank 1"),
        ("fr", "BØ J., rang 1"),
        ("de", "BØ J., Platz 1"),
    ])
    func namesTheStandout(language: String, words: String) {
        var resource = LocalizedStringResource.ranked("BØ J.", rank: 1)
        resource.locale = Locale(identifier: language)
        #expect(String(localized: resource) == words)
    }
}
