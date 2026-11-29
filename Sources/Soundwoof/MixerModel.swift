import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct MixerApp: Identifiable {
    let id: String
    let name: String
    let icon: NSImage
    let volume: Double
    let isMuted: Bool
    let isActive: Bool
    let isManaged: Bool
}

@MainActor
final class MixerModel: ObservableObject {
    @Published private(set) var apps: [MixerApp] = []
    @Published private(set) var outputs: [MixerOutput] = []
    @Published private(set) var outputID = ""
    @Published private(set) var masterVolume = 1.0
    @Published private(set) var hardwareVolumeAvailable = false
    @Published private(set) var processedPeak = 0.0
    @Published private(set) var enabled = false
    @Published private(set) var isStarting = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var presets: [MixerPreset]
    @Published private(set) var presetID: String
    @Published private(set) var effects: EffectSettings
    @Published private(set) var launchAtLogin = false

    private let defaults = UserDefaults.standard
    private var engine: AudioController!
    private var preferences: [String: AppPreferences]
    private var softwareVolumes: [String: Double]
    private var activeApps: [AudioApp] = []
    private var managed: Set<String> = []
    private var icons: [String: NSImage] = [:]
    private var lastMasterEdit = Date.distantPast
    private var lastMasterOutput = ""
    private var studio: NSWindowController?
    private var saveWork: DispatchWorkItem?
    private var loginMessage: String?

    init() {
        func read<T: Decodable>(_ type: T.Type, _ key: String, fallback: T) -> T {
            guard let data = UserDefaults.standard.data(forKey: key) else { return fallback }
            return (try? JSONDecoder().decode(type, from: data)) ?? fallback
        }
        preferences = read([String: AppPreferences].self, "appPreferences", fallback: [:])
        softwareVolumes = read([String: Double].self, "softwareVolumes", fallback: [:])
        let availablePresets = FxSoundPreset.factoryPresets()
            + read([MixerPreset].self, "customPresets", fallback: [])
        let savedID = UserDefaults.standard.string(forKey: "presetID")
        let savedEffects = read(EffectSettings.self, "effects", fallback: EffectSettings()).normalized
        let replacements = [
            "balanced": FxSoundPreset.defaultID,
            "music": "fxsound.factory.2",
            "voice": "fxsound.factory.3",
            "movie": "fxsound.factory.10",
            "gaming": "fxsound.factory.5",
            "night": "fxsound.factory.7"
        ]
        let initialID = savedID.map { replacements[$0] ?? $0 } ?? FxSoundPreset.defaultID
        let initialPreset = availablePresets.first { $0.id == initialID }
        presets = availablePresets
        presetID = initialPreset?.id ?? ""
        var initialEffects = initialPreset?.settings.normalized ?? savedEffects
        initialEffects.bypass = savedEffects.bypass
        effects = initialEffects
        launchAtLogin = SMAppService.mainApp.status == .enabled
        engine = AudioController(preferences: preferences, softwareVolumes: softwareVolumes, effects: effects) {
            [weak self] snapshot in
            self?.receive(snapshot)
        }
        AppDelegate.model = self
        engine.start()
        if defaults.bool(forKey: "processingEnabled") {
            setEnabled(true)
        }
    }

    func setEnabled(_ value: Bool) {
        isStarting = value && !enabled
        defaults.set(value, forKey: "processingEnabled")
        engine.setEnabled(value)
    }

    func selectOutput(_ id: String) {
        engine.selectOutput(id)
    }

    func setMasterVolume(_ newValue: Double) {
        guard !outputID.isEmpty, hardwareVolumeAvailable || enabled else { return }
        let value = newValue.clamped(to: 0...1)
        masterVolume = value
        lastMasterEdit = Date()
        lastMasterOutput = outputID
        if !hardwareVolumeAvailable {
            softwareVolumes[outputID] = value
            scheduleSave()
        }
        engine.setMasterVolume(value, for: outputID, hardware: hardwareVolumeAvailable)
    }

    func setVolume(_ newValue: Double, for id: String) {
        updatePreferences(for: id) { $0.volume = newValue.clamped(to: 0...1) }
    }

    func toggleMute(for id: String) {
        updatePreferences(for: id) { $0.isMuted.toggle() }
    }

