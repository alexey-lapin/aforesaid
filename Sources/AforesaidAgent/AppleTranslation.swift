import AforesaidCore
import Foundation
import Translation

/// Translates with what macOS brings along, on this Mac. Never asks for a download, because that needs a window.
///
/// macOS has two kinds of models, each with its own downloads: those of Apple Intelligence, which translate better, and small ones from the
/// Translate app. Without being asked for the first kind, macOS uses the second in every app that also runs on macOS 26.0.
enum AppleTranslation {
    private enum Kind { case better, small }

    /// Each sentence has a session of its own. It costs next to nothing, and one that hangs is never used again.
    static func translate(_ text: String, from: String, to: String) async throws -> String {
        let source = Locale.Language(identifier: from), target = Locale.Language(identifier: to), session: TranslationSession
        if #available(macOS 26.4, *), await installed(from: from, to: to) == .better {
            session = TranslationSession(installedSource: source, target: target, preferredStrategy: .highFidelity)
        } else {
            session = TranslationSession(installedSource: source, target: target)
        }
        return try await session.translate(text).targetText
    }

    static func isInstalled(from: String, to: String) async -> Bool { await installed(from: from, to: to) != nil }

    private static func installed(from: String, to: String) async -> Kind? {
        let source = Locale.Language(identifier: from), target = Locale.Language(identifier: to)
        if #available(macOS 26.4, *),
            await LanguageAvailability(preferredStrategy: .highFidelity).status(from: source, to: target) == .installed
        {
            return .better
        }
        return await LanguageAvailability().status(from: source, to: target) == .installed ? .small : nil
    }

    /// One entry for each language, without its regions.
    static func languages() async -> [TranslationLanguage] {
        let ids = Set(await LanguageAvailability().supportedLanguages.compactMap { $0.languageCode?.identifier })
        var out: [TranslationLanguage] = []
        for id in ids {
            var installed = true
            for from in Translating.sources where from != id && installed { installed = await isInstalled(from: from, to: id) }
            let name = Locale(identifier: "en").localizedString(forLanguageCode: id) ?? id
            out.append(TranslationLanguage(id: id, name: name, installed: installed))
        }
        return out.sorted { $0.name < $1.name }
    }
}
