import AforesaidCore
import Foundation

/// Which models are there.
extension Controller {
    /// Without a name, all that every installation needs. Also checks and repairs what is already there.
    func downloadModels(_ id: String? = nil) throws {
        let sets = id == nil ? ModelSet.standard : [try ModelSet.optional(id!)]
        try jobs.download(sets.map(\.id))
        // The live text uses these, and would read a file that is being replaced.
        if id == nil { live.makeWay() }
    }

    func removeModel(_ id: String) throws {
        let set = try ModelSet.optional(id)
        guard settings.speech.model != .parakeet else {
            throw APIError("\(set.name) is chosen for the text after a call. Choose another one first.")
        }
        guard !jobs.needs(set) else { throw APIError("\(set.name) is still needed for a transcript or being downloaded.") }
        let folder = store.models.appendingPathComponent(set.folder)
        guard FileManager.default.fileExists(atPath: folder.path) else { throw APIError("\(set.name) is not installed.") }
        try FileManager.default.removeItem(at: folder)
        onChange()
    }
}