    private func updatePreferences(for id: String, _ change: (inout AppPreferences) -> Void) {
        var entry = preferences[id, default: AppPreferences()]
        entry.name = apps.first(where: { $0.id == id })?.name ?? entry.name
        change(&entry)
        if entry.volume == 1 && !entry.isMuted {
            preferences.removeValue(forKey: id)
        } else {
            preferences[id] = entry
        }
        engine.setPreferences(entry, id: id)
        refreshApps()
        scheduleSave()
    }

    func setEffects(_ settings: EffectSettings) {
        let new = settings.normalized
        guard new != effects else { return }
        var oldWithoutBypass = effects
        oldWithoutBypass.bypass = new.bypass
        if oldWithoutBypass != new { presetID = "" }
        effects = new
        engine.setEffects(new)
        scheduleSave()
    }

    func selectPreset(_ id: String) {
        guard let preset = presets.first(where: { $0.id == id }) else { return }
        var settings = preset.settings.normalized
        settings.bypass = effects.bypass
        presetID = id
        effects = settings
        engine.setEffects(settings)
        scheduleSave()
    }

    func savePreset(_ name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !name.isEmpty else { return }
        var settings = effects
        settings.bypass = false
        let previous = presets.firstIndex { !$0.isBuiltIn && $0.name.caseInsensitiveCompare(name) == .orderedSame }
        let preset = MixerPreset(
            id: previous.map { presets[$0].id } ?? UUID().uuidString,
            name: name, settings: settings, isBuiltIn: false
        )
        if let previous {
            presets[previous] = preset
        } else {
            presets.append(preset)
        }
        presetID = preset.id
        scheduleSave()
    }

    func deletePreset(_ id: String) {
        presets.removeAll { $0.id == id && !$0.isBuiltIn }
        if presetID == id && !presets.contains(where: { $0.id == id }) { presetID = "" }
        scheduleSave()
    }

