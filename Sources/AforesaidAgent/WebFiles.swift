import AforesaidCore
import Foundation

/// The files of the browser page inside the app. The list is made once at the start, so no address can lead anywhere else.
struct WebFiles {
    private var files: [String: URL] = [:]
    private static let types = [
        "html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
        "svg": "image/svg+xml", "woff2": "font/woff2", "png": "image/png", "json": "application/json",
        "md": "text/plain; charset=utf-8"
    ]

    init(_ folder: URL?) {
        guard let folder = folder?.resolvingSymlinksInPath(),
            let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        else { return }
        for case let url as URL in all where Self.types[url.pathExtension] != nil {
            // Links are left out, as they could point anywhere.
            let path = url.resolvingSymlinksInPath().path
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, path.hasPrefix(folder.path + "/")
            else { continue }
            files[String(path.dropFirst(folder.path.count))] = url
        }
    }

    /// Addresses such as /recordings/… belong to the page itself, which decides what to show.
    func answer(_ path: String) throws -> Answer {
        let found =
            files[path]
            ?? (path.split(separator: "/").last?.contains(".") == true && path.hasPrefix("/assets/") ? nil : files["/index.html"])
        guard let found else {
            return try .json(404, APIError(files.isEmpty ? "This build of Aforesaid has no browser page." : "There is no \(path)"))
        }
        return Answer(code: 200, type: Self.types[found.pathExtension]!, content: .file(found, .all))
    }
}
