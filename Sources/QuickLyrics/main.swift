import AppKit
import Carbon
import UniformTypeIdentifiers
import SwiftUI
import ServiceManagement
import CryptoKit
import LyricsCore

struct Snapshot {
    let track: Track
    let position: Double
    let playing: Bool
}

enum ReadError: LocalizedError {
    case unavailable, denied, invalid, script(String)
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Spotifyを開いてください"
        case .denied: return "システム設定 → プライバシーとセキュリティ → オートメーションでSpotifyを許可してください"
        case .invalid: return "Spotifyの曲を待っています"
        case .script(let message): return "Spotify: \(message)"
        }
    }
}

// Use Spotify's installed scripting dictionary, not OAuth or private Spotify endpoints.
final class SpotifyReader {
    private var script: NSAppleScript?
    func read() throws -> Snapshot? {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty else { throw ReadError.unavailable }
        if script == nil {
            script = NSAppleScript(source: """
            tell application "Spotify"
                with timeout of 3 seconds
                    set stateValue to player state as text
                    if stateValue is "stopped" then return {stateValue}
                    set t to current track
                    return {stateValue, spotify url of t, name of t, artist of t, album of t, duration of t, player position}
                end timeout
            end tell
            """)
        }
        var error: NSDictionary?
        guard let result = script?.executeAndReturnError(&error), error == nil else {
            let n = (error?["NSAppleScriptErrorNumber"] as? NSNumber)?.intValue
            if n == -1743 { throw ReadError.denied }
            throw ReadError.script((error?["NSAppleScriptErrorMessage"] as? String) ?? "接続に失敗しました")
        }
        func field(_ n: Int) -> NSAppleEventDescriptor? { result.atIndex(n) }
        guard let state = field(1)?.stringValue else { throw ReadError.invalid }
        if state == "stopped" { return nil }
        guard result.numberOfItems == 7, let id = field(2)?.stringValue, let title = field(3)?.stringValue, let artist = field(4)?.stringValue, let album = field(5)?.stringValue, let duration = field(6)?.coerce(toDescriptorType: typeIEEE64BitFloatingPoint)?.doubleValue, let pos = field(7)?.coerce(toDescriptorType: typeIEEE64BitFloatingPoint)?.doubleValue, duration > 0, pos.isFinite else { throw ReadError.invalid }
        return Snapshot(track: Track(id: id, title: title, artist: artist, album: album, duration: duration / 1000), position: pos, playing: state == "playing")
    }
}

enum LyricsService {
    enum Failure: Error { case missing, http(Int) }
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("QuickLyrics", isDirectory: true)
    static func localURL(_ t: Track) -> URL {
        let hash = SHA256.hash(data: Data(t.id.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + ".lrc")
    }
    static func fetch(_ track: Track) async throws -> [Line] {
        if let raw = try? String(contentsOf: localURL(track), encoding: .utf8) {
            let lines = LRC.parse(raw)
            if !lines.isEmpty { return lines }
        }
        let base = "https://lrclib.net/api/"
        func request(_ endpoint: String, _ fields: [URLQueryItem]) async throws -> Data? {
            var components = URLComponents(string: base + endpoint)!
            components.queryItems = fields
            var req = URLRequest(url: components.url!, timeoutInterval: 12)
            req.setValue("QuickLyrics/1.0 (macOS personal lyric overlay)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { return nil }
            guard status == 200 else { throw Failure.http(status) }
            return data
        }
        let common = [URLQueryItem(name: "track_name", value: track.title), URLQueryItem(name: "artist_name", value: track.artist)]
        let exact = common + [URLQueryItem(name: "album_name", value: track.album), URLQueryItem(name: "duration", value: String(Int(track.duration.rounded())))]
        if let data = try await request("get", exact), let candidate = try? JSONDecoder().decode(Candidate.self, from: data), let match = Match.choose([candidate], for: track), let raw = match.syncedLyrics { return LRC.parse(raw) }
        try Task.checkCancellation()
        if let data = try await request("search", common), let results = try? JSONDecoder().decode([Candidate].self, from: data), let match = Match.choose(results, for: track), let raw = match.syncedLyrics { return LRC.parse(raw) }
        try Task.checkCancellation()
        if Match.hasLocalizedArtist(track.artist),
           let data = try await request("search", [URLQueryItem(name: "track_name", value: track.title)]),
           let results = try? JSONDecoder().decode([Candidate].self, from: data),
           let match = Match.chooseLocalizedArtist(results, for: track), let raw = match.syncedLyrics {
            return LRC.parse(raw)
        }
        throw Failure.missing
    }
}

final class LyricsModel: ObservableObject {
    @Published var line = ""
    @Published var fontSize: Double = 16
    @Published var backgroundOpacity: Double = 0.25
    @Published var glassWidth: Double = 20
}

// Keep the proven 1.2 text viewport. The glass-like tint is drawn *behind*
// the entire text viewport with a bounded width; it cannot mask the text.
struct LyricView: View {
    @ObservedObject var model: LyricsModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack(alignment: .leading) {
            if !model.line.isEmpty {
                Text(model.line)
                    .font(.system(size: model.fontSize, weight: .regular, design: .default))
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.95), radius: 2, x: 0, y: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(model.line)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .move(edge: .bottom).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)))
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipped()
        .animation(.easeInOut(duration: 0.24), value: model.line)
        .background(alignment: .leading) {
            if !model.line.isEmpty && model.backgroundOpacity > 0 {
                Capsule()
                    .fill(Color.black.opacity(model.backgroundOpacity))
                    .overlay(Capsule().fill(LinearGradient(colors: [.white.opacity(model.backgroundOpacity * 0.18), .clear], startPoint: .top, endPoint: .bottom)))
                    .overlay(Capsule().strokeBorder(.white.opacity(model.backgroundOpacity * 0.30), lineWidth: 0.6))
                    .frame(width: model.glassWidth)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: model.glassWidth)
            }
        }
    }
}

