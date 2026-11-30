// SPDX-License-Identifier: MIT
import CoreAudio
import Foundation
import IOKit.hid

@_silgen_name("is_spotify_process") func isSpotify(_ pid: pid_t) -> Int32
@_silgen_name("open_keychron") func openKeychron(_ vendor: UInt16, _ product: UInt16) -> IOHIDDevice?
@_silgen_name("keychron_brightness") func brightness(_ device: IOHIDDevice, _ value: UInt8) -> Int32

@_silgen_name("keychron_color") func setColor(_ device: IOHIDDevice, _ hue: UInt8, _ saturation: UInt8) -> Int32

struct AudioError: Error, CustomStringConvertible {
    let operation: String
    let status: OSStatus
    var description: String { "\(operation) failed (\(status))" }
}

func require(_ status: OSStatus, _ operation: String) throws {
    if status != noErr { throw AudioError(operation: operation, status: status) }
}

func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                               mElement: kAudioObjectPropertyElementMain)
}

func spotifyProcesses() throws -> [AudioObjectID] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var property = address(kAudioHardwarePropertyProcessObjectList)
    var size: UInt32 = 0
    try require(AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size), "List audio processes")
    var objects = Array(repeating: AudioObjectID(0), count: Int(size) / MemoryLayout<AudioObjectID>.size)
    try objects.withUnsafeMutableBytes {
        try require(AudioObjectGetPropertyData(system, &property, 0, nil, &size, $0.baseAddress!), "Read audio processes")
    }
    return objects.filter {
        var pid: pid_t = 0
        var bytes = UInt32(MemoryLayout<pid_t>.size)
        var processProperty = address(kAudioProcessPropertyPID)
        return AudioObjectGetPropertyData($0, &processProperty, 0, nil, &bytes, &pid) == noErr && isSpotify(pid) != 0
    }
}

final class Pulse {
    static let updatesPerSecond = 33
    private static let minimumHitSpacing = max(1, Int((settings.hitSpacingMs * Double(updatesPerSecond) / 1000).rounded()))
    private static let accentHold = Int((settings.hitHoldMs * Double(updatesPerSecond) / 1000).rounded())
    static let restingBrightness = Float(settings.restingBrightness)
    static let brightnessRange = Float(settings.peakBrightness - settings.restingBrightness)
    private static let peakDecay = Float(pow(0.5, 1 / (settings.strengthMemorySeconds * Double(updatesPerSecond))))
    private var lowPass: Float = 0
    private var bass: Float = 0
    private var bassEnergy: Float = 0
    private var energy: Float = 0
    private var samples = 0
    private var floor: Float = 0.01
    private var recentBass: Float = 0.01
    private var recentPeakExcess: Float = 0.08
    private var accent: Float = 0
    private var glow: Float = 0
    private var ticksSinceHit = minimumHitSpacing
    private var smoothedBrightness = Float(settings.stopBrightness)
    private var level: UInt8 = 255
    private var colorLift: Float = 0
    private(set) var peak: Float = 0
    private(set) var writes = 0
    private(set) var hits = 0

    func update(low: Float, full: Float) -> (UInt8, Float)? {
        peak = max(peak, full)
        let rising = low > recentBass * settings.onsetRatio
        let prominent = low > max(floor * settings.prominenceRatio, settings.noiseFloor)
        // Scale each hit against the strongest bass above the local baseline.
        let excess = max(0, low - floor)
        recentPeakExcess = max(excess, recentPeakExcess * Self.peakDecay)
        let strength = min(1, excess / max(recentPeakExcess, floor, 0.006))
        floor += 0.035 * (max(low, 0.003) - floor)
        recentBass += 0.32 * (low - recentBass)
        ticksSinceHit = min(ticksSinceHit + 1, Self.minimumHitSpacing)

        if rising, prominent, ticksSinceHit >= Self.minimumHitSpacing {
            accent = settings.minimumHitStrength + (1 - settings.minimumHitStrength) * strength
            ticksSinceHit = 0
            hits += 1
        } else if ticksSinceHit < Self.accentHold {
            accent = max(accent, settings.minimumHitStrength + (1 - settings.minimumHitStrength) * strength)
        } else {
            accent *= settings.decay
        }

        // Ease into bass hits and let the light drift back to a steady glow.
        glow += (accent > glow ? settings.attack : settings.release) * (accent - glow)
        let desired = Self.restingBrightness + Self.brightnessRange * glow
        let step = 0.54 * (desired - smoothedBrightness)
        smoothedBrightness += max(-settings.maxFallPerTick, min(settings.maxRisePerTick, step))
        let target = UInt8(smoothedBrightness.rounded())
        let lift = Self.brightnessRange == 0 ? glow : (Float(target) - Self.restingBrightness) / Self.brightnessRange
        let color = max(0, min(1, min(lift, glow) / 0.72))
        let amount: Float = color < 0.03 ? 0 : color
        let brightnessChanged = target != level
            && (abs(Int(target) - Int(level)) >= 3 || target == UInt8(Self.restingBrightness))
        let colorChanged = abs(amount - colorLift) >= 0.04 || (amount == 0 && colorLift != 0)
        guard brightnessChanged || colorChanged else { return nil }
        level = target
        colorLift = amount
        writes += 1
        return (target, amount)
    }

