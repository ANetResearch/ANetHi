#if DEBUG
import Foundation
import HiCore
import HiDesign
import HiIntent
import SwiftUI
import UIKit

/// 意图路由的场景（意图规格 8、9；ROUTER-APP 的截图与 UI 测试）。路由、判别器、策略、Stage、Trace 都是真的；换掉的只有网络与系统：
/// 本机 agent 的内核是 `FakeHarnessEngine`，对话回答来自一段脚本（`BrainBox.chatOverride`），提醒通知是 `FixtureReminderScheduler`，
/// 所以没有网络、没有系统权限弹窗也能把整条链走通。
///
/// `-HiScene intent`（夹具 `empty` / `typical-day` / `approval-low` …）+ 启动参数：
/// - `-HiDraft <text>`：输入框里放这句话 · `-HiFocus 1`：弹出键盘 · `-HiSend 1`：等判别后按发送键发出（`-HiManual note|remind|recall|chat|task.phone|task.computer|app`：先手选）
/// - `-HiOpen mode-menu|send-menu|change-menu`：打开对应的菜单 · `-HiAttach error|receipt|doc`：附一张在本机渲染出文字的截图（OCR 是真的 Vision）
/// - `-HiAttachFile <path>`（`-HiAttachShot 1` = 截图）：附一张图片文件（UI 测试夹具），照片的问题（意图规格 §7.1）用
/// - `-HiNotifications denied`：提醒通知「被关」· `-HiAlarms denied`：闹钟权限「被关」（round 6）· `-HiPaired 1`：有一台已配对的电脑 · `-HiAgent none`：本机没有模型（任务无处可去）
enum RouterScenes {
    private static var zh: Bool { LanguageStore.current == .zhHans }
    @MainActor static func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    /// 把网络与系统换成可预期的替身。
    @MainActor static func fakes(_ s: NoteSession) {
        if DebugScenes.arg("-HiAgent") == "none" { _ = AgentScenes.useFake(configured: false) } else { _ = AgentScenes.useFake() }
        let r = FixtureReminderScheduler(granted: DebugScenes.arg("-HiNotifications") != "denied")
        r.alarmsGranted = DebugScenes.arg("-HiAlarms") != "denied"
        s.reminders = r
        let isZh = zh
        let answer = isZh ? "溏心蛋一般煮 6 到 7 分钟：水开后下锅，煮好立刻过冰水。" : "Soft-boiled eggs take about 6 to 7 minutes: lower them into boiling water, then move them to ice water."
        s.model.brainBox.chatOverride = { _, _, _ in
            AsyncStream { c in
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    var rest = Substring(answer)
                    while !rest.isEmpty {
                        let n = min(rest.count, isZh ? 6 : 14)
                        c.yield(.text(String(rest.prefix(n))))
                        rest = rest.dropFirst(n)
                        try? await Task.sleep(for: .milliseconds(60))
                    }
                    c.yield(.privacy(used: 0, redacted: 0, blocked: 0, model: "fixture"))
                    c.finish()
                }
            }
        }
    }

    /// 本机渲染一张「像截图」的图：文字是真的，Vision 读它，不是写死的 OCR 结果。
    @MainActor static func renderShot(_ kind: String) -> URL {
        let lines: [String]
        switch kind {
        case "receipt": lines = ["Corner Cafe", "Coffee 3.50", "Bagel 4.25", "Tax 0.62", "Total 8.37"]
        case "doc": lines = ["Quarterly plan", "1. Ship the router", "2. Review the privacy copy", "3. Plan the next trial", "4. Write the notes", "5. Send the summary", "6. Close the loop"]
        case "zh-chat": lines = ["Jason 10:42", "周四的评审改到下午三点", "我 10:45", "好的，我把材料带上", "Jason 10:46", "顺便把预算表也发我一下"]
        default: lines = ["Build failed", "error: cannot find 'router' in scope", "HomeComposer.swift:42:13", "Command SwiftCompile failed with a nonzero exit code"]
        }
        let size = CGSize(width: 1000, height: 640)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            for (i, l) in lines.enumerated() {
                (l as NSString).draw(at: CGPoint(x: 40, y: 40 + CGFloat(i) * 80), withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 44, weight: .regular), .foregroundColor: UIColor.black])
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("router-shot-\(kind).png")
        try? img.pngData()?.write(to: url)
        return url
    }

    @MainActor static func choice(_ name: String) -> ModeChoice? {
        switch name {
        case "note": ModeChoice(mode: .note)
        case "remind": ModeChoice(mode: .remind)
        case "recall": ModeChoice(mode: .recall)
        case "chat": ModeChoice(mode: .chat)
        case "task.phone": ModeChoice(mode: .task, place: .phone)
        case "task.computer": ModeChoice(mode: .task, place: .computer)
        case "reply": ModeChoice(mode: .reply)
        case "app": ModeChoice(mode: .app)
        default: nil
        }
    }

    @MainActor static func register() {
        DebugScenes.register(name: "intent") { s in
            fakes(s)
            await wait(300)
            if let a = DebugScenes.arg("-HiAttach") {
                s.addAttachment(PendingAttachment(title: V3.composer("attach.shot"), icon: .scan, value: .image(renderShot(a)), isScreenshot: true))
            }
            if let path = DebugScenes.arg("-HiAttachFile") {
                // A fixture image from the UI test bundle (copied to the host's /tmp by the test): real Vision, like a photo from the camera.
                let src = URL(fileURLWithPath: path)
                let dst = FileManager.default.temporaryDirectory.appendingPathComponent("router-file-" + src.lastPathComponent)
                try? FileManager.default.removeItem(at: dst)
                try? FileManager.default.copyItem(at: src, to: dst)
                let shot = DebugScenes.arg("-HiAttachShot") == "1"
                s.addAttachment(PendingAttachment(title: V3.composer(shot ? "attach.shot" : "attach.camera"), icon: shot ? .scan : .camera,
                                                  value: .image(dst), isScreenshot: shot))
            }
            if let d = DebugScenes.arg("-HiDraft") { s.draft = d }
            if DebugScenes.arg("-HiFocus") == "1" { s.requestFocus() }
            await wait(1100)
            if let m = DebugScenes.arg("-HiManual").flatMap(choice) { s.chooseMode(m); await wait(300) }
            if DebugScenes.arg("-HiSend") == "1" {
                _ = await s.sendDraft()
                await wait(1600)
            }
            switch DebugScenes.arg("-HiOpen") {
            case "mode-menu": s.stage.modeMenuOpen = true
            case "send-menu": s.stage.sendMenuOpen = true
            case "change-menu": s.stage.changeMenuOpen = true
            default: break
            }
        }
    }
}
#endif
