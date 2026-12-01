import XCTest
@testable import SetlistCore

final class MixerKeymapTests: XCTestCase {
    func testEveryPresetCutsAndNeverUsesAComboTwice() {
        for keymap in MixerKeymap.allCases {
            XCTAssertNotNil(keymap.combo(for: .cut), keymap.rawValue)
            XCTAssertNotNil(keymap.combo(for: .playPause), keymap.rawValue)
            let combos = MixerAction.allCases.compactMap { keymap.combo(for: $0) }
            XCTAssertEqual(Set(combos).count, combos.count, "\(keymap.rawValue) uses a combo twice")
        }
    }

    func testTheWellKnownCuts() {
        XCTAssertEqual(MixerKeymap.capcut.combo(for: .cut)?.display, "⌘B")
        XCTAssertEqual(MixerKeymap.ableton.combo(for: .cut)?.display, "⌘E")
        XCTAssertEqual(MixerKeymap.audacity.combo(for: .cut)?.display, "⌘I")
        XCTAssertEqual(MixerKeymap.logic.combo(for: .cut)?.display, "⌘T")
        // CapCut's Q and W: delete what is left or right of the playhead.
        XCTAssertEqual(MixerKeymap.capcut.combo(for: .trimStart)?.display, "Q")
        XCTAssertEqual(MixerKeymap.capcut.combo(for: .trimEnd)?.display, "W")
        // Snapping on and off: N in CapCut, ⌘4 in Live, ⌘G in Logic.
        XCTAssertEqual(MixerKeymap.capcut.combo(for: .toggleSnap)?.display, "N")
        XCTAssertEqual(MixerKeymap.ableton.combo(for: .toggleSnap)?.display, "⌘4")
        XCTAssertEqual(MixerKeymap.logic.combo(for: .toggleSnap)?.display, "⌘G")
    }

    func testDisplay() {
        XCTAssertEqual(KeyCombo("z", [.shift]).display, "⇧Z")
        XCTAssertEqual(KeyCombo("m", [.control]).display, "⌃M")
        XCTAssertEqual(KeyCombo("delete").display, "⌫")
        XCTAssertEqual(KeyCombo("space").display, "Space")
        XCTAssertEqual(KeyCombo("right", [.command]).display, "⌘→")
    }
}
