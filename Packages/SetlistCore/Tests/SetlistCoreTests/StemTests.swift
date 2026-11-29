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
                return .ok("PROGRESS vocals 50\nDONE vocals \(out.path)/vocals.f32\nPROGRESS drums 100\nDONE drums \(out.path)/drums.f32\n")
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
        XCTAssertEqual(progress.lines, ["vocals 0.5", "drums 1.0", "vocals 1.0", "drums 1.0"])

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
