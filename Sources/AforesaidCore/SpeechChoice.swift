import Foundation

/// Which model writes down the others after a call. Your own track always goes to GigaAM, which is better for one person close by.
public enum SpeechChoice: String, Codable, CaseIterable, Sendable {
    case automatic, gigaam, parakeet
    public var name: String {
        switch self {
        case .automatic: "Automatic"
        case .gigaam: SpeechModel.gigaam.name
        case .parakeet: SpeechModel.parakeet.name
        }
    }

    /// Nil if it depends.
    public var model: SpeechModel? { SpeechModel(rawValue: rawValue) }

    /// `live` is what was heard during the call. Measured, see docs/transcripts.md: Parakeet leaves out far fewer words where several people
    /// speak English on one track, and also writes the Russian replies in between. For everything else GigaAM is better.
    public func decide(live: [Transcript.Line], isParakeetInstalled: Bool) -> SpeechDecision {
        if let model { return .init(model, .chosen) }
        guard isParakeetInstalled else { return .init(.gigaam, .notInstalled) }
        let others = live.filter { $0.track == "remote" }
        let words = others.flatMap { Self.words($0.text) }
        guard words.count >= Self.enough else { return .init(.gigaam, .littleText) }
        let latin = words.count { $0.unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || $0.value < 0x250 } }
        guard Double(latin) >= Self.mostly * Double(words.count) else { return .init(.gigaam, .notEnglish) }
        return Self.areSeveral(others) ? .init(.parakeet, .englishGroup) : .init(.gigaam, .onePerson)
    }

    static let enough = 100
    /// Not all, because English with an accent is sometimes written in Russian letters.
    static let mostly = 0.9
    /// Somebody who only said "yes" does not make it a group.
    static let each = 20

    private static func words(_ text: String) -> [Substring] {
        text.split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }.filter { $0.contains(where: \.isLetter) }
    }

    /// Two who speak in turns. After an interruption the same person has a new number, but then one number ends before the other begins.
    private static func areSeveral(_ lines: [Transcript.Line]) -> Bool {
        let people = Dictionary(grouping: lines.filter { $0.speaker != nil }, by: { $0.speaker! }).values
            .filter { $0.reduce(0) { $0 + words($1.text).count } >= each }
            .map { (first: $0.map(\.start).min()!, last: $0.map(\.end).max()!) }
            .sorted { $0.first < $1.first }
        return zip(people, people.dropFirst()).contains { $1.first < $0.last }
    }
}

/// What was decided for one transcript, and why. Kept in it.
public struct SpeechDecision: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case chosen, englishGroup, notInstalled, littleText, notEnglish, onePerson
    }
    public var others: SpeechModel
    public var why: Reason
    public init(_ others: SpeechModel, _ why: Reason) {
        self.others = others
        self.why = why
    }

    public var text: String {
        switch why {
        case .chosen: "\(others.name), as you chose"
        case .englishGroup: "\(others.name), because several people spoke mostly English in the live text"
        case .notInstalled: "\(others.name), because \(SpeechModel.parakeet.name) is not installed"
        case .littleText: "\(others.name), because there was too little live text to tell the language"
        case .notEnglish: "\(others.name), because it was not mostly English"
        case .onePerson: "\(others.name), because no two others spoke in turns"
        }
    }
}
