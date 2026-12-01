import Foundation

public enum Confidence: String, Codable, Sendable {
    /// Exact match: user-typed, Shazam matched a remix title, or a fingerprint-verified candidate.
    case high
    /// Shazam returned the original while the set may use a remix we could not verify.
    case medium
    /// Nothing identified; skipped on download unless the user edits it.
    case low
    /// Parsed from the video description or a comment.
    case fromText
}

public enum TrackStatus: String, Codable, Sendable {
    case pending, searching, downloading, analyzing, done, failed, skipped, cancelled

    /// True while the track still has work ahead of it.
    public var isActive: Bool { [.pending, .searching, .downloading, .analyzing].contains(self) }
}

/// Tempo and key of a downloaded file.
public struct TrackAnalysis: Codable, Equatable, Sendable {
    public let bpm: Int
    /// Camelot wheel code, e.g. "8A" (A minor) or "8B" (C major).
    public let camelot: String
    /// Musical name, e.g. "A minor".
    public let keyName: String
    /// Hot cues found in the file; nil when they were not looked for.
    public var cues: [HotCue]? = nil
    /// Length of the file in seconds.
    public var duration: Double? = nil

    public init(bpm: Int, camelot: String, keyName: String) {
        self.bpm = bpm
        self.camelot = camelot
        self.keyName = keyName
    }

    /// ID3 TKEY form derived from `keyName`: "A minor" → "Am", "F# major" → "F#".
    public var id3Key: String {
        let parts = keyName.split(separator: " ")
        guard let note = parts.first else { return keyName }
        return String(note) + (parts.last == "minor" ? "m" : "")
    }
}

public struct Track: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// 1-based position in the list.
    public var index: Int
    /// "Artist - Title" search text, or a direct URL.
    public var query: String
    /// Start offset in the source mix, YouTube Set jobs only.
    public var start: Double?
    public var confidence: Confidence
    public var status: TrackStatus
    public var outputPath: String?
    /// Human-readable detail (matched upload title, failure reason).
    public var note: String?
    /// What is happening right now ("Downloading 45%"); nil when idle or finished.
    public var activity: String?
    public var bpm: Int?
    /// Camelot code, e.g. "8A".
    public var key: String?
    public var keyName: String?
    /// For a track given as a link: the song as "Artist - Title", taken from the downloaded file's name
    /// the first time the files are renamed, so later renames do not have to guess it again.
    public var songName: String?
    /// The page the audio was downloaded from (the YouTube or SoundCloud address).
    public var sourceURL: String?
    /// Hot cues found in the file: nil when never looked for, empty when looked for and none found.
    public var cues: [HotCue]?
    /// Length of the downloaded file in seconds.
    public var duration: Double?
    /// Files made from this song: stems and key-changed copies. nil when none were ever made.
    public var derived: [DerivedFile]?

    public init(index: Int, query: String, start: Double? = nil, confidence: Confidence = .high) {
        self.id = UUID()
        self.index = index
        self.query = query
        self.start = start
        self.confidence = confidence
        self.status = .pending
    }

    /// The file name stem in the standard format, `NN - Artist - Title`. Downloads use
    /// `DownloadOptions.fileNameFormat`, which the user can change.
    public var fileStem: String {
        FileNameFormat.standard.stem(for: self)
    }

    /// How long `bars` bars of this song last, in seconds, at four beats to the bar. A tempo measured at
    /// half or double speed (65 for a 130 BPM song) is brought into the usual 85 to 170 range first.
    /// Without a tempo, 128 BPM is assumed.
    public func seconds(forBars bars: Double) -> Double {
        var tempo = Double(bpm ?? 128)
        if tempo <= 0 { tempo = 128 }
        while tempo < 85 { tempo *= 2 }
        while tempo > 170 { tempo /= 2 }
        return bars * 4 * 60 / tempo
    }

    /// The page this song comes from: where it was downloaded from, or for a pasted link the link
    /// itself, which is known before anything is downloaded.
    public var knownSource: String? {
        sourceURL ?? (TrackParser.isURL(query) ? query : nil)
    }

    /// What to show for this track: the song's name when it is known, otherwise what was typed or pasted.
    public var displayName: String {
        if TrackParser.isURL(query), let name = songName?.trimmingCharacters(in: .whitespaces), !name.isEmpty { return name }
        return query
    }
}

