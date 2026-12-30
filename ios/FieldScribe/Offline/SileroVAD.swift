// Native 16 kHz inference for Silero VAD, copyright 2020-present Silero Team.
// MIT license, see SILERO-LICENSE.txt. Port of tinygrad_model.py and the
// streaming wrapper at snakers4/silero-vad@446da2ad95fc90d67a3b12e12ea3f5410b9b3ec4.
import Accelerate
import CryptoKit
import Foundation

/// Immutable weights. Each recording or file needs a separate stream.
struct SileroVAD: Sendable {
    static let sampleRate = 16_000
    static let frameSize = 512

    enum Failure: Error {
        case invalidModel, invalidFrame, nonFiniteResult
    }

    private let basis: [Float]
    private let conv1, conv2, conv3, conv4: Convolution
    private let inputWeights, hiddenWeights, bias: [Float]
    private let outputWeights: [Float]
    private let outputBias: Float

    /// Load the original silero_vad_16k.safetensors from local resources only.
    init(modelURL: URL) throws {
        let tensors = try Weights(url: modelURL)
        basis = try tensors.transposed("stft_conv.weight", [258, 1, 256])
        conv1 = try Convolution(tensors, "conv1", inputs: 129, outputs: 128, stride: 1)
        conv2 = try Convolution(tensors, "conv2", inputs: 128, outputs: 64, stride: 2)
        conv3 = try Convolution(tensors, "conv3", inputs: 64, outputs: 64, stride: 2)
        conv4 = try Convolution(tensors, "conv4", inputs: 64, outputs: 128, stride: 1)
        inputWeights = try tensors.read("lstm_cell.weight_ih", [512, 128])
        hiddenWeights = try tensors.read("lstm_cell.weight_hh", [512, 128])
        bias = try vDSP.add(tensors.read("lstm_cell.bias_ih", [512]), tensors.read("lstm_cell.bias_hh", [512]))
        outputWeights = try tensors.read("final_conv.weight", [1, 128, 1])
        outputBias = try tensors.read("final_conv.bias", [1])[0]
    }

    func makeStream() -> Stream { Stream(model: self) }

    struct Stream: Sendable {
        private let model: SileroVAD
        // 64 previous samples + 512 new samples + 64 reflected samples.
        private var signal = [Float](repeating: 0, count: 640)
        private var hidden = [Float](repeating: 0, count: 128)
        private var cell = [Float](repeating: 0, count: 128)

        // Fixed scratch space, reused for each 32 ms frame.
        private var windows = [Float](repeating: 0, count: 4 * 129 * 3)
        private var spectrum = [Float](repeating: 0, count: 4 * 258)
        private var magnitudes = [Float](repeating: 0, count: 4 * 129)
        private var layer1 = [Float](repeating: 0, count: 4 * 128)
        private var layer2 = [Float](repeating: 0, count: 2 * 64)
        private var layer3 = [Float](repeating: 0, count: 64)
        private var encoded = [Float](repeating: 0, count: 128)
        private var gates = [Float](repeating: 0, count: 512)
        private var recurrent = [Float](repeating: 0, count: 512)

        fileprivate init(model: SileroVAD) { self.model = model }

        mutating func reset() { self = model.makeStream() }

        /// One normalized, mono 16 kHz frame. Only pad a short frame at end of input.
        mutating func probability(_ frame: some Collection<Float>) throws -> Float {
            guard frame.count == frameSize else { throw Failure.invalidFrame }
            for (i, x) in frame.enumerated() {
                guard x.isFinite else { throw Failure.invalidFrame }
                signal[64 + i] = x
            }
            // Reflect without repeating the last sample. The first window of
            // the ONNX model's symmetrically padded transform is discarded.
            for i in 0..<64 { signal[576 + i] = signal[574 - i] }
            for t in 0..<4 {
                for i in 0..<256 { windows[t * 256 + i] = signal[t * 128 + i] }
            }
            vDSP_mmul(windows, 1, model.basis, 1, &spectrum, 1, 4, 258, 256)
            for t in 0..<4 {
                for i in 0..<129 {
                    let j = t * 258 + i
                    let power = spectrum[j] * spectrum[j] + spectrum[j + 129] * spectrum[j + 129]
                    guard power.isFinite else { throw Failure.invalidFrame }
                    magnitudes[t * 129 + i] = power.squareRoot()
                }
            }
            model.conv1.apply(magnitudes, windows: &windows, result: &layer1)
            model.conv2.apply(layer1, windows: &windows, result: &layer2)
            model.conv3.apply(layer2, windows: &windows, result: &layer3)
            model.conv4.apply(layer3, windows: &windows, result: &encoded)

            vDSP_mmul(model.inputWeights, 1, encoded, 1, &gates, 1, 512, 1, 128)
            vDSP_mmul(model.hiddenWeights, 1, hidden, 1, &recurrent, 1, 512, 1, 128)
            for i in 0..<512 { gates[i] += recurrent[i] + model.bias[i] }
            // PyTorch LSTMCell gate order is input, forget, candidate, output.
            func sigmoid(_ x: Float) -> Float { 1 / (1 + expf(-x)) }
            for i in 0..<128 {
                cell[i] = sigmoid(gates[i + 128]) * cell[i] + sigmoid(gates[i]) * tanhf(gates[i + 256])
                hidden[i] = sigmoid(gates[i + 384]) * tanhf(cell[i])
                encoded[i] = max(0, hidden[i])
            }
            let result = sigmoid(vDSP.dot(encoded, model.outputWeights) + model.outputBias)
            guard result.isFinite else {
                reset()
                throw Failure.nonFiniteResult
            }
            for i in 0..<64 { signal[i] = signal[512 + i] }
            return result
        }
    }

