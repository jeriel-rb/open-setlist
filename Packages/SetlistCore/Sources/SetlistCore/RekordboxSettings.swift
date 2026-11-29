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
        for line in text.components(separatedBy: "\n") {
            if let range = valueRange(of: libraryKey, in: line) { return unescape(String(line[range])) }
        }
        return nil
    }

    /// `text` with the imported library set to `xml` and the rekordbox xml section shown.
    public static func connecting(_ text: String, to xml: URL) throws -> String {
        var lines = text.components(separatedBy: "\n")
        try set(libraryKey, to: escape(xml.path), in: &lines)
        try set(showKey, to: "1", in: &lines)
        let connected = lines.joined(separator: "\n")
        // Never hand back a file that would not read as connected: that means it was not understood.
        guard same(importedLibrary(in: connected), xml.path) else { throw Error.missingKey(libraryKey) }
        return connected
    }

    /// Backs the settings file up next to itself (`.setlist-backup`, only the first time), then points it
    /// at `xml`.
    public static func connect(file: URL, to xml: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { throw Error.missingFile }
        let text = try String(contentsOf: file, encoding: .utf8)
        let connected = try connecting(text, to: xml)
        // The first backup is the one from before Setlist ever changed anything; later connects keep it.
        let backup = file.appendingPathExtension("setlist-backup")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.copyItem(at: file, to: backup)
        }
        try connected.write(to: file, atomically: true, encoding: .utf8)
    }

    /// True when the settings file imports from `xml`.
    public static func isConnected(file: URL, to xml: URL) -> Bool {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        return same(importedLibrary(in: text), xml.path)
    }

    /// Paths compared the way the file system does: accents composed or not are the same path.
    private static func same(_ a: String?, _ b: String) -> Bool {
        a?.precomposedStringWithCanonicalMapping == b.precomposedStringWithCanonicalMapping
    }

    // MARK: Lines

    private static func set(_ key: String, to escaped: String, in lines: inout [String]) throws {
        for i in lines.indices {
            if let range = valueRange(of: key, in: lines[i]) {
                lines[i].replaceSubrange(range, with: escaped)
                return
            }
        }
        throw Error.missingKey(key)
    }

    /// Where the text between `val="` and its closing quote sits in the `<VALUE name="key" …/>` element
    /// of `line`, which may hold other elements too.
    private static func valueRange(of key: String, in line: String) -> Range<String.Index>? {
        guard let name = line.range(of: #"name="\#(key)""#) else { return nil }
        let elementEnd = line[name.upperBound...].range(of: "/>")?.lowerBound ?? line.endIndex
        guard let open = line.range(of: #"val=""#, range: name.upperBound..<elementEnd),
              let close = line[open.upperBound..<elementEnd].firstIndex(of: "\"") else { return nil }
        return open.upperBound..<close
    }

    /// Escapes a value the way rekordbox writes its own: the XML specials by name, everything outside
    /// ASCII as a decimal character reference (`é` → `&#233;`).
    static func escape(_ text: String) -> String {
        var out = ""
        for scalar in text.precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out += scalar.isASCII ? String(scalar) : "&#\(scalar.value);"
            }
        }
        return out
    }

    static func unescape(_ text: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let amp = rest.firstIndex(of: "&") {
            out += rest[..<amp]
            guard let semi = rest[amp...].firstIndex(of: ";") else { break }
            let entity = rest[rest.index(after: amp)..<semi]
            switch entity {
            case "quot": out += "\""
            case "apos": out += "'"
            case "lt": out += "<"
            case "gt": out += ">"
            case "amp": out += "&"
            default:
                let hex = entity.hasPrefix("#x") || entity.hasPrefix("#X")
                let digits = entity.dropFirst(hex ? 2 : 1)
                if entity.hasPrefix("#"), let value = UInt32(digits, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(value) {
                    out.unicodeScalars.append(scalar)
                } else {
                    out += rest[amp...semi]
                }
            }
            rest = rest[rest.index(after: semi)...]
        }
        return out + rest
    }
}
