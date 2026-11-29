import XCTest
@testable import SetlistCore

final class DerivedFileTests: XCTestCase {
    func testStemKindsNamesAndSuffixes() {
        XCTAssertEqual(StemKind.allCases.map(\.rawValue), ["vocals", "drums", "bass", "other"])
        XCTAssertEqual(StemKind.vocals.displayName, "Vocals")
        XCTAssertEqual(StemKind.other.displayName, "Other")
        XCTAssertEqual(DerivedKind.stem(.drums).suffix, " [Drums]")
        XCTAssertEqual(DerivedKind.key(camelot: "9A").suffix, " (9A)")
        XCTAssertEqual(DerivedKind.key(camelot: "9A").displayName, "Key 9A")
    }

    func testDerivedFileNameFollowsTheSongFile() {
        var track = Track(index: 1, query: "FISHER - Losing It")
        track.outputPath = "/x/01 - FISHER - Losing It.mp3"
        XCTAssertEqual(track.derivedFileName(for: .stem(.vocals)), "01 - FISHER - Losing It [Vocals].mp3")
        XCTAssertEqual(track.derivedFileName(for: .key(camelot: "9A")), "01 - FISHER - Losing It (9A).mp3")
    }

    func testDerivedFilesRoundTripAndOldTracksHaveNone() throws {
        var track = Track(index: 1, query: "A - B")
        track.derived = [DerivedFile(kind: .stem(.bass), fileName: "x [Bass].mp3", status: .done)]
        let data = try JSONEncoder().encode(track)
        let back = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(back, track)
        XCTAssertEqual(back.derived?.first?.kind, .stem(.bass))
        let old = try JSONDecoder().decode(Track.self, from: Data(#"{"id":"6C1A2B3C-0000-4000-8000-000000000002","index":1,"query":"A","confidence":"high","status":"done"}"#.utf8))
        XCTAssertNil(old.derived)
    }

    func testUnfinishedWorkIncludesDerivedFiles() {
        var job = Job(name: "x", kind: .link, tracks: [Track(index: 1, query: "A")])
        job.tracks[0].status = .done
        XCTAssertFalse(job.hasUnfinishedWork)
        job.tracks[0].derived = [DerivedFile(kind: .stem(.vocals), fileName: "a.mp3", status: .working)]
        XCTAssertTrue(job.hasUnfinishedWork)
        job.tracks[0].derived = []
        job.tracks[0].status = .downloading
        XCTAssertTrue(job.hasUnfinishedWork)
    }

    func testInterruptedDerivedWorkIsMarkedFailedOnLoad() {
        var job = Job(name: "x", kind: .link, tracks: [Track(index: 1, query: "A")])
        job.tracks[0].status = .done
        job.tracks[0].derived = [DerivedFile(kind: .stem(.vocals), fileName: "a.mp3", status: .working),
                                 DerivedFile(kind: .stem(.drums), fileName: "b.mp3", status: .done)]
        let marked = job.markingInterrupted()
        XCTAssertEqual(marked.tracks[0].derived?.map(\.status), [.failed, .done])
        XCTAssertEqual(marked.tracks[0].derived?[0].note, Job.interruptedNote)
    }
}

final class CamelotKeyTests: XCTestCase {
    func testWheelHasTwentyFourKeys() {
        XCTAssertEqual(CamelotKey.all.count, 24)
        XCTAssertEqual(CamelotKey.all.prefix(3), ["1A", "1B", "2A"])
        XCTAssertEqual(CamelotKey.semitones(from: "8A", to: "8A"), 0)
    }

    func testSemitonesBetweenNamedKeys() {
        // 8A = A minor, 9A = E minor (−5 is shorter than +7), 7A = D minor (+5), 3A = B♭ minor (+1),
        // 2A = E♭ minor (a tritone: +6 by convention), 6A = G minor → 6B = B♭ major (+3).
        XCTAssertEqual(CamelotKey.semitones(from: "8A", to: "9A"), -5)
        XCTAssertEqual(CamelotKey.semitones(from: "8A", to: "7A"), 5)
        XCTAssertEqual(CamelotKey.semitones(from: "8A", to: "3A"), 1)
        XCTAssertEqual(CamelotKey.semitones(from: "8A", to: "2A"), 6)
        XCTAssertEqual(CamelotKey.semitones(from: "6A", to: "6B"), 3)
        XCTAssertNil(CamelotKey.semitones(from: "8A", to: "13A"))
    }

    func testShiftingAKeyBySemitones() {
        XCTAssertEqual(CamelotKey.shifted("8A", by: -5), "9A")
        XCTAssertEqual(CamelotKey.shifted("8A", by: 12), "8A")
        XCTAssertEqual(CamelotKey.shifted("12B", by: 1), "7B")
    }

    func testCompatibleKeys() {
        XCTAssertEqual(CamelotKey.compatible(with: "8A"), ["8A", "7A", "9A", "8B"])
    }
}

final class DerivedFilesInStoreTests: XCTestCase {
    private var root: URL!
    private var store: JobStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DerivedStore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = JobStore(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    /// A job with one downloaded song and a vocals stem next to it.
    private func makeJob() throws -> (Job, URL) {
        var job = Job(name: "set", kind: .pasteList, tracks: [Track(index: 1, query: "A - B")])
        let dir = try store.directory(for: &job)
        let song = dir.appendingPathComponent("01 - A - B.mp3")
        try Data([0]).write(to: song)
        try Data([1]).write(to: dir.appendingPathComponent("01 - A - B [Vocals].mp3"))
        job.tracks[0].status = .done
        job.tracks[0].outputPath = song.path
        job.tracks[0].derived = [DerivedFile(kind: .stem(.vocals), fileName: "01 - A - B [Vocals].mp3", status: .done)]
        try store.save(job)
        return (job, dir)
    }

    func testDerivedFileURL() throws {
        var (job, dir) = try makeJob()
        XCTAssertEqual(store.file(of: job.tracks[0].derived![0], in: &job)?.path, dir.appendingPathComponent("01 - A - B [Vocals].mp3").path)
        job.tracks[0].derived![0].fileName = "gone.mp3"
        XCTAssertNil(store.file(of: job.tracks[0].derived![0], in: &job))
    }

    func testDeletingASongDiscardsItsDerivedFilesToo() throws {
        var (job, dir) = try makeJob()
        let discarded = LineCollector()
        try store.deleteTrack(job.tracks[0].id, from: &job) { discarded.append($0.lastPathComponent); try FileManager.default.removeItem(at: $0) }
        XCTAssertEqual(Set(discarded.lines), ["01 - A - B.mp3", "01 - A - B [Vocals].mp3"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".mp3") }, [])
    }

    func testDeletingOneDerivedFile() throws {
        var (job, dir) = try makeJob()
        let id = job.tracks[0].derived![0].id
        try store.deleteDerived(id, from: &job) { try FileManager.default.removeItem(at: $0) }
        XCTAssertEqual(job.tracks[0].derived, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("01 - A - B.mp3").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("01 - A - B [Vocals].mp3").path))
        XCTAssertEqual(try store.loadAll().first?.tracks[0].derived, [])
    }

    func testRenamingASongRenamesItsDerivedFiles() throws {
        var (job, dir) = try makeJob()
        try store.renameTrack(job.tracks[0].id, in: &job, to: "C - D")
        XCTAssertEqual(job.tracks[0].derived?[0].fileName, "01 - C - D [Vocals].mp3")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("01 - C - D [Vocals].mp3").path))
    }
}
