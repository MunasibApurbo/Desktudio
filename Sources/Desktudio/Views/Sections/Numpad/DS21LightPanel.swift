import SwiftUI

/// Lighting controls for the DS21 — matches Keyboard Studio's `LightPanel` structure and controls.
struct DS21LightPanel: View {
    @EnvironmentObject private var store: KeyboardStore
    @ObservedObject private var ds21 = DS21Store.shared

    private static let hueGradientColors: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map {
        Color(hue: $0, saturation: 1, brightness: 1)
    }

    private var lighting: DS21LightingState { ds21.lighting }
    private var lightingActive: Bool { lighting.isOn || ds21.screenSync }
    private var colorPreview: Color {
        Color(hue: Double(lighting.hue) / 255.0, saturation: Double(lighting.saturation) / 255.0, brightness: 1)
    }

    var body: some View {
        SidePanelScroll {
            panelContent
        }
        .disabled(!ds21.isReady)
    }

    private var panelContent: some View {
        Group {
            Toggle(isOn: Binding(
                get: { lightingActive },
                set: { on in
                    withAnimation(.smooth(duration: 0.25)) {
                        ds21.setBacklightOn(on)
                    }
                }
            )) {
                Text("Backlight").font(.studioTitle)
            }
            .toggleStyle(AccentSwitchStyle())

            SoundWaveSyncCardBody(
                audio: ds21.audioMonitor ?? store.audioMonitor,
                color: colorPreview,
                isOn: Binding(
                    get: { lighting.musicSync },
                    set: { on in
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            ds21.setMusicSync(on)
                        }
                    }
                ),
                mode: Binding(get: { lighting.musicMode }, set: { ds21.setMusicMode($0) }),
                colorMode: Binding(get: { lighting.musicColorMode }, set: { ds21.setMusicColorMode($0) }),
                sensitivity: Binding(get: { lighting.musicSensitivity }, set: { ds21.setMusicSensitivity($0) }),
                offsetMs: Binding(get: { lighting.musicSyncOffsetMs }, set: { ds21.setMusicSyncOffset($0) })
            )

            ScreenGlowCardBody(
                sampler: ds21.screenSampler ?? store.screenSampler,
                isOn: Binding(
                    get: { ds21.screenSync },
                    set: { on in
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            ds21.setScreenSync(on)
                        }
                    }
                ),
                followsBrightness: Binding(
                    get: { ds21.screenSyncFollowsBrightness },
                    set: { ds21.screenSyncFollowsBrightness = $0 }
                )
            )

            if !lighting.musicSync && !ds21.screenSync {
                let externalModeName = (lighting.isOn && !DS21LightingCatalog.isSelectable(Int(lighting.effect)))
                    ? DS21LightingCatalog.name(of: Int(lighting.effect))
                    : nil
                VStack(alignment: .leading, spacing: Space.s) {
                    FieldHeader(
                        title: "Effect",
                        value: lighting.isOn ? externalModeName : "Off"
                    )
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.xs), GridItem(.flexible())], spacing: Space.xs) {
                        ForEach(DS21LightingCatalog.selectableEffects) { effect in
                            EffectButton(
                                effect: effect,
                                selected: lighting.isOn && Int(lighting.effect) == effect.id
                            ) {
                                ds21.updateLighting([.effect, .brightness]) {
                                    $0.effect = UInt8(effect.id)
                                    if $0.brightness == 0 {
                                        $0.brightness = $0.lastBrightness > 0 ? $0.lastBrightness : UInt8(DS21LightingCatalog.maxBrightness)
                                    }
                                }
                            }
                        }
                    }
                }

                let speedLevel = DS21LightingState.speedLevel(raw: lighting.speed)
                VStack(alignment: .leading, spacing: Space.s) {
                    FieldHeader(title: "Speed", value: "\(speedLevel)")
                    StepSlider(
                        value: Binding(
                            get: { speedLevel },
                            set: { v in ds21.updateLighting([.speed]) { $0.speed = DS21LightingState.rawSpeed(level: v) } }
                        ),
                        range: DS21LightingCatalog.minSpeedLevel...DS21LightingCatalog.maxSpeedLevel,
                        label: "Speed",
                        accessibilityValueText: "\(speedLevel) of \(DS21LightingCatalog.maxSpeedLevel)"
                    )
                }
                .disabled(!lightingActive)
            }

            let brightnessLevel = DS21LightingState.brightnessLevel(raw: lighting.brightness)
            VStack(alignment: .leading, spacing: Space.s) {
                let title = (lighting.musicSync || ds21.screenSync) ? "Max Brightness" : "Brightness"
                FieldHeader(title: title, value: "\(brightnessLevel)")
                StepSlider(
                    value: Binding(
                        get: { brightnessLevel },
                        set: { v in ds21.updateLighting([.brightness]) { $0.brightness = DS21LightingState.rawBrightness(level: v) } }
                    ),
                    range: 0...DS21LightingCatalog.maxBrightnessLevel,
                    label: title,
                    accessibilityValueText: "\(brightnessLevel) of \(DS21LightingCatalog.maxBrightnessLevel)"
                )
            }
            .disabled(!lightingActive)

            if !lighting.musicSync && !ds21.screenSync {
                Toggle(isOn: Binding(
                    get: { lighting.reactiveTypingRipple },
                    set: { on in
                        withAnimation(.smooth(duration: 0.2)) {
                            ds21.setReactiveRipple(on)
                        }
                    }
                )) {
                    Text("Key Ripples")
                        .font(.studioHeading)
                }
                .toggleStyle(AccentSwitchStyle())
                .disabled(!lightingActive)
            }

            if !ds21.screenSync && (!lighting.musicSync || lighting.musicColorMode == .custom) {
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack {
                        Text("Colour")
                            .font(.studioHeading)
                            .dimsWhenDisabled()
                        Spacer()
                        Button {
                            ds21.applyWallpaperColor()
                        } label: {
                            Label("From Wallpaper", systemImage: "photo")
                        }
                        .buttonStyle(.glassCapsule(size: .small))
                        .help("Use the main colour of your desktop picture")
                    }
                    GradientSlider(
                        value: Binding(
                            get: { Double(lighting.hue) / 255.0 },
                            set: { v in ds21.updateLighting([.color]) { $0.hue = UInt8((v * 255).rounded()) } }
                        ),
                        colors: Self.hueGradientColors,
                        knobColor: Color(hue: Double(lighting.hue) / 255.0, saturation: 1, brightness: 1)
                    )
                    .accessibilityLabel("Hue")
                    GradientSlider(
                        value: Binding(
                            get: { Double(lighting.saturation) / 255.0 },
                            set: { v in ds21.updateLighting([.color]) { $0.saturation = UInt8((v * 255).rounded()) } }
                        ),
                        colors: [.white, Color(hue: Double(lighting.hue) / 255.0, saturation: 1, brightness: 1)],
                        knobColor: Color(hue: Double(lighting.hue) / 255.0, saturation: Double(lighting.saturation) / 255.0, brightness: 1)
                    )
                    .accessibilityLabel("Saturation")
                    ColorSwatchesRow(hue: lighting.hue, saturation: lighting.saturation, swatchSize: 20) { swatch in
                        ds21.updateLighting([.color]) {
                            $0.hue = swatch.hue
                            $0.saturation = swatch.saturation
                        }
                    }
                    .padding(.top, 2)
                }
                .disabled(!lightingActive)
            }
        }
    }
}
