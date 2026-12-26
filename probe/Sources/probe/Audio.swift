import AVFoundation
import CoreAudio
import ProbeCore

struct AudioError: Error, CustomStringConvertible {
    let step: String
    let status: OSStatus
    var description: String { "\(step) failed with code \(status)" }
}

func check(_ status: OSStatus, _ step: String) throws {
    if status != noErr { throw AudioError(step: step, status: status) }
}

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T,
             scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
    var a = address(selector, scope), size = UInt32(MemoryLayout<T>.size), value = initial
    let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &a, 0, nil, &size, $0) }
    return status == noErr ? value : nil
}

func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var a = address(selector), size = UInt32(MemoryLayout<CFString?>.size)
    var value: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}

func readIDs(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID]? {
    var a = address(selector), size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr else { return nil }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &ids) == noErr else { return nil }
    return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
}

let system = AudioObjectID(kAudioObjectSystemObject)

func defaultDevice(input: Bool) -> AudioObjectID? {
    let id = read(system, input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
                  AudioObjectID(0))
    return id == 0 ? nil : id
}

func deviceName(_ id: AudioObjectID?) -> String { id.flatMap { readString($0, kAudioObjectPropertyName) } ?? "none" }

struct AudioProcess: Equatable {
    let object: AudioObjectID
    let pid: pid_t
    let bundleID: String
    let usesInput: Bool
    let playsOutput: Bool

    /// Nil means the question itself failed, which is not the same as "no processes".
    static func all() -> [AudioProcess]? {
        readIDs(system, kAudioHardwarePropertyProcessObjectList)?.map {
            AudioProcess(object: $0, pid: read($0, kAudioProcessPropertyPID, pid_t(0)) ?? 0,
                         bundleID: readString($0, kAudioProcessPropertyBundleID) ?? "",
                         usesInput: read($0, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1,
                         playsOutput: read($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1)
        }
    }

    /// The app itself or one of its helpers, but not another app whose name merely begins the same way.
    func belongs(to app: String) -> Bool {
        let id = bundleID.lowercased(), app = app.lowercased()
        return id == app || id.hasPrefix(app + ".")
    }
}

/// Records one Core Audio device to CAF files and measures it. A new file starts whenever the device is reopened.
final class Track {
    let name: String
    private let folder: URL
    private let log: EventLog
    private let queue: DispatchQueue
    private var device = AudioObjectID(0)
    private var procID: AudioDeviceIOProcID?
    private var file: AVAudioFile?
    private var part = 0
    private var generation = 0
    private var stats = TrackStats()
    private var recentPeak: Float = 0
    private var writeFailed = false

    init(name: String, folder: URL, log: EventLog) {
        self.name = name
        self.folder = folder
        self.log = log
        queue = DispatchQueue(label: "probe.\(name)", qos: .userInteractive)
    }

    func open(_ device: AudioObjectID, format: AudioStreamBasicDescription) throws {
        close()
        let rate = format.mSampleRate
        guard rate > 0, format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)
        else { throw AudioError(step: "Reading the \(name) format", status: kAudioDeviceUnsupportedFormatError) }

        part += 1
        let url = folder.appendingPathComponent(String(format: "%@-%02d.caf", name, part))
        let newFile = try AVAudioFile(forWriting: url, settings: mono.settings)
        let current: Int = queue.sync {
            file = newFile
            generation += 1
            if stats.buffers > 0 { stats.markRestart() }
            return generation
        }
        var newProc: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&newProc, device, queue) { [weak self] _, input, time, _, _ in
            self?.receive(input, time.pointee, rate: rate, format: mono, generation: current)
        }, "Creating the \(name) reader")
        self.device = device
        procID = newProc
        do { try check(AudioDeviceStart(device, newProc), "Starting the \(name) track") } catch { close(); throw error }
        log.write("track_open", ["track": name, "file": url.lastPathComponent, "rate": rate,
                                 "channels": Int(format.mChannelsPerFrame)])
    }

    func close() {
        if let procID {
            AudioDeviceStop(device, procID)
            AudioDeviceDestroyIOProcID(device, procID)
        }
        procID = nil
        queue.sync { file = nil; generation += 1 }
    }

    func snapshot() -> TrackStats { queue.sync { stats } }
    func takeRecentPeak() -> Float { queue.sync { defer { recentPeak = 0 }; return recentPeak } }

    private func receive(_ input: UnsafePointer<AudioBufferList>, _ time: AudioTimeStamp, rate: Double,
                         format: AVAudioFormat, generation: Int) {
        guard generation == self.generation, time.mFlags.contains(.hostTimeValid) else { return }
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let buffer = list.first, let data = buffer.mData, buffer.mNumberChannels > 0 else { return }
        let channels = Int(buffer.mNumberChannels)
        let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels
        guard frames > 0 else { return }
        let source = data.assumingMemoryBound(to: Float.self)
        var samples = [Float](repeating: 0, count: frames)
        // Two channels are a stereo pair. With more, the first one is a real microphone and the rest may be anything.
        let used = channels == 2 ? 2 : 1
        for f in 0..<frames {
            var sum: Float = 0
            for c in 0..<used { sum += source[f * channels + c] }
            samples[f] = sum / Float(used)
        }
        stats.add(samples, rate: rate, time: Double(AudioConvertHostTimeToNanos(time.mHostTime)) / 1e9)
        for s in samples where abs(s) > recentPeak { recentPeak = abs(s) }

        guard !writeFailed, let file,
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return }
        out.frameLength = AVAudioFrameCount(frames)
        samples.withUnsafeBufferPointer { out.floatChannelData![0].update(from: $0.baseAddress!, count: frames) }
        do { try file.write(from: out) } catch {
            writeFailed = true
            log.write("write_failed", ["track": name, "error": "\(error)"])
        }
    }
}

/// A private tap on one app's sound, readable as an audio device. It has no other device inside it, so it cannot
/// return a microphone by mistake.
final class AppTap {
    private var tap = AudioObjectID(0)
    private(set) var device = AudioObjectID(0)
    private(set) var format = AudioStreamBasicDescription()

    init(processes: [AudioProcess], muted: Bool = false) throws {
        let description = CATapDescription(stereoMixdownOfProcesses: processes.map(\.object))
        description.name = "Aforesaid Probe"
        description.isPrivate = true
        description.muteBehavior = muted ? .muted : .unmuted
        let bundles = Set(processes.map(\.bundleID)).subtracting([""])
        if !bundles.isEmpty {
            description.bundleIDs = bundles.sorted()
            description.isProcessRestoreEnabled = true
        }
        do {
            try check(AudioHardwareCreateProcessTap(description, &tap), "Creating the app tap")
            guard let f = read(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()) else {
                throw AudioError(step: "Reading the app tap format", status: kAudioHardwareUnspecifiedError)
            }
            format = f
            let settings: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Aforesaid Probe",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[String: Any]](),
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                                   kAudioSubTapDriftCompensationKey: true]],
            ]
            try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "Creating the private device")
        } catch { destroy(); throw error }
    }

    func destroy() {
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
}
