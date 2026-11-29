import XCTest
@testable import SetlistCore

final class HotCueModelTests: XCTestCase {
    func testStandardPatternMatchesSpec() {
        let pads = CuePattern.standard.pads
        XCTAssertEqual(pads.map(\.mark), [.start, .firstGroove, .beforeDrop(1, bars: 8), .drop(1), .breakdown(1),
                                          .beforeDrop(2, bars: 8), .drop(2), .outro])
        XCTAssertEqual(pads.map(\.name), ["Start", "Verse/groove", "Build-up", "Drop", "Breakdown", "Build-up 2", "Drop 2", "Outro"])
        XCTAssertEqual(pads.map(\.color), [.green, .blue, .orange, .red, .purple, .orange, .red, .cyan])
    }

    func testPaletteHoldsEightColours() {
        XCTAssertEqual(CueColor.palette.count, 8)
        XCTAssertEqual(CueColor.green, CueColor(red: 40, green: 226, blue: 20))
    }

    func testTrackWithCuesRoundTrips() throws {
        var track = Track(index: 1, query: "FISHER - Losing It")
        track.duration = 248.7
        track.cues = [
            HotCue(slot: 0, name: "Start", seconds: 0.174, color: .green, mark: .start),
            HotCue(slot: 2, name: "Build-up", seconds: 61.614, color: .orange, mark: .beforeDrop(1, bars: 8)),
        ]
        let data = try JSONEncoder().encode(track)
        XCTAssertEqual(try JSONDecoder().decode(Track.self, from: data), track)
    }

    func testOldJobJSONDecodesWithoutNewFields() throws {
        let json = """
        {
          "createdAt" : "2026-11-19T12:00:00Z",
          "id" : "6C1A2B3C-0000-4000-8000-000000000001",
          "kind" : "link",
          "name" : "Links",
          "tracks" : [
            {
              "bpm" : 125,
              "confidence" : "high",
              "id" : "6C1A2B3C-0000-4000-8000-000000000002",
              "index" : 1,
              "key" : "6A",
              "query" : "FISHER - Losing It",
              "status" : "done"
            }
          ]
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let job = try decoder.decode(Job.self, from: Data(json.utf8))
        XCTAssertNil(job.tracks[0].cues)
        XCTAssertNil(job.tracks[0].duration)
        XCTAssertNil(job.findsCues)
    }

    func testJobIconRoundTripsAndDefaultsToKind() throws {
        var job = Job(name: "x", kind: .link, tracks: [])
        XCTAssertEqual(job.displayIcon, "link")
        XCTAssertEqual(Job(name: "x", kind: .pasteList, tracks: []).displayIcon, "text.alignleft")
        XCTAssertEqual(Job(name: "x", kind: .youtubeSet, tracks: []).displayIcon, "play.rectangle")
        job.icon = "flame"
        let data = try JSONEncoder().encode(job)
        XCTAssertEqual(try JSONDecoder().decode(Job.self, from: data).displayIcon, "flame")
        XCTAssertTrue(Job.iconChoices.contains("flame"))
    }
}
