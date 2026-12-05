// SPDX-License-Identifier: MIT
import Foundation

enum ColorSource: String, Codable {
    case spotify, artwork, fixed
}

struct Settings: Codable {
    var keyboardVendorID: UInt16 = 0x3434
    var keyboardProductID: UInt16 = 0x0107
    var colorSource = ColorSource.spotify
    var fallbackColor = Color(hue: 151, saturation: 162)
    var minimumSaturation: UInt8 = 112
    var neutralSaturationThreshold = 0.075
    var maximumHueShiftDegrees = 0.0
    var artworkPollSeconds = 4.0
    var matchArtwork = true

    var restingBrightness: UInt8 = 140
    var peakBrightness: UInt8 = 248
    var stopBrightness: UInt8 = 255
    var bassCutoffHz = 130.0
    var kickFocus = false
    var bassGlowStrength: Float = 0
    var hitSpacingMs = 242.0
    var hitHoldMs = 61.0
    var onsetRatio: Float = 1.23
    var prominenceRatio: Float = 1.14
    var noiseFloor: Float = 0.005
    var minimumHitStrength: Float = 0.10
    var strengthMemorySeconds = 5.24
    var attack: Float = 0.64
    var release: Float = 0.24
    var decay: Float = 0.84
    var maxRisePerTick: Float = 23
    var maxFallPerTick: Float = 13

    static var file: URL {
        if let path = ProcessInfo.processInfo.environment["KEYCHRON_CONFIG"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return TrackPalette.file.deletingLastPathComponent().appendingPathComponent("config.json")
    }

    static func defaultsJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Settings())
    }

    struct Invalid: Error, CustomStringConvertible {
        let description: String
        init(_ reason: String) { description = reason }
    }

    static func load() throws -> Settings {
        let data: Data
        do { data = try Data(contentsOf: file) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
            if ProcessInfo.processInfo.environment["KEYCHRON_CONFIG"] != nil { throw error }
            return Settings()
        }
        guard let overrides = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var merged = try JSONSerialization.jsonObject(with: defaultsJSON()) as? [String: Any] else {
            throw Invalid("Expected a JSON object")
        }
        for (key, value) in overrides {
            guard merged[key] != nil else { throw Invalid("Unknown setting \(key)") }
            merged[key] = value
        }
        let settings = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: merged))
        try settings.validate()
        return settings
    }

    private func validate() throws {
        func check<T: Comparable>(_ key: String, _ value: T, _ range: ClosedRange<T>) throws {
            if !range.contains(value) { throw Invalid("\(key) must be in \(range)") }
        }
        guard restingBrightness <= peakBrightness else { throw Invalid("restingBrightness exceeds peakBrightness") }
        try check("maximumHueShiftDegrees", maximumHueShiftDegrees, 0...180)
        try check("neutralSaturationThreshold", neutralSaturationThreshold, 0...1)
        try check("artworkPollSeconds", artworkPollSeconds, 0.5...120)
        try check("bassCutoffHz", bassCutoffHz, 20...500)
        try check("bassGlowStrength", bassGlowStrength, 0...1)
        try check("hitSpacingMs", hitSpacingMs, 30...2000)
        try check("hitHoldMs", hitHoldMs, 0...hitSpacingMs)
        try check("onsetRatio", onsetRatio, 1...5)
        try check("prominenceRatio", prominenceRatio, 1...5)
        try check("noiseFloor", noiseFloor, 0...1)
        try check("minimumHitStrength", minimumHitStrength, 0...1)
        try check("strengthMemorySeconds", strengthMemorySeconds, 0.2...120)
        try check("attack", attack, 0.01...1)
        try check("release", release, 0.01...1)
        try check("decay", decay, 0...0.999)
        try check("maxRisePerTick", maxRisePerTick, 1...255)
        try check("maxFallPerTick", maxFallPerTick, 1...255)
    }
}

// Both executables read exactly one validated snapshot at startup.
let settings: Settings = {
    do { return try Settings.load() }
    catch {
        FileHandle.standardError.write(Data("Invalid config at \(Settings.file.path): \(error)\n".utf8))
        exit(2)
    }
}()

func handleSettingsArguments() {
    if CommandLine.arguments.contains("--print-default-config") {
        do { print(String(decoding: try Settings.defaultsJSON(), as: UTF8.self)); exit(0) }
        catch { print(error); exit(1) }
    }
    _ = settings
    if CommandLine.arguments.contains("--check-config") {
        print("Valid configuration: \(Settings.file.path)")
        exit(0)
    }
}
