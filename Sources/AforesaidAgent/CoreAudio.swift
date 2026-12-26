import AVFoundation
import CoreAudio

struct AudioError: Error, CustomStringConvertible {
    let step: String
    let status: OSStatus
    var description: String { "\(step) failed with code \(status)" }
}

func check(_ status: OSStatus, _ step: String) throws {
    if status != noErr { throw AudioError(step: step, status: status) }
}

func address(
    _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

func read<T>(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> T? {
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
    let id = read(
        system, input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice,
        AudioObjectID(0))
    return id == 0 ? nil : id
}

func deviceName(_ id: AudioObjectID?) -> String { id.flatMap { readString($0, kAudioObjectPropertyName) } ?? "none" }

struct AudioProcess: Equatable {
    let object: AudioObjectID
    let pid: pid_t
    let bundleID: String
    /// Nil when macOS did not say, for example because the program is just closing.
    let usesInput: Bool?
    let playsOutput: Bool?

    /// Nil means the question itself failed, which is not the same as "no processes".
    static func all() -> [AudioProcess]? {
        readIDs(system, kAudioHardwarePropertyProcessObjectList)?.map {
            AudioProcess(
                object: $0, pid: read($0, kAudioProcessPropertyPID, pid_t(0)) ?? 0,
                bundleID: readString($0, kAudioProcessPropertyBundleID) ?? "",
                usesInput: read($0, kAudioProcessPropertyIsRunningInput, UInt32(0)).map { $0 == 1 },
                playsOutput: read($0, kAudioProcessPropertyIsRunningOutput, UInt32(0)).map { $0 == 1 })
        }
    }

    /// The input devices this program is using right now.
    var inputDevices: [AudioObjectID] {
        var a = address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput), size: UInt32 = 0
        guard usesInput == true, AudioObjectGetPropertyDataSize(object, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// One of these programs or their helpers, but not another app whose name merely begins the same way.
    func belongs(to programs: [String]) -> Bool {
        var id = bundleID.lowercased()
        if id.isEmpty {
            // macOS sometimes leaves out the ID of its own background programs. Only those are matched by file name.
            guard let path = programPath(pid), path.hasPrefix("/usr/libexec/") || path.hasPrefix("/System/") else { return false }
            id = "com.apple." + URL(fileURLWithPath: path).lastPathComponent.lowercased()
        }
        return programs.contains {
            let p = $0.lowercased()
            return id == p || id.hasPrefix(p + ".")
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
        description.name = "Aforesaid"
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
                kAudioAggregateDeviceNameKey: "Aforesaid",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[String: Any]](),
                kAudioAggregateDeviceTapListKey: [
                    [
                        kAudioSubTapUIDKey: description.uuid.uuidString,
                        kAudioSubTapDriftCompensationKey: true
                    ]
                ]
            ]
            try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "Creating the private device")
        } catch {
            destroy()
            throw error
        }
    }

    var formatChanged: Bool {
        guard let f = read(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()) else { return false }
        return f.mSampleRate != format.mSampleRate || f.mChannelsPerFrame != format.mChannelsPerFrame
    }

    func destroy() {
        if device != 0 {
            AudioHardwareDestroyAggregateDevice(device)
            device = 0
        }
        if tap != 0 {
            AudioHardwareDestroyProcessTap(tap)
            tap = 0
        }
    }
}

/// Calls back on `queue` when a property of an audio object changes. Stops when released.
final class AudioWatcher {
    private var stops: [() -> Void] = []

    init(
        _ object: AudioObjectID, _ selectors: [AudioObjectPropertySelector], queue: DispatchQueue, _ changed: @escaping @Sendable () -> Void
    ) {
        for selector in selectors {
            var a = address(selector)
            let block: AudioObjectPropertyListenerBlock = { @Sendable _, _ in changed() }
            if AudioObjectAddPropertyListenerBlock(object, &a, queue, block) == noErr {
                stops.append {
                    var a = address(selector)
                    AudioObjectRemovePropertyListenerBlock(object, &a, queue, block)
                }
            }
        }
    }
    deinit { stops.forEach { $0() } }
}

func now() -> Double { Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) / 1e9 }
