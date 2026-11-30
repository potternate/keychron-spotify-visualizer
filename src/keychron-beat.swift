// SPDX-License-Identifier: MIT
import CoreAudio
import Foundation
import IOKit.hid

@_silgen_name("is_spotify_process") func isSpotify(_ pid: pid_t) -> Int32
@_silgen_name("open_keychron") func openKeychron() -> IOHIDDevice?
@_silgen_name("keychron_brightness") func brightness(_ device: IOHIDDevice, _ value: UInt8) -> Int32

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
    private var bass: Float = 0
    private var bassEnergy: Float = 0
    private var energy: Float = 0
    private var samples = 0
    private var floor: Float = 0.01
    private var envelope: Float = 0
    private var level: UInt8 = 255
    private(set) var peak: Float = 0
    private(set) var writes = 0

    func consume(_ buffers: UnsafePointer<AudioBufferList>, framesPerUpdate: Int,
                 bassCoefficient: Float, output: (UInt8) -> Void) {
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffers)) {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let channels = max(1, Int(buffer.mNumberChannels))
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            for index in stride(from: 0, to: count, by: channels) {
                let sample = data[index]
                bass += bassCoefficient * (sample - bass)
                bassEnergy += bass * bass
                energy += sample * sample
                samples += 1
                guard samples >= framesPerUpdate else { continue }
                let low = sqrt(bassEnergy / Float(samples))
                let full = sqrt(energy / Float(samples))
                peak = max(peak, full)
                let signal = low + full * 0.18
                floor = 0.96 * floor + 0.04 * max(signal, 0.003)
                let accent = min(1, max(0, (signal / floor - 0.78) / 1.25))
                envelope = max(accent, envelope * 0.74)
                let target: UInt8 = full < 0.0005 ? 255 : UInt8(65 + 190 * envelope)
                if abs(Int(target) - Int(level)) >= 6 {
                    level = target
                    writes += 1
                    output(target)
                }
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
    guard let keyboard = openKeychron() else { throw AudioError(operation: "Open Keychron Q1 over USB", status: -1) }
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
    let frames = max(1, Int(format.mSampleRate / 22))
    let coefficient = Float(1 - exp(-2 * .pi * 155 / format.mSampleRate))
    var io: AudioDeviceIOProcID?
    try require(AudioDeviceCreateIOProcIDWithBlock(&io, device, captureQueue) { _, input, _, _, _ in
        pulse.consume(input, framesPerUpdate: frames, bassCoefficient: coefficient) { target in
            outputQueue.async { _ = brightness(keyboard, target) }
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
    outputQueue.sync { _ = brightness(keyboard, 255) }
    if test {
        print("Spotify audio peak: \(pulse.peak). Brightness changes: \(pulse.writes).")
        if pulse.peak < 0.001 || pulse.writes < 2 {
            throw AudioError(operation: "No usable Spotify audio. Check playback and macOS audio capture permission", status: -1)
        }
    }
}

do {
    try run(test: CommandLine.arguments.contains("--test"))
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
