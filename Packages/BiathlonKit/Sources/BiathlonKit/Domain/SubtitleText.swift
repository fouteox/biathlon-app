/// The navigation bar's subtitle under iOS 27.2, whose bar lays out a subtitle set to a text of the
/// same length in UTF-16 units as the one it shows at the caption's full size: up to 43 points at the
/// largest text, in a bar that keeps it to 16, so that it is cut and lifts the title out of the bar.
/// Once grown it stays so. A change of length never triggers it.
public enum SubtitleText {
    /// U+200B, which shows nothing and lengthens a text by one UTF-16 unit.
    public static let zeroWidthSpace = "\u{200B}"

    /// The text to set after `previous`, the one shown: `raw`, followed by a zero-width space when it
    /// would be as long as `previous`, so that two texts shown in a row never have the same length.
    /// Alternating the space isn't enough: "il y a 20 s" with it is as long as "il y a 100 s" without.
    /// `previous` itself while it already shows `raw`.
    public static func next(previous: String?, raw: String) -> String {
        guard let previous else { return raw }
        if previous == raw || previous == raw + zeroWidthSpace { return previous }
        var text = raw
        while text.utf16.count == previous.utf16.count {
            text += zeroWidthSpace
        }
        return text
    }
}
