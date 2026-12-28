import AppKit
import SwiftUI

/// Right-side inspector for the DS21's two-setup workflow (Numpad ↔ per-app Productivity).
struct DS21ModesPanel: View {
    @ObservedObject private var ds21 = DS21Store.shared
    @ObservedObject private var productivity = DS21ProductivityStore.shared
    @AppStorage(PeripheralHelper.enabledKey) private var helperEnabled = false
    @ViewState private var editorTab: EditorTab = .knobs
    @ViewState private var activePopoverID: String?
    @ViewState private var showAppsPopover = false
    @ViewState private var recordingMatrixIndex: Int?
    @ViewState private var addingProfile = false
    @ViewState private var newProfileName = ""
    @ViewState private var editingTextTarget: TextEditTarget?
    @ViewState private var draftText = ""

    private enum EditorTab: String, CaseIterable, Identifiable {
        case knobs = "Knobs"
        case keys = "Keys"
        var id: String { rawValue }
    }

    private struct TextEditTarget: Identifiable {
        let id = UUID()
        let label: String
        let apply: (String) -> Void
    }

    private var profile: DS21AppProfile { productivity.editingProfile }

    @MainActor private static var cachedInstalledApps: [(name: String, bundleID: String, url: URL?)]?
    @MainActor private static var cachedInstalledAppsTime: Date = .distantPast
    @MainActor private static var cachedInstalledBundleIDs: Set<String> = []
    @MainActor private static var cachedAppIcons: [String: NSImage] = [:]

    private static let excludedBundleIDs: Set<String> = [
        "com.apple.colorsyncutility",
        "com.apple.console",
        "com.apple.dictionary",
        "com.apple.digitalcolormeter",
        "com.apple.audio.audiomidisetup",
        "com.apple.airport.airportutility",
        "com.apple.bluetoothfileexchange",
        "com.apple.bootcampassistant",
        "com.apple.diskutility",
        "com.apple.grapher",
        "com.apple.keychainaccess",
        "com.apple.migrateassistant",
        "com.apple.screensharing",
        "com.apple.scripteditor2",
        "com.apple.systeminfo",
        "com.apple.voiceoverutility",
        "com.apple.activitymonitor",
        "com.apple.missioncontrol",
        "com.apple.imagecapture",
        "com.apple.clock",
        "com.apple.backup.launcher",
        "com.apple.fontbook",
        "com.apple.helpviewer",
        "com.apple.automator",
        "com.apple.shortcuts",
    ]

