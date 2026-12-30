# QuickLyrics

## 紹介動画

https://github.com/user-attachments/assets/c59587db-eae7-4750-9e01-0449714093a2

A tiny native macOS floating single-line lyric overlay for the Spotify desktop client. It is independent of QuickFocus. The menu bar music note controls settings. Default is 16pt macOS system regular type, smoked-gray translucent glass-like capsule (25% opacity by default, adjustable from the Japanese menu, including 0% for no background), mouse-through, left-aligned at the physical lower edge of QuickFocus’s corner. It follows the visible timer’s display when available and otherwise uses the primary display. Long lines extend rightward; the old line slides up and the new one slides in from below (0.24 seconds, or fade with Reduce Motion). Paused, stopped, empty, unmatched and instrumental states hide the overlay.

## Install / rebuild

```sh
bash scripts/install.sh
swift test
```

Launch Spotify's desktop application and play a song. If macOS requests Automation access, allow QuickLyrics to control Spotify; the app only reads playback metadata. If denied: System Settings → Privacy & Security → Automation → QuickLyrics → Spotify, then select 再接続・再取得 from the music note. No Spotify API token or credential is necessary. Spotify Web Player is unsupported.

The text-only synchronized lyric service LRCLIB matches title, artist, album and duration (rejecting wrong-duration versions), with search fallback. Availability varies; no guaranteed lyric coverage or word timing. For localized Japanese artist names, a conservative fallback requires matching title, album and duration with an unambiguous artist. Playback stays local, and only song metadata is sent to LRCLIB for lookup. Import a legitimately obtained UTF-8 timestamped `.lrc` from the menu as an alternative. No audio is processed or streamed by QuickLyrics. The app supports timing offset, font size, animated preview, manual retry, and optional launch at login. Sync is at line granularity, not word granularity. The line starts its entrance 0.30 seconds before its LRC timestamp by default; The font size (11–21 pt) and effective lyric lead are directly selectable in submenus, just like background opacity. The lead menu offers 0.10-second increments from −1.00 to +1.00 seconds, plus ±1.50, ±2.00, ±3.00 and ±5.00 seconds. Select +0.30 seconds (標準) to restore the default; negative values delay the lyrics. An existing custom value remains selectable.

## References

- [Cante](https://github.com/squiter/cante), MIT, examined Spotify scripting and LRCLIB duration matching. Its license is included as a reference.
- [LyricGlow](https://github.com/ateymoori/lyricglow), MIT, adaptive Spotify polling and playback-position interpolation architecture.
- Local QuickFocus's app-bundle / installation pattern and minimal interface.

Original Swift implementation; no copied lyrics or bundled song data. The included tests use invented fixture text only.
