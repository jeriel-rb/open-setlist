import CryptoKit
import Foundation

/// How carefully a song is split: the fine-tuned models (one per stem, about four times the work) or
/// the plain model (every stem in one pass).
public enum StemQuality: String, Codable, CaseIterable, Sendable {
    case best, fast
}

/// The Demucs model files, where they live, and how to get them.
public struct StemModels: Sendable {
    public struct ModelFile: Equatable, Sendable {
        public let name: String
        public let url: URL
        public let bytes: Int
        public let sha256: String

        public init(name: String, url: URL, bytes: Int, sha256: String) {
            self.name = name
            self.url = url
            self.bytes = bytes
            self.sha256 = sha256
        }
    }

    public enum Error: Swift.Error, Equatable {
        /// The downloaded file did not match its known checksum; it has been deleted.
        case checksum(String)
        case download(String)
    }

    private static let base = "https://huggingface.co/datasets/Retrobear/demucs.cpp/resolve/main/"
    private static func file(_ name: String, _ sha: String) -> ModelFile {
        ModelFile(name: name, url: URL(string: base + name)!, bytes: 83_994_361, sha256: sha)
    }

    /// Every model, as converted by the demucs.cpp project (f16).
    public static let catalogue: [ModelFile] = [
        file("ggml-model-htdemucs-4s-f16.bin", "72b17c42d308982ddb5069bc3bf48b81a5aac4cb6516e4366c0fa7cef6df0064"),
        file("ggml-model-htdemucs_ft_vocals-4s-f16.bin", "19186500a45a551a034d96e9500415ebe73c8bd570bf55337ddc8cc8f53a9120"),
        file("ggml-model-htdemucs_ft_drums-4s-f16.bin", "cda268755cc80deb5f4616a99f9d09f26bc5ce3882aa35e0bc504708a12604bb"),
        file("ggml-model-htdemucs_ft_bass-4s-f16.bin", "e6ded215aa15fb4eff7a37f3a51fd596ee17c94ae0ddb7ef3f2f6ecf8b86cdb5"),
        file("ggml-model-htdemucs_ft_other-4s-f16.bin", "cbc315571584d512e7853c9d40a499182393a7f4155cb8723a9040a685c2435b"),
    ]

    public static func files(for quality: StemQuality) -> [ModelFile] {
        switch quality {
        case .fast: Array(catalogue.prefix(1))
        case .best: Array(catalogue.dropFirst())
        }
    }

    /// `~/Library/Application Support/Setlist/models`.
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Setlist/models", isDirectory: true)
    }

    public let directory: URL
    private let session: URLSession

    public init(directory: URL = StemModels.defaultDirectory, session: URLSession = .shared) {
        self.directory = directory
        self.session = session
    }

    public func url(of file: ModelFile) -> URL { directory.appendingPathComponent(file.name) }

    /// The files `quality` needs that are not on disk (a file with the wrong size counts as missing).
    public func missing(for quality: StemQuality) -> [ModelFile] {
        Self.files(for: quality).filter { file in
            let size = (try? FileManager.default.attributesOfItem(atPath: url(of: file).path)[.size] as? Int) ?? 0
            return size != file.bytes
        }
    }

    /// Bytes on disk across every model file.
    public var bytesOnDisk: Int {
        Self.catalogue.reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: url(of: $1).path)[.size] as? Int) ?? 0) }
    }

    /// True when the file on disk has the catalogue's checksum.
    public func verify(_ file: ModelFile) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url(of: file)) else { return false }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
    }

    /// Downloads one model into `directory`, reporting 0…1, and keeps it only when its checksum matches.
    public func download(_ file: ModelFile, progress: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = url(of: file)
        let partial = destination.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: partial)
        FileManager.default.createFile(atPath: partial.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: partial) else { throw Error.download("cannot write to \(partial.path)") }
        do {
            let (bytes, response) = try await session.bytes(from: file.url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw Error.download("server answered \(http.statusCode)")
            }
            var buffer = Data()
            buffer.reserveCapacity(1 << 20)
            var written = 0
            var lastReported = -1
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 1 << 20 {
                    try handle.write(contentsOf: buffer)
                    written += buffer.count
                    buffer.removeAll(keepingCapacity: true)
                    let percent = written * 100 / max(file.bytes, 1)
                    if percent != lastReported { lastReported = percent; progress(Double(written) / Double(file.bytes)) }
                }
            }
            try handle.write(contentsOf: buffer)
            try handle.close()
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: partial)
            throw (error as? Error) ?? Error.download(error.localizedDescription)
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partial, to: destination)
        guard verify(file) else {
            try? FileManager.default.removeItem(at: destination)
            throw Error.checksum(file.name)
        }
        progress(1)
    }

    /// Deletes every downloaded model.
    public func removeAll() {
        for file in Self.catalogue { try? FileManager.default.removeItem(at: url(of: file)) }
    }
}

