import XCTest
@testable import SetlistCore

final class RekordboxXMLTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("RekordboxXMLTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func entry(_ query: String, path: String, cues: [HotCue]? = nil, seconds: Int? = 248) -> RekordboxEntry {
        var track = Track(index: 1, query: query)
        track.status = .done
        track.cues = cues
        return RekordboxEntry(track: track, file: URL(fileURLWithPath: path), seconds: seconds)
    }

    private func assertParses(_ document: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNoThrow(try XMLDocument(xmlString: document), file: file, line: line)
    }

    func testDocumentMatchesSpikeShape() {
        let cues = [HotCue(slot: 0, name: "Start", seconds: 0.174, color: .green, mark: .start),
                    HotCue(slot: 3, name: "Drop", seconds: 76.974, color: .red, mark: .drop(1))]
        let doc = RekordboxXML.document([RekordboxPlaylist(name: "Setlist test", entries: [
            entry("FISHER - Losing It", path: "/Users/x/Desktop/Setlist rekordbox test/FISHER - Losing It (Setlist test).mp3", cues: cues),
        ])])
        XCTAssertTrue(doc.contains(#"Location="file://localhost/Users/x/Desktop/Setlist%20rekordbox%20test/FISHER%20-%20Losing%20It%20%28Setlist%20test%29.mp3""#), doc)
        XCTAssertTrue(doc.contains(#"<POSITION_MARK Name="Start" Type="0" Start="0.174" Num="0" Red="40" Green="226" Blue="20"/>"#), doc)
        XCTAssertTrue(doc.contains(#"<POSITION_MARK Name="Drop" Type="0" Start="76.974" Num="3" Red="230" Green="40" Blue="40"/>"#), doc)
        XCTAssertTrue(doc.contains(#"<NODE Name="Setlist test" Type="1" KeyType="0" Entries="1">"#), doc)
        XCTAssertTrue(doc.contains(#"<PRODUCT Name="Setlist""#), doc)
        XCTAssertTrue(doc.contains(#"Name="Losing It" Artist="FISHER""#), doc)
        XCTAssertTrue(doc.contains(#"TotalTime="248""#), doc)
        assertParses(doc)
    }

    func testEscapesNamesAndEncodesUnicodePaths() {
        let doc = RekordboxXML.document([RekordboxPlaylist(name: "R&B <mix>", entries: [
            entry(#"Tiësto & "Friends" - <Lethal>"#, path: "/tmp/A$AP #1 100%/Tiësto.mp3"),
        ])])
        XCTAssertTrue(doc.contains("Ti%C3%ABsto.mp3"), doc)
        XCTAssertTrue(doc.contains("A%24AP%20%231%20100%25"), doc)
        XCTAssertTrue(doc.contains(#"Name="&lt;Lethal&gt;" Artist="Tiësto &amp; &quot;Friends&quot;""#), doc)
        XCTAssertTrue(doc.contains(#"<NODE Name="R&amp;B &lt;mix&gt;""#), doc)
        assertParses(doc)
    }

    func testTrackWithoutCuesHasNoMarksAndUnknownLengthIsLeftOut() {
        let doc = RekordboxXML.document([RekordboxPlaylist(name: "p", entries: [entry("A - B", path: "/tmp/a.mp3", seconds: nil)])])
        XCTAssertFalse(doc.contains("POSITION_MARK"))
        XCTAssertFalse(doc.contains("TotalTime"))
        assertParses(doc)
    }

    func testTrackIDsRunAcrossPlaylists() {
        let doc = RekordboxXML.document([
            RekordboxPlaylist(name: "one", entries: [entry("A - B", path: "/tmp/1.mp3"), entry("C - D", path: "/tmp/2.mp3")]),
            RekordboxPlaylist(name: "two", entries: [entry("E - F", path: "/tmp/3.mp3")]),
        ])
        XCTAssertTrue(doc.contains(#"<COLLECTION Entries="3">"#), doc)
        XCTAssertTrue(doc.contains(#"<TRACK TrackID="3""#), doc)
        XCTAssertTrue(doc.contains(#"<NODE Type="0" Name="ROOT" Count="2">"#), doc)
        XCTAssertTrue(doc.contains(#"<TRACK Key="3"/>"#), doc)
        assertParses(doc)
    }

    func testRefusesForeignFile() throws {
        let url = dir.appendingPathComponent("rekordbox.xml")
        let foreign = #"<?xml version="1.0" encoding="UTF-8"?><DJ_PLAYLISTS Version="1.0.0"><PRODUCT Name="rekordbox" Version="7.2.20" Company="AlphaTheta"/></DJ_PLAYLISTS>"#
        try foreign.write(to: url, atomically: true, encoding: .utf8)
        let ours = RekordboxXML.document([])
        XCTAssertThrowsError(try RekordboxXML.write(ours, to: url)) { XCTAssertEqual($0 as? RekordboxXML.Error, .foreignFile) }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), foreign)

        let fresh = dir.appendingPathComponent("new.xml")
        XCTAssertNoThrow(try RekordboxXML.write(ours, to: fresh))
        XCTAssertNoThrow(try RekordboxXML.write(ours, to: fresh))
        XCTAssertTrue(RekordboxXML.isSetlistFile(try String(contentsOf: fresh, encoding: .utf8)))
    }

    func testControlCharactersAreLeftOut() {
        let doc = RekordboxXML.document([RekordboxPlaylist(name: "set\u{0B}list", entries: [entry("A\u{01} - B\u{1F}", path: "/tmp/a.mp3")])])
        XCTAssertFalse(doc.unicodeScalars.contains { $0.value < 0x20 && $0 != "\n" && $0 != "\t" && $0 != "\r" })
        XCTAssertTrue(doc.contains(#"<NODE Name="setlist""#), doc)
        assertParses(doc)
    }
}
