@_exported import MunasibSuiteUI
import SwiftUI
import AppKit

// MARK: - Suite Token Aliases & Helpers

typealias Ink = GlassInk

extension View {
    /// Marks this item as a place the sliding selection pill can sit (see `slidingSelection`).
    func selectionAnchor<ID: Hashable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        matchedGeometryEffect(id: id, in: namespace, isSource: true)
    }

    /// Draws one selection pill behind a row and moves it to the item tagged `selection`.
    /// A single pill slides cleanly; a pill per item cross-fades and shows two pills mid-move.
    func slidingSelection<ID: Hashable>(_ selection: ID, in namespace: Namespace.ID) -> some View {
        background {
            GlassSelectionIndicator(shape: Capsule())
                .matchedGeometryEffect(id: selection, in: namespace, isSource: false)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Buttons

/// Capsule glass button used for every action in the app, so all buttons share one shape,
/// height, and press feel. `.prominent` marks the single primary action of a group.
struct GlassButtonStyle: ButtonStyle {
    enum Prominence { case standard, prominent, destructive }
    enum Size { case small, regular, large }

    var prominence: Prominence = .standard
    var size: Size = .regular

    func makeBody(configuration: Configuration) -> some View {
        GlassButtonBody(configuration: configuration, prominence: prominence, size: size)
    }
}

extension ButtonStyle where Self == GlassButtonStyle {
    static var glassCapsule: GlassButtonStyle { GlassButtonStyle() }
    static func glassCapsule(
        _ prominence: GlassButtonStyle.Prominence = .standard,
        size: GlassButtonStyle.Size = .regular
    ) -> GlassButtonStyle {
        GlassButtonStyle(prominence: prominence, size: size)
    }
}

private struct GlassButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let prominence: GlassButtonStyle.Prominence
    let size: GlassButtonStyle.Size
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.insideGlassPanel) private var insidePanel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var effectiveProminence: GlassButtonStyle.Prominence {
        if prominence == .standard && configuration.role == .destructive {
            return .destructive
        }
        return prominence
    }

    private var font: Font {
        switch size {
        case .small: return .callout.weight(.medium)
        case .regular: return .body.weight(effectiveProminence == .prominent ? .semibold : .medium)
        case .large: return .title3.weight(.semibold)
        }
    }

    private var metrics: (h: CGFloat, height: CGFloat) {
        switch size {
        case .small: return (12, Hit.small)
        case .regular: return (16, Hit.regular)
        case .large: return (24, 46)
        }
    }

    var body: some View {
        configuration.label
            .font(font)
            .lineLimit(1)
            .foregroundStyle(effectiveProminence == .destructive ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
            .padding(.horizontal, metrics.h)
            .frame(minHeight: metrics.height)
            .opacity(isEnabled ? 1 : Dim.disabled)
            .glassSurface(
                interactive: isEnabled,
                elevation: insidePanel ? .none : .low,
                prominent: effectiveProminence == .prominent && isEnabled
            )
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14, extraBounce: 0), value: configuration.isPressed)
    }
}

/// Press-only feedback for custom tappable content (dock items, segments).
struct PressScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1.0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.14, extraBounce: 0), value: configuration.isPressed)
    }
}

// MARK: - Segmented control

/// The one segmented control: tabs, camera presets, and mode pickers.
/// `.floating` sits on the 3D scene as its own glass pill; `.inset` sits inside a glass panel
/// on a recessed track, so glass is never stacked on glass.
struct GlassSegmented<Value: Hashable>: View {
    enum Placement { case floating, inset }
    enum Size { case small, regular }

    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var placement: Placement = .inset
    var size: Size = .regular
    /// Stretch segments to equal widths across the available space.
    var fill = false
    /// Segments that get a small accent dot (for example, layers with changed keys).
    var marked: Set<Value> = []

    @Namespace private var namespace

    var body: some View {
        let hPad: CGFloat = size == .small ? (fill ? 6 : 12) : (fill ? 8 : 16)
        let track = HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                segment(option.value, option.title, horizontalPadding: hPad)
            }
        }
        .slidingSelection(selection, in: namespace)
        .environment(\.insideGlassPanel, true)
        .padding(3)

        switch placement {
        case .floating:
            track
                .glassSurface(elevation: .low)
                .environment(\.insideGlassPanel, false)
        case .inset:
            track
                .nestedSurface(Capsule(), role: .track)
        }
    }

    private func segment(_ value: Value, _ title: String, horizontalPadding: CGFloat) -> some View {
        let selected = selection == value
        return Button {
            guard selection != value else { return }
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .default)
            withAnimation(Motion.select) { selection = value }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(size == .small ? .callout.weight(.medium) : .body.weight(.medium))
                    .foregroundStyle(selected ? Color.primary : Ink.secondary)
                    .animation(Motion.select, value: selected)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if marked.contains(value) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 5, height: 5)
                        .accessibilityLabel("Changed")
                }
            }
                .padding(.horizontal, horizontalPadding)
                .frame(maxWidth: fill ? .infinity : nil)
                .frame(height: size == .small ? Hit.compact : 32)
                .selectionAnchor(value, in: namespace)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