public enum JobKind: String, Codable, Sendable {
    /// Free-form pasted text.
    case pasteList
    /// Pasted YouTube / SoundCloud / Spotify links.
    case link
    /// A single YouTube mix identified track by track.
    case youtubeSet
    /// The folder the mixer exports to, made on the first export.
    case mixes
}

public struct Job: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: JobKind
    public var createdAt: Date
    public var sourceURL: URL?
    public var tracks: [Track]
    /// Folder name under the store root, assigned by `JobStore.directory(for:)`.
    public var directoryName: String?
    /// Identification checkpoint of a YouTube Set whose songs are found by listening to the mix.
    public var mix: MixState?
    /// How this job's files are named. nil means the standard `01 - Artist - Title`.
    public var fileNameFormat: FileNameFormat?
    /// Whether hot cues are found for this job's downloads. nil (jobs from before hot cues) means no.
    public var findsCues: Bool?
    /// The SF Symbol shown in the sidebar; nil means the one for the job's kind.
    public var icon: String?
    /// Mixes made in this folder's mixer.
    public var mixes: [Mix]?

    public init(name: String, kind: JobKind, sourceURL: URL? = nil, tracks: [Track]) {
        self.id = UUID()
        self.name = name
        self.kind = kind
        self.createdAt = Date()
        self.sourceURL = sourceURL
        self.tracks = tracks
    }
}


/// How far the identification of a mix has got. Saved in `job.json` after every step, so a stopped,
/// failed or interrupted run continues from here instead of starting over.
public struct MixState: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable {
        case downloadingAudio, identifying, finished
    }

    public static let fileName = "mix.wav"
    public static let keptFileName = "original mix.wav"

    public var phase: Phase = .downloadingAudio
    /// 0…1 while the mix audio downloads.
    public var audioProgress: Double?
    /// Length of the mix in seconds, known once its audio is on disk.
    public var duration: Double?
    /// How many slices the mix divides into.
    public var sliceCount: Int?
    /// One entry per slice already sent to Shazam, in order.
    public var slices: [SliceMatch] = []
    /// Why the run stopped early, shown with a Resume button.
    public var message: String?

    public init() {}

    /// 0…1 over the slices, nil before the mix has been measured.
    public var identifyProgress: Double? {
        guard let sliceCount, sliceCount > 0 else { return nil }
        return min(1, Double(slices.count) / Double(sliceCount))
    }
}

public extension Job {
    /// True for a mix whose identification stopped before the end and can be continued.
    var canResumeMix: Bool { mix.map { $0.phase != .finished } ?? false }

    static let interruptedNote = "Interrupted when the app quit"

    var hasActiveTracks: Bool { tracks.contains { $0.status.isActive } }

    /// True while anything is still being downloaded, or a stem or key copy is still being made.
    var hasUnfinishedWork: Bool {
        hasActiveTracks || tracks.contains { ($0.derived ?? []).contains { $0.status == .working } }
    }

    /// Tracks that a retry would run again.
    var retryableCount: Int { tracks.filter { $0.status == .failed || $0.status == .cancelled }.count }

