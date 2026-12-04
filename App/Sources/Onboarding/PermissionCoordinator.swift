import ActivityKit
import AVFoundation
import HiCore
import Observation
import Photos
import PhotosUI
import UIKit
import UserNotifications

/// 需要系统授权的五种能力（design ux-v2 §5.16）。首启 0 弹窗，**用到才问**：先在页内出 PERMISSION 条（预热），点「继续」才触发系统弹框。
/// 语音识别：转写走 SpeechAnalyzer（端侧，无需授权），所以「麦克风」只触发一个系统弹框。
enum HiPermission: String, CaseIterable, Sendable {
    case mic, photos, screen, camera, notifications

    var name: String {
        switch self {
        case .mic: L("Microphone")
        case .photos: L("Photos")
        case .screen: L("Screen recording")
        case .camera: L("Camera")
        case .notifications: L("Notifications")
        }
    }
    var body: String {
        switch self {
        case .mic: L("To record I need the mic and speech recognition. Audio and text stay on this phone.")
        case .photos: L("To save screenshots automatically I need to read them from Photos. Read-only, never uploaded.")
        case .screen: L("To watch while you talk I need to record the screen. It stays on this phone.")
        case .camera: L("Photos need the camera. They stay on this phone.")
        case .notifications: L("I only notify you for: approvals, finished tasks, failed captures.")
        }
    }
    /// 被拒后的一行（后接 `· 打开设置`）。
    var offLine: String {
        switch self {
        case .mic: L("Microphone is off")
        case .photos: L("Photos is off")
        case .screen: L("Screen recording is off")
        case .camera: L("Camera is off")
        case .notifications: L("Notifications are off")
        }
    }
}

enum PermState: Equatable, Sendable { case notDetermined, granted, limited, denied }

/// 权限协调器：状态查询、预热条（写 `stream_marks(kind: permission)`）、请求、被拒后的单行。
///
/// 调用方（WP3 的输入行 / `+` 动词 / 开关）在**第一次需要**时：
/// ```
/// PermissionCoordinator.shared.gate(.mic) { startRecording() }
/// ```
/// 已授权 → 立刻执行；未决定 → 页内出 PERMISSION 条，点「继续」弹系统框，授权后执行 `proceed`；已被拒 → 页内留一行 `打开设置`，不执行。
@MainActor @Observable
final class PermissionCoordinator {
    static let shared = PermissionCoordinator()
    weak var model: AppModel?

    /// 最近一次查询（E4 权限行读它）。
    private(set) var states: [HiPermission: PermState] = [:]
    private(set) var liveActivitiesOn = true
    @ObservationIgnored private var pendingProceed: [HiPermission: @MainActor () -> Void] = [:]
    @ObservationIgnored private let defaults = UserDefaults.standard

    // MARK: 查询

