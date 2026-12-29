import AforesaidCore
import Foundation

private let programFolders = [
    URL(fileURLWithPath: "/Applications"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
]

/// The apps that can be added to those whose calls are recorded. Reads many files, so not on the main thread.
func installedPrograms(in folders: [URL] = programFolders) -> [Program] {
    let builtIn = Set(CallApp.builtIn.flatMap(\.programs))
    var found: [String: Program] = [:]
    for folder in folders {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for app in all where app.pathExtension == "app" {
            guard let id = Bundle(url: app)?.bundleIdentifier, id != Bundle.main.bundleIdentifier, !builtIn.contains(id), found[id] == nil
            else { continue }
            found[id] = Program(id: id, name: app.deletingPathExtension().lastPathComponent)
        }
    }
    return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}
