import BiathlonKit
import SwiftUI

/// The athlete the reader locks a race's screen on, from their sheet, to follow them as the race goes
/// on: one at most, locking another replaces them. While locked, their row of the standings or the
/// race order is marked, their line stands in for it in the bar whenever it is off screen, ahead of
/// the favourite's, their dot on the track is named, and an interval start's standings hold their
/// latest point (`HeldPointFollow`). Nothing scrolls the list by itself: the bar brings the row at a
/// tap, as the favourite's does.
///
/// The screen, live or replayed, holds the bib as it holds the sheet's athlete (`liveAthleteSheet`),
/// for as long as it is open: a lock is never kept. Its views read it from the environment, and write
/// it only from the sheet or the bar.
struct LiveLock {
    /// The athlete locked on, by bib: `nil` while no one is.
    let bib: String?
    /// Whether it is a women's race, which the word for the athlete followed agrees with in French.
    let women: Bool
    fileprivate let locked: Binding<String?>

    init(_ locked: Binding<String?>, women: Bool) {
        bib = locked.wrappedValue
        self.women = women
        self.locked = locked
    }

    /// Locks the screen on the athlete of `bib`, letting go of the one before: VoiceOver says who.
    func lock(_ bib: String, name: String) {
        locked.wrappedValue = bib
        Self.announce(.followingLive(name))
    }

    /// Lets the athlete locked on go: VoiceOver says so.
    func release(name: String) {
        guard bib != nil else { return }
        locked.wrappedValue = nil
        Self.announce(.stoppedFollowing(name))
    }

    private static func announce(_ words: LocalizedStringResource) {
        var announcement = AttributedString(localized: words)
        announcement.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(announcement).post()
    }
}

extension EnvironmentValues {
    /// The live screen's, or the replay's (`liveAthleteSheet`): `nil` elsewhere, where nothing locks.
    @Entry var liveLock: LiveLock? = nil
}

extension View {
    /// A row of a board of the race being run marked as the athlete locked on's while `locked`: a tint
    /// under it and a bar at its leading edge, which take no room, so that the row keeps its height and
    /// the rows around it their places. Inside the row's button, whose label it is part of: a mark of
    /// its own beside the button would make the row two elements.
    func lockedRowMark(_ locked: Bool) -> some View {
        background {
            if locked {
                ZStack(alignment: .leading) {
                    Color.accentColor.opacity(0.08)
                    Capsule()
                        .fill(.tint)
                        .frame(width: 4)
                        .padding(.vertical, 6)
                        .padding(.leading, 3)
                }
                .accessibilityHidden(true)
            }
        }
    }

    /// What VoiceOver says of the row of the athlete locked on while `locked`: « suivi » after it, and
    /// an action that lets them go.
    func lockedRow(_ locked: Bool, name: String) -> some View {
        modifier(LockedRowWords(locked: locked, name: name))
    }
}

/// See `lockedRow(_:name:)`.
private struct LockedRowWords: ViewModifier {
    let locked: Bool
    let name: String
    @Environment(\.liveLock) private var lock

    func body(content: Content) -> some View {
        content
            .accessibilityLabel { label in
                label
                if locked { Text(LocalizedStringResource.followed(women: lock?.women ?? false)) }
            }
            .accessibilityActions {
                if locked, let lock {
                    Button {
                        lock.release(name: name)
                    } label: {
                        Text.stopFollowing
                    }
                }
            }
    }
}

extension Text {
    /// "Stop following": what lets the athlete locked on go, from the bar, their sheet or their row.
    static var stopFollowing: Text {
        Text(
            "Stop following",
            comment:
                "In a race being run, the button or the VoiceOver action that lets go of the athlete the screen is locked on."
        )
    }

    /// "Follow live": what locks the screen on an athlete, from their sheet.
    static var followLive: Text {
        Text(
            "Follow live",
            comment:
                "In the sheet of an athlete of a race being run, the button that locks the screen on them: their row marked, their line in the bar, the standings at their latest point."
        )
    }
}

extension LocalizedStringResource {
    /// What VoiceOver says after the row of the athlete the screen is locked on: « suivi », « suivie » for
    /// a woman in French.
    static func followed(women: Bool) -> LocalizedStringResource {
        if women {
            LocalizedStringResource(
                "followed.woman", defaultValue: "Followed",
                comment:
                    "VoiceOver, after the row of the woman a race being run's screen is locked on, the athlete it follows, or before her line in the bar."
            )
        } else {
            LocalizedStringResource(
                "Followed",
                comment:
                    "VoiceOver, after the row of the athlete a race being run's screen is locked on, the one it follows, or before their line in the bar."
            )
        }
    }

    /// What VoiceOver says as the reader locks the screen on an athlete: "Following BØ J. live".
    static func followingLive(_ name: String) -> LocalizedStringResource {
        LocalizedStringResource(
            "Following \(name) live",
            comment:
                "VoiceOver, as the reader locks a race being run's screen on an athlete from their sheet. The argument is the athlete."
        )
    }

    /// What VoiceOver says as the reader lets the athlete locked on go: "Stopped following BØ J.".
    static func stoppedFollowing(_ name: String) -> LocalizedStringResource {
        LocalizedStringResource(
            "Stopped following \(name)",
            comment:
                "VoiceOver, as the reader lets go of the athlete a race being run's screen was locked on. The argument is the athlete."
        )
    }
}
