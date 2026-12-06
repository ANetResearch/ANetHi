import Foundation

/// What happened on the last Ask Hi press that arrived while Hi was not in front (round 6, owner item 7: the Action Button on the
/// Lock Screen). Written on every such press, shown only in Debug builds (Settings > Developer), so a device run is decisive about
/// whether a third-party app may start the microphone from the Lock Screen (doc 20 section 3; Apple DTS forum 856176 says no
/// outside CallKit / PushToTalk). Codes and timings only: never audio, words or identifiers.
nonisolated struct ActionButtonDiagnostic: Codable, Equatable, Sendable {
    enum Path: String, Codable, Sendable {
        /// Started recording without unlocking: the audio session activated and audio arrived.
        case backgroundRecording = "background-recording"
        /// The audio session (or the engine) refused in the background; Hi opened (Face ID) and listened in front.
        case backgroundFailed = "background-failed-opened"
        /// The session activated but no audio arrived within the wait; stopped, Hi opened and listened in front.
        case backgroundSilent = "background-no-audio-opened"
        /// The phone was unlocked: Hi opened straight away and listened in front (the round 5 path).
        case unlocked = "unlocked-opened"
        /// The microphone permission was not granted yet: it can only be asked in front.
        case needsPermission = "no-permission-opened"
        /// A second press while recording: it ended the recording.
        case secondPress = "second-press-ended"
        /// The intent ran outside Hi's process (the widget extension) or before Hi's hooks existed: Hi opened.
        case notInApp = "not-in-app-opened"
    }

    var at: Date
    var path: Path
    var fromControl: Bool
    /// `UIApplication.applicationState` at the press: 0 active, 1 inactive, 2 background.
    var appState: Int
    /// Protected data was unavailable (the phone was locked, and had been for a few seconds).
    var locked: Bool
    /// The recording Live Activity request ("started", "disabled", an error), when it was tried.
    var liveActivity: String?
    /// The audio session step that failed ("category" / "active") and its OSStatus (561015905 = '!pla', 561145187 = '!rec').
    var sessionStep: String?
    var sessionCode: Int?
    /// From the press to the first audio buffer, in ms (background start, or the start in front after opening).
    var firstAudioMs: Int?
    /// From the press to listening in front, in ms (the fallback), when it got there.
    var foregroundMs: Int?
    /// `continueInForeground` threw (the person did not unlock): its error, shortened.
    var foregroundError: String?

    static let key = "hi.diag.actionButton.v1"

    static func load(_ d: UserDefaults = .standard) -> ActionButtonDiagnostic? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(ActionButtonDiagnostic.self, from: $0) }
    }

    func save(_ d: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { d.set(data, forKey: Self.key) }
    }

    /// "561015905 '!pla'": the code and its four characters when it is a four-char OSStatus.
    static func describe(code: Int) -> String {
        let u = UInt32(truncatingIfNeeded: code)
        let bytes = [UInt8(u >> 24 & 0xff), UInt8(u >> 16 & 0xff), UInt8(u >> 8 & 0xff), UInt8(u & 0xff)]
        guard code > 0x2000_0000, bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7f }) else { return "\(code)" }
        return "\(code) '" + String(decoding: bytes, as: UTF8.self) + "'"
    }
}
