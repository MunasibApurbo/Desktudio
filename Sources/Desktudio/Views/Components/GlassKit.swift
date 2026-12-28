import SwiftUI
import AppKit

// MARK: - Glass Environment & Nesting Guard

private struct InsideGlassPanelKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True inside floating glass panels, trays, and popovers so nested controls render clean
    /// translucent tints rather than stacking a second `.glassEffect` pass on top of glass.
    var insideGlassPanel: Bool {
        get { self[InsideGlassPanelKey.self] }
        set { self[InsideGlassPanelKey.self] = newValue }
    }
}

struct GlassEnvironment: DynamicProperty {
    @AppStorage(GlassKeys.style) var preference: GlassPreference = .glass
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceTransparency) var reduceTransparency
    @Environment(\.colorSchemeContrast) var contrast

    var resolver: GlassResolver {
        GlassResolver(
            preference: preference,
            scheme: scheme,
            reduceTransparency: reduceTransparency,
            highContrast: contrast == .increased
        )
    }
}

// MARK: - Modifiers & Containers

enum GlassElevation {
    case none, low, medium, high

    var shadow: (opacity: Double, radius: CGFloat, y: CGFloat) {
        switch self {
        case .none: return (0, 0, 0)
        case .low: return (0.12, 6, 3)
        case .medium: return (0.18, 10, 5)
        case .high: return (0.24, 22, 11)
        }
    }
}

private struct SelectionFillLayers<S: InsettableShape>: View {
    let shape: S
    let tokens: (base: Color, accent: Color, border: LinearGradient, borderWidth: CGFloat, shadowOpacity: Double)

    var body: some View {
        ZStack {
            shape.fill(tokens.base)
            shape.fill(tokens.accent)
        }
        .overlay {
            shape.strokeBorder(tokens.border, lineWidth: tokens.borderWidth).allowsHitTesting(false)
        }
    }
}

/// A floating glass surface: panels, pills, HUDs, or controls when `interactive`.
/// Automatically degrades to a non-glass tinted surface when nested inside `.insideGlassPanel`.
private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let elevation: GlassElevation
    var prominent = false
    @Environment(\.insideGlassPanel) private var insidePanel
    private let env = GlassEnvironment()

    func body(content: Content) -> some View {
        let r = env.resolver
        let s = elevation.shadow
        Group {
            if r.isSolid {
                if prominent {
                    content
                        .background(GlassSelectionIndicator(shape: shape, prominent: true))
                } else {
                    content
                        .foregroundStyle(r.primaryInk)
                        .background(shape.fill(insidePanel ? r.fill(interactive ? .control : .card) : r.solidFill))
                        .overlay(shape.strokeBorder(insidePanel ? r.nestedStroke : r.solidStroke, lineWidth: r.rimWidth).allowsHitTesting(false))
                }
            } else if prominent {
                content
                    .glassEffect(
                        .regular.tint(Color.accentColor.opacity(r.isDark ? 0.42 : 0.26)).interactive(interactive),
                        in: shape
                    )
            } else {
                content
                    .glassEffect(.regular.interactive(interactive), in: shape)
            }
        }
        .shadow(color: .black.opacity(insidePanel || !r.isSolid ? 0 : s.opacity), radius: s.radius, y: s.y)
    }
}

/// A selectable element (tab, list row, effect chip). Selected uses an elevated pill legible under any accent color.
private struct GlassSelectable<S: InsettableShape>: ViewModifier {
    let shape: S
    let selected: Bool
    let hovering: Bool

    func body(content: Content) -> some View {
        content.background {
            if selected {
                GlassSelectionIndicator(shape: shape)
            } else if hovering {
                GlassHoverIndicator(shape: shape)
            }
        }
    }
}

/// Hover highlight fill shared by nested selectable controls and dock items.
struct GlassHoverIndicator<S: InsettableShape>: View {
    let shape: S
    private let env = GlassEnvironment()

    var body: some View {
        shape.fill(env.resolver.fill(.control, hovering: true))
            .allowsHitTesting(false)
    }
}

/// The selected-state pill on its own, so it can carry a `matchedGeometryEffect`.
struct GlassSelectionIndicator<S: InsettableShape>: View {
    let shape: S
    var prominent = false
    @Environment(\.insideGlassPanel) private var insidePanel
    private let env = GlassEnvironment()

    var body: some View {
        let r = env.resolver
        let t = r.selectionTokens(prominent: prominent)
        let fillView = SelectionFillLayers(shape: shape, tokens: t)
            .shadow(color: .black.opacity(t.shadowOpacity), radius: 3, y: 1.5)

        if r.isSolid {
            fillView.allowsHitTesting(false)
        } else {
            shape.fill(.clear)
                .glassEffect(.regular.interactive(), in: shape)
                .allowsHitTesting(false)
        }
    }
}

/// Flat tinted surface for things inside a glass panel (see `NestedRole`).
private struct NestedSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let role: NestedRole
    let hovering: Bool
    private let env = GlassEnvironment()

    func body(content: Content) -> some View {
        let r = env.resolver
        if r.isSolid {
            content
                .background(shape.fill(r.fill(role, hovering: hovering)).allowsHitTesting(false))
                .overlay(shape.strokeBorder(r.nestedStroke, lineWidth: r.rimWidth).allowsHitTesting(false))
        } else {
            let interactive = role == .control
            content
                .background {
                    if interactive && hovering {
                        shape.fill(Color.primary.opacity(r.isDark ? 0.08 : 0.05))
                            .allowsHitTesting(false)
                    }
                }
                .background(
                    Color.clear
                        .glassEffect(.regular.interactive(interactive), in: shape)
                        .allowsHitTesting(false)
                )
        }
    }
}

