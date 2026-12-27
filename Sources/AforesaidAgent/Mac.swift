import AVFoundation
import AforesaidCore
import Foundation
import ServiceManagement

/// Everything the controller needs from macOS. Tests replace it, so they need no microphone, call or speech model.
@MainActor
struct Mac {
    /// Seconds since the Mac was started, without the time it slept. The same clock as `now()`.
    var clock: () -> Double
    /// The date. Only for what a person would look up in a calendar.
    var date: () -> Date
    /// What every call app is doing. See `CallDetector.look`.
    var calls: (_ apps: [CallApp], _ inCall: (String) -> Bool) -> [String: Set<String>?]
    /// Nil when the user has not been asked yet.
    var mayUseMicrophone: () -> Bool?
    /// The name of the microphone in use, nil when there is none.
    var microphone: () -> String?
    var freeSpace: (URL) -> Int64?
    var record: (URL, Recorder.Source) throws -> any RecordingRun
    /// Asks for the permissions if needed, then plays a test sound. Slow. Says whether the microphone is allowed.
    var testSound: (_ done: @escaping @MainActor @Sendable (Bool, Check) -> Void) -> Void
    /// Makes the file for listening. Slow, and not called on the main thread.
    var mix: @Sendable (_ folder: URL, _ output: URL) throws -> Void
    /// Throws unless everything in the originals can also be heard in the merged file. As slow as `mix`.
    var compareMerged: @Sendable (_ file: URL, _ folder: URL) throws -> Void
    var opensAtLogin: () -> Bool
    var setOpensAtLogin: (Bool) throws -> Void
    /// `from` and `to` are languages like "en". Throws if macOS lacks them.
    var translate: @Sendable (_ text: String, _ from: String, _ to: String) async throws -> String
    var canTranslate: @Sendable (_ from: String, _ to: String) async -> Bool
    var summarize: CommandLaunch
    var approve: Approval.Question
    /// Lets the user choose a folder with models. Nil if they did not.
    var chooseModelFolder: Approval.FolderQuestion
    /// The checksum of a model file. Slow, and not called on the main thread.
    var modelHash: @Sendable (URL) throws -> String
    /// Nil in a build without the transcription program.
    var engine: EngineLaunch?

    static var real: Mac {
        Mac(
            clock: { ProcessInfo.processInfo.systemUptime },
            date: { Date() },
            calls: { CallDetector.look(at: $0, inCall: $1) },
            mayUseMicrophone: {
                let permission = AVCaptureDevice.authorizationStatus(for: .audio)
                return permission == .notDetermined ? nil : permission == .authorized
            },
            microphone: { defaultDevice(input: true).map { deviceName($0) } },
            freeSpace: {
                (try? $0.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
            },
            record: { try Recorder(folder: $0, source: $1) },
            testSound: { done in
                AVCaptureDevice.requestAccess(for: .audio) { @Sendable granted in
                    let sound = testSystemAudio()
                    DispatchQueue.main.async { done(granted, sound) }
                }
            },
            mix: { try AforesaidAgent.mix($0, to: $1) },
            compareMerged: { try AforesaidAgent.compareMerged($0, with: $1) },
            opensAtLogin: { SMAppService.mainApp.status == .enabled },
            setOpensAtLogin: { $0 ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() },
            translate: { try await AppleTranslation.translate($0, from: $1, to: $2) },
            canTranslate: { await AppleTranslation.isInstalled(from: $0, to: $1) },
            summarize: { try CommandRun.launch($0, $1, $2) },
            approve: { Approval.window($0, $1) },
            chooseModelFolder: { Windows.chooseModelFolder($0) },
            modelHash: { try ModelFile.hash($0) },
            engine: EngineProcess.launcher)
    }
}

/// A running recording, as the controller sees it. Everything returns at once.
protocol RecordingRun: AnyObject {
    var snapshot: Recorder.Snapshot { get }
    /// The user's last wish, which counts from the moment it is made, even while the devices are still closing.
    var pauseWanted: Bool { get }
    /// `done` is called once nothing is being recorded any more, or recording has begun again.
    func setPaused(_ pause: Bool, _ done: @escaping @MainActor @Sendable () -> Void)
    func stop(_ done: @escaping @MainActor @Sendable (Recorder.Snapshot) -> Void)
}
