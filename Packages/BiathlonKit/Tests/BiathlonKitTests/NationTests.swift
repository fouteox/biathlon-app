import Foundation
import Testing

@testable import BiathlonKit

struct NationTests {
    @Test(arguments: [("FRA", "🇫🇷"), ("GER", "🇩🇪"), ("SUI", "🇨🇭"), ("SLO", "🇸🇮"), ("nor", "🇳🇴"), ("AND", "🇦🇩"), ("KOS", "🇽🇰")])
    func iocCodesBecomeFlags(code: String, flag: String) {
        #expect(Nation.flag(code) == flag)
    }

    /// Greenland races in the World Cup (women's sprint, Le Grand-Bornand 2025) under an
    /// IBU code that isn't an IOC one.
    @Test func greenlandHasItsFlag() {
        #expect(Nation.flag("GRL") == "🇬🇱")
    }

    /// `AIN`, Individual Neutral Athletes, has no flag.
    @Test func unknownCodeHasNoFlag() {
        #expect(Nation.flag("AIN") == nil)
        #expect(Nation.flag("XXX") == nil)
        #expect(Nation.flag(nil) == nil)
    }

    @Test func titlesStartWithTheFlagWhenKnown() {
        #expect(Nation.titled("Hochfilzen", nation: "AUT") == "🇦🇹 Hochfilzen")
        #expect(Nation.titled("Hochfilzen", nation: "XXX") == "Hochfilzen")
        #expect(Nation.titled("Hochfilzen", nation: nil) == "Hochfilzen")
    }

    /// The TV guide names countries by ISO code.
    @Test(arguments: [("FR", "🇫🇷"), ("GB", "🇬🇧"), ("de", "🇩🇪")])
    func isoCodesBecomeFlags(code: String, flag: String) {
        #expect(Nation.flag(region: code) == flag)
    }

    @Test(arguments: ["", "F", "FRA", "F1"])
    func malformedISOCodeHasNoFlag(code: String) {
        #expect(Nation.flag(region: code) == nil)
        #expect(Nation.titled("Nowhere", region: code) == "Nowhere")
    }

    @Test func countryNamesStartWithTheirFlag() {
        #expect(Nation.titled("Allemagne", region: "DE") == "🇩🇪 Allemagne")
    }

    /// The IBU names nations in English ("Great Britain") or by code: the app names
    /// them in the reader's language.
    @Test(arguments: [
        ("FRA", "fr_FR", "France"), ("GER", "fr_FR", "Allemagne"), ("SUI", "de_DE", "Schweiz"),
        ("NED", "en_US", "Netherlands"), ("GRL", "fr_FR", "Groenland"), ("nor", "en_US", "Norway"),
    ])
    func iocCodesHaveLocalizedNames(code: String, locale: String, name: String) {
        #expect(Nation.localizedName(code, locale: Locale(identifier: locale)) == name)
    }

    /// Where the system names the region, "China mainland", the app names the country: in every
    /// region of a language, and in the language alone, as the press searches ask
    /// (`NewsTopic.query`). Taiwan and the United Kingdom keep their international names, not
    /// the IOC's.
    @Test(arguments: [
        ("CHN", "fr_FR", "Chine"), ("CHN", "en_US", "China"), ("CHN", "de_DE", "China"), ("chn", "fr_CA", "Chine"),
        ("CHN", "de", "China"), ("TPE", "fr_FR", "Taïwan"), ("TPE", "en_US", "Taiwan"), ("TPE", "de_AT", "Taiwan"),
        ("GBR", "fr_FR", "Royaume-Uni"), ("GBR", "en_GB", "United Kingdom"), ("GBR", "de_CH", "Vereinigtes Königreich"),
    ])
    func nationsHaveTheirInternationalNames(code: String, locale: String, name: String) {
        #expect(Nation.localizedName(code, locale: Locale(identifier: locale)) == name)
    }

    /// The French names of the nations that race in the World Cup, as the system gives them: should
    /// Apple rename one of them as it renamed China, this fails, and the name goes into
    /// `Nation.names` with CLDR's.
    @Test func theWorldCupNationsKeepTheirNames() {
        let names = [
            "NOR": "Norvège", "FRA": "France", "GER": "Allemagne", "SWE": "Suède", "ITA": "Italie",
            "AUT": "Autriche", "SUI": "Suisse", "FIN": "Finlande", "CZE": "Tchéquie", "SVK": "Slovaquie",
            "SLO": "Slovénie", "POL": "Pologne", "UKR": "Ukraine", "EST": "Estonie", "LAT": "Lettonie",
            "LTU": "Lituanie", "BLR": "Biélorussie", "RUS": "Russie", "KAZ": "Kazakhstan", "USA": "États-Unis",
            "CAN": "Canada", "JPN": "Japon", "KOR": "Corée du Sud", "CHN": "Chine", "BUL": "Bulgarie",
            "ROU": "Roumanie", "BEL": "Belgique", "GBR": "Royaume-Uni", "MDA": "Moldavie", "TPE": "Taïwan",
            "CRO": "Croatie", "SRB": "Serbie",
        ]
        let french = Locale(identifier: "fr_FR")
        for (code, name) in names {
            #expect(Nation.localizedName(code, locale: french) == name, "\(code)")
        }
    }

    /// The app's languages (Biathlon.xcodeproj/project.xcproj, `localizations`).
    static let languages = ["en", "fr", "de"]

    /// Every nation has a name of its own in each of the app's languages, and each name the app
    /// gives instead of the system's is in all of them.
    @Test(arguments: languages)
    func everyNationHasAName(language: String) {
        let locale = Locale(identifier: language)
        let names = Nation.iso.keys.map { ($0, Nation.localizedName($0, locale: locale)) }
        for (code, name) in names {
            #expect(!name.isEmpty && name != code, "\(code)")
        }
        #expect(Set(names.map(\.1)).count == names.count)
        #expect(Nation.names.values.allSatisfy { $0[language] != nil })
    }

    @Test func unknownCodeNamesItself() {
        #expect(Nation.localizedName("AIN", locale: Locale(identifier: "fr_FR")) == "AIN")
    }

    @Test func nameTitlesStartWithTheFlag() {
        #expect(Nation.namedTitle("FRA", locale: Locale(identifier: "fr_FR")) == "🇫🇷 France")
        #expect(Nation.namedTitle("AIN", locale: Locale(identifier: "fr_FR")) == "AIN")
    }
}
