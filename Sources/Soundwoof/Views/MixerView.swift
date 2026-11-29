import AppKit
import SwiftUI

/// Compact menu bar mixer panel for Soundwoof.
struct MixerView: View {
    @ObservedObject var model: MixerModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewState private var isSearching: Bool = false
    @ViewState private var searchText: String = ""
    @FocusState private var searchFieldFocused: Bool

    init(model: MixerModel) {
        self.model = model
    }

    private var filteredApps: [MixerApp] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.apps }
        return model.apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private var activeAppCount: Int {
        model.apps.filter(\.isActive).count
    }

    private var hasModifiedApps: Bool {
        model.apps.contains { $0.isMuted || abs($0.volume - 1.0) > 0.005 }
    }

    private var selectedPreset: MixerPreset? {
        model.presets.first { $0.id == model.presetID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar

            statusNotice

            outputAndMasterCard

            appsSectionCard

            presetAndEffectsBar

            footerBar
        }
        .padding(14)
        .frame(width: SoundwoofTheme.popoverWidth)
        .soundwoofPopoverBackdrop()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.enabled)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: model.effects.bypass)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isSearching)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text("Soundwoof")
                .font(.headline)

            Spacer(minLength: 8)

            Toggle(
                "Soundwoof audio engine",
                isOn: Binding(
                    get: { model.enabled || model.isStarting },
                    set: { model.setEnabled($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .disabled(model.isStarting)
            .accessibilityValue(model.isStarting ? "Starting" : (model.enabled ? "On" : "Off"))
            .help(model.isStarting ? "Starting Soundwoof" : (model.enabled ? "Turn off Soundwoof" : "Turn on Soundwoof"))
        }
    }

    @ViewBuilder
    private var statusNotice: some View {
        if let message = model.statusMessage, !message.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle")
                    .accessibilityHidden(true)
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .soundwoofContentCard(cornerRadius: SoundwoofTheme.controlCornerRadius)
        }
    }

    // MARK: - Output & Master

    private var outputAndMasterCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Output")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .leading)

                if model.outputs.isEmpty {
                    Label("No output devices", systemImage: "speaker.slash")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Picker(
                        "Output Device",
                        selection: Binding(
                            get: { model.outputID },
                            set: { model.selectOutput($0) }
                        )
                    ) {
                        ForEach(model.outputs) { output in
                            Label(
                                output.name,
                                systemImage: output.symbol.isEmpty ? "hifispeaker" : output.symbol
                            )
                            .tag(output.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel("Audio output device")
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: masterVolumeSymbol)
                        .font(.callout)
                        .foregroundStyle(model.enabled ? SoundwoofTheme.accent : .secondary)
                        .frame(width: 18)
                        .accessibilityHidden(true)

                    Text(model.hardwareVolumeAvailable ? "Master" : "Managed Mix")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)

                    let canEditMaster = !model.outputID.isEmpty && (model.hardwareVolumeAvailable || model.enabled)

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
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)

                    if abs(model.masterVolume - 1.0) > 0.005 {
                        Button {
                            model.setMasterVolume(1.0)
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                        .disabled(!canEditMaster)
                        .help("Reset master volume to 100%")
                        .accessibilityLabel("Reset master volume to 100%")
                    }
                }

                if !model.hardwareVolumeAvailable {
                    Text(
                        model.enabled
                            ? "Hardware volume unavailable on this output — adjusts managed app mix."
                            : "Hardware volume unavailable on this output — activate Soundwoof to adjust managed mix."
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 26)
                }
            }
        }
        .padding(11)
        .soundwoofContentCard()
    }

    private var masterVolumeSymbol: String {
        if model.masterVolume <= 0.001 {
            return "speaker.slash.fill"
        } else if model.masterVolume < 0.35 {
            return "speaker.wave.1.fill"
        } else if model.masterVolume < 0.7 {
            return "speaker.wave.2.fill"
        }
        return "speaker.wave.3.fill"
    }

    // MARK: - Apps Section

    private var appsSectionCard: some View {
        let apps = filteredApps
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Apps")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if !model.apps.isEmpty {
                    Text(activeAppCount > 0 ? "· \(activeAppCount) playing" : "· \(model.apps.count) listed")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if model.apps.count > 3 || isSearching || !searchText.isEmpty {
                    Button {
                        isSearching.toggle()
                        if isSearching {
                            searchFieldFocused = true
                        } else {
                            searchText = ""
                        }
                    } label: {
                        Image(systemName: isSearching ? "xmark.circle.fill" : "magnifyingglass")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut("f", modifiers: .command)
                    .help(isSearching ? "Close app filter" : "Filter apps (⌘F)")
                    .accessibilityLabel(isSearching ? "Close app filter" : "Filter apps")
                }

                if hasModifiedApps {
                    Button("Reset All") {
                        resetAllApps()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .foregroundStyle(SoundwoofTheme.accent)
                    .help("Reset all apps to 100% and unmute")
                }
            }

            if isSearching {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Filter apps…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .focused($searchFieldFocused)
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Clear filter")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            }

            if model.apps.isEmpty {
                appsEmptyState
            } else if apps.isEmpty {
                VStack(spacing: 6) {
                    Text("No apps matching \"\(searchText)\"")
                        .font(.callout.weight(.medium))
                    Button("Clear Filter") {
                        searchText = ""
                        isSearching = false
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            } else if apps.count <= 3 {
                VStack(spacing: 6) {
                    appRows(apps)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        appRows(apps)
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 248)
            }
        }
        .padding(11)
        .soundwoofContentCard()
    }

    private func appRows(_ apps: [MixerApp]) -> some View {
        ForEach(apps) { app in
            AppMixerRow(
                app: app,
                engineEnabled: model.enabled,
                onSetVolume: { model.setVolume($0, for: app.id) },
                onToggleMute: { model.toggleMute(for: app.id) }
            )
        }
    }

    private var appsEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "speaker.wave.2.bubble.left")
                .font(.title3)
                .foregroundStyle(.secondary)

            Text("No active audio apps yet")
                .font(.callout.weight(.medium))

            Text("Play audio in an app to adjust its volume here. Soundwoof uses driverless System Audio Recording — no virtual audio driver needed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                model.openPrivacySettings()
            } label: {
                Label("Check Privacy Settings…", systemImage: "hand.raised")
                    .font(.caption)
            }
            .soundwoofAdaptiveButton(prominent: false)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 6)
    }

    private func resetAllApps() {
        for app in model.apps {
            if app.isMuted {
                model.toggleMute(for: app.id)
            }
            if abs(app.volume - 1.0) > 0.005 {
                model.setVolume(1.0, for: app.id)
            }
        }
    }

    // MARK: - Preset & Effects Strip

    private var presetAndEffectsBar: some View {
        SoundwoofGlassContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "slider.vertical.3")
                        .font(.caption)
                        .foregroundStyle(model.effects.bypass ? .secondary : SoundwoofTheme.accent)
                        .accessibilityHidden(true)

                    if model.presets.isEmpty {
                        Text("No presets")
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
                        .accessibilityLabel("Sound preset")
                        .accessibilityValue(selectedPreset?.name ?? "Custom")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .soundwoofGlassSurface(cornerRadius: SoundwoofTheme.controlCornerRadius)

                Button {
                    var updated = model.effects
                    updated.bypass.toggle()
                    model.setEffects(updated)
                } label: {
                    Label(
                        model.effects.bypass ? "FX Off" : "FX On",
                        systemImage: model.effects.bypass ? "waveform.slash" : "waveform"
                    )
                    .font(.caption.weight(.medium))
                }
                .soundwoofAdaptiveButton(prominent: !model.effects.bypass && model.enabled)
                .controlSize(.regular)
                .keyboardShortcut("b", modifiers: .command)
                .help("Turn effects on or off (⌘B)")
                .accessibilityLabel("Effects")
                .accessibilityValue(model.effects.bypass ? "Off" : "On")
            }
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        SoundwoofGlassContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    model.openStudio()
                } label: {
                    Label("Studio…", systemImage: "slider.horizontal.3")
                        .font(.callout.weight(.medium))
                }
                .soundwoofAdaptiveButton(prominent: true)
                .controlSize(.regular)
                .keyboardShortcut("e", modifiers: .command)
                .help("Open Soundwoof Studio for EQ, effects, and presets (⌘E)")

                Spacer()

                Menu {
                    Toggle(
                        "Launch at Login",
                        isOn: Binding(
                            get: { model.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )

                    Button {
                        model.openPrivacySettings()
                    } label: {
                        Label("System Audio Privacy Settings…", systemImage: "hand.raised")
                    }

                    Button {
                        model.importPresets()
                    } label: {
                        Label("Import Preset…", systemImage: "square.and.arrow.down")
                    }

                    Divider()

                    Button(role: .destructive) {
                        model.quit()
                    } label: {
                        Label("Quit Soundwoof", systemImage: "power")
                    }
                    .keyboardShortcut("q", modifiers: .command)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                        .font(.callout)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Soundwoof settings menu")
            }
        }
    }
}

