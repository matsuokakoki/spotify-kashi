import Foundation

public struct Line: Codable, Equatable, Sendable {
    public let time: Double
    public let text: String
    public init(_ time: Double, _ text: String) { self.time = time; self.text = text }
}

public enum LRC {
    public static func parse(_ raw: String) -> [Line] {
        let timing = try! NSRegularExpression(pattern: #"\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]"#)
        let offsetPattern = try! NSRegularExpression(pattern: #"(?i)\[offset:([+-]?\d+)\]"#)
        let original = raw as NSString
        let offset: Double = offsetPattern.firstMatch(in: raw, range: NSRange(location: 0, length: original.length)).flatMap { Double(original.substring(with: $0.range(at: 1))) } ?? 0
        var entries: [Line] = []
        for row in raw.components(separatedBy: .newlines) {
            let ns = row as NSString
            let matches = timing.matches(in: row, range: NSRange(location: 0, length: ns.length))
            guard let last = matches.last else { continue }
            let content = ns.substring(from: NSMaxRange(last.range)).trimmingCharacters(in: .whitespacesAndNewlines)
            for m in matches {
                guard let min = Double(ns.substring(with: m.range(at: 1))), let sec = Double(ns.substring(with: m.range(at: 2))), sec < 60 else { continue }
                let f = m.range(at: 3).location == NSNotFound ? "0" : ns.substring(with: m.range(at: 3))
                let fraction = Double("0." + f) ?? 0
                entries.append(Line(max(0, min * 60 + sec + fraction - offset / 1000), content))
            }
        }
        // Preserve order for equal timestamps; duplicate simultaneous lines remain one line.
        return entries.enumerated().sorted { a, b in a.element.time == b.element.time ? a.offset < b.offset : a.element.time < b.element.time }.map(\.element)
    }
    public static func current(_ lines: [Line], at position: Double) -> Line? {
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if lines[mid].time <= position { lo = mid + 1 } else { hi = mid }
        }
        return lo > 0 ? lines[lo - 1] : nil
    }
}

/// The next timestamp is selected slightly ahead of playback so its entrance
/// transition can finish before the singer starts. Positive trim is earlier.
public enum LyricTiming {
    public static let defaultLead = 0.30
    public static func lookupPosition(playback: Double, trim: Double = 0) -> Double {
        playback + defaultLead + trim
    }
}

public struct Track: Equatable, Hashable, Sendable {
    public let id: String, title: String, artist: String, album: String
    public let duration: Double
    public init(id: String, title: String, artist: String, album: String, duration: Double) { self.id = id; self.title = title; self.artist = artist; self.album = album; self.duration = duration }
}

public struct Candidate: Decodable, Sendable {
    public let trackName: String?, artistName: String?, albumName: String?, duration: Double?, syncedLyrics: String?, instrumental: Bool?
    public init(trackName: String?, artistName: String?, albumName: String?, duration: Double?, syncedLyrics: String?, instrumental: Bool? = nil) { self.trackName = trackName; self.artistName = artistName; self.albumName = albumName; self.duration = duration; self.syncedLyrics = syncedLyrics; self.instrumental = instrumental }
}
public enum Match {
    static func normalized(_ str: String) -> String { str.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX")).components(separatedBy: CharacterSet.alphanumerics.inverted).joined() }
    // Spotify may use localized katakana rather than the original artist name.
    // Only allow a fallback when title + album + duration agree and the artist
    // is unique among eligible results. Never choose an ambiguous cover.
    public static func hasLocalizedArtist(_ name: String) -> Bool {
        name.unicodeScalars.contains { (0x3040...0x30FF).contains(Int($0.value)) }
    }
    public static func chooseLocalizedArtist(_ candidates: [Candidate], for track: Track) -> Candidate? {
        guard hasLocalizedArtist(track.artist), !normalized(track.album).isEmpty else { return nil }
        let eligible = candidates.filter { c in
            guard let title = c.trackName, let album = c.albumName, let artist = c.artistName,
                  !normalized(artist).isEmpty, let d = c.duration, d.isFinite,
                  abs(d - track.duration) <= 2, c.instrumental != true,
                  let raw = c.syncedLyrics, LRC.parse(raw).contains(where: { !$0.text.isEmpty }) else { return false }
            return normalized(title) == normalized(track.title) && normalized(album) == normalized(track.album)
        }
        guard Set(eligible.compactMap { $0.artistName.map(normalized) }).count == 1 else { return nil }
        return eligible.min { abs(($0.duration ?? 0) - track.duration) < abs(($1.duration ?? 0) - track.duration) }
    }
    public static func choose(_ candidates: [Candidate], for track: Track) -> Candidate? {
        let title = normalized(track.title), artist = normalized(track.artist), album = normalized(track.album)
        return candidates.filter { c in
            guard let t = c.trackName, let a = c.artistName, let d = c.duration, d.isFinite, abs(d-track.duration) <= 5, c.instrumental != true, let l = c.syncedLyrics, LRC.parse(l).contains(where: { !$0.text.isEmpty }) else { return false }
            return normalized(t) == title && normalized(a) == artist
        }.min { a,b in
            let score: (Candidate) -> Double = { c in abs((c.duration ?? 0)-track.duration) + (normalized(c.albumName ?? "") == album ? 0 : 3) }
            return score(a) < score(b)
        }
    }
}