    func state(_ p: HiPermission) async -> PermState {
        switch p {
        case .mic:
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            default: return .notDetermined
            }
        case .photos:
            switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
            case .authorized: return .granted
            case .limited: return .limited
            case .denied, .restricted: return .denied
            default: return .notDetermined
            }
        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return .granted
            case .denied, .restricted: return .denied
            default: return .notDetermined
            }
        case .notifications:
            let s = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            switch s {
            case .authorized, .provisional, .ephemeral: return .granted
            case .denied: return .denied
            default: return .notDetermined
            }
        case .screen:
            // 屏幕录制没有可查询的授权：由系统 picker 每次让用户选。「已预热」即视为可继续。
            return defaults.bool(forKey: "perm.screen.primed") ? .granted : .notDetermined
        }
    }

    func refresh() async {
        var out: [HiPermission: PermState] = [:]
        for p in HiPermission.allCases { out[p] = await state(p) }
        states = out
        liveActivitiesOn = ActivityAuthorizationInfo().areActivitiesEnabled
    }

    // MARK: 预热 → 请求

    /// `onDenied`: the permission is off (now, or the person just said no): the caller shows its honest line + Open Settings.
    ///
    /// v4 asks the system directly at the moment of use (spec 5.7: the first mic press shows the system prompt at once; the same
    /// for the camera and Photos, whose taps are just as explicit). Round 5 root cause of "the mic button does nothing"
    /// (docs/design/ux-v4/32-round5.md, voice): `gate` used to write a `needed` stream mark and wait for an in-page priming slip
    /// to call `continueTapped`, but `model` (needed to write the mark) has been nil since the UX v3 integration removed
    /// `OnboardingSlips.register`, and no v4 surface renders priming slips anyway. So the mark was never written, the prompt never
    /// came, and Settings kept saying "not asked yet". `.screen` has no system prompt and keeps its primed flag.
    func gate(_ p: HiPermission, onDenied: (@MainActor () -> Void)? = nil, proceed: @escaping @MainActor () -> Void) {
        Task {
            let st = await state(p)
            states[p] = st
            switch st {
            case .granted, .limited: proceed()
            case .notDetermined where p != .screen:
                clearMark(p)             // a stale `needed` mark from an earlier build
                await request(p)
                let now = await state(p)
                states[p] = now
                switch now {
                case .granted, .limited: proceed()
                case .denied: setMark(p, state: "denied"); onDenied?()
                case .notDetermined: break
                }
            case .notDetermined:
                pendingProceed[p] = proceed
                setMark(p, state: "needed")
            case .denied:
                setMark(p, state: "denied")
                onDenied?()
            }
        }
    }

    /// The system prompt for `p` (nothing for `.screen`, which only records that it was primed).
    private func request(_ p: HiPermission) async {
        switch p {
        case .mic: _ = await AVAudioApplication.requestRecordPermission()
        case .photos: _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        case .camera: _ = await AVCaptureDevice.requestAccess(for: .video)
        case .notifications: _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        case .screen: defaults.set(true, forKey: "perm.screen.primed")
        }
    }

    /// 第一个任务发出之后，预热一次通知授权（approvals / 完成 / 失败）。只自动问一次；之后在 E4 手动开。
    func askNotificationsAfterFirstTask() {
        guard !defaults.bool(forKey: "perm.notif.asked") else { return }
        defaults.set(true, forKey: "perm.notif.asked")
        gate(.notifications) {}
    }

    /// 条上的「继续」：触发系统弹框。
    func continueTapped(_ p: HiPermission) {
        Task {
            await request(p)
            let st = await state(p)
            states[p] = st
            switch st {
            case .granted: clearMark(p); pendingProceed.removeValue(forKey: p)?()
            case .limited: setMark(p, state: "limited"); pendingProceed.removeValue(forKey: p)?()
            case .denied: setMark(p, state: "denied"); pendingProceed[p] = nil
            case .notDetermined: break
            }
        }
    }

    /// 条上的「以后再说」：撤掉预热条，不再追问（下次用到时再出现）。
    func notNow(_ p: HiPermission) {
        pendingProceed[p] = nil
        clearMark(p)
    }

    /// 从系统设置回来后：被拒/部分的条若已变为授权，则收掉。
    func rescan(_ p: HiPermission) {
        Task {
            let st = await state(p)
            states[p] = st
            if st == .granted { clearMark(p) }
            else if st == .limited, p == .photos { setMark(p, state: "limited") }
        }
    }

    // MARK: 系统跳转

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// 相册「部分」授权：系统选择器，管理可见照片。
    func manageLimitedPhotos() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var vc = scene.keyWindow?.rootViewController else { return }
        while let next = vc.presentedViewController { vc = next }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: vc)
    }

    // MARK: 条（stream_marks）

    private func setMark(_ p: HiPermission, state: String) {
        guard let model else { return }
        try? model.vault.upsert(StreamMark(kind: .permission, key: p.rawValue, state: state))
        if let m = (try? model.vault.mark(.permission, key: p.rawValue)) ?? nil { model.noteStore.refresh(days: [m.createdAt]) }
    }

    private func clearMark(_ p: HiPermission) {
        guard let model else { return }
        let day = ((try? model.vault.mark(.permission, key: p.rawValue)) ?? nil)?.createdAt
        try? model.vault.deleteMark(.permission, key: p.rawValue)
        if let day { model.noteStore.refresh(days: [day]) }
    }
}
