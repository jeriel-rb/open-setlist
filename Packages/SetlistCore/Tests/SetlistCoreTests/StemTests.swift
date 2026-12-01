import CryptoKit
import XCTest
@testable import SetlistCore

final class StemModelsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("StemModelsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testCatalogueAndWhatEachQualityNeeds() {
        XCTAssertEqual(StemModels.catalogue.count, 5)
        XCTAssertEqual(StemModels.files(for: .fast).map(\.name), ["ggml-model-htdemucs-4s-f16.bin"])
        XCTAssertEqual(StemModels.files(for: .best).map(\.name), [
            "ggml-model-htdemucs_ft_vocals-4s-f16.bin", "ggml-model-htdemucs_ft_drums-4s-f16.bin",
            "ggml-model-htdemucs_ft_bass-4s-f16.bin", "ggml-model-htdemucs_ft_other-4s-f16.bin",
        ])
        XCTAssertTrue(StemModels.catalogue.allSatisfy { $0.url.host == "huggingface.co" && $0.sha256.count == 64 })
        XCTAssertEqual(StemModels.files(for: .best).reduce(0) { $0 + $1.bytes }, 4 * 83_994_361)
    }

    func testMissingAndVerify() throws {
        let models = StemModels(directory: dir)
        XCTAssertEqual(models.missing(for: .fast).map(\.name), ["ggml-model-htdemucs-4s-f16.bin"])
        let fake = StemModels.ModelFile(name: "t.bin", url: URL(fileURLWithPath: "/dev/null"), bytes: 5, sha256: SHA256.hash(data: Data("hello".utf8)).map { String(format: "%02x", $0) }.joined())
        let file = dir.appendingPathComponent("t.bin")
        try Data("hello".utf8).write(to: file)
        XCTAssertTrue(models.verify(fake))
        try Data("hellO".utf8).write(to: file)
        XCTAssertFalse(models.verify(fake))
    }

    func testDownloadVerifiesAndKeepsOrDeletes() async throws {
        let models = StemModels(directory: dir)
        let source = dir.appendingPathComponent("source.bin")
        try Data(repeating: 7, count: 10_000).write(to: source)
        let good = StemModels.ModelFile(name: "good.bin", url: source, bytes: 10_000,
                                        sha256: SHA256.hash(data: Data(repeating: 7, count: 10_000)).map { String(format: "%02x", $0) }.joined())
        let seen = LineCollector()
        try await models.download(good) { seen.append(String($0)) }
        XCTAssertTrue(models.verify(good))
        XCTAssertEqual(seen.lines.last, "1.0")

        let bad = StemModels.ModelFile(name: "bad.bin", url: source, bytes: 10_000, sha256: String(repeating: "0", count: 64))
        do {
            try await models.download(bad) { _ in }
            XCTFail("a wrong hash must throw")
        } catch StemModels.Error.checksum {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("bad.bin").path))
    }
}

