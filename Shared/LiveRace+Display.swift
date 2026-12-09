import BiathlonKit
import Foundation
import SwiftUI

/// How a race as it is run reads, on the race's screen and in its Live Activity.
extension Text {
    /// A timing point: a split by its distance, a shooting or a split without one by its number in
    /// the race, or the finish.
    init(timingPoint kind: LiveRace.Point.Kind, number: Int, km: Double?) {
        switch kind {
        case .split:
            if let km {
                self.init(
                    Measurement(value: km, unit: UnitLength.kilometers),
                    format: .measurement(
                        width: .abbreviated, usage: .asProvided,
                        numberFormatStyle: .number.precision(.fractionLength(0...1))
                    ))
            } else {
                self.init("Split \(number)")
            }
        case .shooting:
            self.init("Shooting \(number)")
        case .finish:
            self.init("Finish")
        }
    }
}

/// The five targets from left to right, filled once hit.
struct Targets: View {
    let hits: [Bool]

    private var hitCount: Int { hits.count { $0 } }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(hits.indices, id: \.self) { index in
                if hits[index] {
                    Image(systemName: "circle.fill").foregroundStyle(.tint)
                } else {
                    Image(systemName: "circle").foregroundStyle(.secondary)
                }
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(hitCount) of 5 targets hit"))
    }
}
