import Foundation
import SoundwoofRT

struct EffectSettings: Codable, Equatable {
    static let frequencies: [Double] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let maxBands = Int(SW_EQ_MAX_BANDS)

    var eq = [Double](repeating: 0, count: 10)
    var eqCenters: [Double]?
    var eqDisabled: Bool?
    var bass = 0.0
    var clarity = 0.0
    var ambience = 0.0
    var width = 0.0
    var dynamics = 0.0
    var leveling = 0.0
    var balance = 0.0
    var preamp = 0.0
    var bypass = false

    var bandFrequencies: [Double] { eqCenters ?? Self.frequencies }
    var eqGainRange: ClosedRange<Double> { eqCenters == nil ? -12...12 : -20...20 }

    var normalized: Self {
        var result = self
        if let eqCenters, eqCenters.isEmpty || eqCenters.count > Self.maxBands
            || !eqCenters.allSatisfy({ (10...21_000).contains($0) }) {
            result.eqCenters = nil
        }
        result.eqDisabled = eqDisabled == true ? true : nil
        result.eq = result.bandFrequencies.indices.map { index in
            eq.indices.contains(index) ? eq[index].clamped(to: result.eqGainRange) : 0
        }
        result.bass = bass.clamped(to: 0...1)
        result.clarity = clarity.clamped(to: 0...1)
        result.ambience = ambience.clamped(to: 0...1)
        result.width = width.clamped(to: 0...1)
        result.dynamics = dynamics.clamped(to: 0...1)
        result.leveling = leveling.clamped(to: 0...1)
        result.balance = balance.clamped(to: -1...1)
        result.preamp = preamp.clamped(to: -12...6)
        return result
    }

    var renderConfig: SWEffectConfig {
        var config = SWEffectConfig()
        withUnsafeMutableBytes(of: &config.eq) { bytes in
            let values = bytes.bindMemory(to: Float.self)
            if eqDisabled != true {
                for index in eq.indices.prefix(Self.maxBands) { values[index] = Float(eq[index]) }
            }
        }
        let frequencies = bandFrequencies
        withUnsafeMutableBytes(of: &config.eqCenters) { bytes in
            let values = bytes.bindMemory(to: Float.self)
            for index in frequencies.indices.prefix(Self.maxBands) { values[index] = Float(frequencies[index]) }
        }
        config.bass = Float(bass)
        config.clarity = Float(clarity)
        config.ambience = Float(ambience)
        config.width = Float(width)
        config.dynamics = Float(dynamics)
        config.leveling = Float(leveling)
        config.balance = Float(balance)
        config.preamp = Float(preamp)
        config.bypass = bypass
        return config
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        isFinite ? min(range.upperBound, max(range.lowerBound, self)) : 0
    }
}

struct MixerPreset: Identifiable, Codable {
    let id: String
    let name: String
    let settings: EffectSettings
    let isBuiltIn: Bool
}
