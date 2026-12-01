import XCTest
@testable import SetlistCore

/// The mixer's timeline arithmetic: zoom, scrolling, the ruler, the grid and snapping. Plus the mix
/// edits the timeline makes: reordering tracks and cutting at the playhead.
final class MixTimelineTests: XCTestCase {
    func testPositionsAndTimes() {
        let t = MixTimeline(pointsPerSecond: 10, barLength: 2)
        XCTAssertEqual(t.x(seconds: 3), 30)
        XCTAssertEqual(t.x(bar: 4), 80)
        XCTAssertEqual(t.seconds(x: 45), 4.5)
        XCTAssertEqual(t.bar(x: 45), 2.25)
        XCTAssertEqual(t.seconds(x: -5), 0)
    }

    func testFitAndZoomRange() {
        // A one-minute mix fills a 640-point timeline (40 points kept free at the end).
        XCTAssertEqual(MixTimeline.fit(duration: 60, visibleWidth: 640), 10, accuracy: 1e-9)
        // A tiny mix is fitted as if it were 30 s, so a single short clip is not blown up.
        XCTAssertEqual(MixTimeline.fit(duration: 5, visibleWidth: 640), 20, accuracy: 1e-9)
        let range = MixTimeline.zoomRange(duration: 60, visibleWidth: 640)
        // In to 1600 points a second: under a millisecond a point, enough to put an edge on a downbeat.
        XCTAssertEqual(range.upperBound, 1600)
        XCTAssertEqual(range.lowerBound, 2.5, accuracy: 1e-9)   // a quarter of the fit
        // However long the mix: only the visible part is drawn.
        XCTAssertEqual(MixTimeline.zoomRange(duration: 4000, visibleWidth: 640).upperBound, 1600)
    }

    func testZoomingKeepsTheMomentUnderThePointer() {
        let t = MixTimeline(pointsPerSecond: 10, barLength: 2)
        // The pointer is 100 points into the visible part, which is scrolled 200 points: 30 s.
        let zoomed = t.zoomed(by: 2, around: 100, scrollX: 200, range: 1...200)
        XCTAssertEqual(zoomed.timeline.pointsPerSecond, 20)
        // 30 s is now at 600 points; it stays 100 points into the visible part.
        XCTAssertEqual(zoomed.scrollX, 500, accuracy: 1e-9)
        // Zooming never goes past the range, and never scrolls before the start.
        let capped = t.zoomed(by: 100, around: 0, scrollX: 0, range: 1...40)
        XCTAssertEqual(capped.timeline.pointsPerSecond, 40)
        XCTAssertEqual(capped.scrollX, 0)
    }

    func testScrollStaysWithinTheContent() {
        XCTAssertEqual(MixTimeline.clampScroll(-10, content: 1000, visible: 400), 0)
        XCTAssertEqual(MixTimeline.clampScroll(700, content: 1000, visible: 400), 600)
        XCTAssertEqual(MixTimeline.clampScroll(300, content: 1000, visible: 400), 300)
        // Content narrower than the view: nothing to scroll.
        XCTAssertEqual(MixTimeline.clampScroll(50, content: 300, visible: 400), 0)
    }

    func testRulerLabelsStayReadableAtEveryZoom() {
        // Labels at least 70 points apart, on round numbers of seconds.
        XCTAssertEqual(MixTimeline(pointsPerSecond: 100, barLength: 2).rulerSteps().major, 1)
        XCTAssertEqual(MixTimeline(pointsPerSecond: 10, barLength: 2).rulerSteps().major, 10)
        XCTAssertEqual(MixTimeline(pointsPerSecond: 5, barLength: 2).rulerSteps().major, 15)
        XCTAssertEqual(MixTimeline(pointsPerSecond: 1, barLength: 2).rulerSteps().major, 120)
        XCTAssertEqual(MixTimeline(pointsPerSecond: 10, barLength: 2).rulerSteps().minor, 2)
        // Far in, tenths of a second.
        XCTAssertEqual(MixTimeline(pointsPerSecond: 1000, barLength: 2).rulerSteps().major, 0.1)
        XCTAssertEqual(MixTimeline(pointsPerSecond: 200, barLength: 2).rulerSteps().major, 0.5)
    }

