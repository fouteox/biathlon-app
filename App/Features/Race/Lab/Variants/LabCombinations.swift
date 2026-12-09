#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// Live: the race, the track a line per lap, then the standings with everyone in them, the targets
    /// on the row of whoever shoots. Nothing appears or disappears above the standings.
    struct LabCombinaisonA: View {
        @State private var order: [String] = []

        var body: some View {
            List {
                Section {
                    LabRaceHeader()
                }
                LabTrackSection(drawing: LabLapsTrack())
                LabUniqueSection(order: $order)
            }
            .labScrolled(to: order)
        }
    }

    /// The same screen replayed: the player at the bottom tells the race by its moments, a finger
    /// drags along them to seek, and it slows down at the range when the reader asks.
    struct LabCombinaisonB: View {
        @State private var order: [String] = []

        var body: some View {
            LabChaptersPlayer(scrubs: true) {
                Section {
                    LabRaceHeader(state: "Replay")
                }
                LabTrackSection(drawing: LabLapsTrack(), pausable: false)
                LabUniqueSection(order: $order)
            }
        }
    }
#endif
