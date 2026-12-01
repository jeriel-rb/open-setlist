import XCTest
@testable import SetlistCore

/// Undo after deleting songs or their stems: the entries come back where they were.
final class RestoreDeletedTests: XCTestCase {
    func testDeletedSongsAndCopiesComeBackWhereTheyWere() {
        var a = Track(index: 1, query: "A - 1")
        let b = Track(index: 2, query: "B - 2")
        var c = Track(index: 3, query: "C - 3")
        let v = DerivedFile(kind: .stem(.vocals), fileName: "a v.mp3", status: .done)
        let d = DerivedFile(kind: .stem(.drums), fileName: "a d.mp3", status: .done)
        a.derived = [v, d]
        c.derived = []
        let before = Job(name: "x", kind: .link, tracks: [a, b, c])

        var after = before
        after.tracks.remove(at: 1)                 // B deleted
        after.tracks[0].derived = [d]              // A's vocals deleted
        // Meanwhile something else changed: C got a BPM. That stays.
        after.tracks[1].bpm = 128

        let restored = after.restoring(tracks: [b.id], derived: [v.id], from: before)
        XCTAssertEqual(restored.tracks.map(\.query), ["A - 1", "B - 2", "C - 3"])
        XCTAssertEqual(restored.tracks[0].derived?.map(\.id), [v.id, d.id])
        XCTAssertEqual(restored.tracks[2].bpm, 128)
        // Restoring twice adds nothing twice.
        XCTAssertEqual(restored.restoring(tracks: [b.id], derived: [v.id], from: before), restored)
    }

    func testACopyWhoseSongIsGoneComesBackWithTheSong() {
        var a = Track(index: 1, query: "A - 1")
        let v = DerivedFile(kind: .stem(.vocals), fileName: "a v.mp3", status: .done)
        a.derived = [v]
        let before = Job(name: "x", kind: .link, tracks: [a])
        var after = before
        after.tracks = []
        let restored = after.restoring(tracks: [a.id], derived: [v.id], from: before)
        XCTAssertEqual(restored.tracks.count, 1)
        XCTAssertEqual(restored.tracks[0].derived?.map(\.id), [v.id])
    }
}
