import AppKit
import CoreAudio
import Foundation

struct MixerOutput: Identifiable, Equatable {
    let id: String
    let name: String
    let symbol: String
}

struct AudioOutput {
    let device: AudioDeviceID
    let info: MixerOutput
    let rate: Double
}

struct AudioApp {
    let id: String
    let name: String
    let icon: NSImage
    var processes: [AudioObjectID]
}

struct HardwareError: LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? { "\(operation) (\(status))" }
}

enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    static func read<T>(
        _ object: AudioObjectID, _ property: AudioObjectPropertyAddress, initial: T
    ) -> T? {
        var property = property
        var size = UInt32(MemoryLayout<T>.size)
        var value = initial
        let status = withUnsafeMutableBytes(of: &value) { bytes in
            AudioObjectGetPropertyData(object, &property, 0, nil, &size, bytes.baseAddress!)
        }
        return status == noErr && size == MemoryLayout<T>.size ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        let value = read(object, address(selector), initial: Optional<Unmanaged<CFString>>.none)
        return value.flatMap { $0?.takeRetainedValue() as String? }
    }

    static func objects(
        _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var property = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &property, 0, nil, &size) == noErr,
              size > 0, size.isMultiple(of: UInt32(MemoryLayout<AudioObjectID>.stride)) else { return [] }
        var result = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        let status = result.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(object, &property, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? Array(result.prefix(Int(size) / MemoryLayout<AudioObjectID>.stride)) : []
    }

    static func write<T>(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress, value: T) -> OSStatus {
        var property = property
        return withUnsafeBytes(of: value) { bytes in
            AudioObjectSetPropertyData(object, &property, 0, nil, UInt32(bytes.count), bytes.baseAddress!)
        }
    }

    static var defaultOutput: AudioDeviceID? {
        read(system, address(kAudioHardwarePropertyDefaultOutputDevice), initial: AudioDeviceID(0))
    }

    static func allowIdleSleep() {
        _ = write(system, address(kAudioHardwarePropertySleepingIsAllowed), value: UInt32(1))
    }

    static func setDefaultOutput(_ device: AudioDeviceID) throws {
        let status = write(system, address(kAudioHardwarePropertyDefaultOutputDevice), value: device)
        if status != noErr { throw HardwareError(operation: "Couldn’t select the output device", status: status) }
    }

    static func outputs() -> [AudioOutput] {
        objects(system, kAudioHardwarePropertyDevices).compactMap { device in
            guard !objects(device, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput).isEmpty,
                  read(device, address(kAudioDevicePropertyDeviceIsAlive), initial: UInt32(0)) == 1,
                  let uid = string(device, kAudioDevicePropertyDeviceUID),
                  let name = string(device, kAudioObjectPropertyName),
                  let rate = read(device, address(kAudioDevicePropertyNominalSampleRate), initial: Double.zero),
                  rate.isFinite, (8_000...384_000).contains(rate)
            else { return nil }

            let transport = read(device, address(kAudioDevicePropertyTransportType), initial: UInt32(0))
            let symbol: String
            switch transport {
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: symbol = "headphones"
            case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: symbol = "display"
            case kAudioDeviceTransportTypeUSB: symbol = "hifispeaker"
            case kAudioDeviceTransportTypeAirPlay: symbol = "airplay.audio"
            default: symbol = "speaker.wave.2"
            }
            return AudioOutput(device: device, info: MixerOutput(id: uid, name: name, symbol: symbol), rate: rate)
        }
        .sorted { $0.info.name.localizedStandardCompare($1.info.name) == .orderedAscending }
    }

    private static func volumeAddresses(_ device: AudioDeviceID) -> [AudioObjectPropertyAddress] {
        let candidates: [[AudioObjectPropertyElement]] = [[0], [1, 2], [1]]
        for elements in candidates {
            let properties = elements.map {
                address(kAudioDevicePropertyVolumeScalar, scope: kAudioDevicePropertyScopeOutput, element: $0)
            }
            if properties.allSatisfy({ property in
                var property = property
                var settable: DarwinBoolean = false
                return AudioObjectIsPropertySettable(device, &property, &settable) == noErr && settable.boolValue
            }) {
                return properties
            }
        }
        return []
    }

    static func volume(_ device: AudioDeviceID) -> Double? {
        let properties = volumeAddresses(device)
        let values = properties.compactMap { read(device, $0, initial: Float.zero) }
        guard !values.isEmpty, values.count == properties.count else { return nil }
        return Double(values.reduce(0, +)) / Double(values.count)
    }

    static func setVolume(_ value: Double, on device: AudioDeviceID) {
        for property in volumeAddresses(device) {
            _ = write(device, property, value: Float(value))
        }
    }

    static func audioApps() -> [AudioApp] {
        let running = NSWorkspace.shared.runningApplications
        let regularApps = running.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil }
        var apps: [String: AudioApp] = [:]
        for process in objects(system, kAudioHardwarePropertyProcessObjectList) {
            guard read(process, address(kAudioProcessPropertyIsRunningOutput), initial: UInt32(0)) == 1,
                  let pid = read(process, address(kAudioProcessPropertyPID), initial: pid_t(0)),
                  pid > 0, pid != getpid()
            else { continue }

            let runningProcess = NSRunningApplication(processIdentifier: pid)
            let bundle = runningProcess?.bundleIdentifier ?? string(process, kAudioProcessPropertyBundleID)
            let path = runningProcess?.executableURL?.path ?? executablePath(pid)
            let owner = regularApps.filter { app in
                if let root = app.bundleURL?.path, path?.hasPrefix(root + "/") == true { return true }
                if let ownerID = app.bundleIdentifier, let bundle {
                    return bundle == ownerID || bundle.hasPrefix(ownerID + ".")
                        || bundle.hasPrefix(ownerID + " Helper")
                }
                return false
            }
            .max { ($0.bundleURL?.path.count ?? 0) < ($1.bundleURL?.path.count ?? 0) } ?? runningProcess

            let identifier = owner?.bundleIdentifier ?? bundle ?? path ?? "process-\(pid)"
            if let selfID = Bundle.main.bundleIdentifier, identifier == selfID { continue }
            if apps[identifier] == nil {
                let name = owner?.localizedName ?? path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? identifier
                let icon = owner?.icon ?? (path.map { NSWorkspace.shared.icon(forFile: $0) })
                    ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: nil) ?? NSImage()
                apps[identifier] = AudioApp(id: identifier, name: name, icon: icon, processes: [])
            }
            apps[identifier]?.processes.append(process)
        }
        return apps.values.map { app in
            var app = app
            app.processes.sort()
            return app
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func executablePath(_ pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: Int(PATH_MAX) * 4)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        return String(cString: path)
    }
}
