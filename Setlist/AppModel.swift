import AppKit
import AVFoundation
import Foundation
import Observation
import SetlistCore

/// The pages of the first-run welcome.
enum OnboardingStep: CaseIterable {
    case welcome, folder, hotCues, rekordbox, ready
}

enum SidebarItem: Hashable {
    case text
    case link
    case youtubeSet
    case job(UUID)
}

/// Light, dark, or whatever macOS is set to.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// nil follows the system setting.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
@Observable
final class AppModel {
    // MARK: Navigation and jobs
    var selection: SidebarItem? = .text
    var jobs: [Job] = []
    var isWorking = false
    var errorMessage: String?

    /// The folder new songs go into, from whichever of Text, Link and YouTube Set starts the download;
    /// nil makes a new folder. One for all three, so switching between them keeps it.
    var addTarget: UUID?

    // MARK: Text draft
    var draftText = ""
    var draftName = ""
    var draftTracks: [Track] = []

    // MARK: Link draft
    var linkText = ""
    var linkName = ""
    var linkTracks: [Track] = []
    var linkFailures: [String] = []
    /// The name of the playlist that was pasted, used for the folder unless another name is typed.
    var linkPlaylistName: String?
    var isResolvingLinks = false

    // MARK: YouTube Set draft
    var setURL = ""
    var setName = ""
    var setTracks: [Track] = []
    /// Where the posted tracklist was found; nil when there is none on screen.
    var setSource: IdentifyResult.Source?
    /// What the look-up is doing right now; nil when idle.
    var setStage: String?
    var setError: String?
    private var identifyTask: Task<Void, Never>?
    /// The link the current `setTracks` came from.
    private var setSourceURL: URL?

