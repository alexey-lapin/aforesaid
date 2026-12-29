import AforesaidCore
import Foundation

/// What the user sets.
extension Controller {
    func setAutomatic(_ request: AutomaticRequest) throws { try change { $0.apply(request) } }
    func setApp(_ request: AppRequest) throws { try change { try $0.apply(request) } }
    var preferences: Preferences { .init(settings, openAtLogin: mac.opensAtLogin()) }
    func setPreferences(_ request: PreferencesRequest) throws {
        try change {
            try $0.apply(request)
            if request.speech?.model == .parakeet, !ModelSet.parakeet.isInstalled(in: store.models) {
                throw APIError("\(ModelSet.parakeet.name) is not installed.")
            }
            // Before saving, because macOS may refuse, and a refused change changes nothing.
            if let on = request.openAtLogin, on != mac.opensAtLogin() { try mac.setOpensAtLogin(on) }
            if request.keeping != nil { try oldSound.restart() }
        }
        if !settings.live { live.end() } else if let recording { live.begin(recording.id) }
    }

    func removeApp(_ id: String) throws {
        if kind == .call(app: id) { throw APIError("A call of this app is being recorded.") }
        try change { try $0.removeApp(id) }
    }
}