/// A tappable chip inside a panel: tinted when idle, accent glass when selected.
/// Used for effect buttons, keycode tiles, category and knob chips, and icon buttons.
private struct Chip<S: InsettableShape>: ViewModifier {
    let shape: S
    let selected: Bool
    let hovering: Bool
    @Environment(\.isEnabled) private var isEnabled
    private let env = GlassEnvironment()

    func body(content: Content) -> some View {
        let r = env.resolver
        content
            .background {
                if selected {
                    GlassSelectionIndicator(shape: shape)
                } else if r.isSolid {
                    shape.fill(r.fill(.control, hovering: hovering && isEnabled))
                        .overlay(shape.strokeBorder(r.nestedStroke, lineWidth: r.rimWidth))
                        .allowsHitTesting(false)
                } else {
                    Color.clear
                        .background {
                            if hovering && isEnabled {
                                shape.fill(Color.primary.opacity(r.isDark ? 0.08 : 0.05))
                            }
                        }
                        .glassEffect(.regular.interactive(isEnabled), in: shape)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : Dim.disabled)
            .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

extension View {
    /// Glass panel or pill. Use `interactive: true` for buttons and fields.
    func glassSurface<S: InsettableShape>(
        _ shape: S,
        interactive: Bool = false,
        elevation: GlassElevation = .none,
        prominent: Bool = false
    ) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive, elevation: elevation, prominent: prominent))
    }

    func glassSurface(
        interactive: Bool = false,
        elevation: GlassElevation = .none,
        prominent: Bool = false
    ) -> some View {
        glassSurface(Capsule(), interactive: interactive, elevation: elevation, prominent: prominent)
    }

    /// Large floating panel: clipped to the panel shape,
    /// and marked `.insideGlassPanel` so nested buttons/fields never stack glass on glass.
    func glassPanel(elevation: GlassElevation = .high) -> some View {
        let shape = RoundedRectangle(cornerRadius: Corner.panel, style: .continuous)
        return environment(\.insideGlassPanel, true)
            .clipShape(shape)
            .modifier(GlassSurface(shape: shape, interactive: false, elevation: elevation))
    }

    func glassSelectable<S: InsettableShape>(_ shape: S = Capsule(), selected: Bool, hovering: Bool = false) -> some View {
        modifier(GlassSelectable(shape: shape, selected: selected, hovering: hovering))
    }

    /// Tinted surface inside a glass panel: a card, a recessed track, or an idle control.
    func nestedSurface<S: InsettableShape>(_ shape: S, role: NestedRole, hovering: Bool = false) -> some View {
        modifier(NestedSurface(shape: shape, role: role, hovering: hovering))
    }

    /// Chip inside a panel: tinted when idle, accent glass when selected, dimmed when disabled.
    func chip<S: InsettableShape>(_ shape: S = Capsule(), selected: Bool, hovering: Bool = false) -> some View {
        modifier(Chip(shape: shape, selected: selected, hovering: hovering))
    }

    /// Dims plain content (labels, swatches, menu labels) when its container is disabled.
    /// Controls built on the kit already do this themselves.
    func dimsWhenDisabled() -> some View { modifier(DimWhenDisabled()) }

    /// Floating bar or card over the scene (Test bars, toasts): one radius and elevation for all.
    func hudSurface() -> some View {
        glassSurface(RoundedRectangle(cornerRadius: Corner.panel, style: .continuous), elevation: .medium)
    }

    /// Applies the user's appearance choice; `.system` leaves macOS in charge.
    func studioAppearance() -> some View { modifier(AppearanceModifier()) }
}

private struct DimWhenDisabled: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    func body(content: Content) -> some View {
        content.opacity(isEnabled ? 1 : Dim.disabled)
    }
}

private struct AppearanceModifier: ViewModifier {
    @AppStorage(GlassKeys.appearance) private var appearance: AppearancePreference = .system
    func body(content: Content) -> some View {
        content
            .onAppear { applySystemOrChosenAppearance() }
            .onChange(of: appearance) { _, next in applySystemOrChosenAppearance(next) }
    }

    private func applySystemOrChosenAppearance(_ value: AppearancePreference? = nil) {
        let pref = value ?? appearance
        NSApp.appearance = pref.nsAppearance
        for window in NSApp.windows {
            window.appearance = pref.nsAppearance
        }
    }
}

/// Scroll view that is exactly as tall as its content until it runs out of room, then scrolls.
/// Side panels use it so they hug short content instead of stretching into an empty glass slab,
/// and so the content is built once (unlike `ViewThatFits`, which lays out every candidate).
struct FittedScroll<Content: View>: View {
    var maxHeight: CGFloat = .infinity
    var scrollbarInsets: (top: CGFloat, bottom: CGFloat, trailing: CGFloat) = (14, 14, 4)
    @ViewBuilder var content: Content

    @ViewState private var contentHeight: CGFloat = 0

    var body: some View {
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if abs(height - contentHeight) > 0.5 { contentHeight = height }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .overlayScrollThumb(top: scrollbarInsets.top, bottom: scrollbarInsets.bottom, trailing: scrollbarInsets.trailing)
        .frame(maxHeight: contentHeight > 1 ? min(contentHeight, maxHeight) : maxHeight)
    }
}
