import SwiftUI

// Mouse-specific panel helpers. Shared `SidePanelScroll` and `PanelTitle` live in `PanelPrimitives.swift`.

/// Secondary text under a control.
struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.studioMeta)
            .foregroundStyle(Ink.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .dimsWhenDisabled()
    }
}

/// Switch row: label and optional detail on the left, accent switch on the right.
struct SwitchRow: View {
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn.animation(.smooth(duration: 0.2))) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.studioHeading)
                if let detail { Caption(detail) }
            }
        }
        .toggleStyle(AccentSwitchStyle())
    }
}

/// Shown where a feature needs Accessibility access and it has not been granted yet.
struct AccessBanner: View {
    var floating = false
    @ObservedObject private var remapper = MouseRemapper.shared

    var body: some View {
        if !remapper.trusted {
            let content = HStack(spacing: Space.s) {
                Circle().fill(Color.orange).frame(width: 6, height: 6)
                Text("Accessibility")
                    .font(.studioMeta.weight(.medium))
                Spacer(minLength: 4)
                Button("Allow") { remapper.requestAccess() }
                    .buttonStyle(.glassCapsule(.prominent, size: .small))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if floating {
                content
                    .padding(Space.m)
                    .frame(maxWidth: 320)
                    .glassPanel(elevation: .medium)
            } else {
                content
                    .insetCard()
            }
        }
    }
}

func stageColor(_ index: Int) -> Color {
    let count = DPIStage.palette.count
    let safe = ((index % count) + count) % count
    return Color(nsColor: DPIStage.palette[safe])
}