final class StemSplitterTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("StemSplitterTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testRunsFfmpegThenDemucsThenFfmpegPerStem() async throws {
        let runner = FakeRunner()
        runner.fallback = { call in
            // The splitter writes its own raw file in the real world; the fake writes nothing, so the
            // stem outputs are made here where the demucs call names its output folder.
            if call.executable == "setlist-demucs" {
                let out = URL(fileURLWithPath: call.arguments[2])
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                for stem in call.arguments[5].split(separator: ",") { try? Data([1, 2]).write(to: out.appendingPathComponent("\(stem).f32")) }
                return .ok("PROGRESS vocals [THREAD 0] ( 50.000%) x\nDONE vocals \(out.path)/vocals.f32\nPROGRESS drums [THREAD 0] (100.000%) x\nDONE drums \(out.path)/drums.f32\n")
            }
            if call.executable == "ffmpeg", let last = call.arguments.last, last.hasSuffix(".mp3") {
                try? Data([3]).write(to: URL(fileURLWithPath: last))
            }
            return .ok()
        }
        let song = dir.appendingPathComponent("01 - A - B.mp3")
        try Data([0]).write(to: song)
        let splitter = StemSplitter(runner: runner, locator: try TestTools.locator(), modelDirectory: dir)
        let progress = LineCollector()
        let made = try await splitter.split(file: song, stems: [.vocals, .drums], quality: .best, threads: 4,
                                            tags: ["TBPM": "125", "TKEY": "Am"]) { progress.append("\($0.rawValue) \($1)") }

        XCTAssertEqual(made[.vocals]?.lastPathComponent, "01 - A - B [Vocals].mp3")
        XCTAssertEqual(made[.drums]?.lastPathComponent, "01 - A - B [Drums].mp3")
        XCTAssertTrue(FileManager.default.fileExists(atPath: made[.vocals]!.path))
        // Four threads: one at 50 % is 12.5 % of the song; the next stem starts over, so one at 100 % is 25 %.
        XCTAssertEqual(progress.lines, ["vocals 0.125", "drums 0.25", "vocals 1.0", "drums 1.0"])

        let calls = runner.calls
        XCTAssertEqual(calls.map(\.executable), ["ffmpeg", "setlist-demucs", "ffmpeg", "ffmpeg"])
        XCTAssertEqual(Array(calls[0].arguments.suffix(7).prefix(6)), ["-ac", "2", "-ar", "44100", "-f", "f32le"])
        XCTAssertEqual(calls[1].arguments[0], dir.path)
        XCTAssertEqual(Array(calls[1].arguments[3...]), ["4", "ft", "vocals,drums"])
        XCTAssertTrue(calls[2].arguments.contains("TIT2=A - B [Vocals]") || calls[2].arguments.contains("title=A - B [Vocals]"), "\(calls[2].arguments)")
        XCTAssertTrue(calls[2].arguments.contains("TBPM=125"))
        // Nothing temporary is left in the song's folder.
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(left, [])
    }

    func testBestStemsTogetherRunOneSplitterEachAndShareTheThreads() async throws {
        let runner = FakeRunner()
        runner.fallback = { call in
            if call.executable == "setlist-demucs" {
                let out = URL(fileURLWithPath: call.arguments[2])
                let stem = call.arguments[5]
                try? Data([1, 2]).write(to: out.appendingPathComponent("\(stem).f32"))
                // Each splitter counts its own threads: one of four at 100 % is a quarter of its stem.
                return .ok("PROGRESS \(stem) [THREAD 0] (100.000%) x\nDONE \(stem) \(out.path)/\(stem).f32\n")
            }
            if call.executable == "ffmpeg", let last = call.arguments.last, last.hasSuffix(".mp3") {
                try? Data([3]).write(to: URL(fileURLWithPath: last))
            }
            return .ok()
        }
        let song = dir.appendingPathComponent("01 - A - B.mp3")
        try Data([0]).write(to: song)
        let splitter = StemSplitter(runner: runner, locator: try TestTools.locator(), modelDirectory: dir)
        let progress = LineCollector()
        let made = try await splitter.split(file: song, stems: [.vocals, .drums, .bass], quality: .best, threads: 10,
                                            together: true, tags: [:]) { progress.append("\($0.rawValue) \($1)") }

        XCTAssertEqual(Set(made.keys), [.vocals, .drums, .bass])
        let splits = runner.calls.filter { $0.executable == "setlist-demucs" }
        // One splitter per stem, all at once, ten threads shared out (rounded up): four each.
        XCTAssertEqual(Set(splits.map { $0.arguments[5] }), ["vocals", "drums", "bass"])
        XCTAssertEqual(Set(splits.map { Array($0.arguments[3...4]) }), [["4", "ft"]])
        XCTAssertTrue(progress.lines.contains("vocals 0.25"), "\(progress.lines)")
        XCTAssertTrue(progress.lines.contains("bass 0.25"), "\(progress.lines)")
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".") }
        XCTAssertEqual(left, [])
    }

    func testStemsRunTogetherOnlyWithEnoughMemory() {
        // Four fine-tuned models at once take about 4 GB.
        XCTAssertTrue(StemSplitter.runsStemsTogether(physicalMemory: 16 << 30))
        XCTAssertTrue(StemSplitter.runsStemsTogether(physicalMemory: 32 << 30))
        XCTAssertFalse(StemSplitter.runsStemsTogether(physicalMemory: 8 << 30))
    }

    func testFastModeProgressCountsForEveryStemAndAveragesThreads() async throws {
        let runner = FakeRunner()
        runner.fallback = { call in
            if call.executable == "setlist-demucs" {
                let out = URL(fileURLWithPath: call.arguments[2])
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                for stem in call.arguments[5].split(separator: ",") { try? Data([1]).write(to: out.appendingPathComponent("\(stem).f32")) }
                return .ok("PROGRESS all [THREAD 0] ( 50.000%) x\nPROGRESS all [THREAD 1] ( 10.000%) x\nDONE vocals a\nDONE bass b\n")
            }
            if call.executable == "ffmpeg", let last = call.arguments.last, last.hasSuffix(".mp3") { try? Data([3]).write(to: URL(fileURLWithPath: last)) }
            return .ok()
        }
        let song = dir.appendingPathComponent("01 - A - B.mp3")
        try Data([0]).write(to: song)
        let splitter = StemSplitter(runner: runner, locator: try TestTools.locator(), modelDirectory: dir)
        let progress = LineCollector()
        _ = try await splitter.split(file: song, stems: [.vocals, .bass], quality: .fast, threads: 2, tags: [:]) { progress.append("\($0.rawValue) \($1)") }
        // One thread at 50 %: the song is 25 % done; then 50 and 10 average to 30 %. Reported for both stems.
        XCTAssertEqual(Array(progress.lines.prefix(4)), ["vocals 0.25", "bass 0.25", "vocals 0.3", "bass 0.3"])
    }

    func testFailureLeavesExistingStemsUntouched() async throws {
        let runner = FakeRunner()
        runner.fallback = { call in
            if call.executable == "setlist-demucs" {
                let out = URL(fileURLWithPath: call.arguments[2])
                try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                try? Data([1]).write(to: out.appendingPathComponent("vocals.f32"))
                return .ok("DONE vocals x\n")   // drums never arrives
            }
            if call.executable == "ffmpeg", let last = call.arguments.last, last.hasSuffix(".mp3") { try? Data([3]).write(to: URL(fileURLWithPath: last)) }
            return .ok()
        }
        let song = dir.appendingPathComponent("01 - A - B.mp3")
        try Data([0]).write(to: song)
        let oldVocals = dir.appendingPathComponent("01 - A - B [Vocals].mp3")
        try Data([9, 9, 9]).write(to: oldVocals)
        let splitter = StemSplitter(runner: runner, locator: try TestTools.locator(), modelDirectory: dir)
        do {
            _ = try await splitter.split(file: song, stems: [.vocals, .drums], quality: .fast, threads: 2, tags: [:]) { _, _ in }
            XCTFail("must throw: no drums")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: oldVocals), Data([9, 9, 9]), "the stem from before is still there")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: dir.path)), ["01 - A - B.mp3", "01 - A - B [Vocals].mp3"])
    }

    func testFastQualityPassesFastAndFailureLeavesNoStems() async throws {
        let runner = FakeRunner()
        runner.fallback = { call in call.executable == "setlist-demucs" ? .fail("no model") : .ok() }
        let song = dir.appendingPathComponent("01 - A - B.mp3")
        try Data([0]).write(to: song)
        let splitter = StemSplitter(runner: runner, locator: try TestTools.locator(), modelDirectory: dir)
        do {
            _ = try await splitter.split(file: song, stems: [.bass], quality: .fast, threads: 2, tags: [:]) { _, _ in }
            XCTFail("must throw")
        } catch {}
        XCTAssertEqual(runner.calls[1].arguments[4], "fast")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["01 - A - B.mp3"])
    }
}