    // MARK: Settings (persisted in UserDefaults)
    var outputRoot: URL {
        didSet { defaults.set(outputRoot.path, forKey: Keys.outputRoot) }
    }
    var audioQuality: String {
        didSet { defaults.set(audioQuality, forKey: Keys.audioQuality) }
    }
    var keepOriginalMix: Bool {
        didSet { defaults.set(keepOriginalMix, forKey: Keys.keepOriginalMix) }
    }
    /// How downloaded files are named. Applies to downloads started after a change.
    var fileNameFormat: FileNameFormat {
        didSet { defaults.set(try? JSONEncoder().encode(fileNameFormat), forKey: Keys.fileNameFormat) }
    }
    /// What pads A–H mark in songs downloaded from now on.
    var cuePattern: CuePattern {
        didSet { defaults.set(try? JSONEncoder().encode(cuePattern), forKey: Keys.cuePattern) }
    }
    /// Whether the download bar's Hot cues box starts ticked.
    var hotCuesByDefault: Bool {
        didSet {
            defaults.set(hotCuesByDefault, forKey: Keys.hotCuesByDefault)
            hotCuesForNextDownload = hotCuesByDefault
        }
    }
    /// The download bar's Hot cues box: applies to the next download only, then goes back to the default.
    var hotCuesForNextDownload: Bool
    /// Which Demucs models split songs: the fine-tuned set or the plain one.
    var stemQuality: StemQuality {
        didSet { defaults.set(stemQuality.rawValue, forKey: Keys.stemQuality) }
    }
    var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppearance()
        }
    }
    var ytDlpVersion: String?
    var isUpdatingYtDlp = false
    /// What the last press of Update did, shown next to the button.
    var ytDlpUpdateResult: String?

    // MARK: Onboarding
    /// Someone who used Setlist before hot cues existed: they only see the new pages of the welcome.
    private(set) var isExistingUser = false
    var showOnboarding = false
    private(set) var onboardingSteps: [OnboardingStep] = []

    private let defaults: UserDefaults
    /// rekordbox's settings file. Debug builds accept `-rekordboxSettingsFile <path>` to use a copy.
    let rekordboxSettingsFile: URL
    let runner: any CommandRunning
    let locator: ToolLocator

    enum Keys {
        static let outputRoot = "outputRoot"
        static let audioQuality = "audioQuality"
        static let keepOriginalMix = "keepOriginalMix"
        static let appearance = "appearance"
        static let fileNameFormat = "fileNameFormat"
        static let cuePattern = "cuePattern"
        static let hotCuesByDefault = "hotCuesByDefault"
        static let onboardingDone = "onboardingDone"
        static let stemQuality = "stemQuality"
    }

    /// yt-dlp is killed if it prints nothing for this long, so one dead connection cannot hang a job.
    static let idleTimeout: TimeInterval = 180

    /// Where earlier versions kept mix audio during identification; cleared on launch.
    static let legacyWorkRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Setlist/work", isDirectory: true)

    init(defaults: UserDefaults = .standard, runner: any CommandRunning = ProcessRunner(idleTimeout: AppModel.idleTimeout), locator: ToolLocator = .standard()) {
        self.defaults = defaults
        self.runner = runner
        self.locator = locator
        self.outputRoot = defaults.string(forKey: Keys.outputRoot).map { URL(fileURLWithPath: $0) } ?? JobStore.defaultRoot
        self.audioQuality = defaults.string(forKey: Keys.audioQuality) ?? "0"
        self.keepOriginalMix = defaults.bool(forKey: Keys.keepOriginalMix)
        self.appearance = defaults.string(forKey: Keys.appearance).flatMap(AppAppearance.init) ?? .system
        self.fileNameFormat = defaults.data(forKey: Keys.fileNameFormat)
            .flatMap { try? JSONDecoder().decode(FileNameFormat.self, from: $0) } ?? .preferred
        self.cuePattern = defaults.data(forKey: Keys.cuePattern)
            .flatMap { try? JSONDecoder().decode(CuePattern.self, from: $0) } ?? .standard
        let hotCues = defaults.object(forKey: Keys.hotCuesByDefault) as? Bool ?? true
        self.hotCuesByDefault = hotCues
        self.hotCuesForNextDownload = hotCues
        self.stemQuality = defaults.string(forKey: Keys.stemQuality).flatMap(StemQuality.init) ?? .best
        #if DEBUG
        self.rekordboxSettingsFile = defaults.string(forKey: "rekordboxSettingsFile").map { URL(fileURLWithPath: $0) }
            ?? RekordboxSettings.defaultFile
        #else
        self.rekordboxSettingsFile = RekordboxSettings.defaultFile
        #endif
        try? FileManager.default.removeItem(at: Self.legacyWorkRoot)
        reloadJobs()
        #if DEBUG
        if defaults.bool(forKey: "resetOnboarding") { defaults.removeObject(forKey: Keys.onboardingDone) }
        // `-openJob <name>` opens that folder at launch, for pictures of the songs table.
        if let name = defaults.string(forKey: "openJob"), let job = jobs.first(where: { $0.name == name }) { selection = .job(job.id) }
        // `-debugSheet stems|key` opens that sheet for the opened folder's first song, for pictures and crash hunting.
        if let which = defaults.string(forKey: "debugSheet"), case let .job(id) = selection, let job = job(id: id),
           let track = job.tracks.indices.contains(max(0, defaults.integer(forKey: "debugTrack") - 1)) ? job.tracks[max(0, defaults.integer(forKey: "debugTrack") - 1)] : job.tracks.first {
            if which == "stems" { extractRequest = (job, [track]) } else if which == "key" { keyRequest = (job, track) }
            // "stems-go" skips the sheet and starts the work with the Fast model, "stems-best-go" with Best.
            // Neither changes the quality saved in Settings.
            if which == "stems-go" { extractStems(StemKind.allCases, from: [track], in: job, quality: .fast) }
            if which == "stems-best-go" { extractStems(StemKind.allCases, from: [track], in: job, quality: .best) }
            if which == "key-go" { changeKey(of: track, in: job, to: "8A") }
            // "mix-go" fills a new mix with the first stems found, one lane each, and exports it.
            if which == "mix-go" {
                var mix = newMix()
                mix.bpm = track.bpm
                mix.key = track.key
                for kind in StemKind.allCases {
                    // Vocals from the last song that has them, everything else from the first: a cross-song mix.
                    for t in kind == .vocals ? job.tracks.reversed() : job.tracks {
                        if let d = t.derived?.first(where: { $0.kind == .stem(kind) && $0.status == .done }),
                           let clip = wholeClip(MixItem(jobID: job.id, trackID: t.id, derivedID: d.id), at: 0) {
                            var lane = MixLane(name: kind.displayName, kind: kind); lane.clips = [clip]; mix.lanes.append(lane); break
                        }
                    }
                }
                saveMix(mix)
                Task { do { try await exportMix(mix, named: "Debug mix") } catch { print("MIX EXPORT FAILED:", error) } }
            }
        }
        #endif
        // A folder chosen in Settings is saved in the app's own defaults; a launch argument does not count.
        let savedRoot = Bundle.main.bundleIdentifier.flatMap { defaults.persistentDomain(forName: $0)?[Keys.outputRoot] }
        isExistingUser = savedRoot != nil || !jobs.isEmpty
        onboardingSteps = Self.onboardingSteps(existingUser: isExistingUser, rekordboxInstalled: isRekordboxInstalled)
        showOnboarding = !defaults.bool(forKey: Keys.onboardingDone)
    }

    func applyAppearance() {
        NSApplication.shared.appearance = appearance.nsAppearance
    }

    var store: JobStore { JobStore(root: outputRoot) }

    /// A downloader that names files the way `job` does (so a retry matches the files already there).
    /// Every new job is given the format from Settings before it starts, in `run`; a job without one
    /// was saved before formats existed, and its files are in the standard `01 - Artist - Title`.
    func downloader(for job: Job) -> Downloader {
        var options = DownloadOptions()
        options.quality = audioQuality
        // As many at once as this Mac's processor suits.
        options.concurrency = DownloadOptions.recommendedConcurrency()
        options.fileNameFormat = job.fileNameFormat ?? .standard
        let findsCues = job.findsCues ?? false
        options.findsCues = findsCues
        let pattern = cuePattern
        let ffmpeg = FFmpeg(runner: runner, locator: locator)
        return Downloader(runner: runner, locator: locator, options: options) { url in
            // CPU-heavy, so keep it off the cooperative pool's main lanes.
            var analysis = await Task.detached(priority: .utility) { try? AudioAnalyzer().analyze(file: url) }.value
            if let found = analysis { try? await ffmpeg.writeTags(file: url, bpm: found.bpm, key: found.id3Key) }
            // No tempo or key is not the end: hot cues and the length are still worth having.
            if analysis == nil, findsCues { analysis = TrackAnalysis(bpm: 0, camelot: "", keyName: "") }
            if findsCues {
                // A song whose cues cannot be found still downloads; its pads just stay empty.
                let hint = analysis?.bpm
                let cues = await Task.detached(priority: .utility) {
                    (try? CueDetector().detect(file: url, pattern: pattern, bpmHint: hint)) ?? []
                }.value
                analysis?.cues = cues
            }
            analysis?.duration = AudioLoader.duration(of: url)
            return analysis
        }
    }

    /// Download tasks by job id, so a running job can be stopped.
    private var runningTasks: [UUID: Task<Void, Never>] = [:]

    private static let nameDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm"
        return f
    }()

    static func defaultName(_ prefix: String, _ date: Date = Date()) -> String {
        "\(prefix) " + nameDateFormatter.string(from: date)
    }

    func job(id: UUID) -> Job? {
        jobs.first { $0.id == id }
    }

    /// Runs `work`, handing every value it emits to `receive` on the main actor in the order emitted.
    /// A `Task` per value would not guarantee that order.
    private func streaming<Value: Sendable, Output: Sendable>(
        to receive: @escaping @MainActor (Value) -> Void,
        _ work: (@escaping @Sendable (Value) -> Void) async throws -> Output
    ) async rethrows -> Output {
        let (stream, continuation) = AsyncStream.makeStream(of: Value.self)
        let consumer = Task { @MainActor in
            for await value in stream { receive(value) }
        }
        defer { continuation.finish() }
        let output = try await work { continuation.yield($0) }
        continuation.finish()
        await consumer.value
        return output
    }

    // MARK: Text

    func parseDraft() {
        draftTracks = TrackParser.parse(draftText).enumerated().map { i, query in
            Track(index: i + 1, query: query)
        }
    }

    /// The rows of a draft that can be downloaded, renumbered from 1: empty rows and rows with a
    /// problem (too short to search, a broken link, a repeat of an earlier row) are left out.
    func readyTracks(_ tracks: [Track], in context: DraftValidation.Context) -> [Track] {
        let problems = DraftValidation.problems(in: tracks.map(\.query), context: context)
        var kept = zip(tracks, problems)
            .filter { !$0.query.trimmingCharacters(in: .whitespaces).isEmpty && $1 == nil }
            .map(\.0)
        for i in kept.indices { kept[i].index = i + 1 }
        return kept
    }

    /// Rows that have something typed in them but will be skipped because of a problem.
    func skippedCount(_ tracks: [Track], in context: DraftValidation.Context) -> Int {
        DraftValidation.problems(in: tracks.map(\.query), context: context).compactMap { $0 }.count
    }

    /// An error in words meant for the person at the Mac: a failed tool's own explanation without the exit code.
    private func message(for error: Error) -> String {
        if case let ToolError.failed(_, _, detail) = error, !detail.isEmpty { return detail }
        return error.localizedDescription
    }

    private func jobName(_ typed: String, fallback prefix: String) -> String {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? Self.defaultName(prefix) : name
    }

    func startPasteListJob() {
        let tracks = readyTracks(draftTracks, in: .text)
        guard !tracks.isEmpty else { return }
        guard start(tracks, in: addTarget, orNew: Job(name: jobName(draftName, fallback: "Text"), kind: .pasteList, tracks: tracks)) else { return }
        draftText = ""
        draftTracks = []
        draftName = ""
        addTarget = nil
    }

    // MARK: Link

    private var linkLookupTask: Task<Void, Never>?
    /// What each pasted link turned out to contain, so editing the text does not look everything up again.
    private var resolvedLinks: [String: ResolvedLink] = [:]

    /// Call when the pasted links change. Shortly after the typing stops, every link is looked up:
    /// playlists become their entries, Spotify becomes "Artist - Title". Lines that are not links are
    /// reported instead of being searched for; song names belong in the Text tab.
    func linkTextChanged() {
        linkLookupTask?.cancel()
        linkLookupGeneration += 1
        let lines = linkText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            linkTracks = []
            linkFailures = []
            linkPlaylistName = nil
            isResolvingLinks = false
            return
        }
        isResolvingLinks = true
        linkLookupTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await lookUp(lines)
            guard !Task.isCancelled else { return }
            isResolvingLinks = false
        }
    }

    /// Playlists still being read: the songs found so far, shown while the rest comes in.
    private var partialLinks: [String: ResolvedLink] = [:]
    /// Why links could not be read, in the lookup that is running or ran last.
    private var linkLookupFailures: [String: String] = [:]
    /// Goes up each time a lookup is replaced or stopped, so what a stopped one still reports is left out.
    private var linkLookupGeneration = 0

    private func lookUp(_ lines: [String]) async {
        let resolver = LinkResolver(runner: runner, locator: locator)
        let generation = linkLookupGeneration
        let checks = DraftValidation.problems(in: lines, context: .link)
        partialLinks = [:]
        linkLookupFailures = [:]
        defer { if linkLookupGeneration == generation { partialLinks = [:] } }
        let links = zip(lines, checks).filter { $1 == nil }.map(\.0)
        var pending = Array(Set(links.filter { resolvedLinks[$0] == nil }))
        // A few at a time, so a long paste does not open dozens of connections at once.
        while !pending.isEmpty {
            let batch = Array(pending.prefix(4))
            pending.removeFirst(batch.count)
            await withTaskGroup(of: (String, Result<ResolvedLink, Error>).self) { group in
                for link in batch {
                    group.addTask {
                        do {
                            let found = try await resolver.lookUp(link) { partial in
                                Task { @MainActor in
                                    // Late news from a lookup that was replaced or has finished is ignored.
                                    guard self.linkLookupGeneration == generation, self.resolvedLinks[link] == nil,
                                          self.partialLinks[link].map({ Self.namedCount($0) <= Self.namedCount(partial) }) ?? true else { return }
                                    self.partialLinks[link] = partial
                                    self.showLinks(lines, checks: checks)
                                }
                            }
                            return (link, .success(found))
                        } catch {
                            return (link, .failure(error))
                        }
                    }
                }
                for await (link, result) in group {
                    // A stopped lookup was cut short: it has half a playlist at best, which must not be
                    // remembered as the whole of it, and its errors are those of being stopped.
                    guard linkLookupGeneration == generation else { continue }
                    switch result {
                    case let .success(found):
                        resolvedLinks[link] = found
                        partialLinks[link] = nil
                    case let .failure(error): linkLookupFailures[link] = message(for: error)
                    }
                }
            }
            if Task.isCancelled { return }
            showLinks(lines, checks: checks)
        }
        showLinks(lines, checks: checks)
    }

    private static func namedCount(_ link: ResolvedLink) -> Int { link.entries.filter { $0.name != nil }.count }

    /// Lists what is known so far about the pasted lines, in the order they were pasted.
    private func showLinks(_ lines: [String], checks: [String?]) {
        var entries: [LinkEntry] = []
        var titles: [String] = []
        var problems: [String] = []
        for (line, check) in zip(lines, checks) {
            if let check {
                problems.append("“\(line)”: \(check)")
            } else if let resolved = resolvedLinks[line] ?? partialLinks[line] {
                entries += resolved.entries
                if let title = resolved.title { titles.append(title) }
            } else if let reason = linkLookupFailures[line] {
                problems.append("“\(line)”: \(reason)")
            }
        }
        // Rows already on screen keep their identity (and a name corrected by hand) as more come in.
        // Each is handed out once: a song that is listed twice stays two rows, never one row shown twice.
        var shown = Dictionary(grouping: linkTracks, by: \.query).mapValues { $0[...] }
        linkTracks = entries.enumerated().map { i, entry in
            var track = shown[entry.query]?.popFirst() ?? Track(index: i + 1, query: entry.query)
            track.index = i + 1
            if track.songName == nil { track.songName = entry.name }
            return track
        }
        linkFailures = problems
        // One playlist on its own names the folder; a mix of links has no single name.
        linkPlaylistName = titles.count == 1 && lines.count == 1 ? titles[0] : nil
    }

    func startLinkJob() {
        let tracks = readyTracks(linkTracks, in: .text)
        guard !tracks.isEmpty else { return }
        guard start(tracks, in: addTarget, orNew: Job(name: linkPlaylistName.flatMap { linkName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? $0 : nil } ?? jobName(linkName, fallback: "Links"), kind: .link, tracks: tracks)) else { return }
        linkLookupTask?.cancel()
        linkLookupGeneration += 1
        isResolvingLinks = false
        linkText = ""
        linkTracks = []
        linkFailures = []
        linkName = ""
        linkPlaylistName = nil
        addTarget = nil
    }

    // MARK: YouTube Set

    var isIdentifying: Bool { identifyTask != nil }

    /// Rows a download would fetch: "Not found" rows are skipped until the user types a title.
    var setDownloadableCount: Int {
        readyTracks(setTracks, in: .text).filter { $0.confidence != .low }.count
    }

    /// Looks up the mix at `setURL`. A tracklist posted in its description or comments is put on screen
    /// to review. Without one, the mix becomes a job straight away: its audio is downloaded and Shazam
    /// names the songs one by one, each appearing and downloading as it is found.
    func startIdentify() {
        guard identifyTask == nil else { return }
        let text = setURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = DraftValidation.problem(withMixLink: text) {
            setError = problem
            return
        }
        guard let pasted = URL(string: text) else {
            setError = "This link is incomplete."
            return
        }
        let url = MixFetcher.canonicalURL(pasted)
        setTracks = []
        setSource = nil
        setError = nil
        setStage = "Reading the video's description and comments"
        identifyTask = Task {
            do {
                try await identify(url)
            } catch {
                // A stopped look-up ends in a cancellation or a killed yt-dlp; neither is worth an error message.
                if !Task.isCancelled { setError = message(for: error) }
            }
            setStage = nil
            identifyTask = nil
        }
    }

    private func identify(_ url: URL) async throws {
        let info = try await MixFetcher(runner: runner, locator: locator).fetchInfo(url: url)
        try Task.checkCancellation()
        if setName.trimmingCharacters(in: .whitespaces).isEmpty { setName = info.title }

        if let found = SetIdentifier.tracksFromText(info) {
            setSourceURL = url
            setTracks = found.tracks
            setSource = found.source
            return
        }

        // No posted tracklist: Shazam has to listen to the whole thing, so it has to be a finished recording that fits on the disk.
        guard info.duration > 0 else {
            setError = "This has no length yet, so it is probably a live stream. Try again once it has ended."
            return
        }
        let needed = DraftValidation.spaceNeeded(forMixOfSeconds: info.duration)
        try? FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
        if let free = try? outputRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
           free < needed {
            let format = ByteCountFormatter()
            setError = "Not enough free space for this mix: it needs about \(format.string(fromByteCount: needed)) and \(format.string(fromByteCount: free)) is free."
            return
        }
        // Find out now whether Shazam will answer, not after the download.
        setStage = "Checking Shazam"
        do {
            try await shazamPreflight()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw SetRunner.Error.matcherUnavailable(underlying: error)
        }
        try Task.checkCancellation()
        var job = Job(name: jobName(setName, fallback: "Set"), kind: .youtubeSet, sourceURL: url, tracks: [])
        job.mix = MixState()
        guard run(job) != nil else { return }
        setURL = ""
        setName = ""
    }

    func cancelIdentify() {
        identifyTask?.cancel()
    }

    func startYouTubeSetJob() {
        let tracks = readyTracks(setTracks, in: .text)
        guard setDownloadableCount > 0 else { return }
        let newJob = Job(name: jobName(setName, fallback: "Set"), kind: .youtubeSet, sourceURL: setSourceURL, tracks: tracks)
        // A posted tracklist is a list of songs like any other, so it can go into a folder you have.
        // The songs keep their names; their times in the mix only mean something in a folder of their own.
        // "Not found" rows are left out there (a new mix folder lists them, skipped, in their place).
        if let target = addTargetJob {
            let songs = tracks.filter { $0.confidence != .low }.map { var t = $0; t.start = nil; return t }
            guard add(songs, to: target) else { return }
            addTarget = nil
        } else {
            guard run(newJob) != nil else { return }
        }
        setURL = ""
        setName = ""
        setTracks = []
        setSource = nil
        setSourceURL = nil
    }

    /// Listens to a mix and downloads its songs as they are found, continuing from the job's checkpoint.
    private func setRunner(for job: Job) -> SetRunner {
        var runner = SetRunner(fetcher: MixFetcher(runner: self.runner, locator: locator), matcher: matcher,
                               downloader: downloader(for: job), store: store)
        runner.keepMix = keepOriginalMix
        runner.preflight = shazamPreflight
        return runner
    }

    private var matcher: any SliceMatching {
        #if DEBUG
        if usesDemoShazam { return DemoMatcher() }
        #endif
        return ShazamMatcher()
    }

    /// Throws when Shazam will not answer this copy of the app.
    private var shazamPreflight: SetRunner.Preflight {
        #if DEBUG
        if usesDemoShazam { return {} }
        #endif
        return { try await ShazamMatcher.preflight() }
    }

    #if DEBUG
    /// Debug builds launched with `-demoShazam YES` name songs from a fixed list instead of asking Shazam,
    /// so the whole YouTube Set flow can be tried in a build that is not signed for ShazamKit.
    private var usesDemoShazam: Bool { defaults.bool(forKey: "demoShazam") }
    #endif

    // MARK: Running jobs

    /// Saves a new job and starts its downloads. Returns the saved job, or nil when its folder could not be created.
    @discardableResult
    func run(_ job: Job) -> Job? {
        var job = job
        // Fixed at the start, so changing Settings mid-download cannot give one folder two naming styles.
        if job.fileNameFormat == nil { job.fileNameFormat = fileNameFormat }
        if job.findsCues == nil { job.findsCues = hotCuesForNextDownload }
        do {
            _ = try store.directory(for: &job)
            try store.save(job)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
        jobs.insert(job, at: 0)
        selection = .job(job.id)
        hotCuesForNextDownload = hotCuesByDefault
        resume(job)
        return job
    }

    /// Jobs that more songs can be added to. A mix is left out: its songs are tied to places in the mix.
    /// So is the mixer's own folder of exports.
    var addableJobs: [Job] { jobs.filter { $0.kind != .youtubeSet && $0.kind != .mixes } }

    /// The folder songs are being added to, while it is still there and takes songs.
    var addTargetJob: Job? {
        addTarget.flatMap { id in addableJobs.first { $0.id == id } }
    }

    /// True while Text, Link or YouTube Set is on screen: the screens that start downloads.
    var isOnNewScreen: Bool { [.text, .link, .youtubeSet].contains(selection) }

    /// Downloads `tracks` into the job picked as `target`, or as `newJob` when none is picked (or it is gone).
    private func start(_ tracks: [Track], in target: UUID?, orNew newJob: Job) -> Bool {
        if let existing = target.flatMap(job(id:)), existing.kind != .youtubeSet {
            return add(tracks, to: existing)
        }
        return run(newJob) != nil
    }

    /// Adds songs to a job that already exists and downloads them into its folder. Songs it already
    /// has are left out. Returns false when nothing was started.
    @discardableResult
    func add(_ tracks: [Track], to job: Job) -> Bool {
        guard !isBusy(job), let i = jobs.firstIndex(where: { $0.id == job.id }) else { return false }
        var (updated, added) = jobs[i].appending(tracks: tracks)
        guard added > 0 else {
            errorMessage = tracks.count == 1 ? "“\(job.name)” already has this song." : "“\(job.name)” already has all of these songs."
            return false
        }
        // The download bar's Hot cues box applies to the songs being added (and to later retries).
        updated.findsCues = hotCuesForNextDownload
        do {
            try store.save(updated)
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        jobs[i] = updated
        selection = .job(job.id)
        hotCuesForNextDownload = hotCuesByDefault
        resume(updated)
        return true
    }

    /// Opens the Link screen set up to add to `job`. Text and YouTube Set add to it too until it is cancelled.
    func addSongs(to job: Job) {
        addTarget = job.id
        selection = .link
    }

    /// Stops a running job. Tracks not yet finished are marked cancelled; finished files stay.
    func cancel(_ job: Job) {
        runningTasks[job.id]?.cancel()
    }

    private func apply(_ track: Track, to jobID: UUID) {
        guard let j = jobs.firstIndex(where: { $0.id == jobID }),
              let t = jobs[j].tracks.firstIndex(where: { $0.id == track.id }) else { return }
        jobs[j].tracks[t] = track
    }

    func replace(_ job: Job) {
        if let j = jobs.firstIndex(where: { $0.id == job.id }) {
            jobs[j] = job
        } else {
            jobs.insert(job, at: 0)
        }
    }

    /// Re-runs the failed and cancelled tracks of a job, and continues a mix that stopped before its end.
    func retry(_ job: Job) {
        guard !isBusy(job), job.retryableCount > 0 || job.canResumeMix,
              let i = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        var reset = job.resettingForRetry()
        reset.mix?.message = nil
        jobs[i] = reset
        resume(reset)
    }

    /// Downloads the pending tracks of a job that already exists in `jobs` and on disk.
    private func resume(_ job: Job) {
        isWorking = true
        let downloader = downloader(for: job)
        let store = store
        let setRunner = setRunner(for: job)
        let jobID = job.id
        runningTasks[jobID] = Task {
            var finished: Job
            if job.canResumeMix {
                // The runner reports the whole job each time: its tracklist grows as songs are identified.
                finished = await streaming(to: { (snapshot: Job) in
                    var snapshot = snapshot
                    if let current = self.job(id: jobID) { snapshot.name = current.name }
                    self.replace(snapshot)
                }) { emit in
                    await setRunner.run(job: job, onUpdate: emit)
                }
            } else {
                finished = await streaming(to: { (track: Track) in self.apply(track, to: jobID) }) { emit in
                    await downloader.downloadAll(job: job, store: store, onUpdate: emit)
                }
            }
            // A rename made during the run only changed the name; move the folder now that nothing writes to it.
            if let current = self.job(id: jobID), current.name != finished.name {
                finished.name = current.name
            }
            try? store.syncDirectory(&finished)
            // Downloads finish in any order; date the files so Finder can show them in the list's order.
            store.stampListOrder(of: finished)
            replace(finished)
            runningTasks[jobID] = nil
            isWorking = !runningTasks.isEmpty
            syncRekordbox()
        }
    }

    func isRunning(_ job: Job) -> Bool {
        runningTasks[job.id] != nil
    }

    /// Jobs whose hot cues are being found right now.
    private(set) var findingCues: Set<UUID> = []

    /// True while a job downloads, has its hot cues found, or has stems or key copies being made: its
    /// files must not move or change meanwhile.
    func isBusy(_ job: Job) -> Bool {
        isRunning(job) || findingCues.contains(job.id) || derivedQueue.contains { $0.jobID == job.id } || currentDerived?.jobID == job.id
    }

    // MARK: Stems and key copies

    /// One song's worth of work for the splitter or the key shifter.
    struct DerivedTask: Equatable {
        enum Work: Equatable {
            case stems([StemKind], StemQuality)
            case key(String)
        }
        let jobID: UUID
        let trackID: UUID
        let work: Work
    }

    /// Waiting work, in order. One task runs at a time: splitting uses every core.
    private(set) var derivedQueue: [DerivedTask] = []
    private(set) var currentDerived: DerivedTask?
    private var derivedWorker: Task<Void, Never>?
    /// The sheet asking which stems to make, for these songs.
    var extractRequest: (job: Job, tracks: [Track])?
    /// The sheet asking which key to make a copy in.
    var keyRequest: (job: Job, track: Track)?
    /// The model file being fetched and how far along it is, while one downloads.
    private(set) var modelDownload: (name: String, fraction: Double)?

    var stemModels: StemModels { StemModels() }

    /// Where a song's stem or key copy is, when its file exists.
    func file(of derived: DerivedFile, in job: Job) -> URL? {
        guard let dir = directory(of: job) else { return nil }
        let url = dir.appendingPathComponent(derived.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Fetches the model files `quality` still needs, one after another, reporting through `modelDownload`.
    func downloadModels(for quality: StemQuality) async throws {
        let models = stemModels
        guard modelDownload == nil else { throw StemModels.Error.download("a download is already running") }
        defer { modelDownload = nil }
        for file in models.missing(for: quality) {
            try Task.checkCancellation()
            modelDownload = (file.name, 0)
            do {
                try await models.download(file) { fraction in
                    Task { @MainActor in self.modelDownload = (file.name, fraction) }
                }
            } catch {
                throw error
            }
        }
    }

    /// Queues stems for every song that has a file. The sheet has already made sure the models are there.
    func extractStems(_ stems: [StemKind], from tracks: [Track], in job: Job, quality: StemQuality? = nil) {
        let tasks = tracks.filter { file(of: $0, in: job) != nil }
            .map { DerivedTask(jobID: job.id, trackID: $0.id, work: .stems(stems, quality ?? stemQuality)) }
        enqueue(tasks)
    }

    /// Queues a copy of the song in `camelot`.
    func changeKey(of track: Track, in job: Job, to camelot: String) {
        guard file(of: track, in: job) != nil else { return }
        enqueue([DerivedTask(jobID: job.id, trackID: track.id, work: .key(camelot))])
    }

    private func enqueue(_ tasks: [DerivedTask]) {
        derivedQueue += tasks.filter { task in !derivedQueue.contains(task) && currentDerived != task }
        guard derivedWorker == nil else { return }
        derivedWorker = Task { @MainActor in
            while !derivedQueue.isEmpty {
                let task = derivedQueue.removeFirst()
                currentDerived = task
                await perform(task)
                currentDerived = nil
            }
            derivedWorker = nil
        }
    }

    /// Drops the waiting work for a job; the song being worked on finishes.
    func cancelDerivedWork(in job: Job) {
        derivedQueue.removeAll { $0.jobID == job.id }
        // A Separate Stems split waiting for stems that will now not be made stops waiting, unless the
        // song's stems are the ones being made right now (that task still finishes and splits).
        for trackID in pendingSeparations.keys where currentDerived?.trackID != trackID
            && job.tracks.contains(where: { $0.id == trackID }) {
            pendingSeparations[trackID] = nil
        }
    }

    private func perform(_ task: DerivedTask) async {
        guard let job = self.job(id: task.jobID), let track = job.tracks.first(where: { $0.id == task.trackID }),
              let file = file(of: track, in: job) else {
            pendingSeparations[task.trackID] = nil
            return
        }
        let kinds: [DerivedKind]
        switch task.work {
        case let .stems(stems, _): kinds = stems.map { .stem($0) }
        case let .key(camelot): kinds = [.key(camelot: camelot)]
        }
        // Start every entry as working; an earlier copy of the same kind is replaced.
        updateTrack(track.id, in: job.id) { t in
            var derived = t.derived ?? []
            for kind in kinds {
                if let i = derived.firstIndex(where: { $0.kind == kind }) {
                    // Made before: the old file stays until the new one replaces it.
                    derived[i].status = .working
                    derived[i].note = nil
                    derived[i].fileName = t.derivedFileName(for: kind)
                } else {
                    derived.append(DerivedFile(kind: kind, fileName: t.derivedFileName(for: kind), status: .working,
                                               bpm: t.bpm, key: { if case let .key(c) = kind { return c } else { return t.key } }()))
                }
            }
            t.derived = derived
            if case .key = task.work { t.activity = "Changing key" } else { t.activity = "Extracting stems" }
        }
        saveJob(job.id)
        var tags: [String: String] = [:]
        if let bpm = track.bpm { tags["TBPM"] = String(bpm) }
        if let key = track.keyName { tags["TKEY"] = TrackAnalysis(bpm: 0, camelot: "", keyName: key).id3Key }
        let jobID = job.id, trackID = track.id
        do {
            switch task.work {
            case let .stems(stems, quality):
                let splitter = StemSplitter(runner: runner, locator: locator)
                // Each stem's row shows its own progress; the song's row shows them all together.
                let overall = StemFractions(stems)
                _ = try await splitter.split(file: file, stems: stems, quality: quality, threads: StemSplitter.recommendedThreads(),
                                             together: StemSplitter.runsStemsTogether(), tags: tags) { kind, fraction in
                    Task { @MainActor in
                        let total = overall.set(kind, fraction)
                        self.updateTrack(trackID, in: jobID) { t in
                            if let d = t.derived?.firstIndex(where: { $0.kind == .stem(kind) && $0.status == .working }) {
                                t.derived?[d].note = fraction >= 1 ? nil : "\(Int(fraction * 100))%"
                            }
                            t.activity = "Extracting stems \(Int(total * 100))%"
                        }
                    }
                }
            case let .key(camelot):
                guard let from = track.key, let semitones = CamelotKey.semitones(from: from, to: camelot) else {
                    throw KeyShifter.Error.render("the song's key is not known")
                }
                let folder = file.deletingLastPathComponent()
                let wav = folder.appendingPathComponent(".key-\(UUID().uuidString).wav")
                defer { try? FileManager.default.removeItem(at: wav) }
                try await Task.detached(priority: .userInitiated) { try KeyShifter.shift(input: file, by: semitones, to: wav) }.value
                let name = (track.songName ?? track.displayName) + DerivedKind.key(camelot: camelot).suffix
                tags["title"] = name
                if let shifted = CamelotKey.shifted(from, by: semitones), shifted == camelot, let keyName = track.keyName {
                    // "A minor" + 2 semitones → the same mode a tone up; TKEY wants "Bm".
                    let minor = keyName.hasSuffix("minor")
                    let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
                    if let root = names.firstIndex(of: String(keyName.split(separator: " ").first ?? "")) {
                        tags["TKEY"] = names[((root + semitones) % 12 + 12) % 12] + (minor ? "m" : "")
                    }
                }
                let output = folder.appendingPathComponent(track.derivedFileName(for: .key(camelot: camelot)))
                try await FFmpeg(runner: runner, locator: locator).encodeMP3(input: wav, output: output, tags: tags)
            }
            updateTrack(trackID, in: jobID) { t in
                for d in t.derived?.indices ?? 0..<0 where kinds.contains(t.derived![d].kind) {
                    t.derived![d].status = .done
                    t.derived![d].note = nil
                }
                t.activity = nil
            }
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            let folder = file.deletingLastPathComponent()
            updateTrack(trackID, in: jobID) { t in
                for d in t.derived?.indices ?? 0..<0 where kinds.contains(t.derived![d].kind) {
                    // A stem from before is still there: it stays usable, with the failure noted.
                    let stillThere = FileManager.default.fileExists(atPath: folder.appendingPathComponent(t.derived![d].fileName).path)
                    t.derived![d].status = stillThere ? .done : .failed
                    t.derived![d].note = stillThere ? "Kept the earlier one: \(message)" : message
                }
                t.activity = nil
            }
        }
        saveJob(jobID)
        syncRekordbox()
        // The mixer's Separate Stems may be waiting for these.
        if case .stems = task.work { finishPendingSeparation(of: task.trackID, in: task.jobID) }
    }

    // MARK: Mixer (the rest is in AppModel+Mixer.swift)

    /// Every mix, for the whole library. Loaded with the jobs; saved in the library's `.mixes.json`.
    var mixes: [Mix] = []
    /// The mix open in the mixer.
    var openMixID: UUID?
    /// Whether an export is running, for the mixer.
    var isExportingMix = false
    /// Songs whose stems are being made for the mixer's Separate Stems, with the clip to split once
    /// they are done: track id → (mix, clip).
    var pendingSeparations: [UUID: (mixID: UUID, clipID: UUID)] = [:]

    func saveJob(_ id: UUID) {
        if let job = job(id: id) { try? store.save(job) }
    }

    static let findingCuesActivity = "Finding hot cues"

    /// Finds hot cues again for the songs `ids` of `job` (every song when nil) that have a file, with the
    /// pattern in Settings. Songs whose cues cannot be found get none. Returns the work, to wait for it.
    @discardableResult
    func findCues(for ids: Set<Track.ID>?, in job: Job) -> Task<Void, Never>? {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }), canEditTracks(of: jobs[i]) else { return nil }
        let current = jobs[i]
        let work: [(id: UUID, file: URL, bpm: Int?)] = current.tracks.compactMap { track in
            guard ids?.contains(track.id) ?? true, let file = file(of: track, in: current) else { return nil }
            return (track.id, file, track.bpm)
        }
        guard !work.isEmpty else { return nil }
        let jobID = job.id
        findingCues.insert(jobID)
        for item in work { updateTrack(item.id, in: jobID) { $0.activity = Self.findingCuesActivity } }
        let pattern = cuePattern
        let workers = DownloadOptions.recommendedConcurrency()
        return Task {
            await withTaskGroup(of: (UUID, [HotCue], Double?).self) { group in
                var next = 0
                func start(_ item: (id: UUID, file: URL, bpm: Int?)) {
                    group.addTask(priority: .utility) {
                        let cues = (try? CueDetector().detect(file: item.file, pattern: pattern, bpmHint: item.bpm)) ?? []
                        return (item.id, cues, AudioLoader.duration(of: item.file))
                    }
                }
                while next < min(workers, work.count) { start(work[next]); next += 1 }
                while let (id, cues, duration) = await group.next() {
                    updateTrack(id, in: jobID) {
                        $0.cues = cues
                        if let duration { $0.duration = duration }
                        $0.activity = nil
                    }
                    if next < work.count { start(work[next]); next += 1 }
                }
            }
            findingCues.remove(jobID)
            if var finished = self.job(id: jobID) {
                // A rename made meanwhile only changed the name; move the folder now that nothing reads it.
                try? store.syncDirectory(&finished)
                try? store.save(finished)
                replace(finished)
            }
            syncRekordbox()
        }
    }

    func updateTrack(_ id: Track.ID, in jobID: UUID, _ change: (inout Track) -> Void) {
        guard let j = jobs.firstIndex(where: { $0.id == jobID }),
              let t = jobs[j].tracks.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[j].tracks[t])
    }

    // MARK: Onboarding

    /// New users see every page; people who already use Setlist only see what is new. The rekordbox page
    /// only shows when rekordbox is installed.
    static func onboardingSteps(existingUser: Bool, rekordboxInstalled: Bool) -> [OnboardingStep] {
        var steps: [OnboardingStep] = existingUser ? [.hotCues, .rekordbox] : OnboardingStep.allCases
        if !rekordboxInstalled { steps.removeAll { $0 == .rekordbox } }
        return steps
    }

    /// Downloaded songs whose files are still there, for the "find cues for your songs" offer.
    var songsWithFiles: Int {
        jobs.reduce(0) { total, job in total + job.tracks.filter { file(of: $0, in: job) != nil }.count }
    }

    func finishOnboarding(findCuesForExisting: Bool) {
        defaults.set(true, forKey: Keys.onboardingDone)
        showOnboarding = false
        if findCuesForExisting {
            // One folder at a time, so a large library does not run dozens of analyses at once.
            let ids = jobs.map(\.id)
            Task {
                for id in ids {
                    guard let job = job(id: id) else { continue }
                    await findCues(for: nil, in: job)?.value
                }
            }
        }
    }

    func showWelcomeAgain() {
        onboardingSteps = Self.onboardingSteps(existingUser: false, rekordboxInstalled: isRekordboxInstalled)
        showOnboarding = true
    }

    // MARK: Renames while rekordbox is connected

    /// A rename that moves files, waiting for a yes because rekordbox finds songs by where their files are.
    enum PendingRename {
        case job(Job, String)
        case files(Job, FileNameFormat)
        case track(Track, Job, String)
    }

    private(set) var pendingRename: PendingRename?

    /// Renames right away, or, while rekordbox is connected, after the person confirms.
    func requestRename(_ rename: PendingRename) {
        if case let .job(job, name) = rename {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != job.name else { return }
        }
        guard isRekordboxConnected else { return perform(rename) }
        // Asked once the sheet or alert the rename came from has closed, so the two do not collide.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            self.pendingRename = rename
        }
    }

    func confirmPendingRename() {
        guard let rename = pendingRename else { return }
        pendingRename = nil
        perform(rename)
    }

    func cancelPendingRename() {
        pendingRename = nil
    }

    private func perform(_ rename: PendingRename) {
        switch rename {
        case let .job(job, name): self.rename(job, to: name)
        case let .files(job, format): renameFiles(of: job, to: format)
        case let .track(track, job, name): self.rename(track, in: job, to: name)
        }
    }

    // MARK: rekordbox

    /// The rekordbox library file Setlist keeps: every folder as a playlist, with hot cues.
    var rekordboxXMLURL: URL { outputRoot.appendingPathComponent("rekordbox.xml") }

    /// True when rekordbox imports from `rekordboxXMLURL`; the file is only kept up to date then.
    private(set) var isRekordboxConnected = false

    var isRekordboxInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: RekordboxSettings.bundleIdentifier) != nil
    }

    /// The folder whose files are being renamed from the sidebar menu.
    var renameFilesRequest: Job?

    /// The import guide sheet ("Show me how"), shown over the main window.
    var showRekordboxGuide = false
    /// The connect sheet, when something asks for rekordbox before it is connected.
    var showConnectRekordbox = false

    /// Opens rekordbox and the guide to importing there; asks to connect first when not connected.
    func openInRekordbox() {
        guard isRekordboxConnected else {
            showConnectRekordbox = true
            return
        }
        openRekordbox()
        showRekordboxGuide = true
    }

    func openRekordbox() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: RekordboxSettings.bundleIdentifier) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    var isRekordboxRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: RekordboxSettings.bundleIdentifier).isEmpty
    }

    func refreshRekordboxStatus() {
        isRekordboxConnected = RekordboxSettings.isConnected(file: rekordboxSettingsFile, to: rekordboxXMLURL)
    }

    enum RekordboxConnectResult: Equatable {
        case connected, rekordboxRunning
        case failed(String)
    }

    /// Points rekordbox at Setlist's library file. Never while rekordbox runs: it rewrites its settings
    /// when it quits, and quitting it is left to the person using it.
    func connectRekordbox() -> RekordboxConnectResult {
        guard !isRekordboxRunning else { return .rekordboxRunning }
        if let existing = try? String(contentsOf: rekordboxXMLURL, encoding: .utf8), !RekordboxXML.isSetlistFile(existing) {
            return .failed("There is already a rekordbox.xml in your Setlist folder that Setlist did not make. Move it away, then connect again.")
        }
        do {
            try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
            try RekordboxSettings.connect(file: rekordboxSettingsFile, to: rekordboxXMLURL)
        } catch RekordboxSettings.Error.missingFile {
            syncRekordbox(force: true)
            return .failed("rekordbox's settings file was not found. Open rekordbox once, quit it, and try again.")
        } catch RekordboxSettings.Error.missingKey {
            syncRekordbox(force: true)
            return .failed("rekordbox's settings file does not look the way Setlist expects.")
        } catch {
            syncRekordbox(force: true)
            return .failed(error.localizedDescription)
        }
        refreshRekordboxStatus()
        syncRekordbox()
        return .connected
    }

    /// The write in progress, so writes happen in the order they were asked for.
    private var rekordboxWrite: Task<Void, Never>?

    /// Rewrites the rekordbox file from the jobs as they are now, when rekordbox is connected (or with
    /// `force`, so it can be picked by hand in rekordbox when connecting automatically failed).
    func syncRekordbox(force: Bool = false) {
        guard isRekordboxConnected || force else { return }
        let snapshot: [(name: String, songs: [(track: Track, file: URL)])] = jobs.map { job in
            (job.name, job.tracks.flatMap { track -> [(Track, URL)] in
                guard let file = file(of: track, in: job), file.lastPathComponent != MixState.keptFileName else { return [] }
                var songs = [(track, file)]
                for derived in track.derived ?? [] where derived.status == .done {
                    guard let url = self.file(of: derived, in: job) else { continue }
                    // The copy is listed as its own song: "Title [Vocals]" with the song's cues, "Title (9A)" in its key.
                    var copy = track
                    copy.songName = (track.songName ?? track.displayName) + derived.kind.suffix
                    copy.query = copy.songName!
                    copy.outputPath = url.path
                    if case .key = derived.kind { copy.cues = nil; copy.key = derived.key }
                    songs.append((copy, url))
                }
                return songs
            })
        }
        let url = rekordboxXMLURL
        let previous = rekordboxWrite
        rekordboxWrite = Task.detached(priority: .utility) { [weak self] in
            await previous?.value
            let playlists = snapshot.map { job in
                RekordboxPlaylist(name: job.name, entries: job.songs.map { song in
                    let seconds = song.track.duration ?? AudioLoader.duration(of: song.file)
                    return RekordboxEntry(track: song.track, file: song.file, seconds: seconds.map { Int($0.rounded()) })
                })
            }
            do {
                let document = RekordboxXML.document(playlists)
                // Every activation syncs; an unchanged file is not rewritten.
                if let existing = try? String(contentsOf: url, encoding: .utf8), existing == document { return }
                try RekordboxXML.write(document, to: url)
            } catch RekordboxXML.Error.foreignFile {
                await MainActor.run {
                    self?.errorMessage = "There is already a rekordbox.xml in your Setlist folder that Setlist did not make. Move it away to use the rekordbox connection."
                }
            } catch {
                await MainActor.run { self?.errorMessage = "Could not update the rekordbox file: \(error.localizedDescription)" }
            }
        }
    }

    // MARK: History and files

    func reloadJobs() {
        do {
            var loaded = try store.loadAll()
            for i in loaded.indices {
                if runningTasks[loaded[i].id] != nil || findingCues.contains(loaded[i].id) || currentDerived?.jobID == loaded[i].id {
                    // The copy in memory is newer than the file: it has live progress (downloads, or cues found
                    // so far) and any pending rename.
                    if let live = job(id: loaded[i].id) { loaded[i] = live }
                } else if loaded[i].tracks.contains(where: { $0.activity == Self.findingCuesActivity }) {
                    // Saved while its cues were being found, by a run the app did not live to finish.
                    for t in loaded[i].tracks.indices where loaded[i].tracks[t].activity == Self.findingCuesActivity {
                        loaded[i].tracks[t].activity = nil
                    }
                    try? store.save(loaded[i])
                } else if loaded[i].hasUnfinishedWork {
                    // Still "in progress" on disk but nothing is running it: a quit or crash cut it off.
                    loaded[i] = loaded[i].markingInterrupted()
                    try? store.save(loaded[i])
                }
            }
            jobs = loaded
            // The open job's folder may have been deleted or moved away.
            if case let .job(id) = selection, !loaded.contains(where: { $0.id == id }) { selection = .text }
            loadMixes()
            refreshRekordboxStatus()
            syncRekordbox()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Renames a job. While it is still downloading only the name changes; the folder follows when it finishes.
    func rename(_ job: Job, to newName: String) {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        var updated = jobs[i]
        do {
            try store.rename(&updated, to: newName, moveFolder: !isBusy(updated))
            jobs[i] = updated
            syncRekordbox()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Gives a folder a different sidebar icon; nil goes back to the one for its kind.
    func setIcon(_ icon: String?, of job: Job) {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        jobs[i].icon = icon
        try? store.save(jobs[i])
    }

    /// Renames the files a job has already downloaded to a new format, for that job only.
    func renameFiles(of job: Job, to format: FileNameFormat) {
        guard !isBusy(job), let i = jobs.firstIndex(where: { $0.id == job.id }) else { return }
        var updated = jobs[i]
        do {
            try store.renameFiles(of: &updated, to: format)
            jobs[i] = updated
            syncRekordbox()
        } catch {
            // Some files may already carry their new names; show the folder as it now is.
            jobs[i] = updated
            errorMessage = "Could not rename every file: \(error.localizedDescription)"
        }
    }

    /// True when single songs of `job` can be renamed or deleted: nothing is running, and it is not a mix
    /// still to be continued, whose list is made again from what Shazam heard and would undo the change.
    func canEditTracks(of job: Job) -> Bool {
        !isBusy(job) && !job.canResumeMix
    }

    /// True when entries can be added to the folder's list (stems for Separate Stems, songs put back by
    /// Undo) without being lost: no download or mix identification is running, which would write its own
    /// older copy of the folder back when it ends, and no cue finding, which may move the folder when it
    /// ends. Stem and key work may be running: it changes one song at a time, in place.
    func isSettled(_ job: Job) -> Bool {
        !isRunning(job) && !findingCues.contains(job.id) && !job.canResumeMix
    }

    /// Gives one song a new name and renames its file to match.
    func rename(_ track: Track, in job: Job, to newName: String) {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }), canEditTracks(of: jobs[i]) else { return }
        var updated = jobs[i]
        do {
            try store.renameTrack(track.id, in: &updated, to: newName)
            store.stampListOrder(of: updated)
            jobs[i] = updated
            syncRekordbox()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// What the last delete moved to the Trash, so Undo can put it back. Shown as a short message too.
    struct TrashedItems: Identifiable {
        let id = UUID()
        let jobID: UUID
        /// The job as it was before, for putting the entries back where they were.
        let before: Job
        let tracks: Set<Track.ID>
        let derived: Set<DerivedFile.ID>
        let files: [JobStore.TrashedFile]
        let summary: String
    }

    /// The message about the last delete; cleared after a while or once undone.
    var lastTrashed: TrashedItems?

    /// Takes songs and stem or key copies out of a job and moves their files to the Trash. Undo (⌘Z, or
    /// the button in the message) puts them back. Stems of a song that is itself deleted go with it.
    func delete(songs tracks: [Track], copies: Set<DerivedFile.ID>, from job: Job, undoManager: UndoManager?) {
        guard let i = jobs.firstIndex(where: { $0.id == job.id }), canEditTracks(of: jobs[i]) else { return }
        let before = jobs[i]
        var updated = before
        var files: [JobStore.TrashedFile] = []
        let songIDs = Set(tracks.map(\.id))
        do {
            for id in copies where !before.tracks.contains(where: { songIDs.contains($0.id) && ($0.derived ?? []).contains { $0.id == id } }) {
                files += try store.deleteDerived(id, from: &updated)
            }
            for track in tracks { files += try store.deleteTrack(track.id, from: &updated) }
        } catch {
            errorMessage = error.localizedDescription
        }
        // Whatever was removed before an error is gone; show the job as it now is.
        jobs[i] = updated
        syncRekordbox()
        let gone = (songs: before.tracks.count - updated.tracks.count,
                    copies: before.tracks.flatMap { $0.derived ?? [] }.count - updated.tracks.flatMap { $0.derived ?? [] }.count)
        guard gone.songs + gone.copies > 0 else { return }
        let summary = gone.songs > 0
            ? (gone.songs == 1 ? "1 song" : "\(gone.songs) songs") + " moved to the Trash"
            : (gone.copies == 1 ? "1 stem" : "\(gone.copies) stems") + " moved to the Trash"
        let item = TrashedItems(jobID: job.id, before: before, tracks: songIDs, derived: copies, files: files, summary: summary)
        lastTrashed = item
        undoManager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.restore(item) }
        }
        undoManager?.setActionName("Move to Trash")
        // The message goes after a while; ⌘Z still works after that.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.lastTrashed?.id == item.id { self?.lastTrashed = nil }
        }
    }

    /// Puts trashed songs and copies back: the files out of the Trash, the entries where they were.
    /// Undo runs this once from ⌘Z or the message's button, whichever comes first; the other finds
    /// everything back already and does nothing.
    func restore(_ item: TrashedItems) {
        guard let i = jobs.firstIndex(where: { $0.id == item.jobID }) else {
            if lastTrashed?.id == item.id { lastTrashed = nil }
            errorMessage = "The folder is no longer there, so the songs cannot be put back. They are in the Trash."
            return
        }
        let present = Set(jobs[i].tracks.map(\.id)), presentCopies = Set(jobs[i].tracks.flatMap { $0.derived ?? [] }.map(\.id))
        guard !item.tracks.isSubset(of: present) || !item.derived.isSubset(of: presentCopies) else {
            if lastTrashed?.id == item.id { lastTrashed = nil }
            return
        }
        // A download or a mix being identified would write its own older list back when it ends, and drop
        // the songs again. Keep the message up so Undo can be pressed once it is done.
        guard isSettled(jobs[i]), let dir = directory(of: jobs[i]) else {
            lastTrashed = item
            errorMessage = "“\(jobs[i].name)” is downloading or finding hot cues. Press Undo in the folder once that is done."
            return
        }
        if lastTrashed?.id == item.id { lastTrashed = nil }
        var missing: [String] = []
        for file in item.files {
            // Into the folder where it is now: it may have been renamed since the delete.
            let destination = dir.appendingPathComponent(file.original.lastPathComponent)
            guard !FileManager.default.fileExists(atPath: destination.path) else { continue }
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: file.inTrash, to: destination)
            } catch {
                missing.append(file.original.lastPathComponent)
            }
        }
        let restored = jobs[i].restoring(tracks: item.tracks, derived: item.derived, from: item.before)
        do {
            try store.save(restored)
            try? store.writeTracklist(restored)
        } catch {
            errorMessage = error.localizedDescription
        }
        jobs[i] = restored
        syncRekordbox()
        if !missing.isEmpty {
            errorMessage = "These files were no longer in the Trash, so they could not be put back: \(missing.joined(separator: ", "))."
        }
    }

    /// Moves a finished job's folder, downloads included, to the Trash and drops it from history.
    func moveToTrash(_ job: Job) {
        guard !isBusy(job) else { return }
        do {
            if let dir = directory(of: job), FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.trashItem(at: dir, resultingItemURL: nil)
            }
            jobs.removeAll { $0.id == job.id }
            if selection == .job(job.id) { selection = .text }
            syncRekordbox()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func directory(of job: Job) -> URL? {
        job.directoryName.map { outputRoot.appendingPathComponent($0, isDirectory: true) }
    }

    /// The downloaded file of a track, or nil when it has none. The saved path is from download time,
    /// so the file is looked up by name in the job's current folder (the job may have been renamed since).
    func file(of track: Track, in job: Job) -> URL? {
        guard track.status == .done, let saved = track.outputPath, let dir = directory(of: job) else { return nil }
        let url = dir.appendingPathComponent(URL(fileURLWithPath: saved).lastPathComponent)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func revealInFinder(_ job: Job) {
        guard let dir = directory(of: job) else { return }
        NSWorkspace.shared.open(dir)
    }

    /// Running jobs keep writing to the folder they started in, so the folder cannot change under them.
    var canChangeOutputFolder: Bool {
        !isWorking && findingCues.isEmpty && !isMovingLibrary && derivedQueue.isEmpty && currentDerived == nil && !isExportingMix && modelDownload == nil
    }

    /// True while job folders are being moved to a new Setlist folder (slow across drives).
    private(set) var isMovingLibrary = false

    /// Asks where the Setlist folder goes, then whether the folders already in it move along.
    func chooseOutputFolder() {
        guard canChangeOutputFolder else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = outputRoot.deletingLastPathComponent()
        panel.prompt = "Use Folder"
        panel.message = "Choose where your Setlist folder goes. Picking Desktop makes Desktop/Setlist."
        guard panel.runModal() == .OK, let picked = panel.url else { return }
        let newRoot = JobStore.libraryRoot(forPicked: picked)
        guard newRoot.standardizedFileURL != outputRoot.standardizedFileURL else { return }
        var move = false
        if !jobs.isEmpty {
            let alert = NSAlert()
            alert.messageText = jobs.count == 1 ? "Move your folder to the new place?" : "Move your \(jobs.count) folders to the new place?"
            var info = "They go into \(newRoot.tildePath). Folders you leave behind stay where they are and no longer show here."
            if isRekordboxConnected {
                info += " Either way rekordbox has to be connected again afterwards; songs you already imported into rekordbox will show as missing there until you use its Relocate."
            }
            alert.informativeText = info
            alert.addButton(withTitle: "Move")
            alert.addButton(withTitle: "Leave Them")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: move = true
            case .alertSecondButtonReturn: move = false
            default: return
            }
        }
        let wasConnected = isRekordboxConnected
        setLibraryRoot(picked, moveExisting: move)
        // The old rekordbox.xml stays where it was; offer to point rekordbox at the new one right away.
        if wasConnected { showConnectRekordbox = true }
    }

    /// Makes `picked` (or a Setlist folder inside it) the Setlist folder, moving the job folders there when
    /// asked. rekordbox stays pointed at the old library file until it is connected again.
    func setLibraryRoot(_ picked: URL, moveExisting: Bool) {
        guard canChangeOutputFolder else { return }
        let newRoot = JobStore.libraryRoot(forPicked: picked)
        guard moveExisting else {
            do {
                try FileManager.default.createDirectory(at: newRoot, withIntermediateDirectories: true)
            } catch {
                errorMessage = error.localizedDescription
                return
            }
            outputRoot = newRoot
            reloadJobs()
            return
        }
        // Moving to another drive copies every file, so it runs in the background; downloads wait meanwhile.
        isMovingLibrary = true
        isWorking = true
        let store = self.store
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                Result { try store.moveJobFolders(to: newRoot) }
            }.value
            switch outcome {
            case let .success(result) where !result.skipped.isEmpty:
                errorMessage = "These folders were left where they were, because the new place already has folders with the same names: \(result.skipped.joined(separator: ", "))."
            case let .failure(error):
                // Some folders may have moved already; the new place is used either way so they stay in view.
                errorMessage = "Not every folder could be moved: \(error.localizedDescription)"
            default:
                break
            }
            outputRoot = newRoot
            isMovingLibrary = false
            isWorking = !runningTasks.isEmpty
            reloadJobs()
        }
    }

    func loadYtDlpVersion() async {
        ytDlpVersion = await YtDlpUpdater().installedVersion(runner: runner, locator: locator) ?? "not found"
    }

    func updateYtDlp() async {
        isUpdatingYtDlp = true
        ytDlpUpdateResult = nil
        defer { isUpdatingYtDlp = false }
        let updater = YtDlpUpdater()
        let before = await updater.installedVersion(runner: runner, locator: locator)
        // Ask which version is newest before fetching 35 MB that may be the copy already installed.
        if let before, let latest = try? await updater.latestVersion(), latest == before {
            ytDlpUpdateResult = "You have the latest version."
            return
        }
        do {
            _ = try await updater.update()
            await loadYtDlpVersion()
            let after = await updater.installedVersion(runner: runner, locator: locator)
            ytDlpUpdateResult = after == before ? "You have the latest version." : "Updated to \(after ?? "the latest version")."
        } catch {
            ytDlpUpdateResult = "Update failed: \(error.localizedDescription)"
        }
    }
}

