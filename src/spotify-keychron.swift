// SPDX-License-Identifier: MIT
import AppKit
import Foundation
import ImageIO

struct NowPlaying: Equatable {
    let uri: String
    let artwork: String

    var embedURL: URL? {
        let parts = uri.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "spotify",
              ["track", "episode"].contains(parts[1]),
              parts[2].utf8.count == 22,
              parts[2].utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) })
        else { return nil }
        return URL(string: "https://open.spotify.com/embed/\(parts[1])/\(parts[2])")
    }
}

func spotifyBackground(_ data: Data) -> TrackPalette? {
    guard let html = String(data: data, encoding: .utf8),
          let start = html.range(of: #"<script\b[^>]*\bid=["']__NEXT_DATA__["'][^>]*>"#, options: .regularExpression),
          let end = html.range(of: "</script>", range: start.upperBound..<html.endIndex),
          let json = try? JSONSerialization.jsonObject(with: Data(html[start.upperBound..<end.lowerBound].utf8)),
          let root = json as? [String: Any],
          let identity = ["props", "pageProps", "state", "data", "entity", "visualIdentity"]
            .reduce(Optional(root), { $0?[$1] as? [String: Any] }) else { return nil }

    let base = backdropColor(identity["backgroundBase"])
    let tinted = backdropColor(identity["backgroundTintedBase"])
    if let base, let tinted {
        // The more saturated tint preserves the same hue on the keyboard LEDs.
        if settings.maximumHueShiftDegrees == 0, base.hueOffset(to: tinted) == 0,
           tinted.saturation > base.saturation {
            return TrackPalette(resting: tinted)
        }
        return TrackPalette(resting: base, accent: tinted)
    }
    return (base ?? tinted).map { TrackPalette(resting: $0) }
}

func backdropColor(_ value: Any?) -> Color? {
    guard let base = value as? [String: Any],
          let red = base["red"] as? Int, (0...255).contains(red),
          let green = base["green"] as? Int, (0...255).contains(green),
          let blue = base["blue"] as? Int, (0...255).contains(blue),
          max(red, green, blue) - min(red, green, blue) >= 6 else { return nil }
    let color = NSColor(deviceRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
    guard color.saturationComponent >= settings.neutralSaturationThreshold else { return nil }
    return Color(hue: UInt8((color.hueComponent * 255).rounded()),
                 saturation: max(settings.minimumSaturation, UInt8((color.saturationComponent * 255).rounded())))
}

func coverColor(_ data: Data) -> Color? {
    let size = 48
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size
          ] as CFDictionary),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let binCount = 24
    var weights = Array(repeating: 0.0, count: binCount)
    var samples: [(hue: Double, saturation: Double, weight: Double, bin: Int)] = []
    for offset in stride(from: 0, to: size * size * 4, by: 4) {
        let channels = (0..<3).map { CGFloat(pixels[offset + $0]) / 255 }
        let color = NSColor(srgbRed: channels[0], green: channels[1], blue: channels[2], alpha: 1)
            .usingColorSpace(.deviceRGB)!
        let hue = Double(color.hueComponent)
        let saturation = Double(color.saturationComponent)
        let value = Double(color.brightnessComponent)
        guard saturation > 0.14, value > 0.12 else { continue }
        let weight = saturation * saturation * value
        let bin = Int(hue * Double(binCount)) % binCount
        weights[bin] += weight
        samples.append((hue, saturation, weight, bin))
    }
    guard weights.reduce(0, +) > 4 else { return nil }
    func neighbors(_ bin: Int) -> [Int] {
        [(bin + binCount - 1) % binCount, bin, (bin + 1) % binCount]
    }
    let best = weights.indices.max { a, b in
        neighbors(a).map { weights[$0] }.reduce(0, +) < neighbors(b).map { weights[$0] }.reduce(0, +)
    }!
    let selected = samples.filter { neighbors(best).contains($0.bin) }
    let x = selected.reduce(0.0) { $0 + cos(2 * .pi * $1.hue) * $1.weight }
    let y = selected.reduce(0.0) { $0 + sin(2 * .pi * $1.hue) * $1.weight }
    let hue = (atan2(y, x) / (2 * .pi) + 1).truncatingRemainder(dividingBy: 1)
    let saturation = selected.reduce(0.0) { $0 + $1.saturation * $1.weight } / selected.reduce(0.0) { $0 + $1.weight }
    return Color(hue: UInt8((hue * 255).rounded()), saturation: max(settings.minimumSaturation, UInt8((saturation * 255).rounded())))
}

