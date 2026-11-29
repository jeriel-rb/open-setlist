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