extension URL {
    /// The path with the home folder shortened to `~`, for display.
    var tildePath: String { (path as NSString).abbreviatingWithTildeInPath }
}

#if DEBUG
/// Stands in for Shazam in demo runs: the same song for two slices in a row, then the next one.
private final class DemoMatcher: SliceMatching, @unchecked Sendable {
    private static let songs = [
        ("XG", "LEFT RIGHT"), ("KATSEYE", "Gabriela"), ("NewJeans", "ETA"), ("aespa", "Thirsty"),
        ("FIFTY FIFTY", "Gravity"), ("ILLIT", "Lucky Girl Syndrome"),
    ]
    private let lock = NSLock()
    private var calls = 0

    func match(_ buffer: AVAudioPCMBuffer) async throws -> Hit? {
        let call = lock.withLock { () -> Int in
            defer { calls += 1 }
            return calls
        }
        let (artist, title) = Self.songs[(call / 2) % Self.songs.count]
        return Hit(shazamID: "demo-\(artist)-\(title)", title: title, artist: artist, confidence: nil)
    }
}
#endif

/// How far along a song's stems are, each and all together. With Best on a Mac with the memory, the stems
/// are made at once and report in turn, so the song's line is the average rather than the latest stem.
@MainActor
private final class StemFractions {
    private var fractions: [StemKind: Double]

    init(_ stems: [StemKind]) {
        fractions = Dictionary(uniqueKeysWithValues: stems.map { ($0, 0) })
    }

    /// Records one stem's progress and returns all of them averaged.
    func set(_ kind: StemKind, _ fraction: Double) -> Double {
        fractions[kind] = fraction
        return fractions.values.reduce(0, +) / Double(max(fractions.count, 1))
    }
}
