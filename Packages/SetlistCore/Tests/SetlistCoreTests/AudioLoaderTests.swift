import AVFoundation
import XCTest
@testable import SetlistCore

/// Writes mono float WAV files for audio tests and deletes them afterwards.
final class SampleFiles {
    private(set) var files: [URL] = []

    func write(seconds: Double, sampleRate: Double = 44_100, _ sample: (Double) -> Float) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SetlistTestAudio-\(UUID().uuidString).wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let data = buffer.floatChannelData![0]
        for i in 0..<Int(frames) { data[i] = sample(Double(i) / sampleRate) }
        try file.write(from: buffer)
        files.append(url)
        return url
    }

    func removeAll() {
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        files = []
    }
}

final class AudioLoaderTests: XCTestCase {
    private let audio = SampleFiles()

    override func tearDown() {
        audio.removeAll()
    }

    func testWholeFileStartsAtZero() throws {
        let url = try audio.write(seconds: 30) { t in
            t >= 0.5 && t < 0.51 ? Float(sin(2 * .pi * 1000 * t)) : 0
        }
        let samples = try AudioLoader.mono(url, sampleRate: 11_025, maxSeconds: nil)
        XCTAssertEqual(Double(samples.count), 30 * 11_025, accuracy: 30 * 11_025 * 0.01)
        let loudest = samples.indices.max { abs(samples[$0]) < abs(samples[$1]) }!
        XCTAssertEqual(Double(loudest) / 11_025, 0.5, accuracy: 0.015)
        XCTAssertGreaterThanOrEqual(Double(loudest) / 11_025, 0.495)
    }

    func testDurationReadsHeader() throws {
        let url = try audio.write(seconds: 30) { _ in 0 }
        XCTAssertEqual(try XCTUnwrap(AudioLoader.duration(of: url)), 30, accuracy: 0.01)
    }
}
