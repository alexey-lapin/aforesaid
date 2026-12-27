import AforesaidCore
import Foundation

/// Which models are there.
extension Controller {
    /// Without a name, all that every installation needs, and optional ones that are there. Also checks and repairs.
    func downloadModels(_ id: String? = nil) throws {
        let sets =
            try id.map { [try ModelSet.optional($0)] }
            ?? ModelSet.all.filter { !$0.isOptional || $0.isInstalled(in: store.models) }
        if id == nil, live.isBusy, ModelSet.standard.allSatisfy({ $0.isInstalled(in: store.models) }) {
            throw APIError("Live text is using the models. Check them after the call.")
        }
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
        try set.remove(from: store.models)
        onChange()
    }
}
