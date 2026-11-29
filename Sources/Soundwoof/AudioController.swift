import CoreAudio
import Foundation
import SoundwoofRT

struct AppPreferences: Codable, Equatable {
    var volume = 1.0
    var isMuted = false
    var name: String? = nil
}

struct AudioSnapshot {
    let apps: [AudioApp]
    let managed: Set<String>
    let outputs: [MixerOutput]
    let outputID: String
    let hardwareVolume: Double?
    let softwareVolume: Double
    let processedPeak: Double
    let enabled: Bool
    let isStarting: Bool
    let message: String?
}

private final class ProcessTap {
    private let tap: AudioObjectID
    private let aggregate: AudioObjectID
    let source: OpaquePointer
    let processes: [AudioObjectID]
    let startedAt = ProcessInfo.processInfo.systemUptime
    let isProbe: Bool

    init(_ app: AudioApp, outputRate: Double, isProbe: Bool) throws {
        processes = app.processes
        self.isProbe = isProbe

        let description = CATapDescription(stereoMixdownOfProcesses: app.processes)
        description.name = "Soundwoof — \(app.name)"
        description.isPrivate = true
        description.muteBehavior = isProbe ? .unmuted : .mutedWhenTapped
        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else {
            throw HardwareError(operation: "Couldn’t capture \(app.name)", status: status)
        }

        var aggregate = AudioObjectID(kAudioObjectUnknown)
        do {
            guard let uid = HAL.string(tap, kAudioTapPropertyUID),
                  let format = HAL.read(tap, HAL.address(kAudioTapPropertyFormat), initial: AudioStreamBasicDescription()),
                  format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel == 32,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
                  format.mFormatFlags & kAudioFormatFlagIsPacked != 0,
                  (1...2).contains(format.mChannelsPerFrame),
                  (8_000...384_000).contains(format.mSampleRate)
            else { throw HardwareError(operation: "Unsupported stream format for \(app.name)", status: -1) }

            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: description.name,
                kAudioAggregateDeviceUIDKey: "com.soundwoof.tap.\(UUID().uuidString)",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: false,
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapUIDKey: uid,
                    kAudioSubTapDriftCompensationKey: true
                ]]
            ]
            status = AudioHardwareCreateAggregateDevice(settings as CFDictionary, &aggregate)
            guard status == noErr else {
                throw HardwareError(operation: "Couldn’t prepare \(app.name)’s audio stream", status: status)
            }
            guard let source = sw_source_create(aggregate, format.mSampleRate, outputRate, &status) else {
                throw HardwareError(operation: "Couldn’t start \(app.name)’s audio stream", status: status)
            }
            self.tap = tap
            self.aggregate = aggregate
            self.source = source
        } catch {
            if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
            AudioHardwareDestroyProcessTap(tap)
            throw error
        }
    }

    deinit {
        sw_source_destroy(source)
        AudioHardwareDestroyAggregateDevice(aggregate)
        AudioHardwareDestroyProcessTap(tap)
    }
}

// All ownership changes and HAL calls run serially. C owns the real-time callbacks.
final class AudioController {
    private let queue = DispatchQueue(label: "com.soundwoof.audio", qos: .userInitiated)
    private let onSnapshot: (AudioSnapshot) -> Void
    private var timer: DispatchSourceTimer?
    private var requested = false
    private var output: OpaquePointer?
    private var current: AudioOutput?
    private var outputStartedAt = 0.0
    private var taps: [String: ProcessTap] = [:]
    private var failures: [String: [AudioObjectID]] = [:]
    private var routingMessage: String?
    private var preferences: [String: AppPreferences]
    private var softwareVolumes: [String: Double]
    private var effects: EffectSettings

    init(
        preferences: [String: AppPreferences], softwareVolumes: [String: Double],
        effects: EffectSettings, onSnapshot: @escaping (AudioSnapshot) -> Void
    ) {
        self.preferences = preferences
        self.softwareVolumes = softwareVolumes
        self.effects = effects
        self.onSnapshot = onSnapshot
    }

    func start() {
        queue.async { [weak self] in self?.installTimer() }
    }

