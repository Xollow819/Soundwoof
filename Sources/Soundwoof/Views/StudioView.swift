import AppKit
import SwiftUI

/// Full Soundwoof Studio window for EQ, sound enhancement effects,
/// preset management, per-app routing, and system/permission settings.
struct StudioView: View {
    @ObservedObject var model: MixerModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewState private var selectedSection: StudioSection = .eqAndEffects
    @ViewState private var showingSavePresetSheet: Bool = false
    @ViewState private var newPresetName: String = ""
    @ViewState private var showingDeleteConfirmation: Bool = false
    @ViewState private var appSearchText: String = ""
    @ViewState private var showActiveAppsOnly: Bool = false

    init(model: MixerModel) {
        self.model = model
    }

    private enum StudioSection: String, CaseIterable {
        case eqAndEffects = "Sound"
        case appsAndRouting = "Apps"
        case system = "Settings"
    }

    private var selectedPreset: MixerPreset? {
        model.presets.first { $0.id == model.presetID }
    }

    private var canDeleteSelectedPreset: Bool {
        guard let preset = selectedPreset else { return false }
        return !preset.isBuiltIn
    }

    private var frequencies: [Double] {
        model.effects.bandFrequencies
    }

    private var normalizedEQBands: [Double] {
        frequencies.indices.map { index in
            index < model.effects.eq.count ? model.effects.eq[index] : 0
        }
    }

    private var hasAnyActiveEffectModification: Bool {
        let eqModified = normalizedEQBands.contains { abs($0) > 0.05 }
        let fx = model.effects
        return eqModified
            || abs(fx.preamp) > 0.05
            || fx.bass > 0.005
            || fx.clarity > 0.005
            || fx.ambience > 0.005
            || fx.width > 0.005
            || fx.dynamics > 0.005
            || fx.leveling > 0.005
            || abs(fx.balance) > 0.01
    }

