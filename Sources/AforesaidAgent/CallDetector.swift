import AforesaidCore
import CoreAudio
import Foundation
import IOKit.pwr_mgt

/// Looks once at what every call app is doing. Reading this needs no permission.
enum CallDetector {
    /// An app's entry is empty when it has no call, and nil when that could not be found out.
    static func look(at apps: [CallApp], inCall: (String) -> Bool) -> [String: Set<String>?] {
        let markers = apps.contains { $0.signal != .audio } ? Marker.all() : []
        let processes = apps.contains { $0.signal == .audio } ? AudioProcess.all() : []
        var seen: [String: Set<String>?] = [:]
        for app in apps {
            let ids: Set<String>?
            switch app.signal {
            case .marker(let text): ids = Self.markers(markers, of: app, text: text)
            case .audio: ids = audio(processes, of: app, inCall: inCall(app.id))
            }
            seen.updateValue(ids, forKey: app.id)
        }
        return seen
    }

    private static func markers(_ all: [Marker]?, of app: CallApp, text: String) -> Set<String>? {
        guard let mine = all?.filter({ $0.name.localizedCaseInsensitiveContains(text) }) else { return nil }
        let certain = mine.filter { m in app.programs.contains { $0.lowercased() == m.bundleID?.lowercased() } }
        // A marker whose owner cannot be identified might be this app's, which matters only if there is no certain one.
        if certain.isEmpty, mine.contains(where: { $0.bundleID == nil }) { return nil }
        return Set(certain.map(\.id))
    }

    /// Both directions at once mean a call begins: ringing and videos only play sound, dictation only listens. After that
    /// either one keeps it going, because some apps let go of the microphone when muted.
    private static func audio(_ all: [AudioProcess]?, of app: CallApp, inCall: Bool) -> Set<String>? {
        guard let mine = all?.filter({ $0.belongs(to: app.programs) }) else { return nil }
        let input = mine.contains { $0.usesInput == true }, output = mine.contains { $0.playsOutput == true }
        if inCall ? input || output : input && output { return ["audio"] }
        return mine.contains { $0.usesInput == nil || $0.playsOutput == nil } ? nil : []
    }
}

/// A "keep awake" power marker held by some program.
struct Marker {
    let id: String
    let name: String
    /// Empty for a program that is not part of an app. Nil when the program could not be identified.
    let bundleID: String?

    static func all() -> [Marker]? {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
            let all = result?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else { return nil }
        return all.flatMap { pid, assertions in
            assertions.compactMap { a in
                guard let name = a[kIOPMAssertionNameKey] as? String else { return nil }
                return Marker(
                    id: "\(pid)-\(a["GlobalUniqueID"] ?? a["AssertionId"] ?? name)", name: name, bundleID: bundleID(pid.int32Value))
            }
        }
    }

    private static func bundleID(_ pid: pid_t) -> String? {
        guard let path = programPath(pid) else { return kill(pid, 0) == 0 || errno == EPERM ? nil : "" }
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if url.pathExtension == "app" { return Bundle(url: url)?.bundleIdentifier ?? "" }
            url.deleteLastPathComponent()
        }
        return ""
    }
}

func programPath(_ pid: pid_t) -> String? {
    var path = [UInt8](repeating: 0, count: 4096)
    let length = proc_pidpath(pid, &path, UInt32(path.count))
    return length > 0 ? String(decoding: path.prefix(Int(length)), as: UTF8.self) : nil
}
