import XCTest
@testable import LyricsCore
final class LyricsTests: XCTestCase {
    func testLeadTimeAndManualTrim() {
        let lines = [Line(0, "First"), Line(10, "Next")]
        XCTAssertEqual(LRC.current(lines, at: LyricTiming.lookupPosition(playback: 9.69))?.text, "First")
        XCTAssertEqual(LRC.current(lines, at: LyricTiming.lookupPosition(playback: 9.70))?.text, "Next")
        XCTAssertEqual(LRC.current(lines, at: LyricTiming.lookupPosition(playback: 9.55, trim: 0.16))?.text, "Next")
        XCTAssertEqual(LRC.current(lines, at: LyricTiming.lookupPosition(playback: 9.75, trim: -0.10))?.text, "First")
    }
    func testParsingAndSeeking() {
        let l = LRC.parse("[ar:Demo]\n[00:02.00][00:08.50]First example\n[00:04.123]Second example\n[00:06.00]\n[offset:100]")
        XCTAssertEqual(l.map(\.text), ["First example", "Second example", "", "First example"])
        XCTAssertNil(LRC.current(l, at: 1))
        XCTAssertEqual(LRC.current(l, at: 2)?.text, "First example")
        XCTAssertEqual(LRC.current(l, at: 5)?.text, "Second example")
        XCTAssertEqual(LRC.current(l, at: 7)?.text, "")
        XCTAssertEqual(LRC.current(l, at: 9)?.text, "First example")
        XCTAssertEqual(LRC.current(l, at: 3)?.text, "First example")
    }
    func testLocalizedArtistMatchingRejectsAmbiguity() {
        let track = Track(id: "test", title: "Example", artist: "テスト", album: "Studio", duration: 180)
        let original = Candidate(trackName: "Example", artistName: "Test", albumName: "Studio", duration: 180, syncedLyrics: "[00:00.00]Example")
        let other = Candidate(trackName: "Example", artistName: "Another", albumName: "Studio", duration: 180, syncedLyrics: "[00:00.00]Example")
        XCTAssertNotNil(Match.chooseLocalizedArtist([original], for: track))
        XCTAssertNil(Match.chooseLocalizedArtist([original, other], for: track))
        XCTAssertNil(Match.chooseLocalizedArtist([other], for: Track(id: "t", title: "Example", artist: "Test", album: "Studio", duration: 180)))
    }
    func testMatchRejectsWrongVersion() {
        let t = Track(id: "demo", title: "Example", artist: "Test", album: "Studio", duration: 180)
        let bad = Candidate(trackName: "Example", artistName: "Test", albumName: "Live", duration: 220, syncedLyrics: "[00:00.00]Demo")
        let good = Candidate(trackName: "Example", artistName: "Test", albumName: "Studio", duration: 181, syncedLyrics: "[00:00.00]Demo")
        XCTAssertNil(Match.choose([bad], for: t))
        XCTAssertEqual(Match.choose([bad,good], for: t)?.albumName, "Studio")
    }
    func testJapaneseAndMalformedInput() {
        let l = LRC.parse("[00:00.01]表示テスト\n[00:99.00]invalid\n[ar:Artist]")
        XCTAssertEqual(l, [Line(0.01, "表示テスト")])
    }
}
