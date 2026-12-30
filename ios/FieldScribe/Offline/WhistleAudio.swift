// Adapted from Beebo 1.1. The file reader is separate so every window is processed.
import Accelerate
import Foundation

enum WhistleAudio {
    static func mel(_ samples: [Float], filters: [Double], frames: Int = 800) throws -> [Float] {
        guard (2...800).contains(frames) else { throw WhistleError("Expected 20 ms to 8 s of audio") }
        let count = min(samples.count, 128000)
        var x = [Double](repeating: 0, count: max(count, frames * 160) + 400)
        for i in 0..<count { x[i + 200] = Double(samples[i]) }
        var rms = [Double]()
        for start in stride(from: 200, to: 200 + (frames / 2) * 320, by: 320) {
            var energy = 0.0
            for i in start..<(start + 320) { energy += x[i] * x[i] }
            rms.append(sqrt(energy / 320))
        }
        let p99 = rms.sorted()[Int(Double(rms.count - 1) * 0.99)]
        let gain = p99 > 1e-6 ? 0.1 / p99 : 1
        let window = (0..<400).map { gain * (0.5 - 0.5 * cos(2 * Double.pi * Double($0) / 399)) }
        guard let fft = vDSP_create_fftsetupD(9, FFTRadix(kFFTRadix2)) else {
            throw WhistleError("FFT unavailable")
        }
        defer { vDSP_destroy_fftsetupD(fft) }
        var real = [Double](repeating: 0, count: 512)
        var imag = real
        var power = [Double](repeating: 0, count: frames * 257)
        for t in 0..<frames {
            for i in 0..<400 { real[i] = x[t * 160 + i] * window[i] }
            for i in 400..<512 { real[i] = 0 }
            for i in 0..<512 { imag[i] = 0 }
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { i in
                    var z = DSPDoubleSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    vDSP_fft_zipD(fft, &z, 1, 9, FFTDirection(FFT_FORWARD))
                }
            }
            for i in 0..<257 { power[t * 257 + i] = real[i] * real[i] + imag[i] * imag[i] }
        }
        var values = [Double](repeating: 0, count: frames * 80)
        vDSP_mmulD(power, 1, filters, 1, &values, 1, vDSP_Length(frames), 80, 257)
        for i in values.indices { values[i] = log(values[i] + 0x1p-24) }
        for band in 0..<80 {
            let indices = stride(from: band, to: values.count, by: 80)
            let mean = indices.reduce(0.0) { $0 + values[$1] } / Double(frames)
            var variance = 0.0
            for i in indices {
                values[i] -= mean
                variance += values[i] * values[i]
            }
            let scale = sqrt(variance / Double(frames - 1)) + 1e-5
            for i in indices { values[i] /= scale }
        }
        var padded = [Float](repeating: 0, count: 800 * 80)
        for i in values.indices { padded[i] = Float(values[i]) }
        return padded
    }
}