@MainActor final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = LyricsModel(), reader = SpotifyReader()
    var panel: NSPanel!, statusItem: NSStatusItem!, menu = NSMenu()
    var snapshot: Snapshot?, anchor = ProcessInfo.processInfo.systemUptime
    var lines: [Line] = [], task: Task<Void,Never>?, nextPoll = 0.0, retryAt = 0.0, loaded = false
    var status = "Spotifyの接続を待っています", previewUntil = 0.0
    var previewStarted = 0.0
    var timer: Timer?, enabled = true, offset = 0.0
    private var lastDiagnostic = ""
    let prefs = UserDefaults.standard
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Apply the larger type once to existing installs, without overwriting later edits.
        if !prefs.bool(forKey: "regularFontV12") {
            let prior = (prefs.object(forKey: "fontSize") as? NSNumber)?.doubleValue ?? 14
            prefs.set(min(21, max(11, prior + 2)), forKey: "fontSize")
            prefs.set(true, forKey: "regularFontV12")
        }
        prefs.register(defaults: ["fontSize": 16.0, "offset": 0.0, "enabled": true, "backgroundOpacity": 0.25])
        model.fontSize = prefs.double(forKey: "fontSize"); model.backgroundOpacity = min(1, max(0, prefs.double(forKey: "backgroundOpacity"))); offset = prefs.double(forKey: "offset"); enabled = prefs.bool(forKey: "enabled")
        panel = NSPanel(contentRect: NSRect(x: 0,y: 0,width: 24,height: 30), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1); panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false; panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: LyricView(model: model))
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "QuickLyrics")
        menu.delegate = self; menu.autoenablesItems = false; statusItem.menu = menu
        timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(timer!, forMode: .common)
        NotificationCenter.default.addObserver(self, selector: #selector(reposition), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        tick()
    }
    @objc func reposition() { if panel.isVisible { layoutPanel() } }
    func tick() {
        defer { writeDiagnostic() }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextPoll {
            nextPoll = now + 0.8
            if panel.isVisible { layoutPanel() }
            do {
                if let s = try reader.read() {
                    if s.track != snapshot?.track {
                        task?.cancel(); task = nil; lines = []; loaded = false; retryAt = 0
                    }
                    snapshot = s; anchor = ProcessInfo.processInfo.systemUptime
                    if !loaded && task == nil && anchor >= retryAt { load(s.track) }
                    nextPoll = anchor + (s.playing ? 0.8 : 2.5)
                    if loaded { status = s.playing ? "Spotify接続済み・歌詞同期中" : "Spotify 一時停止中" }
                } else { reset("Spotify 停止中", now: now) }
            } catch { reset(error.localizedDescription, now: now) }
        }
        if now < previewUntil {
            let samples = ["Your lyrics will appear here", "A new line slides into view", "Longer lines extend naturally beyond the timer"]
            show(samples[Int(max(0, now - previewStarted) / 2.1) % samples.count]); return
        }
        guard enabled, let s = snapshot, s.playing, loaded else { hide(); return }
        let playback = min(s.track.duration, s.position + max(0, ProcessInfo.processInfo.systemUptime-anchor))
        let position = LyricTiming.lookupPosition(playback: playback, trim: offset)
        guard let line = LRC.current(lines, at: position), !line.text.isEmpty else { hide(); return }
        show(line.text)
    }
    func reset(_ message: String, now: Double) {
        task?.cancel(); task = nil; snapshot = nil; lines = []; loaded = false; status = message; nextPoll = now + 3; retryAt = 0
    }
    func load(_ track: Track) {
        status = "Spotify接続済み・歌詞を取得中"
        task = Task { [weak self] in
            do {
                let result = try await LyricsService.fetch(track)
                guard let self, !Task.isCancelled, self.snapshot?.track == track else { return }
                self.lines = result; self.loaded = true; self.task = nil; self.status = "Spotify接続済み・歌詞同期中"
            } catch {
                guard let self, !Task.isCancelled, self.snapshot?.track == track else { return }
                self.task = nil
                if case LyricsService.Failure.missing = error { self.status = "Spotify接続済み・同期歌詞なし"; self.retryAt = ProcessInfo.processInfo.systemUptime + 300 }
                else { self.status = "Spotify接続済み・歌詞取得サービスに接続できません"; self.retryAt = ProcessInfo.processInfo.systemUptime + 25 }
            }
        }
    }
    // QuickFocus anchors to the physical bottom-left of its display, not the
    // Dock-adjusted visibleFrame. When its panel is visible, follow that screen.
    private func lyricScreen() -> NSScreen? {
        if let focus = NSRunningApplication.runningApplications(withBundleIdentifier: "com.quickfocus.desktop").first,
           let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
           let entry = windows.first(where: { item in
                (item[kCGWindowOwnerPID as String] as? Int32) == focus.processIdentifier &&
                (item[kCGWindowLayer as String] as? Int ?? 0) >= NSWindow.Level.statusBar.rawValue &&
                (item[kCGWindowAlpha as String] as? Double ?? 0) > 0.05 &&
                ((item[kCGWindowBounds as String] as? [String: Any])?["Width"] as? Double ?? 0) >= 300
           }), let bounds = entry[kCGWindowBounds as String] as? [String: Any],
           let x = bounds["X"] as? Double, let y = bounds["Y"] as? Double,
           let h = bounds["Height"] as? Double, let primary = NSScreen.screens.first {
            let corner = CGPoint(x: x + 1, y: primary.frame.maxY - y - h + 1)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(corner) }) { return screen }
        }
        return NSScreen.screens.first
    }
    private func layoutPanel() {
        guard let screen = lyricScreen() else { return }
        let area = screen.frame
        // A stable, click-through transparent viewport avoids clipping the
        // outgoing line when a shorter line arrives. No visible empty space.
        let width = max(72, area.width - 24)
        let height = ceil(max(26, model.fontSize + 9))
        let rect = NSRect(x: area.minX + 5, y: area.minY + 4, width: width, height: height)
        if panel.frame != rect { panel.setFrame(rect, display: true) }
        updateGlassWidth(model.line)
    }
    private func updateGlassWidth(_ line: String) {
        let font = NSFont.systemFont(ofSize: model.fontSize, weight: .regular)
        let width = min(panel.frame.width, ceil((line as NSString).size(withAttributes: [.font: font]).width + 24))
        if model.glassWidth != width { model.glassWidth = width }
    }
    // No titles, track IDs or lyric text are persisted in this diagnostic.
    private func writeDiagnostic() {
        let state = "version=1.3.2\nstatus=\(status)\nplaying=\(snapshot?.playing == true)\nloaded=\(loaded)\nlineCount=\(lines.count)\nvisible=\(panel.isVisible)\ntextPresent=\(!model.line.isEmpty)\nframe=\(Int(panel.frame.width))x\(Int(panel.frame.height))\n"
        guard state != lastDiagnostic else { return }
        lastDiagnostic = state
        let url = LyricsService.directory.appendingPathComponent("display-status.txt")
        try? FileManager.default.createDirectory(at: LyricsService.directory, withIntermediateDirectories: true)
        try? state.write(to: url, atomically: true, encoding: .utf8)
    }
    func show(_ line: String) {
        if model.line == line && panel.isVisible { return }
        layoutPanel()
        updateGlassWidth(line)
        model.line = line
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    func hide() { if panel.isVisible { panel.orderOut(nil) }; model.line = "" }
    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let info = NSMenuItem(title: status, action: nil, keyEquivalent: ""); info.isEnabled = false; menu.addItem(info)
        if let t = snapshot?.track { let song = NSMenuItem(title: "\(t.title) · \(t.artist)", action: nil, keyEquivalent: ""); song.isEnabled = false; menu.addItem(song) }
        menu.addItem(.separator())
        add("歌詞を表示", #selector(toggle), state: enabled ? .on : .off)
        add("表示をプレビュー", #selector(preview))
        add("再接続・再取得", #selector(retry))
        add("再生中の曲のLRCを読み込む…", #selector(importLRC), active: snapshot != nil)
        menu.addItem(.separator())
        let currentFont = Int(model.fontSize.rounded())
        let fontSizes = Array(Set(Array(11...21) + [currentFont])).sorted()
        addOptions("文字サイズ：\(currentFont) pt", values: fontSizes, selected: currentFont, action: #selector(setFontSize(_:))) { value in
            value == 16 ? "16 pt（標準）" : "\(value) pt"
        }
        let percent = Int((model.backgroundOpacity * 100).rounded())
        let background = NSMenuItem(title: "背景の不透明度：\(percent)%", action: nil, keyEquivalent: "")
        let levels = NSMenu()
        levels.autoenablesItems = false
        for value in [0, 5, 10, 15, 20, 25, 30, 35, 40, 50, 60, 70, 80, 90, 100] {
            let title = value == 0 ? "0%（背景なし）" : value == 25 ? "25%（おすすめ）" : "\(value)%"
            let item = NSMenuItem(title: title, action: #selector(setBackgroundOpacity(_:)), keyEquivalent: "")
            item.target = self; item.tag = value; item.state = value == percent ? .on : .off
            levels.addItem(item)
        }
        background.submenu = levels
        menu.addItem(background)
        // Tags represent tenths of the effective lead (not the stored trim).
        // Integer tags avoid floating-point equality errors in the checkmarks.
        let lead = Int(((LyricTiming.defaultLead + offset) * 10).rounded())
        let leadValues = Array(Set([-50, -30, -20, -15] + Array(-10...10) + [15, 20, 30, 50, lead])).sorted()
        addOptions(String(format: "歌詞の表示タイミング：%+.2f秒", Double(lead) / 10), values: leadValues, selected: lead, action: #selector(setLeadTime(_:))) { value in
            if value == 0 { return "0.00秒（先行なし）" }
            let label = String(format: "%+.2f秒", Double(value) / 10)
            return value == Int((LyricTiming.defaultLead * 10).rounded()) ? label + "（標準）" : label
        }
        menu.addItem(.separator())
        add("ログイン時に自動起動", #selector(login), state: SMAppService.mainApp.status == .enabled ? .on : .off)
        add("QuickLyricsを終了", #selector(quit))
    }
    func add(_ title: String, _ selector: Selector, state: NSControl.StateValue = .off, active: Bool = true) {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: ""); item.target = self; item.state = state; item.isEnabled = active; menu.addItem(item)
    }
    @objc func toggle() { enabled.toggle(); prefs.set(enabled, forKey: "enabled"); previewUntil = 0; if !enabled { hide() } }
    @objc func preview() { previewStarted = ProcessInfo.processInfo.systemUptime; previewUntil = previewStarted + 8; show("Your lyrics will appear here") }
    @objc func retry() { task?.cancel(); task = nil; loaded = false; lines = []; retryAt = 0; nextPoll = 0; tick() }
    func addOptions(_ title: String, values: [Int], selected: Int, action: Selector, label: (Int) -> String) {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let choices = NSMenu()
        choices.autoenablesItems = false
        for value in values {
            let item = NSMenuItem(title: label(value), action: action, keyEquivalent: "")
            item.target = self; item.tag = value; item.state = value == selected ? .on : .off
            choices.addItem(item)
        }
        parent.submenu = choices
        menu.addItem(parent)
    }
    @objc func setFontSize(_ sender: NSMenuItem) {
        model.fontSize = Double(sender.tag)
        prefs.set(model.fontSize, forKey: "fontSize")
        if model.line.isEmpty { preview() } else { layoutPanel() }
    }
    @objc func setBackgroundOpacity(_ sender: NSMenuItem) {
        model.backgroundOpacity = Double(sender.tag) / 100
        prefs.set(model.backgroundOpacity, forKey: "backgroundOpacity")
        if model.line.isEmpty { preview() }
    }
    @objc func setLeadTime(_ sender: NSMenuItem) {
        offset = Double(sender.tag) / 10 - LyricTiming.defaultLead
        prefs.set(offset, forKey: "offset")
    }
    @objc func login() { do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } } catch { status = "自動起動の設定：\(error.localizedDescription)" } }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func importLRC() {
        guard let track = snapshot?.track else { return }
        let picker = NSOpenPanel(); picker.allowedContentTypes = [.init(filenameExtension: "lrc")!]; picker.allowsMultipleSelection = false; picker.title = "歌詞ファイルを読み込む"; picker.prompt = "読み込む"
        NSApp.activate(ignoringOtherApps: true)
        guard picker.runModal() == .OK, let url = picker.url else { return }
        do {
            let raw = try String(contentsOf: url, encoding: .utf8)
            guard !LRC.parse(raw).isEmpty else { throw LyricsService.Failure.missing }
            try FileManager.default.createDirectory(at: LyricsService.directory, withIntermediateDirectories: true)
            try raw.write(to: LyricsService.localURL(track), atomically: true, encoding: .utf8)
            retry()
        } catch { let alert = NSAlert(); alert.messageText = "LRCを読み込めませんでした"; alert.informativeText = error.localizedDescription; alert.runModal() }
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
