import Foundation
@testable import BlackholeCastDSP

let rate = 16_000

func tone(_ seconds: Double, amplitude: Float = 0.5, hz: Double = 200, from start: Int = 0) -> [Float] {
    let n = Int((seconds * Double(rate)).rounded())
    return (0..<n).map { amplitude * Float(sin(2 * Double.pi * hz * Double(start + $0) / Double(rate))) }
}

func gap(_ seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int((seconds * Double(rate)).rounded()))
}

/// Constant level `db` below full scale (rms of a DC signal is its value).
func dc(_ seconds: Double, db: Double) -> [Float] {
    [Float](repeating: Float(pow(10, db / 20)), count: Int((seconds * Double(rate)).rounded()))
}

func frames(_ seconds: Double) -> Int64 { Int64((seconds * Double(rate)).rounded()) }

/// All cuts for `samples` fed in `chunk`-sized pieces, then finished.
func cuts(_ samples: [Float], _ p: SilenceParameters, chunk: Int? = nil) -> [Range<Int64>] {
    let d = SilenceDetector(sampleRate: rate, parameters: p)
    var out: [Range<Int64>] = []
    let step = chunk ?? max(samples.count, 1)
    var i = 0
    while i < samples.count {
        out += d.process(Array(samples[i..<min(i + step, samples.count)]))
        i += step
    }
    return out + d.finish()
}

let light = TrimLevel.light.parameters!
