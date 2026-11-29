import XCTest
@testable import SetlistCore

final class RekordboxSettingsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("RekordboxSettingsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func fixtureText() throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "rekordbox3", withExtension: "settings", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    private let xml = URL(fileURLWithPath: "/Users/x/Documents/Setlist/rekordbox.xml")

    func testConnectingChangesOnlyTwoValues() throws {
        let before = try fixtureText()
        let after = try RekordboxSettings.connecting(before, to: xml)
        let a = before.components(separatedBy: "\n"), b = after.components(separatedBy: "\n")
        XCTAssertEqual(a.count, b.count)
        XCTAssertEqual(before.hasSuffix("\n"), after.hasSuffix("\n"))
        for (old, new) in zip(a, b) where !old.contains(#"name="bridgeImportedLibraryFile""#) && !old.contains(#"name="showRbXml""#) {
            XCTAssertEqual(old, new)
        }
        XCTAssertTrue(after.contains(#"  <VALUE name="bridgeImportedLibraryFile" val="/Users/x/Documents/Setlist/rekordbox.xml"/>"#), after)
        XCTAssertTrue(after.contains(#"  <VALUE name="showRbXml" val="1"/>"#), after)
        XCTAssertEqual(RekordboxSettings.importedLibrary(in: after), xml.path)
    }

    func testEscapesPathInValue() throws {
        let odd = URL(fileURLWithPath: #"/Users/x/R&B "mix"/Setlist/rekordbox.xml"#)
        let after = try RekordboxSettings.connecting(try fixtureText(), to: odd)
        XCTAssertTrue(after.contains(#"val="/Users/x/R&amp;B &quot;mix&quot;/Setlist/rekordbox.xml""#), after)
        XCTAssertEqual(RekordboxSettings.importedLibrary(in: after), odd.path)
    }

    func testMissingKeyThrows() throws {
        let text = try fixtureText().components(separatedBy: "\n").filter { !$0.contains(#"name="showRbXml""#) }.joined(separator: "\n")
        XCTAssertThrowsError(try RekordboxSettings.connecting(text, to: xml)) {
            XCTAssertEqual($0 as? RekordboxSettings.Error, .missingKey("showRbXml"))
        }
    }

    func testMissingFileThrows() {
        XCTAssertThrowsError(try RekordboxSettings.connect(file: dir.appendingPathComponent("nope.settings"), to: xml)) {
            XCTAssertEqual($0 as? RekordboxSettings.Error, .missingFile)
        }
    }

    func testConnectWritesBackupAndIsConnected() throws {
        let file = dir.appendingPathComponent("rekordbox3.settings")
        let original = try fixtureText()
        try original.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(RekordboxSettings.isConnected(file: file, to: xml))
        try RekordboxSettings.connect(file: file, to: xml)
        let backup = dir.appendingPathComponent("rekordbox3.settings.setlist-backup")
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), original)
        XCTAssertTrue(RekordboxSettings.isConnected(file: file, to: xml))
        XCTAssertFalse(RekordboxSettings.isConnected(file: file, to: URL(fileURLWithPath: "/elsewhere/rekordbox.xml")))
    }

    func testDefaultFileIsRekordboxSettings() {
        XCTAssertTrue(RekordboxSettings.defaultFile.path.hasSuffix("Library/Application Support/Pioneer/rekordbox6/rekordbox3.settings"))
    }

    // Review fixes

    func testSeveralValuesOnOneLineOnlyChangeTheNamedOnes() throws {
        let text = #"<PROPERTIES><VALUE name="a" val="keep"/><VALUE name="bridgeImportedLibraryFile" val="/old.xml"/><VALUE name="showRbXml" val="0"/></PROPERTIES>"#
        let after = try RekordboxSettings.connecting(text, to: xml)
        XCTAssertTrue(after.contains(#"<VALUE name="a" val="keep"/>"#), after)
        XCTAssertTrue(after.contains(#"<VALUE name="showRbXml" val="1"/>"#), after)
        XCTAssertEqual(RekordboxSettings.importedLibrary(in: after), xml.path)
    }

    func testFirstBackupIsKept() throws {
        let file = dir.appendingPathComponent("rekordbox3.settings")
        let original = try fixtureText()
        try original.write(to: file, atomically: true, encoding: .utf8)
        try RekordboxSettings.connect(file: file, to: xml)
        try RekordboxSettings.connect(file: file, to: URL(fileURLWithPath: "/Volumes/DJ/Setlist/rekordbox.xml"))
        let backup = dir.appendingPathComponent("rekordbox3.settings.setlist-backup")
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), original)
    }

    func testNumericCharacterReferencesAndAccentsCompareEqual() throws {
        let accented = URL(fileURLWithPath: "/Users/José/Música/Setlist/rekordbox.xml")
        // rekordbox (JUCE) writes non-ASCII as decimal character references, e.g. &#8217;.
        let written = try RekordboxSettings.connecting(try fixtureText(), to: accented)
        XCTAssertTrue(written.contains("Jos&#233;"), written)
        let rewritten = written.replacingOccurrences(of: "&#233;", with: "&#xE9;")
        XCTAssertEqual(RekordboxSettings.importedLibrary(in: rewritten)?.precomposedStringWithCanonicalMapping,
                       accented.path.precomposedStringWithCanonicalMapping)
        let file = dir.appendingPathComponent("rekordbox3.settings")
        try rewritten.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertTrue(RekordboxSettings.isConnected(file: file, to: URL(fileURLWithPath: "/Users/Jose\u{301}/Mu\u{301}sica/Setlist/rekordbox.xml")))
    }
}