final class FFmpegEncodeTests: XCTestCase {
    func testEncodeMP3PassesTagsAndQuality() async throws {
        let runner = FakeRunner()
        runner.fallback = { call in
            if let last = call.arguments.last, last.hasSuffix(".mp3") { try? Data([1]).write(to: URL(fileURLWithPath: last)) }
            return .ok()
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("FFmpegEncode-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ffmpeg = FFmpeg(runner: runner, locator: try TestTools.locator())
        let out = dir.appendingPathComponent("x (9A).mp3")
        try await ffmpeg.encodeMP3(input: dir.appendingPathComponent("x.wav"), output: out, tags: ["title": "x (9A)", "TKEY": "Em", "TBPM": "125"])
        let args = runner.calls[0].arguments
        XCTAssertEqual(args.last, out.path)
        XCTAssertTrue(args.contains("libmp3lame") && args.contains("-q:a"))
        XCTAssertTrue(args.contains("title=x (9A)") && args.contains("TKEY=Em") && args.contains("TBPM=125"))
    }

    func testEncodeMP3Failure() async throws {
        let runner = FakeRunner(results: [.fail("bad input")])
        let ffmpeg = FFmpeg(runner: runner, locator: try TestTools.locator())
        do {
            try await ffmpeg.encodeMP3(input: URL(fileURLWithPath: "/tmp/in.wav"), output: URL(fileURLWithPath: "/tmp/out.mp3"), tags: [:])
            XCTFail("must throw")
        } catch let ToolError.failed(tool, _, stderr) {
            XCTAssertEqual(tool, .ffmpeg)
            XCTAssertEqual(stderr, "bad input")
        }
    }
}

/// Runs the real splitter on a real song: `SETLIST_STEMS_LIVE=<song.mp3>` with `SETLIST_MODELS_DIR` set.
final class StemSplitterLiveTests: XCTestCase {
    func testSplitsOneStemWithTheRealTools() async throws {
        guard let song = ProcessInfo.processInfo.environment["SETLIST_STEMS_LIVE"],
              let models = ProcessInfo.processInfo.environment["SETLIST_MODELS_DIR"] else {
            throw XCTSkip("Set SETLIST_STEMS_LIVE=<song.mp3> and SETLIST_MODELS_DIR to run.")
        }
        let repoBin = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("bin")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("StemLive-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("01 - Test - Song.mp3")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: song), to: copy)
        let splitter = StemSplitter(runner: ProcessRunner(), locator: ToolLocator(overrideDir: nil, bundleBinDir: repoBin, searchPaths: []),
                                    modelDirectory: URL(fileURLWithPath: models))
        let seen = LineCollector()
        let made = try await splitter.split(file: copy, stems: [.bass], quality: .fast, threads: 6, tags: ["TBPM": "125"]) { kind, f in
            seen.append("\(kind.rawValue) \(Int(f * 100))")
        }
        let out = try XCTUnwrap(made[.bass])
        XCTAssertEqual(out.lastPathComponent, "01 - Test - Song [Bass].mp3")
        let size = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int)
        XCTAssertGreaterThan(size, 1_000_000, "a real MP3 came out")
        XCTAssertTrue(seen.lines.count > 3, "progress arrived: \(seen.lines.prefix(5))")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".") }, [], "no temp files left")
        print("LIVE STEM:", out.path, size, "bytes; progress lines:", seen.lines.count)
    }
}