    private func installTimer() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(600), leeway: .milliseconds(80))
        timer.setEventHandler { [weak self] in self?.refresh() }
        self.timer = timer
        timer.resume()
    }

    func setEnabled(_ enabled: Bool) {
        queue.async {
            self.requested = enabled
            self.routingMessage = nil
            self.failures.removeAll()
            if !enabled { self.stopAudio() }
            self.refresh()
        }
    }

    func setPreferences(_ value: AppPreferences, id: String) {
        queue.async {
            self.preferences[id] = value
            if let tap = self.taps[id] {
                sw_source_set_gain(tap.source, Float(value.isMuted ? 0 : value.volume))
            }
        }
    }

    func setEffects(_ settings: EffectSettings) {
        queue.async {
            self.effects = settings
            self.applyEffects()
        }
    }

    func selectOutput(_ uid: String) {
        queue.async {
            guard let device = HAL.outputs().first(where: { $0.info.id == uid }) else {
                self.routingMessage = "That output is no longer available."
                self.refresh()
                return
            }
            if HAL.defaultOutput != device.device {
                self.stopAudio()
                do {
                    try HAL.setDefaultOutput(device.device)
                    self.routingMessage = nil
                } catch {
                    self.routingMessage = error.localizedDescription
                }
            }
            self.refresh()
        }
    }

    func setMasterVolume(_ value: Double, for uid: String, hardware: Bool) {
        queue.async {
            guard let current = self.current, current.info.id == uid else { return }
            if hardware {
                HAL.setVolume(value, on: current.device)
            } else {
                self.softwareVolumes[uid] = value
                if let output = self.output { sw_output_set_master(output, Float(value)) }
            }
        }
    }

    func shutdown(_ completion: @escaping () -> Void) {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.requested = false
            self.stopAudio()
            DispatchQueue.main.async(execute: completion)
        }
    }

    private func applyEffects() {
        if let output {
            var config = effects.renderConfig
            sw_output_set_effects(output, &config)
        }
    }

    private func stopAudio() {
        if let output {
            for tap in taps.values where !tap.isProbe {
                sw_output_detach(output, tap.source)
            }
            taps.removeAll()
            sw_output_destroy(output)
            self.output = nil
        } else {
            taps.removeAll()
        }
        failures.removeAll()
    }

    private func removeTap(_ id: String) {
        if let tap = taps[id], !tap.isProbe, let output {
            sw_output_detach(output, tap.source)
        }
        taps.removeValue(forKey: id)
    }

    private func refresh() {
        let outputs = HAL.outputs()
        let defaultDevice = HAL.defaultOutput
        let selected = outputs.first { $0.device == defaultDevice }
        let apps = HAL.audioApps()
        if current?.device != selected?.device || current?.rate != selected?.rate {
            stopAudio()
            current = selected
        }

        let hardwareVolume = selected.flatMap { HAL.volume($0.device) }
        let outputID = selected?.info.id ?? ""
        let softwareVolume = softwareVolumes[outputID, default: 1]
        var message = routingMessage
        if requested, let selected, !apps.isEmpty {
            if output == nil {
                // The mixer follows other apps' playback and should not keep the Mac awake.
                HAL.allowIdleSleep()
                var status: OSStatus = 0
                output = sw_output_create(selected.device, selected.rate, &status)
                outputStartedAt = ProcessInfo.processInfo.systemUptime
                if output == nil {
                    requested = false
                    routingMessage = HardwareError(operation: "Couldn’t start the selected output", status: status).errorDescription
                    message = routingMessage
                } else {
                    applyEffects()
                }
            }
            if let output {
                sw_output_set_master(output, Float(hardwareVolume == nil ? softwareVolume : 1))
                if sw_output_is_running(output) {
                    message = reconcile(apps: apps, output: output, rate: selected.rate) ?? message
                } else if ProcessInfo.processInfo.systemUptime - outputStartedAt > 2.5 {
                    stopAudio()
                    requested = false
                    routingMessage = "The selected output stopped responding. Audio is playing directly."
                    message = routingMessage
                }
            }
        } else {
            if output != nil { stopAudio() }
            if requested, selected == nil { message = "Waiting for an audio output." }
        }

        let snapshot = AudioSnapshot(
            apps: apps,
            managed: Set(taps.filter { !$0.value.isProbe }.keys),
            outputs: outputs.map(\.info),
            outputID: outputID,
            hardwareVolume: hardwareVolume,
            softwareVolume: softwareVolume,
            processedPeak: output.map { Double(sw_output_take_peak($0)) } ?? 0,
            enabled: requested && selected != nil,
            isStarting: requested && selected == nil,
            message: message
        )
        DispatchQueue.main.async { [onSnapshot] in onSnapshot(snapshot) }
    }

    private func reconcile(apps: [AudioApp], output: OpaquePointer, rate: Double) -> String? {
        let active = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0.processes) })
        for id in Array(taps.keys) where active[id] != taps[id]?.processes {
            removeTap(id)
        }
        failures = failures.filter { active[$0.key] == $0.value }
        let now = ProcessInfo.processInfo.systemUptime

        for app in apps {
            if failures[app.id] != nil { continue }
            do {
                if let tap = taps[app.id] {
                    if tap.isProbe && sw_source_has_signal(tap.source) {
                        // Establish that Core Audio can deliver this app before muting its direct route.
                        removeTap(app.id)
                        let managed = try ProcessTap(app, outputRate: rate, isProbe: false)
                        let preference = preferences[app.id, default: AppPreferences()]
                        sw_source_set_gain(managed.source, Float(preference.isMuted ? 0 : preference.volume))
                        if sw_output_attach(output, managed.source) {
                            taps[app.id] = managed
                        } else {
                            failures[app.id] = app.processes
                        }
                    } else if now - tap.startedAt > 3,
                              !sw_source_is_running(tap.source) || (!tap.isProbe && !sw_source_has_signal(tap.source)) {
                        removeTap(app.id)
                        failures[app.id] = app.processes
                    } else if !tap.isProbe, sw_source_has_signal(tap.source),
                              !sw_source_has_recent_signal(tap.source) {
                        // Reconfirm silent or changed streams with their direct route restored.
                        removeTap(app.id)
                    }
                } else if taps.count < 32 {
                    taps[app.id] = try ProcessTap(app, outputRate: rate, isProbe: true)
                }
            } catch {
                failures[app.id] = app.processes
            }
        }
        if !failures.isEmpty {
            return "Some apps are playing directly. Check System Audio Recording or restart processing."
        }
        return nil
    }
}
