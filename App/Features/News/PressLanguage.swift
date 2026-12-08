import BiathlonKit
import SwiftUI

/// The language the press is read in, apart from the app's: picked with the globe of any press
/// screen and kept for all of them, the home screen's included. By default the reader's own, in
/// the order their settings give their languages.
enum PressLanguage: String, CaseIterable, Identifiable {
    case automatic
    case french = "fr"
    case german = "de"
    case english = "en"
    /// The three at once: their editions barely share an article, so the list is about three
    /// times longer (`NewsClient.headlines(about:in:)`).
    case all

    var id: Self { self }

    /// Where the choice is kept.
    static let storageKey = "pressLanguage"

    /// The one picked last, as a load reads it: the copy of the view that started the load may
    /// hold an older one.
    static var current: PressLanguage {
        UserDefaults.standard.string(forKey: storageKey).flatMap(Self.init) ?? .automatic
    }

    /// The languages a reader picks one of, in the order the menu lists them.
    static let languages: [PressLanguage] = [.french, .german, .english]

    /// The editions its articles come from. A picked language reads the edition of the reader's
    /// country when it has one: Switzerland's in German, Canada's in French.
    var editions: [NewsEdition] {
        let region = Locale.current.region?.identifier
        return switch self {
        case .automatic: [NewsEdition(preferring: Locale.preferredLanguages)]
        case .french, .german, .english: [NewsEdition(language: rawValue, region: region)]
        case .all: NewsEdition.languages.map { NewsEdition(language: $0, region: region) }
        }
    }

    /// How the menu names it. A language goes by its own name (`Deutsch`), as a reader looks for
    /// theirs in a list; the automatic choice says which one it reads.
    var title: Text {
        switch self {
        case .automatic: Text("Automatic · \(Self.ownName(of: editions[0].language))")
        case .french, .german, .english: Text(verbatim: Self.ownName(of: rawValue))
        case .all: Text("All languages")
        }
    }

    /// Where a list of the press comes from, in the app's language: `… in German.`
    var credit: Text {
        let locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        let names = editions.map { locale.localizedString(forLanguageCode: $0.language) ?? $0.language }
        return Text(
            "Headlines from Google News in \(names.formatted(.list(type: .and).locale(locale))). Each article opens on its outlet's site."
        )
    }

    /// `Français`, `Deutsch`, `English`.
    private static func ownName(of language: String) -> String {
        let locale = Locale(identifier: language)
        return locale.localizedString(forLanguageCode: language)?.capitalized(with: locale) ?? language
    }
}

/// The globe in the toolbar of a press screen, which picks the press's language for every one.
struct PressLanguageMenu: View {
    @AppStorage(PressLanguage.storageKey) private var language = PressLanguage.automatic

    var body: some View {
        Menu {
            Picker("Press language", selection: $language) {
                Section {
                    PressLanguage.automatic.title.tag(PressLanguage.automatic)
                }
                Section {
                    ForEach(PressLanguage.languages) { $0.title.tag($0) }
                    PressLanguage.all.title.tag(PressLanguage.all)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label("Press language", systemImage: "globe")
        }
    }
}

extension Loader<[Headline]> {
    /// The press in the language picked when the load starts, read from the store rather than a
    /// view's copy, unless another is picked while it loads: a pull to refresh started before
    /// would otherwise replace the new language's articles with the old's.
    func loadPress(_ fetch: (PressLanguage) async throws -> [Headline]) async {
        let language = PressLanguage.current
        await load({ try await fetch(language) }, unless: { PressLanguage.current != language })
    }
}

/// Below a list of the press: where it comes from, in which language.
struct PressCredit: View {
    @AppStorage(PressLanguage.storageKey) private var language = PressLanguage.automatic

    var body: some View {
        language.credit
    }
}
