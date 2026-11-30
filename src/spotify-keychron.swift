// SPDX-License-Identifier: MIT
import AppKit
import Foundation
import ImageIO

struct Color {
    let hue: Int
    let saturation: Int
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
    guard weights.reduce(0, +) > 10 else { return Color(hue: 0, saturation: 0) }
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
    return Color(hue: Int((hue * 255).rounded()), saturation: Int((saturation * 255).rounded()))
}

func artworkURL() -> String? {
    guard !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty else { return nil }
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", """
        with timeout of 4 seconds
            tell application id "com.spotify.client"
                if player state is playing then return artwork url of current track
            end tell
        end timeout
        """]
    process.standardOutput = pipe
    do { try process.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
}

func apply(_ color: Color, keyboard: URL) -> Bool {
    let process = Process()
    process.executableURL = keyboard
    process.arguments = [String(color.hue), String(color.saturation)]
    do { try process.run() } catch { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}

guard CommandLine.arguments.count >= 2 else {
    print("Usage: spotify-keychron /path/to/keychron-color [--once]")
    exit(2)
}
let keyboard = URL(fileURLWithPath: CommandLine.arguments[1])
let once = CommandLine.arguments.contains("--once")
let configuration = URLSessionConfiguration.ephemeral
configuration.timeoutIntervalForRequest = 8
configuration.timeoutIntervalForResource = 10
let session = URLSession(configuration: configuration)
var appliedArtwork: String?
repeat {
    if let address = artworkURL(), address != appliedArtwork,
       let url = URL(string: address), url.scheme == "https", url.host == "i.scdn.co",
       let (data, response) = try? await session.data(from: url),
       (response as? HTTPURLResponse)?.statusCode == 200,
       let color = coverColor(data), apply(color, keyboard: keyboard) {
        appliedArtwork = address
        print("Keychron artwork color applied (hue \(color.hue), saturation \(color.saturation)).")
        fflush(stdout)
    }
    if once { exit(appliedArtwork == nil ? 1 : 0) }
    try? await Task.sleep(nanoseconds: 4_000_000_000)
} while true
