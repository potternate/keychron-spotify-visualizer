// SPDX-License-Identifier: MIT
import Foundation

struct Color: Codable, Equatable {
    let hue: UInt8
    let saturation: UInt8

    func hueOffset(to other: Color) -> Int {
        (Int(other.hue) - Int(hue) + 384) % 256 - 128
    }
}

struct TrackPalette: Codable, Equatable {
    let resting: Color
    let accent: Color

    init(resting: Color, accent: Color? = nil) {
        self.resting = resting
        self.accent = accent ?? resting
    }

    static let file = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        .appendingPathComponent("Library/Application Support/Spotify Keychron/track-palette.json")

    func write() throws {
        try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    }

    static func read() -> TrackPalette? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static let maxHueShift = Int((settings.maximumHueShiftDegrees * 256 / 360).rounded())

    var hasDistantShades: Bool { abs(resting.hueOffset(to: accent)) > 10 }

    func matchingArtwork(_ art: Color) -> TrackPalette {
        if abs(art.hueOffset(to: accent)) < abs(art.hueOffset(to: resting)) {
            return TrackPalette(resting: accent, accent: resting)
        }
        return self
    }

    func color(at strength: Float) -> Color {
        guard settings.maximumHueShiftDegrees > 0 else { return resting }
        let delta = resting.hueOffset(to: accent)
        let fraction = min(1, Float(Self.maxHueShift) / Float(max(1, abs(delta))))
        let amount = min(1, max(0, strength)) * fraction
        let hue = Int(resting.hue) + Int((Float(delta) * amount).rounded())
        let saturation = Float(resting.saturation) + Float(Int(accent.saturation) - Int(resting.saturation)) * amount
        return Color(hue: UInt8(truncatingIfNeeded: hue), saturation: UInt8(saturation.rounded()))
    }
}
