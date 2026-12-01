import AVFoundation
import Foundation
import Observation
import SetlistCore

/// Plays a mix: every clip is a piece of a song or stem, stretched to the mix's tempo, shifted to its key
/// and placed on its bar grid. The same graph renders the export.
@MainActor
@Observable
final class MixEngine {
    /// One clip, ready to schedule.
    struct ClipSetup: Equatable, Sendable {
        let laneID: UUID
        let clip: MixClip
        let file: URL
        let rate: Double
        let semitones: Int
        /// The lane's volume and mute.
        let gain: Double
        let muted: Bool
        /// The clip's own mute (a song split into stems stays on its lane silent).
        let clipMuted: Bool
        /// The lane's nudge, in timeline seconds.
        let offset: Double

        var volume: Float { muted || clipMuted ? 0 : Float(gain) }
    }

    /// Everything the engine needs to place clips in time.
    struct Grid: Equatable {
        let barLength: Double
        let masterFirstBeat: Double
        let duration: Double
    }

    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0

    private var engine = AVAudioEngine()
    private var clips: [(setup: ClipSetup, player: AVAudioPlayerNode, file: AVAudioFile)] = []
    private var grid = Grid(barLength: 2, masterFirstBeat: 0, duration: 0)
    private var playbackStart: (hostTime: UInt64, timeline: Double)?
    private var ticker: Timer?

    /// Timers hold no strong reference to the engine, but one would keep firing after the engine is gone.
    deinit {
        MainActor.assumeIsolated { ticker?.invalidate() }
    }

    // MARK: Loading

    /// Builds the graph for these clips. Playback stops.
    func load(_ setups: [ClipSetup], grid: Grid) {
        stop()
        self.grid = grid
        duration = grid.duration
        engine = AVAudioEngine()
        clips = []
        for setup in setups {
            guard let file = try? AVAudioFile(forReading: setup.file) else { continue }
            let player = AVAudioPlayerNode()
            let pitch = AVAudioUnitTimePitch()
            pitch.rate = Float(setup.rate)
            pitch.pitch = Float(setup.semitones * 100)
            player.volume = setup.volume
            engine.attach(player)
            engine.attach(pitch)
            engine.connect(player, to: pitch, format: file.processingFormat)
            engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
            clips.append((setup, player, file))
        }
    }

    /// Changes a lane's volume or mute without restarting. Clips muted on their own stay silent.
    func setGain(_ gain: Double, muted: Bool, forLane laneID: UUID) {
        for clip in clips where clip.setup.laneID == laneID {
            clip.player.volume = muted || clip.setup.clipMuted ? 0 : Float(gain)
        }
    }

    // MARK: Transport

    func play(from time: Double? = nil) {
        let from = time ?? currentTime
        guard !clips.isEmpty else { return }
        if isPlaying { pause() }
        do { try engine.start() } catch { return }
        let startHost = AVAudioTime.hostTime(forSeconds: AVAudioTime.seconds(forHostTime: mach_absolute_time()) + 0.1)
        for clip in clips { schedule(clip, from: from, at: startHost) }
        for clip in clips { clip.player.play() }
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
        for clip in clips { clip.player.stop() }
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

    private func schedule(_ clip: (setup: ClipSetup, player: AVAudioPlayerNode, file: AVAudioFile), from: Double, at hostTime: UInt64) {
        let s = MixPlan.clipSchedule(clip.setup.clip, barLength: grid.barLength, masterFirstBeat: grid.masterFirstBeat + clip.setup.offset,
                                     rate: clip.setup.rate, sampleRate: clip.file.processingFormat.sampleRate, from: from)
        guard s.frameCount > 0, s.startFrame < clip.file.length else { return }
        let frames = AVAudioFrameCount(min(s.frameCount, clip.file.length - s.startFrame))
        let delay = s.timelineStart - from
        let when = AVAudioTime.hostTime(forSeconds: AVAudioTime.seconds(forHostTime: hostTime) + max(0, delay))
        clip.player.scheduleSegment(clip.file, startingFrame: AVAudioFramePosition(s.startFrame), frameCount: frames, at: AVAudioTime(hostTime: when))
    }

    // MARK: Export

    /// Renders the whole mix to a float WAV, off the main thread, with a graph of its own.
    nonisolated static func render(_ setups: [ClipSetup], grid: Grid, to output: URL) throws {
        let engine = AVAudioEngine()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        var players: [(AVAudioPlayerNode, AVAudioFile, ClipSetup)] = []
        for setup in setups {
            guard let file = try? AVAudioFile(forReading: setup.file) else { continue }
            let player = AVAudioPlayerNode()
            let pitch = AVAudioUnitTimePitch()
            pitch.rate = Float(setup.rate)
            pitch.pitch = Float(setup.semitones * 100)
            player.volume = setup.volume
            engine.attach(player)
            engine.attach(pitch)
            engine.connect(player, to: pitch, format: file.processingFormat)
            engine.connect(pitch, to: engine.mainMixerNode, format: file.processingFormat)
            players.append((player, file, setup))
        }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        for (player, file, setup) in players {
            let s = MixPlan.clipSchedule(setup.clip, barLength: grid.barLength, masterFirstBeat: grid.masterFirstBeat + setup.offset,
                                         rate: setup.rate, sampleRate: file.processingFormat.sampleRate)
            guard s.frameCount > 0, s.startFrame < file.length else { continue }
            let frames = AVAudioFrameCount(min(s.frameCount, file.length - s.startFrame))
            let lead = AVAudioFramePosition(max(0, s.timelineStart) * format.sampleRate)
            player.scheduleSegment(file, startingFrame: AVAudioFramePosition(s.startFrame), frameCount: frames,
                                   at: AVAudioTime(sampleTime: lead, atRate: format.sampleRate))
            player.play()
        }
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
                                       AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        let out = try AVAudioFile(forWriting: output, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else { return }
        let total = AVAudioFramePosition(grid.duration * format.sampleRate)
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
