#if DEBUG
    import BiathlonKit
    import SwiftUI

    /// The whole race on one bar, start to finish.
    struct LabPisteLineaire: View {
        var body: some View {
            LabTrackScreen(drawing: LabLinearTrack())
        }
    }

    /// One lap as a stadium-shaped loop, the lap inside each dot.
    struct LabBoucle: View {
        var body: some View {
            LabTrackScreen(drawing: LabLoopTrack())
        }
    }

    /// A line per lap, one under the other.
    struct LabTours: View {
        var body: some View {
            LabTrackScreen(drawing: LabLapsTrack())
        }
    }
#endif