    var body: some View {
        VStack(spacing: 0) {
            studioToolbar

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusBanner

                    switch selectedSection {
                    case .eqAndEffects:
                        eqAndEffectsContent
                    case .appsAndRouting:
                        appsAndRoutingContent
                    case .system:
                        systemAndPermissionsContent
                    }
                }
                .padding(18)
            }
        }
        .frame(minWidth: 620, minHeight: 490)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.enabled)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.effects.bypass)
        .sheet(isPresented: $showingSavePresetSheet) {
            SavePresetSheet(
                presetName: $newPresetName,
                existingNames: Set(model.presets.map { $0.name.lowercased() }),
                onSave: { trimmed in
                    model.savePreset(trimmed)
                    showingSavePresetSheet = false
                },
                onCancel: {
                    showingSavePresetSheet = false
                }
            )
        }
        .confirmationDialog(
            "Delete Preset?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            if let preset = selectedPreset, !preset.isBuiltIn {
                Button("Delete \"\(preset.name)\"", role: .destructive) {
                    model.deletePreset(preset.id)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let preset = selectedPreset {
                Text("This permanently removes the custom preset \"\(preset.name)\".")
            }
        }
    }

    // MARK: - Studio Toolbar

    private var studioToolbar: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Spacer()

            Picker("Studio Section", selection: $selectedSection) {
                ForEach(StudioSection.allCases, id: \.self) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 260)

            Spacer()

            Toggle("Audio Engine", isOn: Binding(
                get: { model.enabled || model.isStarting },
                set: { model.setEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .disabled(model.isStarting)
            .accessibilityValue(model.isStarting ? "Starting" : (model.enabled ? "On" : "Off"))
            .help(model.isStarting ? "Starting Soundwoof" : (model.enabled ? "Turn off Soundwoof" : "Turn on Soundwoof"))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let message = model.statusMessage, !message.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "info.circle")
                    .accessibilityHidden(true)
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .soundwoofContentCard()
        }
    }

    // MARK: - Section 1: EQ & Effects

    private var eqAndEffectsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            presetAndEffectsBar

            if model.enabled {
                processedLevel
            }

            eqMainCard

            effectsGrid
        }
    }

    private var processedLevel: some View {
        let peak = model.processedPeak
        let db = peak > 0 ? max(-60, 20 * log10(peak)) : -60
        let limited = peak >= 0.979
        let label = peak > 0.001 ? String(format: "%.1f dBFS", db) : "−∞ dBFS"
        return HStack(spacing: 12) {
            Text("Peak")
                .font(.caption.weight(.semibold))
            ProgressView(value: (db + 60) / 60)
                .tint(limited ? SoundwoofTheme.warning : SoundwoofTheme.accent)
                .accessibilityHidden(true)
            Text(limited ? "\(label) · Limiter" : label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(limited ? SoundwoofTheme.warning : .secondary)
        }
        .padding(10)
        .soundwoofContentCard()
        .accessibilityElement(children: .combine)
    }

    private var presetAndEffectsBar: some View {
        SoundwoofGlassContainer(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text("Preset")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if model.presets.isEmpty {
                        Text("No presets available")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        Picker(
                            "Preset",
                            selection: Binding(
                                get: { model.presetID },
                                set: { model.selectPreset($0) }
                            )
                        ) {
                            presetChoices(model.presets, selectedID: model.presetID)
                        }
                        .labelsHidden()
                        .frame(minWidth: 140, maxWidth: 210)
                        .accessibilityLabel("Active preset")
                        .accessibilityValue(selectedPreset?.name ?? "Custom")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .soundwoofGlassSurface(cornerRadius: SoundwoofTheme.controlCornerRadius)

                Menu {
                    Button {
                        model.importPresets()
                    } label: {
                        Label("Import Preset…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        newPresetName = ""
                        showingSavePresetSheet = true
                    } label: {
                        Label("Save Preset…", systemImage: "square.and.arrow.down")
                    }
                    .keyboardShortcut("s", modifiers: .command)
                    Button(role: .destructive) {
                        showingDeleteConfirmation = true
                    } label: {
                        Label("Delete Preset", systemImage: "trash")
                    }
                    .disabled(!canDeleteSelectedPreset)
                } label: {
                    Label("Manage", systemImage: "ellipsis.circle")
                }
                .help("Import, save, or delete presets")

                Spacer()

                Button {
                    resetEffectsToFlat()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                }
                .soundwoofAdaptiveButton(prominent: false)
                .disabled(!hasAnyActiveEffectModification)
                .help("Reset EQ bands, preamp, and enhancement effects to neutral")

                Button {
                    var updated = model.effects
                    updated.bypass.toggle()
                    model.setEffects(updated)
                } label: {
                    Label(
                        model.effects.bypass ? "FX Off" : "FX On",
                        systemImage: model.effects.bypass ? "waveform.slash" : "waveform"
                    )
                }
                .soundwoofAdaptiveButton(prominent: !model.effects.bypass && model.enabled)
                .keyboardShortcut("b", modifiers: .command)
                .help("Turn effects on or off (⌘B)")
                .accessibilityLabel("Effects")
                .accessibilityValue(model.effects.bypass ? "Off" : "On")
            }
        }
    }

    private var eqMainCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(frequencies.count)-Band Equalizer & Preamp")
                        .font(.headline)
                    Text("Click and drag or focus any fader and press ↑ / ↓ (Shift for 0.5 dB steps, 0 or double-click to flatten).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Toggle("EQ", isOn: Binding(
                    get: { model.effects.eqDisabled != true },
                    set: { enabled in
                        var updated = model.effects
                        updated.eqDisabled = enabled ? nil : true
                        model.setEffects(updated)
                    }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel("Equalizer")
            }

            EQResponseCurveView(
                frequencies: frequencies,
                gains: normalizedEQBands,
                preamp: model.effects.preamp,
                gainLimit: model.effects.eqGainRange.upperBound,
                eqDisabled: model.effects.eqDisabled == true,
                isBypassed: model.effects.bypass || !model.enabled
            )
            .frame(height: 120)

            HStack(alignment: .bottom, spacing: 10) {
                if frequencies.count > 10 {
                    ScrollView(.horizontal) { eqFaders }
                } else {
                    eqFaders
                }

                Divider()
                    .frame(height: 170)
                    .padding(.horizontal, 4)

                VerticalStudioFader(
                    title: "Preamp",
                    accessibilityTitle: "Preamp gain",
                    value: model.effects.preamp,
                    range: -12...6,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    valueText: SoundwoofFormat.decibels(model.effects.preamp),
                    onChange: { newValue in
                        var updated = model.effects
                        updated.preamp = min(max(newValue, -12), 6)
                        model.setEffects(updated)
                    }
                )
                .frame(width: 66)
            }
        }
        .padding(16)
        .soundwoofContentCard()
    }

    private var effectsGrid: some View {
        HStack(alignment: .top, spacing: 12) {
            effectCard(title: "Tone & Clarity", symbol: "dial.medium") {
                StudioEffectSlider(
                    title: "Bass",
                    subtitle: "Low-frequency weight",
                    value: model.effects.bass,
                    range: 0...1,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    formattedValue: SoundwoofFormat.percentage(model.effects.bass),
                    onChange: { value in
                        var updated = model.effects
                        updated.bass = value
                        model.setEffects(updated)
                    }
                )

                Divider()

                StudioEffectSlider(
                    title: "Clarity",
                    subtitle: "Upper-mid vocal & detail presence",
                    value: model.effects.clarity,
                    range: 0...1,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    formattedValue: SoundwoofFormat.percentage(model.effects.clarity),
                    onChange: { value in
                        var updated = model.effects
                        updated.clarity = value
                        model.setEffects(updated)
                    }
                )
            }

            effectCard(title: "Space & Balance", symbol: "headphones") {
                StudioEffectSlider(
                    title: "Ambience",
                    subtitle: "Room depth (may add slight latency)",
                    value: model.effects.ambience,
                    range: 0...1,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    formattedValue: SoundwoofFormat.percentage(model.effects.ambience),
                    onChange: { value in
                        var updated = model.effects
                        updated.ambience = value
                        model.setEffects(updated)
                    }
                )

                Divider()

                StudioEffectSlider(
                    title: "Stereo Width",
                    subtitle: "Mid/side spatial expansion",
                    value: model.effects.width,
                    range: 0...1,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    formattedValue: SoundwoofFormat.percentage(model.effects.width),
                    onChange: { value in
                        var updated = model.effects
                        updated.width = value
                        model.setEffects(updated)
                    }
                )

                Divider()

                StudioEffectSlider(
                    title: "Balance",
                    subtitle: "Left / right channel offset",
                    value: model.effects.balance,
                    range: -1...1,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    formattedValue: SoundwoofFormat.balance(model.effects.balance),
                    onChange: { value in
                        var updated = model.effects
                        updated.balance = abs(value) < 0.025 ? 0 : value
                        model.setEffects(updated)
                    }
                )
            }

            effectCard(title: "Dynamics & Leveling", symbol: "waveform.path.ecg") {
                StudioEffectSlider(
                    title: "Dynamic Boost",
                    subtitle: "Punch and transient energy",
                    value: model.effects.dynamics,
                    range: 0...1,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    formattedValue: SoundwoofFormat.percentage(model.effects.dynamics),
                    onChange: { value in
                        var updated = model.effects
                        updated.dynamics = value
                        model.setEffects(updated)
                    }
                )

                Divider()

                StudioEffectSlider(
                    title: "Loudness Leveling",
                    subtitle: "Evens quiet & loud passages",
                    value: model.effects.leveling,
                    range: 0...1,
                    neutralValue: 0,
                    isDimmed: model.effects.bypass || !model.enabled,
                    formattedValue: SoundwoofFormat.percentage(model.effects.leveling),
                    onChange: { value in
                        var updated = model.effects
                        updated.leveling = value
                        model.setEffects(updated)
                    }
                )
            }
        }
    }

    private func effectCard<Content: View>(
        title: String,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .soundwoofContentCard()
    }

    private func setEQBand(_ value: Double, at index: Int) {
        var updated = model.effects
        guard updated.eq.indices.contains(index) else { return }
        updated.eq[index] = value
        model.setEffects(updated)
    }

    private var eqFaders: some View {
        HStack(alignment: .bottom, spacing: 10) {
            ForEach(Array(frequencies.enumerated()), id: \.offset) { index, frequency in
                VerticalStudioFader(
                    title: SoundwoofFormat.shortFrequency(frequency),
                    accessibilityTitle: "\(SoundwoofFormat.frequency(frequency)) band",
                    value: normalizedEQBands[index],
                    range: model.effects.eqGainRange,
                    neutralValue: 0,
                    isDimmed: model.effects.eqDisabled == true || model.effects.bypass || !model.enabled,
                    valueText: SoundwoofFormat.decibels(normalizedEQBands[index]),
                    onChange: { setEQBand($0, at: index) }
                )
                .frame(minWidth: frequencies.count > 10 ? 48 : nil, maxWidth: .infinity)
            }
        }
    }

    private func resetEffectsToFlat() {
        var updated = model.effects
        updated.eq = Array(repeating: 0.0, count: max(frequencies.count, updated.eq.count))
        updated.preamp = 0
        updated.bass = 0
        updated.clarity = 0
        updated.ambience = 0
        updated.width = 0
        updated.dynamics = 0
        updated.leveling = 0
        updated.balance = 0
        model.setEffects(updated)
    }

    // MARK: - Section 2: Apps & Routing

    private var filteredStudioApps: [MixerApp] {
        model.apps.filter { app in
            if showActiveAppsOnly && !app.isActive {
                return false
            }
            let query = appSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty && !app.name.localizedCaseInsensitiveContains(query) {
                return false
            }
            return true
        }
    }

    private var appsAndRoutingContent: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text("Per-App Mixer")
                        .font(.headline)

                    Spacer()

                    Toggle("Active only", isOn: $showActiveAppsOnly)
                        .toggleStyle(.checkbox)
                        .font(.caption)

                    TextField("Search apps…", text: $appSearchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)

                    Button("Reset All") {
                        for app in model.apps {
                            if app.isMuted {
                                model.toggleMute(for: app.id)
                            }
                            if abs(app.volume - 1.0) > 0.005 {
                                model.setVolume(1.0, for: app.id)
                            }
                        }
                    }
                    .soundwoofAdaptiveButton(prominent: false)
                    .controlSize(.small)
                    .disabled(!model.apps.contains { $0.isMuted || abs($0.volume - 1.0) > 0.005 })
                }

                if model.apps.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "speaker.wave.2.bubble.left")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("No Audio Apps Detected")
                            .font(.headline)
                        Text("Apps producing audio appear here automatically. You can still configure EQ and presets while waiting for playback.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 360)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else if filteredStudioApps.isEmpty {
                    Text("No apps match your current filter.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                } else {
                    VStack(spacing: 8) {
                        ForEach(filteredStudioApps) { app in
                            StudioAppRow(
                                app: app,
                                engineEnabled: model.enabled,
                                onSetVolume: { model.setVolume($0, for: app.id) },
                                onToggleMute: { model.toggleMute(for: app.id) }
                            )
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .soundwoofContentCard()

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(model.hardwareVolumeAvailable ? "Master Volume" : "Managed Mix Gain")
                        .font(.headline)

                    let canEditMaster = !model.outputID.isEmpty && (model.hardwareVolumeAvailable || model.enabled)

                    HStack(spacing: 8) {
                        Slider(
                            value: Binding(
                                get: { model.masterVolume },
                                set: { model.setMasterVolume($0) }
                            ),
                            in: 0...1
                        )
                        .tint(canEditMaster ? SoundwoofTheme.accent : .secondary)
                        .disabled(!canEditMaster)
                        .accessibilityLabel(model.hardwareVolumeAvailable ? "Master volume" : "Managed mix volume")
                        .accessibilityValue(SoundwoofFormat.percentage(model.masterVolume))

                        Text(SoundwoofFormat.percentage(model.masterVolume))
                            .font(.callout.monospacedDigit().weight(.medium))
                            .frame(width: 44, alignment: .trailing)
                    }

                    Text(
                        model.hardwareVolumeAvailable
                            ? "Controls output volume for the selected device."
                            : (model.enabled
                                ? "Hardware volume is unavailable for this output. This slider scales the managed app mix."
                                : "Hardware volume is unavailable for this output. Activate Soundwoof to adjust the managed mix.")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .soundwoofContentCard()

                VStack(alignment: .leading, spacing: 10) {
                    Text("Output Devices")
                        .font(.headline)

                    if model.outputs.isEmpty {
                        Text("No output devices reported.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.outputs) { output in
                            let isSelected = output.id == model.outputID
                            Button {
                                model.selectOutput(output.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: output.symbol.isEmpty ? "hifispeaker" : output.symbol)
                                        .font(.body)
                                        .foregroundStyle(isSelected ? SoundwoofTheme.accent : .secondary)
                                        .frame(width: 22)

                                    Text(output.name)
                                        .font(.callout.weight(isSelected ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Spacer()

                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(SoundwoofTheme.accent)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    isSelected
                                        ? SoundwoofTheme.accent.opacity(0.12)
                                        : Color.primary.opacity(0.03),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(
                                            isSelected ? SoundwoofTheme.accent.opacity(0.45) : Color.primary.opacity(0.08),
                                            lineWidth: 1
                                        )
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                .padding(14)
                .soundwoofContentCard()
            }
            .frame(width: 240)
        }
    }

    // MARK: - Section 3: Permissions & System

    private var systemAndPermissionsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("System Audio Recording Permission", systemImage: "hand.raised.fill")
                        .font(.headline)

                    Text(
                        model.statusMessage ??
                            "Soundwoof captures per-app audio locally using Apple's driverless Core Audio process tap API (macOS 14.2+). Grant System Audio Recording access in macOS Privacy & Security so Soundwoof can adjust individual app volumes and apply EQ."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Button {
                            model.openPrivacySettings()
                        } label: {
                            Label("Open Privacy Settings…", systemImage: "gear")
                        }
                        .soundwoofAdaptiveButton(prominent: true)

                        if !model.enabled && !model.isStarting {
                            Button("Activate Audio Engine") {
                                model.setEnabled(true)
                            }
                            .soundwoofAdaptiveButton(prominent: false)
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .soundwoofContentCard()

                VStack(alignment: .leading, spacing: 10) {
                    Label("Driverless Architecture", systemImage: "cpu")
                        .font(.headline)

                    Text("• No virtual kernel or AudioDriverKit extension required.\n• Audio stays strictly on your Mac — nothing is recorded to disk or sent over the network.\n• Turning off the global engine switch restores unmodified system passthrough immediately.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .soundwoofContentCard()
            }

            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Startup & Lifecycle", systemImage: "power.circle")
                        .font(.headline)

                    Toggle(
                        "Launch Soundwoof at Login",
                        isOn: Binding(
                            get: { model.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )
                    .toggleStyle(.switch)

                    Text("Starts Soundwoof silently in your menu bar when you log in.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Divider()

                    HStack {
                        Text("Restore original macOS audio routing and exit Soundwoof:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(role: .destructive) {
                            model.quit()
                        } label: {
                            Label("Quit Soundwoof", systemImage: "power")
                        }
                        .soundwoofAdaptiveButton(prominent: false)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .soundwoofContentCard()

                VStack(alignment: .leading, spacing: 8) {
                    Label("Keyboard Shortcuts", systemImage: "keyboard")
                        .font(.headline)

                    shortcutRow(keys: "↑ / ↓", description: "Adjust focused EQ band (±1 dB, hold Shift for ±0.5 dB)")
                    shortcutRow(keys: "0 / Double-click", description: "Reset focused EQ band, preamp, or effect to neutral")
                    shortcutRow(keys: "⌘ B", description: "Turn effects on or off")
                    shortcutRow(keys: "⌘ S", description: "Save current EQ & effects as a new preset")
                    shortcutRow(keys: "⌘ E", description: "Open Studio from the menu bar panel")
                    shortcutRow(keys: "⌘ F", description: "Filter apps in the menu bar panel")
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .soundwoofContentCard()
            }
        }
    }

    private func shortcutRow(keys: String, description: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(keys)
                .font(.caption.monospaced().weight(.semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .frame(width: 112, alignment: .leading)

            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - EQ Response Curve Canvas

/// Plots the selected band's gain settings against their center frequencies.
private struct EQResponseCurveView: View {
    let frequencies: [Double]
    let gains: [Double]
    let preamp: Double
    let gainLimit: Double
    let eqDisabled: Bool
    let isBypassed: Bool

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Canvas { context, size in
                let paddingTop: CGFloat = 12
                let paddingBottom: CGFloat = 12
                let paddingX: CGFloat = 18
                let plotWidth = max(size.width - paddingX * 2, 1)
                let plotHeight = max(size.height - paddingTop - paddingBottom, 1)

                func yPosition(for dB: Double) -> CGFloat {
                    let clamped = min(max(dB, -gainLimit), gainLimit)
                    let normalized = (gainLimit - clamped) / (2 * gainLimit)
                    return paddingTop + CGFloat(normalized) * plotHeight
                }

                for level in [-gainLimit, -gainLimit / 2, 0, gainLimit / 2, gainLimit] {
                    let y = yPosition(for: level)
                    var line = Path()
                    line.move(to: CGPoint(x: paddingX, y: y))
                    line.addLine(to: CGPoint(x: size.width - paddingX, y: y))
                    let isZero = level == 0
                    context.stroke(
                        line,
                        with: .color(Color.primary.opacity(isZero ? 0.24 : 0.08)),
                        style: StrokeStyle(lineWidth: isZero ? 1 : 0.75, dash: isZero ? [] : [3, 3])
                    )
                }

                let points: [CGPoint] = zip(frequencies, gains).map { frequency, gain in
                    let fraction = log(frequency / 10) / log(21_000.0 / 10)
                    let x = paddingX + CGFloat(fraction) * plotWidth
                    let combinedDB = (eqDisabled ? 0 : gain) + preamp
                    return CGPoint(x: x, y: yPosition(for: combinedDB))
                }

                // Vertical band markers
                for point in points {
                    var guide = Path()
                    guide.move(to: CGPoint(x: point.x, y: paddingTop))
                    guide.addLine(to: CGPoint(x: point.x, y: size.height - paddingBottom))
                    context.stroke(guide, with: .color(Color.primary.opacity(0.06)), lineWidth: 0.75)
                }

                // Smooth Catmull-Rom curve through EQ control points
                let curvePath = catmullRomPath(points: points)
                let zeroY = yPosition(for: 0)

                if !isBypassed {
                    var fillPath = curvePath
                    if let last = points.last, let first = points.first {
                        fillPath.addLine(to: CGPoint(x: last.x, y: zeroY))
                        fillPath.addLine(to: CGPoint(x: first.x, y: zeroY))
                        fillPath.closeSubpath()
                    }
                    context.fill(
                        fillPath,
                        with: .linearGradient(
                            Gradient(colors: [
                                SoundwoofTheme.accent.opacity(contrast == .increased ? 0.28 : 0.20),
                                SoundwoofTheme.accent.opacity(0.02)
                            ]),
                            startPoint: CGPoint(x: size.width / 2, y: paddingTop),
                            endPoint: CGPoint(x: size.width / 2, y: size.height - paddingBottom)
                        )
                    )
                }

                context.stroke(
                    curvePath,
                    with: .color(isBypassed ? Color.secondary.opacity(0.55) : SoundwoofTheme.accent),
                    style: StrokeStyle(
                        lineWidth: isBypassed ? 1.5 : 2.25,
                        lineCap: .round,
                        lineJoin: .round,
                        dash: isBypassed ? [5, 4] : []
                    )
                )

                for point in points {
                    let dotRect = CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6)
                    context.fill(
                        Path(ellipseIn: dotRect),
                        with: .color(isBypassed ? Color.secondary : SoundwoofTheme.accent)
                    )
                }
            }
            .background(
                Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
            .accessibilityLabel("Equalizer frequency response curve")
            .accessibilityValue(isBypassed ? "Off" : "On, preamp \(SoundwoofFormat.decibels(preamp))")

            VStack(alignment: .leading) {
                Text("+\(Int(gainLimit)) dB")
                Spacer()
                Text("0 dB")
                Spacer()
                Text("-\(Int(gainLimit)) dB")
            }
            .font(.system(size: 9).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
            .padding(.trailing, 8)
            .allowsHitTesting(false)
        }
    }

    private func catmullRomPath(points: [CGPoint]) -> Path {
        var path = Path()
        guard points.count >= 2 else { return path }
        path.move(to: points[0])

        for i in 0..<(points.count - 1) {
            let p0 = i > 0 ? points[i - 1] : points[0]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = (i + 2 < points.count) ? points[i + 2] : points[points.count - 1]

            let c1 = CGPoint(
                x: p1.x + (p2.x - p0.x) / 6.0,
                y: p1.y + (p2.y - p0.y) / 6.0
            )
            let c2 = CGPoint(
                x: p2.x - (p3.x - p1.x) / 6.0,
                y: p2.y - (p3.y - p1.y) / 6.0
            )
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }
}

// MARK: - Vertical Studio Fader (Pointer + Keyboard + VoiceOver Accessible)

private struct VerticalStudioFader: View {
    let title: String
    let accessibilityTitle: String
    let value: Double
    let range: ClosedRange<Double>
    let neutralValue: Double
    let isDimmed: Bool
    let valueText: String
    let onChange: (Double) -> Void

    @FocusState private var isFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private let trackHeight: CGFloat = 136
    private let thumbSize: CGFloat = 14

    private var span: Double {
        max(range.upperBound - range.lowerBound, 0.0001)
    }

    private func normalized(_ val: Double) -> CGFloat {
        CGFloat(min(max((val - range.lowerBound) / span, 0), 1))
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(valueText)
                .font(.caption2.monospacedDigit().weight(abs(value - neutralValue) > 0.05 ? .semibold : .regular))
                .foregroundStyle(
                    abs(value - neutralValue) > 0.05 && !isDimmed
                        ? SoundwoofTheme.accent
                        : .secondary
                )
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            faderControl

            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .help("\(accessibilityTitle): \(valueText). Double-click or press 0 to reset.")
    }

    private var faderControl: some View {
        GeometryReader { geo in
            faderTrack(in: geo.size)
        }
        .frame(width: 34, height: trackHeight)
        .padding(3)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in
            handleKeyPress(press)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(valueText)
        .accessibilityHint("Use Up or Down arrow keys to adjust, or press 0 to reset.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                onChange(min(value + 1.0, range.upperBound))
            case .decrement:
                onChange(max(value - 1.0, range.lowerBound))
            @unknown default:
                break
            }
        }
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        let step: Double = press.modifiers.contains(.shift) ? 0.5 : 1.0
        switch press.key {
        case .upArrow:
            onChange(min(value + step, range.upperBound))
            return .handled
        case .downArrow:
            onChange(max(value - step, range.lowerBound))
            return .handled
        case KeyEquivalent("0"), .delete:
            onChange(neutralValue)
            return .handled
        default:
            return .ignored
        }
    }

    @ViewBuilder
    private func faderTrack(in size: CGSize) -> some View {
        let usableHeight: CGFloat = max(size.height - thumbSize, 1)
        let thumbY: CGFloat = (1 - normalized(value)) * usableHeight
        let neutralY: CGFloat = (1 - normalized(neutralValue)) * usableHeight + thumbSize / 2
        let thumbCenterY: CGFloat = thumbY + thumbSize / 2
        let fillTop: CGFloat = min(thumbCenterY, neutralY)
        let fillHeight: CGFloat = max(abs(thumbCenterY - neutralY), 2)
        let trackOpacity: Double = contrast == .increased ? 0.22 : 0.12

        ZStack(alignment: .top) {
            Capsule()
                .fill(Color.primary.opacity(trackOpacity))
                .frame(width: 5, height: size.height)

            Rectangle()
                .fill(Color.primary.opacity(0.32))
                .frame(width: 14, height: 1)
                .offset(y: neutralY - 0.5)

            Capsule()
                .fill(isDimmed ? Color.secondary.opacity(0.45) : SoundwoofTheme.accent)
                .frame(width: 5, height: fillHeight)
                .offset(y: fillTop)

            faderThumb(thumbY: thumbY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    isFocused = true
                    let clampedY = min(max(drag.location.y - thumbSize / 2, 0), usableHeight)
                    let fraction = 1 - Double(clampedY / usableHeight)
                    let raw = range.lowerBound + fraction * span
                    let snapped = (raw * 2).rounded() / 2
                    onChange(min(max(snapped, range.lowerBound), range.upperBound))
                }
        )
        .onTapGesture(count: 2) {
            onChange(neutralValue)
        }
    }

    private func faderThumb(thumbY: CGFloat) -> some View {
        let borderOpacity: Double = contrast == .increased ? 0.55 : 0.28
        let borderColor = Color.primary.opacity(isFocused ? 0.9 : borderOpacity)
        let borderWidth: CGFloat = isFocused ? 2 : 1

        return Circle()
            .fill(Color(nsColor: .controlColor))
            .frame(width: thumbSize, height: thumbSize)
            .overlay(
                Circle()
                    .strokeBorder(borderColor, lineWidth: borderWidth)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 1.5, y: 1)
            .offset(y: thumbY)
    }
}

// MARK: - Horizontal Effect Slider

private struct StudioEffectSlider: View {
    let title: String
    let subtitle: String
    let value: Double
    let range: ClosedRange<Double>
    let neutralValue: Double
    let isDimmed: Bool
    let formattedValue: String
    let onChange: (Double) -> Void

    private var isModified: Bool {
        abs(value - neutralValue) > 0.015
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.medium))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if isModified {
                    Button {
                        onChange(neutralValue)
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                    .help("Reset \(title) to neutral")
                    .accessibilityLabel("Reset \(title)")
                }

                Text(formattedValue)
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(isModified && !isDimmed ? SoundwoofTheme.accent : .secondary)
                    .frame(minWidth: 46, alignment: .trailing)
            }

            Slider(
                value: Binding(
                    get: { value },
                    set: { onChange($0) }
                ),
                in: range
            )
            .tint(isDimmed ? .secondary : SoundwoofTheme.accent)
            .accessibilityLabel(title)
            .accessibilityValue(formattedValue)
        }
    }
}

// MARK: - Studio App Row

private struct StudioAppRow: View {
    let app: MixerApp
    let engineEnabled: Bool
    let onSetVolume: (Double) -> Void
    let onToggleMute: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .opacity(app.isMuted ? 0.55 : 1.0)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)

                    if app.isActive {
                        SoundwoofStatusPill(
                            title: app.isManaged ? (app.isMuted ? "Muted" : "Managed") : "Direct",
                            symbol: app.isManaged && app.isMuted ? "speaker.slash.fill" : "waveform",
                            tone: app.isManaged && !app.isMuted ? .active : .bypassed
                        )
                    }
                }
            }
            .frame(minWidth: 110, alignment: .leading)

            Slider(
                value: Binding(
                    get: { app.volume },
                    set: { onSetVolume($0) }
                ),
                in: 0...1
            )
            .tint(app.isMuted || !engineEnabled ? .secondary : SoundwoofTheme.accent)
            .opacity(app.isMuted ? 0.55 : 1.0)
            .accessibilityLabel("\(app.name) volume")
            .accessibilityValue(app.isMuted ? "Muted, \(SoundwoofFormat.percentage(app.volume))" : SoundwoofFormat.percentage(app.volume))

            Text(app.isMuted ? "Muted" : SoundwoofFormat.percentage(app.volume))
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(app.isMuted ? .secondary : .primary)
                .frame(width: 44, alignment: .trailing)

            Button {
                onToggleMute()
            } label: {
                Image(systemName: app.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(app.isMuted ? SoundwoofTheme.warning : .secondary)
                    .frame(width: 22)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel(app.isMuted ? "Unmute \(app.name)" : "Mute \(app.name)")

            Button {
                if app.isMuted {
                    onToggleMute()
                }
                onSetVolume(1.0)
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .disabled(!app.isMuted && abs(app.volume - 1.0) < 0.005)
            .help("Reset \(app.name) to 100%")
            .accessibilityLabel("Reset \(app.name) to 100%")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(contrast == .increased ? 0.22 : 0.07),
                    lineWidth: 0.75
                )
        )
    }
}

// MARK: - Save Preset Sheet

private struct SavePresetSheet: View {
    @Binding var presetName: String
    let existingNames: Set<String>
    let onSave: (String) -> Void
    let onCancel: () -> Void

    @FocusState private var nameFieldFocused: Bool

    private var trimmedName: String {
        presetName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDuplicateName: Bool {
        !trimmedName.isEmpty && existingNames.contains(trimmedName.lowercased())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save Custom Preset")
                .font(.headline)

            Text("Saves your EQ, preamp, and enhancement settings.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("Preset name (e.g. Late Night Studio)", text: $presetName)
                .textFieldStyle(.roundedBorder)
                .focused($nameFieldFocused)
                .onSubmit {
                    if !trimmedName.isEmpty {
                        onSave(trimmedName)
                    }
                }

            if isDuplicateName {
                Text("A preset with this name already exists and may be updated.")
                    .font(.caption2)
                    .foregroundStyle(SoundwoofTheme.warning)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)

                Button("Save Preset") {
                    onSave(trimmedName)
                }
                .soundwoofAdaptiveButton(prominent: true)
                .disabled(trimmedName.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear {
            nameFieldFocused = true
        }
    }
}
