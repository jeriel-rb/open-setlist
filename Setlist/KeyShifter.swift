import AVFoundation
import Foundation

/// Pitch-shifts a song by whole semitones without changing its tempo, on the Mac, with Apple's own
/// time-pitch unit. Writes a float WAV; the caller turns that into an MP3.
enum KeyShifter {
    enum Error: Swift.Error, LocalizedError {
        case unreadable(String)
        case render(String)

        var errorDescription: String? {
            switch self {
            case let .unreadable(text): "Could not read the song: \(text)"
            case let .render(text): "Could not change the key: \(text)"
            }
        }
    }

    /// Renders `input` shifted by `semitones` into `output` (WAV, 32-bit float, the song's sample rate).
    static func shift(input: URL, by semitones: Int, to output: URL) throws {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: input) } catch { throw Error.unreadable(error.localizedDescription) }
        let format = file.processingFormat
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        pitch.pitch = Float(semitones * 100)
        pitch.rate = 1
        engine.attach(player)
        engine.attach(pitch)
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            try engine.start()
        } catch { throw Error.render(error.localizedDescription) }
        player.scheduleFile(file, at: nil)
        player.play()

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        let out: AVAudioFile
        do { out = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false) } catch { throw Error.render(error.localizedDescription) }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else {
            throw Error.render("could not allocate a buffer")
        }
        // The unit delays the sound a little; render that much extra so the end of the song is not cut.
        let total = file.length + AVAudioFramePosition(pitch.latency * format.sampleRate) + 4096
        while engine.manualRenderingSampleTime < total {
            let frames = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), total - engine.manualRenderingSampleTime))
            do {
                switch try engine.renderOffline(frames, to: buffer) {
                case .success: try out.write(from: buffer)
                case .insufficientDataFromInputNode: continue
                case .cannotDoInCurrentContext: continue
                case .error: throw Error.render("the audio engine reported an error")
                @unknown default: throw Error.render("unexpected render status")
                }
            } catch let error as Error { throw error } catch { throw Error.render(error.localizedDescription) }
        }
        player.stop()
        engine.stop()
    }
}
