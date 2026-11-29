import AVFoundation
import Foundation
import Observation
import SetlistCore

/// Plays a mix: one stem per lane, each stretched to the master's tempo, shifted to its key and started so
/// its first beat lands on the master's. The same graph renders the export.
@MainActor
@Observable
final class MixEngine {
    /// What one lane plays and how.
    struct LaneSetup: Equatable {
        let kind: StemKind
        let file: URL
        let rate: Double
        let semitones: Int
        /// Timeline second the file starts at; negative starts the file partway in.
        let start: Double
        let gain: Double
        let muted: Bool
    }

    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    /// The master's length: where the timeline ends.
    private(set) var duration: Double = 0

    private var engine = AVAudioEngine()
    private var lanes: [(setup: LaneSetup, player: AVAudioPlayerNode, pitch: AVAudioUnitTimePitch, file: AVAudioFile)] = []
    private var setups: [LaneSetup] = []
    private var playbackStart: (hostTime: UInt64, timeline: Double)?
    private var ticker: Timer?

    // MARK: Loading

    /// Builds the graph for these lanes. Playback stops.
    func load(_ newSetups: [LaneSetup], duration: Double) {
        stop()
        setups = newSetups
        self.duration = duration
        engine = AVAudioEngine()
        lanes = []
        for setup in newSetups {
            guard let file = try? AVAudioFile(forReading: setup.file) else { continue }
            let player = AVAudioPlayerNode()
            let pitch = AVAudioUnitTimePitch()
            pitch.rate = Float(setup.rate)
            pitch.pitch = Float(setup.semitones * 100)
            player.volume = setup.muted ? 0 : Float(setup.gain)
            engine.attach(player)
            engine.attach(pitch)
            engine.connect(player, to: pitch, format: file.processingFormat)
            engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
            lanes.append((setup, player, pitch, file))
        }
    }

    /// Changes a lane's volume or mute without restarting.
    func setGain(_ gain: Double, muted: Bool, for kind: StemKind) {
        for lane in lanes where lane.setup.kind == kind { lane.player.volume = muted ? 0 : Float(gain) }
    }

    // MARK: Transport

    func play(from time: Double? = nil) {
        let from = time ?? currentTime
        guard !lanes.isEmpty else { return }
        if isPlaying { pause() }
        do { try engine.start() } catch { return }
        // Every lane starts together at one host time a little in the future.
        let startHost = AVAudioTime.hostTime(forSeconds: AVAudioTime.seconds(forHostTime: mach_absolute_time()) + 0.1)
        for lane in lanes { schedule(lane, from: from, at: startHost) }
        for lane in lanes { lane.player.play() }
        playbackStart = (startHost, from)
        currentTime = from
        isPlaying = true
        ticker = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func pause() {
        ticker?.invalidate()
        ticker = nil
        for lane in lanes { lane.player.stop() }
        engine.pause()
        playbackStart = nil
        isPlaying = false
    }

    func stop() {
        pause()
        engine.stop()
        currentTime = 0
    }

    func seek(to time: Double) {
        let target = min(max(0, time), duration)
        if isPlaying { play(from: target) } else { currentTime = target }
    }

    private func tick() {
        guard let start = playbackStart else { return }
        let now = AVAudioTime.seconds(forHostTime: mach_absolute_time()) - AVAudioTime.seconds(forHostTime: start.hostTime)
        currentTime = start.timeline + max(0, now)
        if currentTime >= duration {
            pause()
            currentTime = duration
        }
    }

    /// Schedules one lane so that timeline second `from` plays at host time `at`. The lane's file time
    /// for timeline `t` is `(t − start) × rate`.
    private func schedule(_ lane: (setup: LaneSetup, player: AVAudioPlayerNode, pitch: AVAudioUnitTimePitch, file: AVAudioFile),
                          from: Double, at hostTime: UInt64) {
        let rate = lane.setup.rate
        let sampleRate = lane.file.processingFormat.sampleRate
        let fileSecondsAtFrom = (from - lane.setup.start) * rate
        if fileSecondsAtFrom >= 0 {
            let startFrame = AVAudioFramePosition(fileSecondsAtFrom * sampleRate)
            let frames = AVAudioFrameCount(max(0, lane.file.length - startFrame))
            guard frames > 0 else { return }
            lane.player.scheduleSegment(lane.file, startingFrame: startFrame, frameCount: frames, at: AVAudioTime(hostTime: hostTime))
        } else {
            // The lane starts later: delay its whole file by that much timeline time.
            let delay = -fileSecondsAtFrom / rate
            let delayedHost = AVAudioTime.hostTime(forSeconds: AVAudioTime.seconds(forHostTime: hostTime) + delay)
            lane.player.scheduleFile(lane.file, at: AVAudioTime(hostTime: delayedHost))
        }
    }

    // MARK: Export

    /// Renders the whole mix to a float WAV, off the main thread. Uses a fresh graph so a preview can go on.
    nonisolated static func render(_ setups: [LaneSetup], duration: Double, to output: URL) throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        var players: [(AVAudioPlayerNode, AVAudioFile, LaneSetup)] = []
        for setup in setups {
            guard let file = try? AVAudioFile(forReading: setup.file) else { continue }
            let player = AVAudioPlayerNode()
            let pitch = AVAudioUnitTimePitch()
            pitch.rate = Float(setup.rate)
            pitch.pitch = Float(setup.semitones * 100)
            player.volume = setup.muted ? 0 : Float(setup.gain)
            engine.attach(player)
            engine.attach(pitch)
            engine.connect(player, to: pitch, format: file.processingFormat)
            engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
            players.append((player, file, setup))
        }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        for (player, file, setup) in players {
            let sampleRate = file.processingFormat.sampleRate
            let fileSeconds = -setup.start * setup.rate
            if fileSeconds >= 0 {
                let startFrame = AVAudioFramePosition(fileSeconds * sampleRate)
                let frames = AVAudioFrameCount(max(0, file.length - startFrame))
                if frames > 0 { player.scheduleSegment(file, startingFrame: startFrame, frameCount: frames, at: nil) }
            } else {
                // Starts later in the mix: a silent lead-in of that many frames at the render rate.
                let lead = AVAudioFramePosition(setup.start * format.sampleRate)
                player.scheduleFile(file, at: AVAudioTime(sampleTime: lead, atRate: format.sampleRate))
            }
            player.play()
        }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let out = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else { return }
        let total = AVAudioFramePosition(duration * format.sampleRate)
        while engine.manualRenderingSampleTime < total {
            let frames = AVAudioFrameCount(min(AVAudioFramePosition(buffer.frameCapacity), total - engine.manualRenderingSampleTime))
            switch try engine.renderOffline(frames, to: buffer) {
            case .success: try out.write(from: buffer)
            case .insufficientDataFromInputNode, .cannotDoInCurrentContext: continue
            case .error: throw KeyShifter.Error.render("the audio engine reported an error")
            @unknown default: throw KeyShifter.Error.render("unexpected render status")
            }
        }
        engine.stop()
    }
}