    private var runningApps: [(name: String, bundleID: String, url: URL?)] {
        var seen = Set<String>()
        var list = [(String, String, URL?)]()
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier,
                  seen.insert(id.lowercased()).inserted else { continue }
            list.append((app.localizedName ?? appName(id), id, app.bundleURL))
        }
        return list.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }

    @MainActor
    private func installedApps(forceRefresh: Bool = false) -> [(name: String, bundleID: String, url: URL?)] {
        if !forceRefresh,
           let cached = Self.cachedInstalledApps,
           Date().timeIntervalSince(Self.cachedInstalledAppsTime) < 30 {
            return cached
        }
        let fm = FileManager.default
        let ownID = Bundle.main.bundleIdentifier?.lowercased()
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
        var seen = Set<String>()
        var list = [(String, String, URL?)]()

        func recordApp(at url: URL) {
            let lowerName = url.deletingPathExtension().lastPathComponent.lowercased()
            if lowerName.contains("uninstall") || lowerName.contains("control panels setup") || lowerName.contains("raw player") {
                return
            }
            guard let bundle = Bundle(url: url),
                  let id = bundle.bundleIdentifier,
                  id.lowercased() != ownID,
                  !Self.excludedBundleIDs.contains(id.lowercased()),
                  seen.insert(id.lowercased()).inserted else { return }
            list.append((appName(id, appURL: url), id, url))
        }

        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for entry in entries {
                if entry.lastPathComponent == "Utilities" { continue }
                if entry.pathExtension.lowercased() == "app" {
                    recordApp(at: entry)
                } else if (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                          let nested = try? fm.contentsOfDirectory(
                              at: entry,
                              includingPropertiesForKeys: nil,
                              options: [.skipsHiddenFiles]
                          ) {
                    for child in nested where child.pathExtension.lowercased() == "app" {
                        let childName = child.deletingPathExtension().lastPathComponent.lowercased()
                        if childName == entry.lastPathComponent.lowercased() {
                            recordApp(at: child)
                        }
                    }
                }
            }
        }
        let sorted = list.sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
        Self.cachedInstalledApps = sorted
        Self.cachedInstalledAppsTime = Date()
        Self.cachedInstalledBundleIDs = seen
        return sorted
    }

    @MainActor
    private func appIcon(_ bundleID: String, url: URL?) -> NSImage? {
        let key = bundleID.lowercased()
        if let cached = Self.cachedAppIcons[key] { return cached }
        guard let targetURL = url ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: targetURL.path)
        Self.cachedAppIcons[key] = icon
        return icon
    }

    var body: some View {
        SidePanelScroll {
            header

            GlassSegmented(
                selection: Binding(get: { productivity.requestedMode ?? productivity.editingMode }, set: productivity.selectFromPanel),
                options: DS21SetupMode.allCases.map { ($0, $0.title) },
                fill: true
            )
            .accessibilityLabel("Numpad setup mode")
            .animation(Motion.select, value: productivity.requestedMode ?? productivity.editingMode)
            .allowsHitTesting(ds21.busy == nil)

            statusAction

            Group {
                if productivity.editingMode == .numpad {
                    numpadContent.transition(.opacity)
                } else {
                    productivityContent.transition(.opacity)
                }
            }
            .animation(Motion.swap, value: productivity.editingMode)
        }
        .sheet(isPresented: $addingProfile) { newProfileSheet }
        .sheet(item: $editingTextTarget) { target in typeTextSheet(target) }
        .onChange(of: productivity.editingMode) { _, _ in
            activePopoverID = nil
            showAppsPopover = false
            recordingMatrixIndex = nil
        }
        .onChange(of: editorTab) { _, _ in
            activePopoverID = nil
            recordingMatrixIndex = nil
        }
        .onChange(of: productivity.editingProfileID) { _, _ in
            activePopoverID = nil
            recordingMatrixIndex = nil
        }
    }

    // MARK: Header & Alerts

    private var header: some View {
        HStack(spacing: 8) {
            Text("Modes").font(.studioTitle)
            Spacer()
            if productivity.editingMode == .numpad && productivity.numpadKnobsCustomized {
                Button("Reset", action: productivity.resetNumpadKnobs)
                    .buttonStyle(.glassCapsule(size: .small))
            }
            Menu {
                Picker("Knob wiring", selection: $productivity.knobPairing) {
                    ForEach(DS21KnobPairing.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.inline)
                Divider()
                Toggle("Standalone mode", isOn: $productivity.standaloneHardware)
                if productivity.standaloneHardware {
                    Toggle("Encoder macros", isOn: $productivity.encoderMacrosEnabled)
                } else {
                    Toggle("Background helper", isOn: Binding(
                        get: { helperEnabled },
                        set: { enabled in
                            helperEnabled = enabled
                            PeripheralHelper.isEnabled = enabled
                        }
                    ))
                }
                if ds21.isReady && productivity.isInstalledOnHardware && !ds21.supportsLayerControl {
                    Divider()
                    Button("Swap Active Mode") {
                        productivity.flipTrackedHardwareMode()
                    }
                }
                if productivity.editingMode == .productivity {
                    Divider()
                    Button("New Profile") {
                        newProfileName = ""
                        addingProfile = true
                    }
                    Button("Reset Profiles", role: .destructive) {
                        productivity.resetProfiles()
                    }
                    if productivity.profiles.count > 1 {
                        Button("Delete “\(profile.name)”", role: .destructive) {
                            productivity.deleteProfile(id: profile.id)
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.studioMeta.weight(.semibold))
                    .foregroundStyle(Ink.secondary)
                    .frame(width: Hit.compact, height: Hit.compact)
                    .nestedSurface(Circle(), role: .control)
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Modes Options")
        }
    }

    @ViewBuilder
    private var statusAction: some View {
        if !productivity.standaloneHardware && !productivity.trusted {
            permissionRow("Accessibility", action: productivity.requestAccess)
        } else if !productivity.standaloneHardware && !productivity.inputMonitoringTrusted {
            permissionRow("Input Monitoring", action: productivity.requestInputMonitoring)
        } else if !productivity.standaloneHardware && !productivity.tapRunning {
            HStack(spacing: 8) {
                StatusDot(color: .orange)
                Text("Event tap stopped")
                    .font(.studioMeta.weight(.medium))
                    .foregroundStyle(Color.primary)
                Spacer()
                Button("Retry") { productivity.tap.start() }
                    .buttonStyle(.glassCapsule(.prominent, size: .small))
            }
        } else if ds21.isReady && !productivity.isInstalledOnHardware {
            Button {
                if productivity.standaloneHardware {
                    productivity.applyStandaloneNow(notifyOnSuccess: true)
                } else {
                    productivity.select(productivity.activeSetup)
                }
            } label: {
                if ds21.busy != nil {
                    ProgressView().controlSize(.small)
                } else if productivity.standaloneHardware {
                    Text("Save to Numpad").frame(maxWidth: .infinity)
                } else {
                    Text("Apply").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.glassCapsule(.prominent, size: .small))
            .disabled(ds21.busy != nil)
        } else if ds21.isReady && !productivity.standaloneHardware && productivity.awaitingNum && productivity.requestedMode == nil {
            HStack(spacing: 6) {
                StatusDot(color: .orange)
                Text("Press Num")
                    .font(.studioMeta.weight(.medium))
                    .foregroundStyle(Ink.secondary)
                Spacer()
            }
        } else if productivity.needsNumToMatchPanel {
            HStack(spacing: 6) {
                StatusDot(color: .secondary)
                Text("Press Num for \(productivity.editingMode.title)")
                    .font(.studioMeta.weight(.medium))
                    .foregroundStyle(Ink.secondary)
                Spacer()
            }
        }
    }

    private func permissionRow(_ label: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            StatusDot(color: .orange)
            Text(label)
                .font(.studioMeta.weight(.medium))
                .foregroundStyle(Color.primary)
            Spacer()
            Button("Allow", action: action)
                .buttonStyle(.glassCapsule(.prominent, size: .small))
        }
    }

    // MARK: Numpad Mode

    private var numpadContent: some View {
        knobRows(scope: "numpad", knobs: productivity.numpadKnobs) { action, k, part in
            productivity.setNumpadKnobAction(action, knob: k, part: part)
        }
    }

    // MARK: Productivity Mode

    private var productivityContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            profileHeader

            GlassSegmented(
                selection: $editorTab,
                options: EditorTab.allCases.map { ($0, $0.rawValue) },
                size: .small,
                fill: true
            )
            .accessibilityLabel("Productivity editor tab")

            if editorTab == .knobs {
                knobRows(scope: "prod-\(profile.id.uuidString)", knobs: profile.knobs) { action, k, part in
                    productivity.setKnobAction(action, knob: k, part: part, profileID: profile.id)
                }
            } else {
                keysGrid
            }
        }
    }

    private var profileHeader: some View {
        let matched = productivity.matchedAppProfile
        let isEditingActive = matched?.id == profile.id

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Profile", selection: Binding(
                        get: { profile.id },
                        set: {
                            activePopoverID = nil
                            productivity.editingProfileID = $0
                        }
                    )) {
                        ForEach(productivity.profiles) { p in
                            Text(p.name).tag(p.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.inline)
                    Divider()
                    Button("New Profile") {
                        newProfileName = ""
                        addingProfile = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: profile.symbol)
                            .font(.studioMeta.weight(.semibold))
                            .foregroundStyle(Color.primary.opacity(0.9))
                        Text(profile.name)
                            .font(.studioDetail.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: SuiteIcon.chevron, weight: .semibold))
                            .imageScale(.medium)
                            .foregroundStyle(Ink.secondary)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: Hit.compact)
                    .nestedSurface(Capsule(), role: .control)
                    .contentShape(Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)

                Spacer()

                if !productivity.standaloneHardware {
                    Button {
                        showAppsPopover.toggle()
                    } label: {
                        HStack(spacing: 4) {
                            Text("Apps")
                                .font(.studioMeta.weight(.medium))
                            if !profile.bundleIdentifiers.isEmpty {
                                let count = installedLinkedCount
                                if count > 0 {
                                    Text("\(count)")
                                        .font(.studioMeta.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(Ink.secondary)
                                }
                            }
                        }
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 11)
                        .frame(height: Hit.compact)
                        .nestedSurface(Capsule(), role: .control)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .popover(isPresented: $showAppsPopover, arrowEdge: .leading) {
                        DS21AppsPopover(
                            profile: profile,
                            runningApps: runningApps,
                            installedApps: installedApps(forceRefresh: true),
                            appName: { appName($0) },
                            appIcon: { id, url in appIcon(id, url: url) },
                            onToggle: { id in productivity.toggleAppLink(bundleID: id, profileID: profile.id) }
                        )
                    }
                }
            }

            if productivity.standaloneHardware {
                let hwLayer = productivity.standaloneLayer(for: profile.id)
                let isPrimary = hwLayer == DS21TwoSetup.productivityLayer
                HStack(spacing: 6) {
                    StatusDot(color: hwLayer == nil ? .orange : (isPrimary ? .green : .secondary))
                    if let hwLayer {
                        let cycles = productivity.profiles.count > 1
                            && profile.action(forKeyIndex: DS21Layout.index(row: 5, col: 0)) == .launchSkydive
                        Text(cycles ? "L\(hwLayer) · 0 next · Num exit" : "L\(hwLayer) · Num exit")
                            .font(.studioMeta.weight(.medium))
                            .foregroundStyle(Ink.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Not saved (max 5)")
                            .font(.studioMeta.weight(.medium))
                            .foregroundStyle(Color.orange)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if !isPrimary {
                        Button("Use L5") {
                            productivity.applyStandaloneNow(profileID: profile.id, notifyOnSuccess: true)
                        }
                        .buttonStyle(.glassCapsule(size: .small))
                        .disabled(ds21.busy != nil)
                        .help("Assign to Layer 5")
                    }
                }
                .padding(.horizontal, 2)
            } else if let front = productivity.frontmostAppName, let frontID = productivity.frontmostBundleID {
                HStack(spacing: 6) {
                    if let icon = appIcon(frontID, url: nil) {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 14, height: 14)
                    } else {
                        StatusDot(color: matched == nil ? .secondary : .green)
                    }
                    Text(front)
                        .font(.studioMeta.weight(.medium))
                        .foregroundStyle(Color.primary.opacity(0.85))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let matched {
                        if isEditingActive {
                            HStack(spacing: 4) {
                                StatusDot(color: .green)
                                Text("Active")
                                    .font(.studioMeta.weight(.medium))
                                    .foregroundStyle(Color.green)
                            }
                        } else {
                            Button {
                                activePopoverID = nil
                                productivity.editingProfileID = matched.id
                            } label: {
                                Text(matched.name)
                                    .font(.studioMeta.weight(.medium))
                                    .foregroundStyle(Ink.secondary)
                                    .padding(.horizontal, 8)
                                    .frame(height: 22)
                                    .nestedSurface(Capsule(), role: .track)
                            }
                            .buttonStyle(PressScaleButtonStyle())
                            .help("Switch to \(matched.name)")
                        }
                    } else {
                        Text("Default")
                            .font(.studioMeta)
                            .foregroundStyle(Ink.secondary)
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private var installedLinkedCount: Int {
        _ = installedApps()
        let installed = Self.cachedInstalledBundleIDs
        let running = Set(
            NSWorkspace.shared.runningApplications.compactMap {
                $0.activationPolicy == .regular ? $0.bundleIdentifier?.lowercased() : nil
            }
        )
        return profile.bundleIdentifiers.count(where: {
            let lower = $0.lowercased()
            return installed.contains(lower) || running.contains(lower)
        })
    }

    // MARK: Flat Hairline Knob Rows (Zero Nested Cards)

    private func knobRows(
        scope: String,
        knobs: [DS21KnobActions],
        onSelect: @escaping (DS21Action, Int, DS21ProductivityStore.KnobPart) -> Void
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { k in
                knobRow(k, scope: scope, knobs: knobs) { action, part in
                    onSelect(action, k, part)
                }
                if k < 3 {
                    Divider().opacity(0.24)
                }
            }
        }
    }

    private func knobRow(
        _ k: Int,
        scope: String,
        knobs: [DS21KnobActions],
        onSelect: @escaping (DS21Action, DS21ProductivityStore.KnobPart) -> Void
    ) -> some View {
        let knob = k < knobs.count
            ? knobs[k]
            : DS21KnobActions(ccw: .disabled, cw: .disabled, press: .disabled)
        let flipped = productivity.invertedKnobs.contains(k)
        let pressIdx = DS21Layout.index(row: 0, col: k)
        let ccwIdx = productivity.knobPairing.matrixIndex(knob: k, clockwise: flipped)
        let cwIdx = productivity.knobPairing.matrixIndex(knob: k, clockwise: !flipped)
        let last = productivity.lastTriggered?.matrixIndex
        let hot = last == pressIdx || last == ccwIdx || last == cwIdx

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if hot {
                    StatusDot(color: .green)
                }
                Text("K\(k + 1)")
                    .font(.studioMeta.monospaced().weight(.semibold))
                    .foregroundStyle(Ink.secondary)
                Spacer()
                Button {
                    productivity.toggleInvertKnob(k)
                } label: {
                    if flipped {
                        Text("Flipped")
                            .font(.studioMeta.weight(.semibold))
                            .foregroundStyle(Color.orange)
                    } else {
                        Image(systemName: "arrow.2.squarepath")
                            .font(.studioMeta.weight(.medium))
                            .foregroundStyle(Ink.secondary.opacity(0.65))
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(flipped ? "Restore Knob \(k + 1) Direction" : "Flip Knob \(k + 1) Direction")
            }

            HStack(spacing: 5) {
                knobSlotButton(
                    id: "\(scope)-k\(k)-ccw",
                    glyph: "−",
                    action: knob.ccw,
                    matrixIndex: ccwIdx,
                    title: "K\(k + 1) −"
                ) { onSelect($0, .ccw) }

                knobSlotButton(
                    id: "\(scope)-k\(k)-cw",
                    glyph: "+",
                    action: knob.cw,
                    matrixIndex: cwIdx,
                    title: "K\(k + 1) +"
                ) { onSelect($0, .cw) }

                knobSlotButton(
                    id: "\(scope)-k\(k)-press",
                    glyph: "●",
                    action: knob.press,
                    matrixIndex: pressIdx,
                    title: "K\(k + 1) Press"
                ) { onSelect($0, .press) }
            }
        }
        .padding(.vertical, 8)
    }

    private func knobSlotButton(
        id: String,
        glyph: String,
        action: DS21Action,
        matrixIndex: Int,
        title: String,
        onSelect: @escaping (DS21Action) -> Void
    ) -> some View {
        let hot = productivity.lastTriggered?.matrixIndex == matrixIndex
        let isRecording = recordingMatrixIndex == matrixIndex
        let isOpen = Binding(
            get: { activePopoverID == id },
            set: { open in activePopoverID = open ? id : (activePopoverID == id ? nil : activePopoverID) }
        )

        return Group {
            if isRecording {
                DS21ShortcutCaptureButton(
                    onCapture: { ks in
                        recordingMatrixIndex = nil
                        onSelect(.keystroke(ks))
                    },
                    onCancel: { recordingMatrixIndex = nil }
                )
            } else {
                Button {
                    activePopoverID = id
                } label: {
                    HStack(spacing: 3) {
                        Text(glyph)
                            .font(.system(size: glyph == "●" ? 6 : 11, weight: .bold))
                            .foregroundStyle(hot ? Color.accentColor : Ink.secondary.opacity(0.7))
                        Text(shortActionName(action))
                            .font(.studioMeta.weight(.medium))
                            .foregroundStyle(hot ? Color.accentColor : Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 9)
                    .frame(height: Hit.small)
                    .chip(Capsule(), selected: hot)
                }
                .buttonStyle(PressScaleButtonStyle())
                .popover(isPresented: isOpen, arrowEdge: .leading) {
                    DS21ActionPopover(
                        title: title,
                        current: action,
                        onSelect: onSelect,
                        onRecordShortcut: { recordingMatrixIndex = matrixIndex },
                        onTypeText: {
                            if case .typeText(let existing) = action { draftText = existing } else { draftText = "" }
                            editingTextTarget = TextEditTarget(label: title) { text in
                                onSelect(.typeText(text))
                            }
                        },
                        onClose: { activePopoverID = nil }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Visual 4×5 Key Grid

    private var keysGrid: some View {
        let gap: CGFloat = 5
        let cellW: CGFloat = 57
        let cellH: CGFloat = 43

        return VStack(spacing: gap) {
            HStack(spacing: gap) {
                lockedKeyTile("Num", "Mode", width: cellW, height: cellH)
                gridKeyTile(row: 1, col: 1, width: cellW, height: cellH)
                gridKeyTile(row: 1, col: 2, width: cellW, height: cellH)
                gridKeyTile(row: 1, col: 3, width: cellW, height: cellH)
            }
            HStack(spacing: gap) {
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        gridKeyTile(row: 2, col: 0, width: cellW, height: cellH)
                        gridKeyTile(row: 2, col: 1, width: cellW, height: cellH)
                        gridKeyTile(row: 2, col: 2, width: cellW, height: cellH)
                    }
                    HStack(spacing: gap) {
                        gridKeyTile(row: 3, col: 0, width: cellW, height: cellH)
                        gridKeyTile(row: 3, col: 1, width: cellW, height: cellH)
                        gridKeyTile(row: 3, col: 2, width: cellW, height: cellH)
                    }
                }
                gridKeyTile(row: 3, col: 3, width: cellW, height: cellH * 2 + gap)
            }
            HStack(spacing: gap) {
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        gridKeyTile(row: 4, col: 0, width: cellW, height: cellH)
                        gridKeyTile(row: 4, col: 1, width: cellW, height: cellH)
                        gridKeyTile(row: 4, col: 2, width: cellW, height: cellH)
                    }
                    HStack(spacing: gap) {
                        gridKeyTile(row: 5, col: 0, width: cellW * 2 + gap, height: cellH)
                        gridKeyTile(row: 5, col: 2, width: cellW, height: cellH)
                    }
                }
                gridKeyTile(row: 4, col: 3, width: cellW, height: cellH * 2 + gap)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func lockedKeyTile(_ printed: String, _ label: String, width: CGFloat, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(printed)
                .font(.studioMeta.weight(.semibold))
                .foregroundStyle(Ink.secondary.opacity(0.7))
            Spacer(minLength: 0)
            Text(label)
                .font(.studioMeta.weight(.medium))
                .foregroundStyle(Ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .padding(7)
        .frame(width: width, height: height, alignment: .topLeading)
        .nestedSurface(RoundedRectangle(cornerRadius: Corner.inner, style: .continuous), role: .track)
    }

    private func gridKeyTile(row: Int, col: Int, width: CGFloat, height: CGFloat) -> some View {
        let idx = DS21Layout.index(row: row, col: col)
        let printed = DS21Layout.slot(at: idx)?.printedMain ?? "?"
        let action = profile.action(forKeyIndex: idx)
        let isStandaloneCycleKey = productivity.standaloneHardware
            && idx == DS21Layout.index(row: 5, col: 0)
            && action == .launchSkydive
            && productivity.profiles.count > 1
        let tileMain = isStandaloneCycleKey ? "Next Mode" : action.legend.main
        let hot = productivity.lastTriggered?.matrixIndex == idx
        let isRecording = recordingMatrixIndex == idx
        let id = "key-\(profile.id.uuidString)-\(idx)"
        let isOpen = Binding(
            get: { activePopoverID == id },
            set: { open in activePopoverID = open ? id : (activePopoverID == id ? nil : activePopoverID) }
        )

        return Group {
            if isRecording {
                DS21ShortcutCaptureButton(
                    onCapture: { ks in
                        recordingMatrixIndex = nil
                        productivity.setKeyAction(.keystroke(ks), matrixIndex: idx, profileID: profile.id)
                    },
                    onCancel: { recordingMatrixIndex = nil }
                )
                .frame(width: width, height: height)
            } else {
                Button {
                    activePopoverID = id
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(printed)
                            .font(.studioMeta.weight(.semibold))
                            .foregroundStyle(hot ? Color.accentColor : Ink.secondary.opacity(0.8))
                        Spacer(minLength: 0)
                        Text(tileMain)
                            .font(.studioMeta.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                    }
                    .padding(7)
                    .frame(width: width, height: height, alignment: .topLeading)
                    .chip(RoundedRectangle(cornerRadius: Corner.inner, style: .continuous), selected: hot)
                }
                .buttonStyle(PressScaleButtonStyle())
                .popover(isPresented: isOpen, arrowEdge: .leading) {
                    DS21ActionPopover(
                        title: printed,
                        current: action,
                        onSelect: { chosen in
                            productivity.setKeyAction(chosen, matrixIndex: idx, profileID: profile.id)
                        },
                        onRecordShortcut: { recordingMatrixIndex = idx },
                        onTypeText: {
                            if case .typeText(let existing) = action { draftText = existing } else { draftText = "" }
                            editingTextTarget = TextEditTarget(label: printed) { text in
                                productivity.setKeyAction(.typeText(text), matrixIndex: idx, profileID: profile.id)
                            }
                        },
                        onClose: { activePopoverID = nil }
                    )
                }
            }
        }
    }

    private func shortActionName(_ action: DS21Action) -> String {
        switch action {
        case .mediaScrubBack: "Scrub −"
        case .mediaScrubForward: "Scrub +"
        case .playPauseMedia: "Play"
        case .playPauseSpace: "Space"
        case .prevTrack: "Prev"
        case .nextTrack: "Next"
        case .volumeDown: "Vol −"
        case .volumeUp: "Vol +"
        case .previousSpace: "Space ←"
        case .nextSpace: "Space →"
        case .missionControl: "Mission"
        case .scrollBottom: "Bottom"
        case .scrollTop: "Top"
        case .scrollUp: "Up"
        case .scrollDown: "Down"
        case .scrollLeft: "Left"
        case .scrollRight: "Right"
        case .zoomReset: "Reset"
        case .zoomOut: "Zoom −"
        case .zoomIn: "Zoom +"
        case .fullscreenVideo: "Full"
        case .browserBack: "Back"
        case .browserForward: "Fwd"
        case .spotlight: "Search"
        case .addressBar: "⌘L"
        case .calculator: "Calc"
        case .prevTab: "Tab ←"
        case .nextTab: "Tab →"
        case .reopenTab: "Reopen"
        case .deleteWordBack: "Del Word"
        case .deleteLineBack: "Clear"
        case .historyPrev: "Hist ↑"
        case .historyNext: "Hist ↓"
        case .acceptSuggestion: "Tab"
        case .slashCommand: "/"
        case .attachContext: "@"
        case .interruptRun: "⌃C"
        case .submitPrompt: "Submit"
        case .newChat: "New Chat"
        case .toggleSidebar: "Sidebar"
        default: action.title
        }
    }

    // MARK: Sheets & Helpers

    private var newProfileSheet: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("New Profile").font(.studioTitle)
            TextField("Name", text: $newProfileName)
                .glassField(width: 240)
                .onSubmit(createProfile)
            HStack {
                Spacer()
                Button("Cancel") { addingProfile = false }
                    .buttonStyle(.glassCapsule(size: .small))
                Button("Create", action: createProfile)
                    .buttonStyle(.glassCapsule(.prominent, size: .small))
                    .disabled(newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Space.xl)
        .frame(width: 288)
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
    }

    private func typeTextSheet(_ target: TextEditTarget) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Type Text").font(.studioTitle)
            TextField("Text", text: $draftText)
                .glassField(width: 240)
                .onSubmit {
                    if !draftText.isEmpty { target.apply(draftText) }
                    editingTextTarget = nil
                }
            HStack {
                Spacer()
                Button("Cancel") { editingTextTarget = nil }
                    .buttonStyle(.glassCapsule(size: .small))
                Button("Save") {
                    if !draftText.isEmpty { target.apply(draftText) }
                    editingTextTarget = nil
                }
                .buttonStyle(.glassCapsule(.prominent, size: .small))
                .disabled(draftText.isEmpty)
            }
        }
        .padding(Space.xl)
        .frame(width: 288)
        .environment(\.insideGlassPanel, true)
        .studioAppearance()
    }

    private func createProfile() {
        if productivity.addProfile(name: newProfileName) != nil {
            addingProfile = false
            newProfileName = ""
        }
    }

    private func appName(_ bundleID: String, appURL: URL? = nil) -> String {
        switch bundleID.lowercased() {
        case "company.thebrowser.dia": return "Dia"
        case "company.thebrowser.browser": return "Arc"
        case "app.zen-browser.zen": return "Zen"
        case "com.openai.codex", "com.openai.chat": return "ChatGPT"
        case "com.google.antigravity": return "Antigravity"
        case "com.meta.endo": return "Muse"
        case "com.spotify.client": return "Spotify"
        case "com.apple.music": return "Music"
        case "com.blackmagic-design.davinciresolve": return "DaVinci Resolve"
        default: break
        }
        if let url = appURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return last.prefix(1).uppercased() + last.dropFirst()
    }
}

private struct DS21ShortcutCaptureButton: View {
    let onCapture: (Keystroke) -> Void
    let onCancel: () -> Void
    @ViewState private var monitor: Any?
    @ViewState private var resignObserver: NSObjectProtocol?

    var body: some View {
        Button("Press") {
            stop()
            onCancel()
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .buttonStyle(.glassCapsule(.prominent, size: .small))
        .onAppear {
            KeyEventTap.isCapturingShortcut = true
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    stop()
                    onCancel()
                }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                if NSApp.keyWindow?.firstResponder is NSText { return event }
                let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
                // Let Quit (⌘Q) and Settings (⌘,) through untouched.
                if mods == .command, let chars = event.charactersIgnoringModifiers?.lowercased(),
                   chars == "q" || chars == "," {
                    stop()
                    onCancel()
                    return event
                }
                if event.keyCode == 53 && mods.isEmpty {
                    stop()
                    onCancel()
                    return nil
                }
                stop()
                onCapture(Keystroke.from(event))
                return nil
            }
        }
        .onDisappear { stop() }
    }

    private func stop() {
        KeyEventTap.isCapturingShortcut = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
    }
}
