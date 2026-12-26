import Foundation
import IOKit.pwr_mgt

/// The "call in progress" power assertions held by one app. Reading them needs no permission.
enum CallMarkers {
    /// Nil means the question itself failed.
    static func ids(app: String, phrase: String) -> Set<String>? {
        var result: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&result) == kIOReturnSuccess,
              let all = result?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return nil }
        var ids: Set<String> = []
        for (pid, assertions) in all {
            for a in assertions {
                guard let name = a[kIOPMAssertionNameKey] as? String, name.localizedCaseInsensitiveContains(phrase),
                      bundleID(pid.int32Value)?.lowercased() == app.lowercased() else { continue }
                let id = a["GlobalUniqueID"] ?? a["AssertionId"] ?? name
                ids.insert("\(pid)-\(id)")
            }
        }
        return ids
    }

    private static func bundleID(_ pid: pid_t) -> String? {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
        var url = URL(fileURLWithPath: String(cString: path))
        while url.path != "/" {
            if url.pathExtension == "app" { return Bundle(url: url)?.bundleIdentifier }
            url.deleteLastPathComponent()
        }
        return nil
    }
}