    /// A job loaded from disk with tracks still "in progress" was cut off; mark those tracks cancelled.
    func markingInterrupted() -> Job {
        var copy = self
        for i in copy.tracks.indices where copy.tracks[i].status.isActive {
            copy.tracks[i].status = .cancelled
            copy.tracks[i].activity = nil
            copy.tracks[i].note = Self.interruptedNote
        }
        // Stems or key changes that were being made when the app quit never finished.
        for i in copy.tracks.indices {
            guard var derived = copy.tracks[i].derived else { continue }
            for d in derived.indices where derived[d].status == .working {
                derived[d].status = .failed
                derived[d].note = Self.interruptedNote
            }
            copy.tracks[i].derived = derived
            copy.tracks[i].activity = nil
        }
        return copy
    }

    /// The job with new songs added after its last one, numbered on from its highest number, and how
    /// many were added. A song the job already has (ignoring case and surrounding spaces) is left out.
    func appending(_ queries: [String]) -> (job: Job, added: Int) {
        appending(tracks: queries.map { Track(index: 0, query: $0) })
    }

    /// The same for tracks that may already carry a song name (links read from a playlist).
    func appending(tracks new: [Track]) -> (job: Job, added: Int) {
        var copy = self
        func key(_ query: String) -> String { query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        var seen = Set(tracks.map { key($0.query) })
        var next = (tracks.map(\.index).max() ?? 0) + 1
        var added = 0
        for track in new {
            let text = track.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, seen.insert(key(text)).inserted else { continue }
            var appended = Track(index: next, query: text)
            appended.songName = track.songName
            copy.tracks.append(appended)
            next += 1
            added += 1
        }
        return (copy, added)
    }

    /// The job with deleted songs and stems put back from `before`, each where it was. Everything else
    /// stays as it is now; entries that are already back are not added twice.
    func restoring(tracks trackIDs: Set<Track.ID>, derived derivedIDs: Set<DerivedFile.ID>, from before: Job) -> Job {
        var copy = self
        for (position, old) in before.tracks.enumerated() {
            if trackIDs.contains(old.id), !copy.tracks.contains(where: { $0.id == old.id }) {
                // After the song that came before it, when that one is still there; else at the same place.
                let previous = before.tracks[..<position].last { prev in copy.tracks.contains { $0.id == prev.id } }
                let at = previous.flatMap { prev in copy.tracks.firstIndex { $0.id == prev.id } }.map { $0 + 1 } ?? min(position, copy.tracks.count)
                copy.tracks.insert(old, at: at)
                continue
            }
            guard let t = copy.tracks.firstIndex(where: { $0.id == old.id }) else { continue }
            for (dPosition, d) in (old.derived ?? []).enumerated() where derivedIDs.contains(d.id) {
                var list = copy.tracks[t].derived ?? []
                guard !list.contains(where: { $0.id == d.id }) else { continue }
                list.insert(d, at: min(dPosition, list.count))
                copy.tracks[t].derived = list
            }
        }
        return copy
    }

    /// Failed and cancelled tracks go back to pending so `Downloader.downloadAll` picks them up again.
    func resettingForRetry() -> Job {
        var copy = self
        for i in copy.tracks.indices where copy.tracks[i].status == .failed || copy.tracks[i].status == .cancelled {
            copy.tracks[i].status = .pending
            copy.tracks[i].note = nil
            copy.tracks[i].activity = nil
        }
        return copy
    }
}

public extension Job {
    /// The sidebar icon for each kind of job.
    static func icon(for kind: JobKind) -> String {
        switch kind {
        case .pasteList: "text.alignleft"
        case .link: "link"
        case .youtubeSet: "brand-youtube"
        case .mixes: "slider.horizontal.3"
        }
    }

    /// Icons a folder can be given from its menu, the kind icons first. A `brand-` name is an image in the
    /// app's asset catalog; the rest are SF Symbols.
    static let iconChoices: [String] = [
        "text.alignleft", "link", "brand-youtube", "brand-soundcloud", "brand-spotify", "music.note.list", "flame", "star", "heart", "bolt",
        "sparkles", "moon.stars", "sun.max", "headphones", "mic", "guitars", "waveform", "party.popper",
    ]

    var displayIcon: String { icon ?? Self.icon(for: kind) }
}
