// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "QuickLyrics", platforms: [.macOS(.v13)], products: [.executable(name: "QuickLyrics", targets: ["QuickLyrics"])], targets: [.target(name: "LyricsCore"), .executableTarget(name: "QuickLyrics", dependencies: ["LyricsCore"]), .testTarget(name: "LyricsCoreTests", dependencies: ["LyricsCore"])])
