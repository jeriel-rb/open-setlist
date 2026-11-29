import Foundation

/// Points rekordbox's "Imported Library" at Setlist's XML by changing two values in its settings file,
/// leaving every other line byte for byte. Only to be used while rekordbox is not running: rekordbox
/// rewrites this file itself while it runs and when it quits.
public enum RekordboxSettings {
    public static let bundleIdentifier = "com.pioneerdj.rekordboxdj"

    public static var defaultFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Pioneer/rekordbox6/rekordbox3.settings")
    }

    public enum Error: Swift.Error, Equatable {
        /// rekordbox has never been opened on this Mac, or keeps its settings elsewhere.
        case missingFile
        /// The file does not look the way it did when this was written.
        case missingKey(String)
    }

    static let libraryKey = "bridgeImportedLibraryFile"
    static let showKey = "showRbXml"

    /// The path rekordbox imports from, unescaped; nil when the setting is absent.
    public static func importedLibrary(in text: String) -> String? {
        for line in text.components(separatedBy: "\n") where line.contains(#"name="\#(libraryKey)""#) {
            return value(in: line).map(unescape)
        }
        return nil
    }

    /// `text` with the imported library set to `xml` and the rekordbox xml section shown.
    public static func connecting(_ text: String, to xml: URL) throws -> String {
        var lines = text.components(separatedBy: "\n")
        try set(libraryKey, to: RekordboxXML.escape(xml.path), in: &lines)
        try set(showKey, to: "1", in: &lines)
        return lines.joined(separator: "\n")
    }

    /// Backs the settings file up next to itself (`.setlist-backup`, replacing an older one), then points it
    /// at `xml`.
    public static func connect(file: URL, to xml: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { throw Error.missingFile }
        let text = try String(contentsOf: file, encoding: .utf8)
        let connected = try connecting(text, to: xml)
        let backup = file.appendingPathExtension("setlist-backup")
        try? FileManager.default.removeItem(at: backup)
        try FileManager.default.copyItem(at: file, to: backup)
        try connected.write(to: file, atomically: true, encoding: .utf8)
    }

    /// True when the settings file imports from `xml`.
    public static func isConnected(file: URL, to xml: URL) -> Bool {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        return importedLibrary(in: text) == xml.path
    }

    // MARK: Lines

    private static func set(_ key: String, to escaped: String, in lines: inout [String]) throws {
        guard let i = lines.firstIndex(where: { $0.contains(#"name="\#(key)""#) }),
              let range = valueRange(in: lines[i]) else { throw Error.missingKey(key) }
        lines[i].replaceSubrange(range, with: escaped)
    }

    /// Where the text between `val="` and its closing quote sits in a `<VALUE …/>` line.
    private static func valueRange(in line: String) -> Range<String.Index>? {
        guard let open = line.range(of: #"val=""#),
              let close = line[open.upperBound...].firstIndex(of: "\"") else { return nil }
        return open.upperBound..<close
    }

    private static func value(in line: String) -> String? {
        valueRange(in: line).map { String(line[$0]) }
    }

    private static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
