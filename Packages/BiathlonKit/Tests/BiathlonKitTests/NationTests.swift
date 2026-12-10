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

    /// The nations of the IBU's archives that no country of today stands for have a name in each of
    /// the app's languages, in every region of it, and no flag.
    @Test(arguments: [
        ("URS", "Soviet Union", "Union soviétique", "Sowjetunion"),
        ("GDR", "East Germany", "RDA", "DDR"),
        ("FRG", "West Germany", "RFA", "BR Deutschland"),
        ("TCH", "Czechoslovakia", "Tchécoslovaquie", "Tschechoslowakei"),
        ("YUG", "Yugoslavia", "Yougoslavie", "Jugoslawien"),
        ("CIS", "Commonwealth of Independent States", "CEI", "GUS"),
        ("EUN", "Unified Team", "Équipe unifiée", "Vereintes Team"),
        ("SCG", "Serbia and Montenegro", "Serbie-et-Monténégro", "Serbien und Montenegro"),
        ("BRT", "Biathlon Refugee Team", "Équipe des réfugiés", "Flüchtlingsteam"),
    ])
    func formerNationsHaveTheirNames(code: String, english: String, french: String, german: String) {
        let names = [
            "en_US": english, "en_GB": english, "fr_FR": french, "fr_CA": french, "de_DE": german, "de_CH": german,
        ]
        for (locale, name) in names {
            #expect(Nation.localizedName(code, locale: Locale(identifier: locale)) == name, "\(locale)")
        }
        #expect(Nation.localizedName(code.lowercased(), locale: Locale(identifier: "fr_FR")) == french)
        // In another language, the English name rather than the code.
        #expect(Nation.localizedName(code, locale: Locale(identifier: "es_ES")) == english)
        #expect(Nation.flag(code) == nil)
        #expect(Nation.namedTitle(code, locale: Locale(identifier: "fr_FR")) == french)
    }

    /// `ROM`, Romania's code in the IBU's archives until 2003-04, is Romania's: its name and its flag.
    @Test func romaniaKeepsItsFormerCode() {
        #expect(Nation.flag("ROM") == "🇷🇴")
        #expect(Nation.flag("rom") == "🇷🇴")
        #expect(Nation.localizedName("ROM", locale: Locale(identifier: "en_US")) == "Romania")
        #expect(Nation.localizedName("ROM", locale: Locale(identifier: "fr_FR")) == "Roumanie")
        #expect(Nation.localizedName("ROM", locale: Locale(identifier: "de_DE")) == "Rumänien")
        #expect(Nation.namedTitle("ROM", locale: Locale(identifier: "fr_FR")) == "🇷🇴 Roumanie")
    }

    /// A former code leads to the nation of today, whose code the standings give its athletes; any
    /// other code is its own, a nation gone included.
    @Test(arguments: [("ROM", "ROU"), ("rom", "ROU"), ("ROU", "ROU"), ("FRA", "FRA"), ("nor", "NOR"), ("URS", "URS")])
    func formerCodesLeadToTheNationOfToday(code: String, current: String) {
        #expect(Nation.currentCode(code) == current)
    }

    /// The app's languages (Biathlon.xcodeproj/project.xcproj, `localizations`).
    static let languages = ["en", "fr", "de"]

    /// Every nation has a name of its own in each of the app's languages: the one of `Nation.names`
    /// when it has one, which has all of them. A former code has the name of the code that
    /// replaced it.
    @Test(arguments: languages)
    func everyNationHasAName(language: String) {
        let locale = Locale(identifier: language)
        let codes = Set(Nation.iso.keys).union(Nation.names.keys)
        let names = codes.map { ($0, Nation.localizedName($0, locale: locale)) }
        for (code, name) in names {
            #expect(!name.isEmpty && name != code, "\(code)")
        }
        #expect(Set(names.map(\.1)).count == names.count)
        for (code, table) in Nation.names {
            #expect(table[language] != nil, "\(code)")
            #expect(Nation.localizedName(code, locale: locale) == table[language], "\(code)")
        }
        for (former, current) in Nation.formerCodes {
            #expect(Nation.iso[former] == nil && Nation.names[former] == nil, "\(former)")
            #expect(Nation.localizedName(former, locale: locale) == Nation.localizedName(current, locale: locale))
        }
    }

    /// The system has no name for the retired ISO codes of the nations gone: it names each after a
    /// country that took it over. Should it name them one day, their names could come from it.
    @Test func theSystemNamesRetiredCodesAfterASuccessor() {
        let french = Locale(identifier: "fr_FR")
        #expect(french.localizedString(forRegionCode: "SU") == "Russie")
        #expect(french.localizedString(forRegionCode: "DD") == "Allemagne")
        #expect(french.localizedString(forRegionCode: "YU") == "Serbie")
        #expect(french.localizedString(forRegionCode: "CS") == "Serbie")
    }

    @Test func unknownCodeNamesItself() {
        #expect(Nation.localizedName("AIN", locale: Locale(identifier: "fr_FR")) == "AIN")
    }

    @Test func nameTitlesStartWithTheFlag() {
        #expect(Nation.namedTitle("FRA", locale: Locale(identifier: "fr_FR")) == "🇫🇷 France")
        #expect(Nation.namedTitle("AIN", locale: Locale(identifier: "fr_FR")) == "AIN")
    }
}
