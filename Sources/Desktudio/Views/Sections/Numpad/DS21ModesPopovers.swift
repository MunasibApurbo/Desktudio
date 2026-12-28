import AppKit
import SwiftUI

/// Minimal searchable picker for assigning a `DS21Action` to any knob or key.
struct DS21ActionPopover: View {
    let title: String
    let current: DS21Action
    let onSelect: (DS21Action) -> Void
    let onRecordShortcut: () -> Void
    let onTypeText: () -> Void
    let onClose: () -> Void

    @ViewState private var query = ""
    @ViewState private var selectedCategory = "All"
    @FocusState private var searchFocused: Bool

    private var categories: [String] {
        ["All"] + DS21Action.groups.map(\.title)
    }

    private var flattenedGroups: [(groupTitle: String, actions: [DS21Action])] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out = [(String, [DS21Action])]()
        for group in DS21Action.groups {
            if selectedCategory != "All" && group.title != selectedCategory && trimmed.isEmpty {
                continue
            }
            var actions = group.sections.flatMap { $0 }
            for sub in group.submenus {
                actions.append(contentsOf: sub.sections.flatMap { $0 })
            }
            if !trimmed.isEmpty {
                actions = actions.filter { action in
                    action.title.lowercased().contains(trimmed)
                        || (action.legend.top?.lowercased().contains(trimmed) ?? false)
                        || group.title.lowercased().contains(trimmed)
                }
            }
            if !actions.isEmpty {
                out.append((group.title, actions))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.s) {
                SearchField(prompt: title, text: $query)
                    .focused($searchFocused)

                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.xs) {
                            ForEach(categories, id: \.self) { category in
                                let active = selectedCategory == category
                                ChipButton(selected: active) {
                                    selectedCategory = category
                                } label: {
                                    Text(shortCategory(category))
                                        .font(.studioMeta.weight(active ? .semibold : .medium))
                                        .padding(.horizontal, 10)
                                        .frame(height: Hit.compact)
                                }
                            }
                        }
                    }
                }
            }
            .padding(Space.m)

            Divider().opacity(0.28)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if isCustom(current) && query.isEmpty {
                        actionRow(current, badge: nil)
                    }
                    let groups = flattenedGroups
                    if groups.isEmpty {
                        Text("No matches")
                            .font(.studioMeta)
                            .foregroundStyle(Ink.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(groups, id: \.groupTitle) { group in
                            Text(group.groupTitle)
                                .font(.studioMeta.weight(.semibold))
                                .foregroundStyle(Ink.secondary)
                                .padding(.horizontal, 10)
                                .padding(.top, 8)
                                .padding(.bottom, 2)
                            ForEach(group.actions, id: \.self) { option in
                                actionRow(option, badge: option.legend.top)
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            .glassScrollbars(top: 6, bottom: 6, trailing: 2)
            .frame(height: 256)

            Divider().opacity(0.28)

            HStack(spacing: 6) {
                footerAction("Shortcut", icon: "command") {
                    onClose()
                    onRecordShortcut()
                }
                footerAction("Text", icon: "text.cursor") {
                    onClose()
                    onTypeText()
                }
                Spacer()
                ChipButton(selected: current == .disabled) {
                    onSelect(.disabled)
                    onClose()
                } label: {
                    Text("None")
                        .font(.studioMeta.weight(.medium))
                        .padding(.horizontal, 10)
                        .frame(height: Hit.compact)
                }
            }
            .padding(Space.s)
        }
        .frame(width: 280)
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
        .onAppear { searchFocused = true }
    }

    private func footerAction(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
        }
        .buttonStyle(.glassCapsule(size: .small))
    }

    private func actionRow(_ option: DS21Action, badge: String?) -> some View {
        let selected = option == current
        return Button {
            onSelect(option)
            onClose()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.studioMeta.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(selected ? 1 : 0)
                    .frame(width: 14)
                Text(option.title)
                    .font(.studioDetail.weight(selected ? .semibold : .regular))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let badge, !badge.isEmpty, badge != option.title {
                    Text(badge)
                        .font(.studioMeta.monospaced())
                        .foregroundStyle(Ink.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .glassSelectable(RoundedRectangle(cornerRadius: Corner.inner, style: .continuous), selected: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func shortCategory(_ title: String) -> String {
        switch title {
        case "Tabs & Browser": "Tabs"
        case "Window & System": "System"
        case "AI & Dev": "AI"
        default: title
        }
    }

    private func isCustom(_ action: DS21Action) -> Bool {
        switch action {
        case .keystroke, .typeText: true
        default: false
        }
    }
}

/// Minimal searchable app-linking popover with real macOS app icons.
struct DS21AppsPopover: View {
    let profile: DS21AppProfile
    let runningApps: [(name: String, bundleID: String, url: URL?)]
    let installedApps: [(name: String, bundleID: String, url: URL?)]
    let appName: (String) -> String
    let appIcon: (String, URL?) -> NSImage?
    let onToggle: (String) -> Void

    @ViewState private var query = ""
    @FocusState private var searchFocused: Bool

    private var linkedItems: [(name: String, bundleID: String, url: URL?)] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let urlMap = Dictionary(
            (runningApps + installedApps).map { ($0.bundleID.lowercased(), $0.url) },
            uniquingKeysWith: { first, second in first ?? second }
        )
        let availableIDs = Set((runningApps + installedApps).map { $0.bundleID.lowercased() })
        let items = profile.bundleIdentifiers
            // Hide uninstalled preset entries (e.g. 20 unused browsers) unless the user is searching.
            .filter { !trimmed.isEmpty || availableIDs.contains($0.lowercased()) }
            .sorted { appName($0).localizedCaseInsensitiveCompare(appName($1)) == .orderedAscending }
            .map { (appName($0), $0, urlMap[$0.lowercased()] ?? nil) }
        guard !trimmed.isEmpty else { return items }
        return items.filter { $0.0.lowercased().contains(trimmed) || $0.1.lowercased().contains(trimmed) }
    }

    private var availableItems: [(name: String, bundleID: String, url: URL?, running: Bool)] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let linkedSet = Set(profile.bundleIdentifiers.map { $0.lowercased() })
        let runningSet = Set(runningApps.map { $0.bundleID.lowercased() })
        var out: [(String, String, URL?, Bool)] = []
        for app in runningApps where !linkedSet.contains(app.bundleID.lowercased()) {
            out.append((app.name, app.bundleID, app.url, true))
        }
        for app in installedApps where !linkedSet.contains(app.bundleID.lowercased()) && !runningSet.contains(app.bundleID.lowercased()) {
            out.append((app.name, app.bundleID, app.url, false))
        }
        guard !trimmed.isEmpty else { return out }
        return out.filter { $0.0.lowercased().contains(trimmed) || $0.1.lowercased().contains(trimmed) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SearchField(prompt: "\(profile.name) apps", text: $query)
                .focused($searchFocused)
                .padding(Space.m)

            Divider().opacity(0.28)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let linked = linkedItems
                    if !linked.isEmpty {
                        sectionHeader("Linked")
                        ForEach(linked, id: \.bundleID) { app in
                            appRow(name: app.name, bundleID: app.bundleID, url: app.url, isLinked: true, isRunning: false)
                        }
                    }
                    let available = availableItems
                    let running = available.filter(\.running)
                    let installed = available.filter { !$0.running }
                    if !running.isEmpty {
                        sectionHeader("Running")
                        ForEach(running, id: \.bundleID) { app in
                            appRow(name: app.name, bundleID: app.bundleID, url: app.url, isLinked: false, isRunning: true)
                        }
                    }
                    if !installed.isEmpty {
                        sectionHeader("Installed")
                        ForEach(installed, id: \.bundleID) { app in
                            appRow(name: app.name, bundleID: app.bundleID, url: app.url, isLinked: false, isRunning: false)
                        }
                    }
                    if linked.isEmpty && available.isEmpty {
                        Text("No matches")
                            .font(.studioMeta)
                            .foregroundStyle(Ink.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 20)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            .glassScrollbars(top: 6, bottom: 6, trailing: 2)
            .frame(height: 268)
        }
        .frame(width: 260)
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
        .onAppear { searchFocused = true }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.studioMeta.weight(.semibold))
            .foregroundStyle(Ink.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 7)
            .padding(.bottom, 2)
    }

    private func appRow(name: String, bundleID: String, url: URL?, isLinked: Bool, isRunning: Bool) -> some View {
        Button {
            onToggle(bundleID)
        } label: {
            HStack(spacing: 8) {
                if let icon = appIcon(bundleID, url) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 17, height: 17)
                } else {
                    Image(systemName: "app.fill")
                        .font(.studioDetail)
                        .foregroundStyle(Ink.secondary)
                        .frame(width: 17, height: 17)
                }
                Text(name)
                    .font(.studioDetail.weight(isLinked ? .medium : .regular))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if isLinked {
                    Image(systemName: "checkmark")
                        .font(.studioMeta.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                } else if isRunning {
                    StatusDot(color: .green)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .glassSelectable(RoundedRectangle(cornerRadius: Corner.inner, style: .continuous), selected: isLinked)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
