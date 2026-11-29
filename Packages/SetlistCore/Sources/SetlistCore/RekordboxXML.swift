import Foundation

/// One downloaded song in the rekordbox file.
public struct RekordboxEntry: Sendable {
    public let track: Track
    public let file: URL
    /// The song's length in whole seconds, when known.
    public let seconds: Int?

    public init(track: Track, file: URL, seconds: Int?) {
        self.track = track
        self.file = file
        self.seconds = seconds
    }
}

/// One Setlist folder as a rekordbox playlist.
public struct RekordboxPlaylist: Sendable {
    public let name: String
    public let entries: [RekordboxEntry]

    public init(name: String, entries: [RekordboxEntry]) {
        self.name = name
        self.entries = entries
    }
}

/// The rekordbox "Imported Library" XML that shows Setlist's folders, with their hot cues, in rekordbox's
/// rekordbox xml section. The shape is the one proven to import on rekordbox 7.2.
public enum RekordboxXML {
    public enum Error: Swift.Error, Equatable {
        /// The file at the destination was written by something else, so it is left alone.
        case foreignFile
    }

    static let productLine = #"<PRODUCT Name="Setlist" Version="1" Company="open-setlist"/>"#

    public static func document(_ playlists: [RekordboxPlaylist]) -> String {
        var collection: [String] = []
        var nodes: [String] = []
        var nextID = 1
        for playlist in playlists {
            var keys: [String] = []
            for entry in playlist.entries {
                collection.append(trackElement(entry, id: nextID))
                keys.append(#"        <TRACK Key="\#(nextID)"/>"#)
                nextID += 1
            }
            nodes.append(#"      <NODE Name="\#(escape(playlist.name))" Type="1" KeyType="0" Entries="\#(keys.count)">"#
                         + (keys.isEmpty ? "" : "\n" + keys.joined(separator: "\n")) + "\n      </NODE>")
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <DJ_PLAYLISTS Version="1.0.0">
          \(productLine)
          <COLLECTION Entries="\(nextID - 1)">
        \(collection.joined(separator: "\n"))
          </COLLECTION>
          <PLAYLISTS>
            <NODE Type="0" Name="ROOT" Count="\(playlists.count)">
        \(nodes.joined(separator: "\n"))
            </NODE>
          </PLAYLISTS>
        </DJ_PLAYLISTS>

        """
    }

    public static func isSetlistFile(_ text: String) -> Bool {
        text.contains(#"<PRODUCT Name="Setlist""#)
    }

    /// Writes `document` to `url`, replacing an earlier Setlist file but never another app's.
    public static func write(_ document: String, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            guard isSetlistFile(existing) else { throw Error.foreignFile }
        }
        try document.write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: Pieces

    private static func trackElement(_ entry: RekordboxEntry, id: Int) -> String {
        let (artist, title) = FileNameFormat.split(entry.track.songName ?? entry.track.displayName)
        var attributes = #"TrackID="\#(id)" Name="\#(escape(title))" Artist="\#(escape(artist ?? ""))" Kind="MP3 File""#
        if let seconds = entry.seconds { attributes += #" TotalTime="\#(seconds)""# }
        attributes += #" Location="\#(escape(location(of: entry.file)))""#
        let marks = (entry.track.cues ?? []).sorted { $0.slot < $1.slot }.map { cue in
            #"      <POSITION_MARK Name="\#(escape(cue.name))" Type="0" Start="\#(String(format: "%.3f", cue.seconds))" Num="\#(cue.slot)" Red="\#(cue.color.red)" Green="\#(cue.color.green)" Blue="\#(cue.color.blue)"/>"#
        }
        guard !marks.isEmpty else { return "    <TRACK \(attributes)/>" }
        return "    <TRACK \(attributes)>\n" + marks.joined(separator: "\n") + "\n    </TRACK>"
    }

    /// `file://localhost` plus the path with everything but unreserved ASCII percent-encoded, as rekordbox
    /// writes it. (`CharacterSet.alphanumerics` would let non-ASCII letters through unencoded.) Accented
    /// letters are written composed ("ë" as one character): `URL.path` may hand them back decomposed, and
    /// the file system finds the file either way, but the file must read the same every time it is written.
    static func location(of file: URL) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/")
        let path = file.path.precomposedStringWithCanonicalMapping
        return "file://localhost" + (path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path)
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for character in text {
            switch character {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            // Control characters are not allowed in XML; one in a song name would make rekordbox reject
            // the whole file.
            case _ where character.unicodeScalars.allSatisfy({ $0.value < 0x20 }): continue
            default: out.append(character)
            }
        }
        return out
    }
}
