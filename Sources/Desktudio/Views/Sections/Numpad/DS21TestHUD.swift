import SwiftUI

/// Key test HUD showing tested switch progress.
struct DS21TestHUD: View {
    @ObservedObject private var ds21 = DS21Store.shared

    var body: some View {
        let testable = DS21Layout.keys + DS21Layout.knobPressSlots
        let testableIDs = Set(testable.map(\.index))
        let testedCount = ds21.tested.intersection(testableIDs).count
        let heldCount = ds21.pressed.intersection(testableIDs).count
        let total = testable.count
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(testedCount)")
                        .font(.studioTitle.monospacedDigit())
                        .contentTransition(.numericText())
                    Text(heldCount == 0 ? "/ \(total) tested" : "/ \(total) · \(heldCount) held")
                        .font(.studioDetail.monospacedDigit())
                        .foregroundStyle(Ink.secondary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                CapacityBar(fraction: Double(testedCount) / Double(max(total, 1)))
            }
            .frame(width: 190, alignment: .leading)

            Button("Reset") {
                ds21.clearTest()
            }
            .buttonStyle(.glassCapsule(size: .small))
            .fixedSize()
            .disabled(ds21.tested.isEmpty)
        }
        .animation(.snappy(duration: 0.2), value: testedCount)
        .environment(\.insideGlassPanel, true)
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s + 2)
        .fixedSize()
        .hudSurface()
    }
}
