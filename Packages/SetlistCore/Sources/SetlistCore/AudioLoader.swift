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
