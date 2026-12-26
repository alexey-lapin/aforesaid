// Shows which programs start and stop using the microphone or speakers, and which "keep awake" markers they hold.
// Records no sound and needs no permission. Run: swift probe/callwatch.swift   Stop: Ctrl-C
import CoreAudio
import Foundation
import IOKit.pwr_mgt

setvbuf(stdout, nil, _IOLBF, 0)

func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ start: T) -> T? {
    var a = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    var value = start, size = UInt32(MemoryLayout<T>.size)
    return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &a, 0, nil, &size, $0) } == noErr ? value : nil
}

func program(_ pid: pid_t) -> String {
    var path = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return "pid" }
    return URL(fileURLWithPath: String(cString: path)).lastPathComponent
}

func state() -> Set<String>? {
    let system = AudioObjectID(kAudioObjectSystemObject)
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return nil }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
    guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return nil }
    var found: Set<String> = []
    for id in ids {
        guard let pid = get(id, kAudioProcessPropertyPID, pid_t(0)) else { continue }
        for (what, selector) in [("microphone", kAudioProcessPropertyIsRunningInput), ("speakers", kAudioProcessPropertyIsRunningOutput)]
        where get(id, selector, UInt32(0)) == 1 { found.insert("\(what)  \(program(pid)) \(pid)") }
    }
    var all: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsByProcess(&all) == kIOReturnSuccess, let map = all?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
    else { return nil }
    for (pid, list) in map where !["coreaudiod", "powerd", "caffeinate"].contains(program(pid.int32Value)) {
        for item in list {
            found.insert("marker  \(program(pid.int32Value)) \(pid): \(item[kIOPMAssertionNameKey] as? String ?? "?") #\(item["AssertionId"] ?? "?")")
        }
    }
    return found
}

let clock = DateFormatter()
clock.dateFormat = "HH:mm:ss.S"
var before: Set<String> = []
print("Watching. Make a call now. Ctrl-C stops.")
while true {
    if let now = state() {
        for line in now.subtracting(before).sorted() { print(clock.string(from: Date()), "+", line) }
        for line in before.subtracting(now).sorted() { print(clock.string(from: Date()), "-", line) }
        before = now
    }
    usleep(200_000)
}