/// Individual application volume row in the menu bar panel.
private struct AppMixerRow: View {
    let app: MixerApp
    let engineEnabled: Bool
    let onSetVolume: (Double) -> Void
    let onToggleMute: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(nsImage: app.icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 20, height: 20)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    .opacity(app.isMuted ? 0.55 : 1.0)
                    .accessibilityHidden(true)

                Text(app.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(app.isMuted ? .secondary : .primary)

                if app.isActive {
                    let status = app.isManaged ? (app.isMuted ? "Muted" : "Managed") : "Direct"
                    HStack(spacing: 3) {
                        Circle()
                            .fill(app.isManaged && !app.isMuted ? SoundwoofTheme.accent : Color.secondary)
                            .frame(width: 6, height: 6)
                        Text(status)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(app.isManaged ? status : "Playing directly through macOS")
                }

                Spacer(minLength: 4)

                Text(app.isMuted ? "Muted" : SoundwoofFormat.percentage(app.volume))
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(app.isMuted ? .secondary : .primary)
                    .frame(width: 42, alignment: .trailing)
            }

            HStack(spacing: 8) {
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

                Button {
                    onToggleMute()
                } label: {
                    Image(systemName: app.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.caption)
                        .foregroundStyle(app.isMuted ? SoundwoofTheme.warning : .secondary)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(app.isMuted ? "Unmute \(app.name)" : "Mute \(app.name)")
                .help(app.isMuted ? "Unmute \(app.name)" : "Mute \(app.name)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            app.isActive
                ? SoundwoofTheme.accent.opacity(contrast == .increased ? 0.10 : 0.05)
                : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    app.isActive
                        ? SoundwoofTheme.accent.opacity(contrast == .increased ? 0.45 : 0.18)
                        : Color.primary.opacity(contrast == .increased ? 0.20 : 0.06),
                    lineWidth: 0.75
                )
        )
        .contextMenu {
            Button(app.isMuted ? "Unmute \(app.name)" : "Mute \(app.name)") {
                onToggleMute()
            }
            Button("Reset Volume to 100%") {
                if app.isMuted {
                    onToggleMute()
                }
                onSetVolume(1.0)
            }
        }
    }
}