/// Splits a song into stems with the bundled demucs.cpp driver, going through ffmpeg for the audio
/// formats: the driver only reads and writes raw stereo float32 at 44.1 kHz.
public struct StemSplitter: Sendable {
    public let runner: CommandRunning
    public let locator: ToolLocator
    public let modelDirectory: URL

    public init(runner: CommandRunning, locator: ToolLocator, modelDirectory: URL = StemModels.defaultDirectory) {
        self.runner = runner
        self.locator = locator
        self.modelDirectory = modelDirectory
    }

    /// Threads to give the splitter: most of the cores, leaving the Mac usable.
    public static func recommendedThreads(cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> Int {
        max(2, cores - 2)
    }

    /// Makes `<song> [Vocals].mp3` and friends next to `file`. `tags` are ID3 fields copied onto every
    /// stem (TBPM, TKEY); the title gets the stem's name. Returns each stem's file. On failure nothing
    /// is left behind.
    /// True when the Mac has the memory to make the Best stems all at once (`together`): four fine-tuned
    /// models take about 4 GB between them, against about 1 GB one after another.
    public static func runsStemsTogether(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Bool {
        physicalMemory >= 16 << 30
    }

    /// `together` makes Best stems all at once, one splitter per stem sharing the threads. Measured on a
    /// 12-core M2 Pro with a 2-minute song: 468 s against 496 s one after another. Each splitter cuts the
    /// song into one slice per thread, and the slices' edges are where the stems come out least clean, so
    /// fewer threads per stem also means fewer of those edges (drums and bass differed 3-4x more there).
    public func split(file: URL, stems: [StemKind], quality: StemQuality, threads: Int, together: Bool = false,
                      tags: [String: String], progress: @escaping @Sendable (StemKind, Double) -> Void) async throws -> [StemKind: URL] {
        let ffmpeg = try locator.url(for: .ffmpeg)
        let demucs = try locator.url(for: .demucs)
        let folder = file.deletingLastPathComponent()
        let work = folder.appendingPathComponent(".stems-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        var made: [StemKind: URL] = [:]
        do {
            // Everything below writes into `work`; nothing in the folder changes until the end.
            let raw = work.appendingPathComponent("in.f32")
            try await run(ffmpeg, ["-y", "-hide_banner", "-loglevel", "error", "-i", file.path, "-ac", "2", "-ar", "44100", "-f", "f32le", raw.path], tool: .ffmpeg)

            let out = work.appendingPathComponent("out", isDirectory: true)
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            if quality == .best, together, stems.count > 1 {
                // One splitter per stem, all writing their own file into `out`; the first failure stops the rest.
                let each = max(1, (threads + stems.count - 1) / stems.count)
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for kind in stems {
                        group.addTask {
                            try await runSplitter(demucs, raw: raw, out: out, threads: each, model: "ft", stems: [kind], progress: progress)
                        }
                    }
                    try await group.waitForAll()
                }
            } else {
                try await runSplitter(demucs, raw: raw, out: out, threads: threads, model: quality == .best ? "ft" : "fast",
                                      stems: stems, progress: progress)
            }

            let stem = file.deletingPathExtension().lastPathComponent
            let title = tags["title"] ?? FileNameFormat.split(stem).title
            // Encode into the work folder first: a stem from before is only replaced once every new one exists.
            var encoded: [StemKind: URL] = [:]
            for kind in stems {
                let rawStem = out.appendingPathComponent("\(kind.rawValue).f32")
                guard FileManager.default.fileExists(atPath: rawStem.path) else { throw ToolError.failed(.demucs, exitCode: 0, stderr: "no \(kind.rawValue) output") }
                let temp = work.appendingPathComponent("\(kind.rawValue).mp3")
                var args = ["-y", "-hide_banner", "-loglevel", "error", "-f", "f32le", "-ac", "2", "-ar", "44100", "-i", rawStem.path,
                            "-c:a", "libmp3lame", "-q:a", "2", "-id3v2_version", "3", "-metadata", "title=\(title)\(DerivedKind.stem(kind).suffix)"]
                for (key, value) in tags.sorted(by: { $0.key < $1.key }) where key != "title" { args += ["-metadata", "\(key)=\(value)"] }
                args.append(temp.path)
                try await run(ffmpeg, args, tool: .ffmpeg)
                guard FileManager.default.fileExists(atPath: temp.path) else { throw ToolError.failed(.ffmpeg, exitCode: 0, stderr: "no \(kind.rawValue) file") }
                encoded[kind] = temp
                progress(kind, 1)
            }
            for (kind, temp) in encoded {
                let destination = folder.appendingPathComponent(stem + DerivedKind.stem(kind).suffix + ".mp3")
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: temp)
                made[kind] = destination
            }
        } catch {
            // Half of a new set would mislead: the stems from before stay as they were.
            throw error
        }
        return made
    }

    /// One run of the splitter over the whole song, for `stems`, reporting each stem's progress.
    private func runSplitter(_ demucs: URL, raw: URL, out: URL, threads: Int, model: String, stems: [StemKind],
                             progress: @escaping @Sendable (StemKind, Double) -> Void) async throws {
        let list = stems.map(\.rawValue).joined(separator: ",")
        let threadProgress = ThreadProgress(threads: threads)
        let result = try await runner.run(demucs, arguments: [modelDirectory.path, raw.path, out.path, String(threads), model, list]) { line in
            // "PROGRESS <stem> [THREAD n] ( xx.x%) …" from demucs.cpp through our driver; the plain
            // model reports as "all", which stands for every stem asked for. Each thread works on
            // its own part of the song, so the song's progress is the threads' average.
            let parts = line.split(separator: " ")
            guard parts.count >= 4, parts[0] == "PROGRESS", parts[2] == "[THREAD",
                  let thread = Int(parts[3].dropLast()),
                  let open = line.firstIndex(of: "("), let close = line.firstIndex(of: "%"), open < close,
                  let percent = Double(line[line.index(after: open)..<close].trimmingCharacters(in: .whitespaces)) else { return }
            let fraction = threadProgress.update(stem: String(parts[1]), thread: thread, fraction: percent / 100)
            let kinds = parts[1] == "all" ? stems : [StemKind(rawValue: String(parts[1]))].compactMap { $0 }
            for kind in kinds { progress(kind, fraction) }
        }
        guard result.exitCode == 0 else { throw ToolError.failed(.demucs, exitCode: result.exitCode, stderr: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func run(_ executable: URL, _ arguments: [String], tool: Tool) async throws {
        let result = try await runner.run(executable, arguments: arguments, onLine: nil)
        guard result.exitCode == 0 else { throw ToolError.failed(tool, exitCode: result.exitCode, stderr: result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}

/// The average of what each splitter thread has done so far.
private final class ThreadProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var fractions: [Double]
    private var stem = ""

    init(threads: Int) { fractions = Array(repeating: 0, count: max(threads, 1)) }

    /// The fine-tuned models run one stem after another, each from the start.
    func update(stem: String, thread: Int, fraction: Double) -> Double {
        lock.withLock {
            if stem != self.stem {
                self.stem = stem
                fractions = Array(repeating: 0, count: fractions.count)
            }
            if fractions.indices.contains(thread) { fractions[thread] = fraction }
            return fractions.reduce(0, +) / Double(fractions.count)
        }
    }
}
