import SwiftUI

/// Connection state badge for the keyboard, always visible in the corner of Desk and Studio views.
struct StatusPill: View {
    @EnvironmentObject private var store: KeyboardStore
    /// Name, status light, and battery only (used in the Desk overview pill).
    var compact = false
    /// Without its own glass capsule, for sitting beside the other device inside a shared one.
    var bare = false

    private var statusColor: Color {
        switch store.connection {
        case .ready: return .green
        case .bluetooth: return .blue
        case .loading: return .yellow
        case .failed: return .orange
        case .searching: return .gray
        }
    }

    private var title: String {
        switch store.connection {
        case .ready, .bluetooth, .searching:
            return "E-68"
        case .loading:
            return compact ? "E-68" : "Reading"
        case .failed:
            return compact ? "E-68" : "Error"
        }
    }

    private var isConnected: Bool {
        switch store.connection {
        case .ready, .bluetooth: return true
        case .loading, .failed, .searching: return false
        }
    }

    private var linkTag: String? {
        guard !compact else { return nil }
        switch store.connection {
        case .ready:
            return DeviceStatusPill.shortLink(store.device?.link ?? "USB")
        case .bluetooth:
            return "BT"
        case .searching:
            return "Off"
        default:
            return nil
        }
    }

    private var battery: Int? {
        if case .bluetooth = store.connection {
            return store.bluetoothDevice?.batteryLevel
        }
        return nil
    }

    private var fnActive: Bool {
        !compact && store.connection == .ready && store.effectiveLayer != store.activeLayer
    }

    var body: some View {
        DeviceStatusPill(
            statusColor: statusColor,
            title: title,
            isConnected: isConnected,
            linkTag: linkTag,
            battery: battery,
            fnActive: fnActive,
            compact: compact,
            bare: bare
        )
    }
}

/// Connection badge for the DS21 numpad studio.
struct NumpadStatusPill: View {
    @ObservedObject private var ds21 = DS21Store.shared
    var compact = false
    var bare = false

    private var statusColor: Color {
        switch ds21.connection {
        case .ready: return .green
        case .loading: return .yellow
        case .failed: return .orange
        case .searching: return .gray
        }
    }

    private var title: String {
        switch ds21.connection {
        case .ready, .searching: return "DS21"
        case .loading: return compact ? "DS21" : "Reading"
        case .failed: return compact ? "DS21" : "Error"
        }
    }

    var body: some View {
        DeviceStatusPill(
            statusColor: statusColor,
            title: title,
            isConnected: ds21.isReady,
            linkTag: !compact ? (ds21.isReady ? DeviceStatusPill.shortLink(ds21.device?.link ?? "USB") : (ds21.connection == .searching ? "Off" : nil)) : nil,
            battery: nil,
            fnActive: false,
            compact: compact,
            bare: bare
        )
    }
}

/// Connection badge for the mouse studio.
struct MouseStatusPill: View {
    @ObservedObject private var mouse = MouseStore.shared
    var compact = false
    var bare = false

    var body: some View {
        let info = mouse.info
        let short = info.map { DeviceStatusPill.shortLink($0.link) }
        let dot: Color = {
            guard let short else { return .gray }
            return short == "BT" ? .blue : .green
        }()
        DeviceStatusPill(
            statusColor: dot,
            title: "G7",
            isConnected: info != nil,
            linkTag: !compact ? (short ?? "Off") : nil,
            battery: info?.battery,
            fnActive: false,
            compact: compact,
            bare: bare
        )
    }
}

/// Shared status badge for the numpad, keyboard, and mouse: a status light, the device's name,
/// and quiet link/battery metadata. No icons or boxed link tags; the light carries the state.
struct DeviceStatusPill: View {
    let statusColor: Color
    let title: String
    let isConnected: Bool
    let linkTag: String?
    let battery: Int?
    let fnActive: Bool
    let compact: Bool
    var bare = false

    var body: some View {
        let content = HStack(spacing: compact ? 5 : 6) {
            StatusDot(color: statusColor)

            Text(title)
                .font(.studioDetail.weight(isConnected ? .semibold : .medium))
                .foregroundStyle(isConnected ? Color.primary : Ink.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .contentTransition(.numericText())

            if let linkTag {
                Text(linkTag)
                    .font(.studioMeta.weight(.medium))
                    .foregroundStyle(Ink.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            if fnActive {
                PillTag(text: "Fn", emphasized: true)
                    .fixedSize()
            }

            if let battery {
                Text("\(battery)%")
                    .font(.studioMeta.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(battery <= 20 ? Color.orange : Ink.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .contentTransition(.numericText())
            }
        }
        .animation(Motion.swap, value: title)
        .animation(Motion.swap, value: linkTag)
        .animation(Motion.swap, value: battery)
        .padding(.horizontal, compact ? 10 : 12)
        .frame(height: Hit.bar)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)

        if bare {
            content.contentShape(Rectangle())
        } else {
            content.glassSurface(elevation: .low).fixedSize()
        }
    }

    static func shortLink(_ link: String) -> String {
        // Inspect the primary link first (MouseStore ranks USB cable < 2.4 GHz receiver < Bluetooth)
        // so dual links like "USB cable + Bluetooth" never collapse to "BT".
        let primary = link.split(separator: "+").first.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        } ?? link.lowercased()
        if primary.contains("usb") || primary.contains("cable") { return "USB" }
        if primary.contains("2.4") || primary.contains("receiver") || primary.contains("dongle") { return "2.4G" }
        if primary.contains("bluetooth") { return "BT" }
        return link
    }
}

/// Micro-badge for transport (`USB`, `2.4G`, `BT`) or active layer (`Fn`).
private struct PillTag: View {
    let text: String
    var emphasized = false

    var body: some View {
        Text(text)
            .font(.studioMeta.weight(.medium))
            .foregroundStyle(emphasized ? Color.accentColor : Ink.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(emphasized ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.08))
            )
    }
}

/// Connection-state light shared by both status pills.
struct StatusDot: View {
    let color: Color
    var body: some View {
        Circle()
            .fill(color.gradient)
            .overlay(Circle().strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
            .frame(width: 6.5, height: 6.5)
            .shadow(color: color.opacity(0.55), radius: 3)
    }
}