func nowPlaying() -> NowPlaying? {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty else { return nil }
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", """
        with timeout of 4 seconds
            tell application id "com.spotify.client"
                if player state is not playing then return ""
                set trackID to id of current track
                set coverURL to ""
                try
                    set coverURL to artwork url of current track as text
                end try
                return trackID & linefeed & coverURL
            end tell
        end timeout
        """]
    process.standardOutput = pipe
    do { try process.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    guard let output = String(data: data, encoding: .utf8) else { return nil }
    let fields = output.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
    guard fields.count == 2, !fields[0].isEmpty else { return nil }
    return NowPlaying(uri: String(fields[0]), artwork: fields[1].trimmingCharacters(in: .whitespacesAndNewlines))
}

func apply(_ color: Color, keyboard: URL) -> Bool {
    let process = Process()
    process.executableURL = keyboard
    process.arguments = [String(color.hue), String(color.saturation),
                         String(settings.keyboardVendorID), String(settings.keyboardProductID)]
    do { try process.run() } catch { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}

func fetch(_ url: URL, session: URLSession) async -> Data? {
    guard let (data, response) = try? await session.data(from: url),
          (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return data
}

func palette(for track: NowPlaying, session: URLSession) async -> (TrackPalette, String) {
    if settings.colorSource == .fixed { return (TrackPalette(resting: settings.fallbackColor), "fixed color") }
    var backdrop: TrackPalette?
    if settings.colorSource == .spotify, let url = track.embedURL, let data = await fetch(url, session: session) {
        backdrop = spotifyBackground(data)
        if let backdrop, !settings.matchArtwork || !backdrop.hasDistantShades { return (backdrop, "Spotify background") }
    }
    if let url = URL(string: track.artwork), url.scheme == "https", url.host == "i.scdn.co",
       let data = await fetch(url, session: session), let art = coverColor(data) {
        if let backdrop { return (backdrop.matchingArtwork(art), "artwork-matched Spotify background") }
        return (TrackPalette(resting: art), "artwork accent")
    }
    if let backdrop { return (backdrop, "Spotify background") }
    return (TrackPalette(resting: settings.fallbackColor), "fallback")
}

@main
enum ArtworkSync {
    static func main() async {
        handleSettingsArguments()
        guard CommandLine.arguments.count >= 2 else {
            print("Usage: spotify-keychron /path/to/keychron-color [--once]")
            exit(2)
        }
        let keyboard = URL(fileURLWithPath: CommandLine.arguments[1])
        let once = CommandLine.arguments.contains("--once")
        let power: KeyboardPower? = once ? nil : KeyboardPower(
            queue: DispatchQueue(label: "keychron.power"),
            onSleep: {
                if let device = openConfiguredKeyboard() { _ = brightness(device, 0) }
            },
            onWake: {
                if let device = openConfiguredKeyboard() { _ = brightness(device, settings.stopBrightness) }
            })
        defer { withExtendedLifetime(power) {} }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 10
        let session = URLSession(configuration: configuration)
        var appliedTrack: NowPlaying?
        var resolvedTrack: NowPlaying?
        var resolvedPalette: (TrackPalette, String)?
        repeat {
            if let track = nowPlaying(), track != appliedTrack {
                if track != resolvedTrack {
                    resolvedPalette = await palette(for: track, session: session)
                    resolvedTrack = track
                }
                if let (palette, source) = resolvedPalette, apply(palette.resting, keyboard: keyboard) {
                    do {
                        try palette.write()
                    } catch {
                        FileHandle.standardError.write(Data("Could not publish track palette: \(error)\n".utf8))
                        if once { exit(1) }
                        try? await Task.sleep(nanoseconds: UInt64(settings.artworkPollSeconds * 1_000_000_000))
                        continue
                    }
                    appliedTrack = track
                    print("Keychron \(source) applied (resting \(palette.resting.hue)/\(palette.resting.saturation), accent \(palette.accent.hue)/\(palette.accent.saturation)).")
                    fflush(stdout)
                }
            }
            if once { exit(appliedTrack == nil ? 1 : 0) }
            try? await Task.sleep(nanoseconds: UInt64(settings.artworkPollSeconds * 1_000_000_000))
        } while true
    }
}
