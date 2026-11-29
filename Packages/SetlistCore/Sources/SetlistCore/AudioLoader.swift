import AVFoundation
import Foundation

/// Reads audio files as mono samples at a chosen rate, converting a chunk at a time so long files do not
/// need a full-length buffer at their original rate.
public enum AudioLoader {
    /// The file as mono floats at `sampleRate`. With `maxSeconds` only that much from the middle of the file
    /// is read; with nil the whole file is read from its start.
    static func mono(_ url: URL, sampleRate: Double, maxSeconds: Double?) throws -> [Float] {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw AudioAnalyzer.Error.unreadable(error.localizedDescription) }
        let format = file.processingFormat
        let total = file.length
        var wanted = total
        if let maxSeconds {
            wanted = min(total, AVAudioFramePosition(maxSeconds * format.sampleRate))
            file.framePosition = (total - wanted) / 2
        }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: target) else {
            throw AudioAnalyzer.Error.unreadable("no converter")
        }
        guard let reader = ChunkReader(file: file, frames: wanted),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 1 << 18) else {
            throw AudioAnalyzer.Error.unreadable("could not allocate buffers")
        }
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(wanted) * sampleRate / format.sampleRate) + 1024)
        while true {
            output.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
                reader.next(outStatus)
            }
            if status == .error { throw AudioAnalyzer.Error.unreadable(conversionError?.localizedDescription ?? "conversion failed") }
            samples.append(contentsOf: UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
            if status == .endOfStream || status == .inputRanDry || output.frameLength == 0 { break }
        }
        return samples
    }

    /// The loudest sample in each slice of `1/perSecond` seconds, 0…1, for drawing a waveform.
    public static func peaks(of url: URL, perSecond: Int) throws -> [Float] {
        // Read at 8 kHz: enough to keep every musical sound, and small.
        let samples = try mono(url, sampleRate: 8000, maxSeconds: nil)
        let bin = max(1, 8000 / max(perSecond, 1))
        return stride(from: 0, to: samples.count - bin + 1, by: bin).map { start in
            var peak: Float = 0
            for i in start..<(start + bin) { peak = max(peak, abs(samples[i])) }
            return min(1, peak)
        }
    }

    /// Length of the file in seconds, read from its header; nil when it cannot be opened.
    public static func duration(of url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    /// Hands the converter the file a chunk at a time, up to `frames` frames in all.
    private final class ChunkReader: @unchecked Sendable {
        private let file: AVAudioFile
        private let chunk: AVAudioPCMBuffer
        private var remaining: AVAudioFramePosition

        init?(file: AVAudioFile, frames: AVAudioFramePosition) {
            guard let chunk = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1 << 16) else { return nil }
            self.file = file
            self.chunk = chunk
            self.remaining = frames
        }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            let count = AVAudioFrameCount(min(AVAudioFramePosition(chunk.frameCapacity), remaining))
            if count > 0 { try? file.read(into: chunk, frameCount: count) } else { chunk.frameLength = 0 }
            guard count > 0, chunk.frameLength > 0 else {
                status.pointee = .endOfStream
                return nil
            }
            remaining -= AVAudioFramePosition(chunk.frameLength)
            status.pointee = .haveData
            return chunk
        }
    }
}