    func testBarLinesThinOutWhenBarsGetNarrow() {
        XCTAssertEqual(MixTimeline(pointsPerSecond: 10, barLength: 2).gridStep(), 1)     // 20 pt a bar
        XCTAssertEqual(MixTimeline(pointsPerSecond: 3, barLength: 2).gridStep(), 4)      // 6 pt a bar
        XCTAssertEqual(MixTimeline(pointsPerSecond: 0.5, barLength: 2).gridStep(), 16)   // 1 pt a bar
        // Zoomed far in, beats get lines of their own.
        XCTAssertEqual(MixTimeline(pointsPerSecond: 60, barLength: 2).gridStep(), 0.25)  // 120 pt a bar
        XCTAssertEqual(MixTimeline(pointsPerSecond: 800, barLength: 2).gridStep(), 0.0625)  // sixteenth notes
    }

    func testSnapping() {
        XCTAssertEqual(MixTimeline.snapped(bar: 3.4, to: .bar, enabled: true), 3)
        XCTAssertEqual(MixTimeline.snapped(bar: 3.4, to: .beat, enabled: true), 3.5)
        XCTAssertEqual(MixTimeline.snapped(bar: 3.4, to: .bar, enabled: false), 3.4)
        XCTAssertEqual(MixTimeline.snapped(bar: -1, to: .bar, enabled: true), 0)
    }

    func testThePlayheadSnapsToTheGridLinesOnScreen() {
        // Zoomed out (20 points a bar): lines on every bar, and the playhead lands on them.
        let far = MixTimeline(pointsPerSecond: 10, barLength: 2)
        XCTAssertEqual(far.snappedPlayhead(seconds: 2.7, unit: .bar, enabled: true), 2)
        // Zoomed in (1600 points a bar): lines on sixteenths (0.125 s), so it can be put between bars.
        let near = MixTimeline(pointsPerSecond: 800, barLength: 2)
        XCTAssertEqual(near.snappedPlayhead(seconds: 0.2, unit: .bar, enabled: true), 0.25)
        XCTAssertEqual(near.snappedPlayhead(seconds: 0.2, unit: .bar, enabled: false), 0.2)
        // Never coarser than the unit picked: Beat while only every fourth bar has a line.
        let wide = MixTimeline(pointsPerSecond: 3, barLength: 2)
        XCTAssertEqual(wide.snappedPlayhead(seconds: 2.6, unit: .beat, enabled: true), 2.5)
        XCTAssertEqual(near.snappedPlayhead(seconds: -1, unit: .bar, enabled: true), 0)
    }

    func testTracksCanBeReordered() {
        var mix = Mix(name: "m")
        mix.lanes = ["A", "B", "C", "D"].map { MixLane(name: $0) }
        mix.moveLane(from: 0, to: 2)
        XCTAssertEqual(mix.lanes.map(\.name), ["B", "C", "A", "D"])
        mix.moveLane(from: 3, to: 0)
        XCTAssertEqual(mix.lanes.map(\.name), ["D", "B", "C", "A"])
        // Out of range is clamped; nothing is lost.
        mix.moveLane(from: 0, to: 99)
        XCTAssertEqual(mix.lanes.map(\.name), ["B", "C", "A", "D"])
        mix.moveLane(from: 9, to: 0)
        XCTAssertEqual(mix.lanes.count, 4)
    }

    func testCuttingAtThePlayheadCutsEveryClipItCrosses() {
        var mix = Mix(name: "m", bpm: 120)   // 2 s a bar
        var a = MixLane(name: "A"), b = MixLane(name: "B"), c = MixLane(name: "C")
        a.clips = [MixClip(trackID: UUID(), derivedID: nil, sourceStart: 0, length: 20, at: 0)]   // bars 0–10
        b.clips = [MixClip(trackID: UUID(), derivedID: nil, sourceStart: 0, length: 8, at: 2)]    // bars 2–6
        c.clips = [MixClip(trackID: UUID(), derivedID: nil, sourceStart: 0, length: 4, at: 6)]    // bars 6–8
        mix.lanes = [a, b, c]
        // Bar 5: A and B are cut, C is not under the playhead.
        let cut = mix.cut(atBar: 5, only: nil) { _ in 1 }
        XCTAssertEqual(cut.count, 2)
        XCTAssertEqual(mix.lanes.map(\.clips.count), [2, 2, 1])
        XCTAssertEqual(mix.lanes[1].clips[1].at, 5)
        // Only the clips named: C at bar 7.
        let only = mix.cut(atBar: 7, only: [mix.lanes[2].clips[0].id, mix.lanes[0].clips[1].id]) { _ in 1 }
        XCTAssertEqual(only.count, 2)
        XCTAssertEqual(mix.lanes.map(\.clips.count), [3, 2, 2])
        // Nowhere to cut: nothing changes.
        XCTAssertEqual(mix.cut(atBar: 50, only: nil) { _ in 1 }, [])
    }
}