    /// A zero-padded three-tap Conv1d followed by ReLU. Each matrix row
    /// stores one window in upstream order (channel, then tap).
    private struct Convolution: Sendable {
        let inputs, outputs, stride: Int
        let weights, bias: [Float]

        init(_ tensors: Weights, _ name: String, inputs: Int, outputs: Int, stride: Int) throws {
            self.inputs = inputs
            self.outputs = outputs
            self.stride = stride
            weights = try tensors.transposed(name + ".weight", [outputs, inputs, 3])
            bias = try tensors.read(name + ".bias", [outputs])
        }

        func apply(_ input: [Float], windows: inout [Float], result: inout [Float]) {
            let steps = result.count / outputs
            let width = 3 * inputs
            for t in 0..<steps {
                let center = t * stride * inputs
                for i in 0..<inputs {
                    let index = t * width + 3 * i
                    windows[index] = center > 0 ? input[center - inputs + i] : 0
                    windows[index + 1] = input[center + i]
                    windows[index + 2] = center + inputs < input.count ? input[center + inputs + i] : 0
                }
            }
            vDSP_mmul(windows, 1, weights, 1, &result, 1, vDSP_Length(steps), vDSP_Length(outputs), vDSP_Length(width))
            for t in 0..<steps {
                for i in 0..<outputs {
                    let index = t * outputs + i
                    result[index] = max(0, result[index] + bias[i])
                }
            }
        }
    }

    /// Strict reader for this one little-endian Float32 safetensors asset.
    private struct Weights {
        struct Entry: Decodable {
            let dtype: String
            let shape: [Int]
            let data_offsets: [Int]
        }

        let data: Data
        let start: Int
        let entries: [String: Entry]

        init(url: URL) throws {
            let size = 1_239_740
            guard url.isFileURL, try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else {
                throw Failure.invalidModel
            }
            data = try Data(contentsOf: url)
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard data.count == size, digest == "64cf7fecff23d5f1c4053940a94290b21959efae78b32b6e535f69758591797d" else {
                throw Failure.invalidModel
            }
            let header = data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }
            start = 8 + Int(UInt64(littleEndian: header))
            entries = try JSONDecoder().decode([String: Entry].self, from: data[8..<start])
        }

        // Transpose filter banks once so time-major rows multiply on the left.
        func transposed(_ name: String, _ shape: [Int]) throws -> [Float] {
            let source = try read(name, shape)
            var result = [Float](repeating: 0, count: source.count)
            vDSP_mtrans(source, 1, &result, 1, vDSP_Length(source.count / shape[0]), vDSP_Length(shape[0]))
            return result
        }

        func read(_ name: String, _ shape: [Int]) throws -> [Float] {
            let count = shape.reduce(1, *)
            guard let entry = entries[name], entry.dtype == "F32", entry.shape == shape,
                  entry.data_offsets.count == 2, entry.data_offsets[0] >= 0,
                  entry.data_offsets[1] <= data.count - start,
                  entry.data_offsets[1] - entry.data_offsets[0] == count * 4
            else { throw Failure.invalidModel }
            let offset = start + entry.data_offsets[0]
            var result = [Float](repeating: 0, count: count)
            _ = result.withUnsafeMutableBytes { data.copyBytes(to: $0, from: offset..<(offset + count * 4)) }
            return result
        }
    }
}