    func consume(_ buffers: UnsafePointer<AudioBufferList>, framesPerUpdate: Int,
                 bassCoefficient: Float, output: (UInt8, Float) -> Void) {
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffers)) {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let channels = max(1, Int(buffer.mNumberChannels))
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            for index in stride(from: 0, to: count, by: channels) {
                let sample = data[index]
                lowPass += bassCoefficient * (sample - lowPass)
                bass += bassCoefficient * (lowPass - bass)
                bassEnergy += bass * bass
                energy += sample * sample
                samples += 1
                guard samples >= framesPerUpdate else { continue }
                let low = sqrt(bassEnergy / Float(samples))
                let full = sqrt(energy / Float(samples))
                if let (level, amount) = update(low: low, full: full) { output(level, amount) }
                bassEnergy = 0
                energy = 0
                samples = 0
            }
        }
    }
}

func run(test: Bool) throws {
    let processes = try spotifyProcesses()
    guard !processes.isEmpty else { throw AudioError(operation: "Find Spotify audio. Start a song first", status: -1) }
    guard let keyboard = openKeychron(settings.keyboardVendorID, settings.keyboardProductID) else { throw AudioError(operation: "Open Keychron Q1 over USB", status: -1) }
    let description = CATapDescription(stereoMixdownOfProcesses: processes)
    description.isPrivate = true
    description.muteBehavior = .unmuted
    var tap = AudioObjectID(0)
    try require(AudioHardwareCreateProcessTap(description, &tap), "Create Spotify audio tap")
    defer { AudioHardwareDestroyProcessTap(tap) }

    var format = AudioStreamBasicDescription()
    var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    var formatProperty = address(kAudioTapPropertyFormat)
    try require(AudioObjectGetPropertyData(tap, &formatProperty, 0, nil, &formatSize, &format), "Read tap format")
    guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
          format.mBitsPerChannel == 32, format.mSampleRate > 0 else {
        throw AudioError(operation: "Unsupported audio format", status: -1)
    }
    let deviceProperties: [String: Any] = [
        kAudioAggregateDeviceNameKey: "Keychron Spotify Visualizer",
        kAudioAggregateDeviceUIDKey: UUID().uuidString,
        kAudioAggregateDeviceIsPrivateKey: true,
        kAudioAggregateDeviceTapAutoStartKey: true,
        kAudioAggregateDeviceTapListKey: [
            [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
        ]
    ]
    var device = AudioObjectID(0)
    try require(AudioHardwareCreateAggregateDevice(deviceProperties as CFDictionary, &device), "Create private audio input")
    defer { AudioHardwareDestroyAggregateDevice(device) }

    let pulse = Pulse()
    let captureQueue = DispatchQueue(label: "keychron.audio.capture")
    let outputQueue = DispatchQueue(label: "keychron.hid")
    var palette = TrackPalette.read()
    var lastColor: Color?
    var currentLift: Float = 0
    func renderColor() {
        guard let color = palette?.color(at: currentLift), color != lastColor else { return }
        if setColor(keyboard, color.hue, color.saturation) != 0 { lastColor = color }
    }
    let paletteTimer = DispatchSource.makeTimerSource(queue: outputQueue)
    paletteTimer.schedule(deadline: .now(), repeating: .milliseconds(250), leeway: .milliseconds(60))
    paletteTimer.setEventHandler {
        if let updated = TrackPalette.read(), updated != palette {
            palette = updated
            lastColor = nil
        }
        renderColor()
    }
    paletteTimer.resume()
    defer { paletteTimer.cancel() }

    let frames = max(1, Int(format.mSampleRate / Double(Pulse.updatesPerSecond)))
    let coefficient = Float(1 - exp(-2 * .pi * settings.bassCutoffHz / format.mSampleRate))
    var io: AudioDeviceIOProcID?
    try require(AudioDeviceCreateIOProcIDWithBlock(&io, device, captureQueue) { _, input, _, _, _ in
        pulse.consume(input, framesPerUpdate: frames, bassCoefficient: coefficient) { target, lift in
            outputQueue.async {
                currentLift = lift
                renderColor()
                _ = brightness(keyboard, target)
            }
        }
    }, "Register audio callback")
    defer { if let io { AudioDeviceDestroyIOProcID(device, io) } }
    guard let io else { throw AudioError(operation: "Register audio callback", status: -1) }
    try require(AudioDeviceStart(device, io), "Start Spotify audio capture")
    print("Listening to Spotify. Press Control-C to stop.")
    fflush(stdout)

    let stopped = DispatchSemaphore(value: 0)
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    let signals = [SIGINT, SIGTERM].map { number in
        let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
        source.setEventHandler { stopped.signal() }
        source.resume()
        return source
    }
    withExtendedLifetime(signals) {
        if test { _ = stopped.wait(timeout: .now() + 8) } else { stopped.wait() }
    }
    AudioDeviceStop(device, io)
    captureQueue.sync {}
    paletteTimer.cancel()
    outputQueue.sync {
        if let resting = (TrackPalette.read() ?? palette)?.resting {
            _ = setColor(keyboard, resting.hue, resting.saturation)
        }
        _ = brightness(keyboard, settings.stopBrightness)
    }
    if test {
        print("Spotify audio peak: \(pulse.peak). Bass accents: \(pulse.hits). Brightness changes: \(pulse.writes).")
        if pulse.peak < 0.001 || pulse.writes < 2 {
            throw AudioError(operation: "No usable Spotify audio. Check playback and macOS audio capture permission", status: -1)
        }
    }
}

@main
enum BeatVisualizer {
    static func main() {
        handleSettingsArguments()
        do {
            try run(test: CommandLine.arguments.contains("--test"))
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
    }
}
