import Foundation

struct FxSoundPreset {
    static let defaultID = "fxsound.factory.default"

    let name: String
    let settings: EffectSettings

    private enum ReadError: LocalizedError {
        case format, size, bands(Int)

        var errorDescription: String? {
            switch self {
            case .format: "This file is not a supported .fac preset."
            case .size: "The preset file is too large."
            case .bands(let count): "The file has \(count) EQ bands. Soundwoof imports up to \(EffectSettings.maxBands)."
            }
        }
    }

    static func read(from url: URL) throws -> Self {
        guard url.pathExtension.lowercased() == "fac",
              try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw ReadError.format }

        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 256 * 1024
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw ReadError.size }
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else {
            text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        }
        guard let text else { throw ReadError.format }
        return try parse(text, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(_ text: String, fallbackName: String) throws -> Self {
        var reader = Reader(text)
        let header = try reader.line().trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}"))
        guard header.split(separator: ":", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) == "CLASS1",
              let version = Double(try reader.value("Version")), version.isFinite, version >= 1
        else { throw ReadError.format }

        let name = try reader.line()
        let doubleParams = version > 1 ? try reader.integer("Double Params Flag", in: 0...1) == 1 : false
        let elementCount = try reader.integer("Total number of elements", in: 0...1024)
        var main: [Int] = []
        for index in 0..<6 {
            main.append(try reader.integer("Main \(index)", in: 0...127))
            if doubleParams { try reader.skip(1) }
        }
        // Each element has a number followed by seven parameters, optionally in pairs.
        try reader.skip(elementCount * (doubleParams ? 15 : 8))

        let intCount = try reader.integer("Number of Application Dependent Integers", in: 4...1024)
        let realCount = try reader.integer("Number of Application Dependent Reals", in: 0...1024)
        let stringCount = try reader.integer("Number of Application Dependent Strings", in: 0...1024)
        guard version < 3 || intCount >= 5 else { throw ReadError.format }
        let enabled = try (0..<intCount).map { try reader.integer("Integer[\($0)]", in: Int.min...Int.max) }
        try reader.skip(realCount + stringCount * 2)

        // FxSound stores the five effect sliders as MIDI-scale integers.
        func amount(mainIndex: Int, flagIndex: Int) -> Double {
            enabled[flagIndex] == 0 ? 0 : Double(main[mainIndex]) / 127
        }
        var settings = EffectSettings()
        settings.clarity = amount(mainIndex: 0, flagIndex: 0)
        settings.width = amount(mainIndex: 1, flagIndex: 1)
        settings.ambience = amount(mainIndex: 3, flagIndex: 2)
        settings.dynamics = amount(mainIndex: 4, flagIndex: 3)
        if version >= 3 { settings.bass = amount(mainIndex: 5, flagIndex: 4) }

        if version >= 9 {
            let bandCount = try reader.integer("Number of EQ Bands", in: 0...Int.max)
            guard bandCount <= EffectSettings.maxBands else { throw ReadError.bands(bandCount) }
            let toggle = try reader.integer("On/Off Flag", in: 0...1)
            var bands: [(center: Double, gain: Double)] = []
            for index in 0..<bandCount {
                guard try reader.line() == "Band \(index + 1)",
                      let center = Double(try reader.value("CF")), (10...21_000).contains(center),
                      let gain = Double(try reader.value("Boost/Cut")), (-20...20).contains(gain)
                else { throw ReadError.format }
                bands.append((center, gain))
            }
            if !bands.isEmpty {
                bands.sort { $0.center < $1.center }
                settings.eqCenters = bands.map(\.center)
                settings.eq = bands.map(\.gain)
                if toggle == 0 { settings.eqDisabled = true }
            }
        }

        return Self(
            name: String((name.isEmpty ? fallbackName : name).prefix(80)),
            settings: settings.normalized
        )
    }

    static func factoryPresets(in bundle: Bundle = .main) -> [MixerPreset] {
        guard let resources = bundle.resourceURL else { return [] }
        let directory = resources.appendingPathComponent("FxSound/Factsoft", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension.lowercased() == "fac" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .compactMap { file in
                guard let preset = try? read(from: file) else { return nil }
                let key = file.deletingPathExtension().lastPathComponent.lowercased()
                let id = "fxsound.factory.\(key)"
                return MixerPreset(id: id, name: id == defaultID ? "Flat" : preset.name,
                                   settings: preset.settings, isBuiltIn: true)
            }
    }

    private struct Reader {
        let lines: [Substring]
        var index = 0

        init(_ text: String) {
            lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        }

        mutating func line() throws -> String {
            guard index < lines.count else { throw ReadError.format }
            defer { index += 1 }
            return lines[index].trimmingCharacters(in: .whitespaces)
        }

        mutating func value(_ label: String) throws -> String {
            let parts = try line().split(separator: ":", maxSplits: 1)
            guard parts.count == 2,
                  parts[1].trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(label) == .orderedSame
            else { throw ReadError.format }
            return parts[0].trimmingCharacters(in: .whitespaces)
        }

        mutating func integer(_ label: String, in range: ClosedRange<Int>) throws -> Int {
            guard let number = Int(try value(label)), range.contains(number) else { throw ReadError.format }
            return number
        }

        mutating func skip(_ count: Int) throws {
            guard count <= lines.count - index else { throw ReadError.format }
            index += count
        }
    }
}