    func importPresets() {
        let panel = NSOpenPanel()
        panel.title = "Import Preset"
        panel.message = "Select .fac files or a folder."
        panel.prompt = "Import"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "fac") ?? .data]
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let self else { return }
            let urls = panel.urls
            DispatchQueue.global(qos: .userInitiated).async {
                var files: Set<URL> = []
                var failures: [String] = []
                for url in urls {
                    do {
                        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
                            let children = try FileManager.default.contentsOfDirectory(
                                at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                options: .skipsHiddenFiles
                            )
                            files.formUnion(children.filter { $0.pathExtension.lowercased() == "fac" })
                        } else {
                            files.insert(url)
                        }
                    } catch {
                        failures.append("\(url.lastPathComponent) — \(error.localizedDescription)")
                    }
                }
                var loaded: [FxSoundPreset] = []
                for file in files.sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
                    do {
                        loaded.append(try FxSoundPreset.read(from: file))
                    } catch {
                        failures.append("\(file.lastPathComponent) — \(error.localizedDescription)")
                    }
                }
                let result = (presets: loaded, failures: failures)
                DispatchQueue.main.async {
                    self.finishImport(result.presets, failures: result.failures)
                }
            }
        }
    }

    private func finishImport(_ imported: [FxSoundPreset], failures: [String]) {
        var added = 0
        var duplicates = 0
        presetLoop: for preset in imported {
            if presets.contains(where: {
                $0.name.caseInsensitiveCompare(preset.name) == .orderedSame && $0.settings == preset.settings
            }) {
                duplicates += 1
                continue
            }
            var name = preset.name
            var suffix = 2
            while let existing = presets.first(where: {
                !$0.isBuiltIn && $0.name.caseInsensitiveCompare(name) == .orderedSame
            }) {
                if existing.settings == preset.settings {
                    duplicates += 1
                    continue presetLoop
                }
                name = "\(preset.name) (\(suffix))"
                suffix += 1
            }
            let id = UUID().uuidString
            presets.append(MixerPreset(id: id, name: name, settings: preset.settings, isBuiltIn: false))
            added += 1
        }
        if added > 0 { save() }

        let alert = NSAlert()
        alert.messageText = added == 1 ? "Imported 1 preset" : "Imported \(added) presets"
        var details: [String] = []
        if imported.isEmpty && failures.isEmpty { details.append("No .fac files were found.") }
        if duplicates > 0 { details.append("Skipped \(duplicates) already available.") }
        if !failures.isEmpty {
            details.append("Couldn’t read \(failures.count) selection(s).")
            details.append(contentsOf: failures.prefix(3))
        }
        alert.informativeText = details.joined(separator: "\n")
        alert.addButton(withTitle: "OK")
        if let window = studio?.window, window.isVisible {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    func setLaunchAtLogin(_ value: Bool) {
        do {
            if value && SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            } else if !value && SMAppService.mainApp.status != .notRegistered {
                try SMAppService.mainApp.unregister()
            }
            loginMessage = SMAppService.mainApp.status == .requiresApproval
                ? "Allow Soundwoof under System Settings → General → Login Items." : nil
        } catch {
            loginMessage = "Couldn’t update Open at Login. Check Login Items in System Settings."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if let loginMessage { statusMessage = loginMessage }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SystemAudioRecording") {
            NSWorkspace.shared.open(url)
        }
    }

    func openStudio() {
        if studio == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 860, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            window.title = "Soundwoof Studio"
            window.contentMinSize = NSSize(width: 620, height: 490)
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: StudioView(model: self))
            window.setFrameAutosaveName("SoundwoofStudio")
            if !window.setFrameUsingName("SoundwoofStudio") { window.center() }
            studio = NSWindowController(window: window)
        }
        studio?.showWindow(nil)
        NSApp.activate()
        studio?.window?.makeKeyAndOrderFront(nil)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    func finish(_ completion: @escaping () -> Void) {
        saveWork?.cancel()
        save()
        engine.shutdown(completion)
    }

    private func receive(_ snapshot: AudioSnapshot) {
        if outputs != snapshot.outputs { outputs = snapshot.outputs }
        if outputID != snapshot.outputID { outputID = snapshot.outputID }
        let hardware = snapshot.hardwareVolume != nil
        if hardwareVolumeAvailable != hardware { hardwareVolumeAvailable = hardware }
        if processedPeak != snapshot.processedPeak { processedPeak = snapshot.processedPeak }
        if lastMasterOutput != snapshot.outputID || Date().timeIntervalSince(lastMasterEdit) > 0.85 {
            let volume = snapshot.hardwareVolume ?? snapshot.softwareVolume
            if masterVolume != volume { masterVolume = volume }
        }
        if enabled != snapshot.enabled { enabled = snapshot.enabled }
        if isStarting != snapshot.isStarting { isStarting = snapshot.isStarting }
        let message = snapshot.message ?? loginMessage
        if statusMessage != message { statusMessage = message }
        let login = SMAppService.mainApp.status == .enabled
        if launchAtLogin != login { launchAtLogin = login }
        activeApps = snapshot.apps
        managed = snapshot.managed
        refreshApps()
    }

    private func refreshApps() {
        let present = Set(activeApps.map(\.id))
        var rows = activeApps.map { app in
            let preference = preferences[app.id, default: AppPreferences()]
            return MixerApp(id: app.id, name: app.name, icon: app.icon, volume: preference.volume,
                            isMuted: preference.isMuted, isActive: true, isManaged: managed.contains(app.id))
        }
        for (id, preference) in preferences where !present.contains(id) {
            let icon = icons[id] ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
                NSWorkspace.shared.icon(forFile: $0.path)
            } ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: nil) ?? NSImage()
            icons[id] = icon
            rows.append(MixerApp(id: id, name: preference.name ?? id, icon: icon,
                                 volume: preference.volume, isMuted: preference.isMuted,
                                 isActive: false, isManaged: false))
        }
        rows.sort {
            if $0.isActive != $1.isActive { return $0.isActive }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        let unchanged = rows.count == apps.count && zip(rows, apps).allSatisfy { a, b in
            a.id == b.id && a.name == b.name && a.volume == b.volume && a.isMuted == b.isMuted
                && a.isActive == b.isActive && a.isManaged == b.isManaged
        }
        if !unchanged { apps = rows }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(200), execute: work)
    }

    private func save() {
        let encoder = JSONEncoder()
        defaults.set(try? encoder.encode(preferences), forKey: "appPreferences")
        defaults.set(try? encoder.encode(softwareVolumes), forKey: "softwareVolumes")
        defaults.set(try? encoder.encode(presets.filter { !$0.isBuiltIn }), forKey: "customPresets")
        defaults.set(try? encoder.encode(effects), forKey: "effects")
        defaults.set(presetID, forKey: "presetID")
    }
}
