import AforesaidCore
import Foundation

/// Which models are there.
extension Controller {
    /// Without a name, all that every installation needs, and optional ones of which something is there. Also checks and repairs.
    /// Returns the IDs of what was asked for.
    @discardableResult func downloadModels(_ id: String? = nil) throws -> [String] {
        let sets =
            try id.map { [try ModelSet.optional($0)] }
            ?? ModelSet.all.filter { !$0.isOptional || $0.hasFiles(in: store.models) }
        return try get(sets)
    }

    /// Copies the models that are complete in a folder, instead of downloading them.
    func importModels(from folder: URL, _ done: @escaping @MainActor (Result<[String], any Error>) -> Void) {
        let models = store.models, hash = mac.modelHash
        Task {
            do {
                let found = try await inBackground { try ModelFolder(folder).sets(for: models, hash: hash) }
                let ids = try get(found.complete, from: folder)
                jobs.leftOut(found.leftOut)
                done(.success(ids))
            } catch { done(.failure(error)) }
        }
    }

    private func get(_ all: [ModelSet], from folder: URL? = nil) throws -> [String] {
        var sets = all
        if live.isRunning {
            // It would read a file that is being replaced. From a whole folder, an optional model can still be added.
            if folder != nil { sets.removeAll { !$0.isOptional && $0.isInstalled(in: store.models) } }
            guard !sets.isEmpty, sets.allSatisfy(\.isOptional) else {
                throw APIError("Live text is using the models. Try again after the call.")
            }
        }
        let ids = sets.map(\.id)
        try jobs.download(ids, from: folder)
        return ids
    }

    func removeModel(_ id: String) throws {
        let set = try ModelSet.optional(id)
        guard settings.speech.model != .parakeet else {
            throw APIError("\(set.name) is chosen for the text after a call. Choose another one first.")
        }
        guard !jobs.needs(set) else { throw APIError("\(set.name) is still needed for a transcript or being downloaded.") }
        defer { onChange() }  // also if only some of it could be removed
        try set.remove(from: store.models)
        jobs.forgetProblem(id)
    }
}
