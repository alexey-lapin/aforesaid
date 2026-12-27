import AforesaidCore
import Foundation

/// The apps in the usual folders, for choosing one whose calls to record. Reads many files, so not on the main thread.
func installedPrograms() -> [Program] {
    let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
    var found: [String: Program] = [:]
    for folder in [URL(fileURLWithPath: "/Applications"), home] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for app in all where app.pathExtension == "app" {
            guard let id = Bundle(url: app)?.bundleIdentifier, id != Bundle.main.bundleIdentifier, found[id] == nil else { continue }
            found[id] = Program(id: id, name: app.deletingPathExtension().lastPathComponent)
        }
    }
    return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}
