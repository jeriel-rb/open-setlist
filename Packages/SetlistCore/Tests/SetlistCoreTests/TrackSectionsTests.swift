import XCTest
@testable import SetlistCore

final class TrackSectionsTests: XCTestCase {
    private struct Reference: Decodable {
        struct Expected: Decodable {
            let firstGroove: Int?
            let drops: [Int]
            let breakdowns: [Int]
            let outro: Int?
        }
        let bass: [Float]
        let expected: Expected
    }

    private func reference(_ name: String) throws -> Reference {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "cue-reference-bars", withExtension: "json", subdirectory: "Fixtures"))
        let all = try JSONDecoder().decode([String: AnyReference].self, from: Data(contentsOf: url))
        return try XCTUnwrap(all[name]?.value)
    }

    /// The fixture also holds plain strings ("source"); only the track objects decode as references.
    private struct AnyReference: Decodable {
        let value: Reference?
        init(from decoder: Decoder) throws { value = try? Reference(from: decoder) }
    }

    private func check(_ name: String) throws {
        let ref = try reference(name)
        let sections = TrackSections.detect(bass: ref.bass)
        XCTAssertEqual(sections, TrackSections(firstGroove: ref.expected.firstGroove, drops: ref.expected.drops,
                                               breakdowns: ref.expected.breakdowns, outro: ref.expected.outro))
    }

    func testFisherReference() throws { try check("fisher") }
    func testEcstasyReference() throws { try check("ecstasy") }

    // Synthetic bars: peak −8 dB, groove −15 dB, low −35 dB.
    private func bars(_ runs: [(Float, Int)]) -> [Float] {
        runs.flatMap { Array(repeating: $0.0, count: $0.1) }
    }
    private let peak: Float = -8, groove: Float = -15, low: Float = -35

    func testOneBarFillInsideADropIsIgnored() {
        let bass = bars([(low, 8), (peak, 12), (low, 1), (peak, 11)])
        XCTAssertEqual(TrackSections.detect(bass: bass), TrackSections(firstGroove: 8, drops: [], breakdowns: [], outro: nil))
    }

    func testBreakFollowedByPeakIsADrop() {
        let bass = bars([(low, 4), (peak, 26), (low, 6), (peak, 28)])
        XCTAssertEqual(TrackSections.detect(bass: bass), TrackSections(firstGroove: 4, drops: [36], breakdowns: [], outro: nil))
    }

    func testOutroNeverBreakdown() {
        let bass = bars([(low, 8), (peak, 40), (groove, 16)])
        XCTAssertEqual(TrackSections.detect(bass: bass), TrackSections(firstGroove: 8, drops: [], breakdowns: [], outro: 48))
    }

    func testShortTailIsNotAnOutro() {
        let bass = bars([(low, 8), (peak, 52), (groove, 4)])
        XCTAssertEqual(TrackSections.detect(bass: bass).outro, nil)
    }

    func testFlatTrackHasOnlyFirstGroove() {
        // Levels are relative to the song, so a song at one level throughout is all peak.
        XCTAssertEqual(TrackSections.detect(bass: bars([(groove, 32)])),
                       TrackSections(firstGroove: 0, drops: [], breakdowns: [], outro: nil))
    }

    func testNoBarsGiveNothing() {
        XCTAssertEqual(TrackSections.detect(bass: []), TrackSections(firstGroove: nil, drops: [], breakdowns: [], outro: nil))
    }

    func testLevelsClassifyRelativeToTheTrack() {
        XCTAssertEqual(TrackSections.levels(bass: bars([(low, 2), (groove, 2), (peak, 4)])),
                       [.low, .low, .groove, .groove, .peak, .peak, .peak, .peak])
    }
}
