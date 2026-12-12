import BiathlonKit
import Foundation

extension RaceHighlight {
    /// What the highlight tells, in `locale`'s words: "Clean at shooting 2", "2 penalties at shooting
    /// 2", in a relay with the spare rounds used, "Clean at shooting 2, 2 spare rounds"; "4th at the
    /// finish, +12.4", the first without a gap. The place is an ordinal as the language writes it,
    /// « 1re » for a woman in French.
    func words(women: Bool, locale: Locale = .current) -> String {
        switch kind {
        case .shooting(let number, let misses, let spares):
            var shooting: LocalizedStringResource
            if misses == 0 {
                shooting = LocalizedStringResource(
                    "Clean at shooting \(number)",
                    comment:
                        "In the bar of a race being run, a favourite's highlight: a shooting with no target left standing. The argument is the shooting's number in their race, or their leg."
                )
            } else {
                var penalties = LocalizedStringResource("\(misses) penalties")
                penalties.locale = locale
                shooting = LocalizedStringResource(
                    "\(String(localized: penalties)) at shooting \(number)",
                    comment:
                        "In the bar of a race being run, a favourite's highlight: a shooting with targets left standing. The arguments are how many, \"2 penalties\", and the shooting's number in their race, or their leg."
                )
            }
            shooting.locale = locale
            var parts = [String(localized: shooting)]
            if let spares, spares > 0 {
                var used = LocalizedStringResource(
                    "highlight.spares", defaultValue: "\(spares) spare rounds",
                    comment:
                        "In the bar of a relay being run, after a favourite's shooting: how many spare rounds they used. Short: « 2 pioches » in French."
                )
                used.locale = locale
                parts.append(String(localized: used))
            }
            return parts.joined(separator: ", ")
        case .finish(let rank, let gap):
            var place = LocalizedStringResource(
                "\(Self.ordinal(rank, women: women, locale: locale)) at the finish",
                comment:
                    "In the bar of a race being run, a favourite's highlight: their place as they cross the line. The argument is the place as an ordinal: 4th, 4e, 4."
            )
            place.locale = locale
            let words = String(localized: place)
            guard let gap else { return words }
            return "\(words), \(gap.raceGap)"
        }
    }

    /// What VoiceOver says as the highlight begins to show: "BØ J.: Clean at shooting 2".
    func spoken(women: Bool, locale: Locale = .current) -> String {
        var resource = LocalizedStringResource(
            "highlight.spoken", defaultValue: "\(shortName ?? name): \(words(women: women, locale: locale))",
            comment:
                "VoiceOver, as a favourite's highlight begins to show in the bar of a race being run. The arguments are the athlete and the highlight: BØ J., Clean at shooting 2."
        )
        resource.locale = locale
        return String(localized: resource)
    }

    /// `rank` as an ordinal in `locale`'s language: "4th", « 4e », "4."; « 1re » for a woman in French,
    /// which the system writes « 1er » whoever it is.
    static func ordinal(_ rank: Int, women: Bool, locale: Locale) -> String {
        if women, rank == 1, locale.language.languageCode == .french { return "1re" }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .ordinal
        return formatter.string(from: rank as NSNumber) ?? "\(rank)"
    }
}

extension LocalizedStringResource {
    /// What VoiceOver says of the badge of the highlights waiting their turn in the bar: "2 more waiting".
    static func highlightsWaiting(_ count: Int) -> LocalizedStringResource {
        LocalizedStringResource(
            "highlight.waiting", defaultValue: "\(count) more waiting",
            comment:
                "VoiceOver, the badge beside a favourite's highlight in the bar of a race being run: how many highlights wait their turn."
        )
    }
}
