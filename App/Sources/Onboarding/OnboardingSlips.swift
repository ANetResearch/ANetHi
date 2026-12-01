import HiCore
import HiDesign
import SwiftUI

/// WP5 入口：setting / permission / setup 三类条的内容视图。WP3 的流经 `SlipRegistry.shared.content(for:)` 渲染，
/// 返回的是**整条内容**（`HiSlip` 外框 + 正文 + 章 + 动作）；rail（时间/图标）由流外层的 `HiMarginRow` 负责。
enum OnboardingSlips {
    @MainActor static func register(into registry: SlipRegistry, model: AppModel) {
        SettingsLedger.shared.model = model
        PermissionCoordinator.shared.model = model
        SetupGuide.shared.model = model
        registry.register(SetupSlipProvider())
        // AppModel.init 尚未返回：引导在下一轮主线程循环里开始。
        Task { @MainActor in
            SetupGuide.shared.start()
            await PermissionCoordinator.shared.refresh()
        }
    }
}

@MainActor
struct SetupSlipProvider: SlipContentProvider {
    func ownsChrome(for slip: SlipModel) -> Bool { true }
    func content(for slip: SlipModel) -> AnyView? {
        switch (slip.kind, slip.payload) {
        case (.setting, .setting(let p)):
            return AnyView(SettingSlipView(eventID: slip.id, payload: p))
        case (.permission, .mark(let m)):
            guard let perm = HiPermission(rawValue: m.key) else { return nil }
            return AnyView(PermissionSlipView(permission: perm, state: m.state))
        case (.setup, .mark(let m)):
            guard let step = SetupGuide.Step(rawValue: m.key) else { return nil }
            return AnyView(SetupSlipView(step: step, state: m.state, payload: m.raw))
        default:
            return nil
        }
    }
}

// MARK: - SETTING（§5.17）

struct SettingSlipView: View {
    let eventID: String
    let payload: SettingPayload

    private var key: SettingKey? { SettingKey(rawValue: payload.key) }

    var body: some View {
        let ledger = SettingsLedger.shared
        let canUndo = ledger.canUndo(key: payload.key, to: payload.to, undone: payload.undone)
        let stamp: HiStampKind = payload.undone ? .custom(L("UNDONE")) : .done
        if canUndo {
            HiSlip(label: L("SETTING"), stamp: stamp, content: { text }, actions: {
                HiChip(L("Undo"), icon: .refreshCw) {
                    ledger.undo(eventID: eventID, key: payload.key, from: payload.from, to: payload.to)
                    HiHaptics.impactLight()
                }
            })
        } else {
            HiSlip(label: L("SETTING"), stamp: stamp, content: { text })
        }
    }

    @ViewBuilder private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(key?.title ?? payload.key).hi(.noteStrong).foregroundStyle(Color.sh.foreground)
                Spacer(minLength: 8)
                Text("\(name(payload.from)) → \(name(payload.to))")
                    .hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                    .multilineTextAlignment(.trailing)
            }
            if let line { Text(line).hi(.margin).foregroundStyle(Color.sh.mutedForeground) }
        }
        .accessibilityElement(children: .combine)
    }

    private func name(_ v: String) -> String { key?.valueName(v) ?? v }

    private var line: String? {
        if payload.undone { return LF("Undone · back to %@", name(payload.from)) }
        return key?.afterLine(payload.to)
    }
}

// MARK: - PERMISSION（§5.16）

struct PermissionSlipView: View {
    let permission: HiPermission
    let state: String
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            switch state {
            case "denied": off
            case "limited": limited
            default: ask
            }
        }
        .onChange(of: phase) { _, p in if p == .active, state != "needed" { PermissionCoordinator.shared.rescan(permission) } }
    }

    /// 预热：一句话说清要什么、为什么、数据去哪。点「继续」才有系统弹框。
    private var ask: some View {
        HiSlip(label: permission.name, stamp: .custom(L("NEEDED")), content: {
            Text(permission.body).hi(.note).foregroundStyle(Color.sh.foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
        }, actions: {
            HiChip(L("Not now"), style: .plain) { PermissionCoordinator.shared.notNow(permission) }
            Spacer(minLength: 0)
            HiChip(L("Continue"), style: .primary) { PermissionCoordinator.shared.continueTapped(permission) }
        })
    }

    /// 被拒：折叠成一行，指向系统设置，不重复弹。
    private var off: some View {
        HiSlip(label: permission.name, stamp: .custom(L("OFF"))) {
            oneLine(permission.offLine, action: L("Open Settings")) { PermissionCoordinator.shared.openSettings() }
        }
    }

    private var limited: some View {
        HiSlip(label: permission.name, stamp: .custom(L("LIMITED"))) {
            oneLine(L("Reading only your selected photos"), action: L("Manage")) { PermissionCoordinator.shared.manageLimitedPhotos() }
        }
    }

    private func oneLine(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text("\(text) ·").hi(.note).foregroundStyle(Color.sh.foreground).lineLimit(1)
                HiChip(action, style: .outline, action: perform)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(text).hi(.note).foregroundStyle(Color.sh.foreground)
                HiChip(action, style: .outline, action: perform)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - SETUP（§5.18）

struct SetupSlipView: View {
    let step: SetupGuide.Step
    let state: String
    let payload: String

    var body: some View {
        switch step {
        case .welcome: welcome
        case .step1: Step1(done: state == "done")
        case .step2: Step2(done: state == "done", choice: payload)
        case .step3: Step3(done: state == "done")
        }
    }

    /// Hi 的两行批注（无条外框）。
    private var welcome: some View {
        VStack(alignment: .leading, spacing: 4) {
            HiMarginNote(L("This is your note. Write, talk, paste."), editable: false)
            HiMarginNote(L("I'll tidy up. Everything stays on this phone."), editable: false)
        }
    }

    private struct Step1: View {
        let done: Bool
        @State private var collapsed = true
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                if done {
                    HiSlip(label: LF("STEP %lld/3", 1), stamp: .done, collapsed: $collapsed) {
                        Text(L("Try one. Tap the mic below and talk, or just type.")).hi(.note).foregroundStyle(Color.sh.foreground)
                    }
                    HiMarginNote(L("Saved. You can do this from Control Center too."), editable: false)
                } else {
                    HiSlip(label: LF("STEP %lld/3", 1), content: {
                        Text(L("Try one. Tap the mic below and talk, or just type.")).hi(.note).foregroundStyle(Color.sh.foreground)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }, actions: {
                        HiChip(L("Skip"), style: .plain) { SetupGuide.shared.skip(.step1) }
                        Spacer(minLength: 0)
                    })
                }
            }
        }
    }

    private struct Step2: View {
        let done: Bool
        let choice: String
        @State private var collapsed = true
        private let options = ["on", "own", "off"]

        var body: some View {
            if done {
                HiSlip(label: LF("STEP %lld/3", 2), stamp: .done, collapsed: $collapsed) { body2(readonly: true) }
            } else {
                HiSlip(label: LF("STEP %lld/3", 2), content: { body2(readonly: false) }, actions: {
                    // 第三种选择（自带 Key）收进动作行的文字入口：条内最多 2 个 chip。
                    HiChip(L("Own key"), style: .plain) { HiHaptics.selection(); SetupGuide.shared.chooseCloud("own") }
                    HiChip(L("Skip"), style: .plain) { SetupGuide.shared.skip(.step2) }
                    Spacer(minLength: 0)
                })
            }
        }

        private func title(_ v: String) -> String {
            switch v { case "on": "DeepSeek"; case "own": L("Own key"); default: L("This phone only") }
        }

        private func body2(readonly: Bool) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Cloud answers")).hi(.noteStrong).foregroundStyle(Color.sh.foreground)
                Text(L("Pick where answers come from. Change it any time in the Archive.")).hi(.note).foregroundStyle(Color.sh.foreground)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { chips(readonly) }
                    VStack(alignment: .leading, spacing: 4) { chips(readonly) }
                }
                if choice == "own" {
                    HStack(spacing: 8) {
                        Text(L("Add the key in Archive, Advanced")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                        HiChip(L("Open Archive"), style: .outline) { HiRoutes.openArchive(section: .advanced) }
                    }
                }
            }
        }

        @ViewBuilder private func chips(_ readonly: Bool) -> some View {
            ForEach(readonly || choice == "own" ? options : ["on", "off"], id: \.self) { v in
                HiChip(title(v), style: choice == v ? .primary : .outline, disabled: readonly && choice != v) {
                    HiHaptics.selection()
                    SetupGuide.shared.chooseCloud(v)
                }
            }
        }
    }

    private struct Step3: View {
        let done: Bool
        @State private var collapsed = true
        @State private var showHint: FasterEntry?
        private var ready: Set<FasterEntry> { FasterEntries.shared.ready }

        var body: some View {
            Group {
                if done {
                    HiSlip(label: LF("STEP %lld/3", 3), stamp: .done, collapsed: $collapsed) { rows }
                } else {
                    HiSlip(label: LF("STEP %lld/3", 3), content: { rows }, actions: {
                        HiChip(L("Skip"), style: .plain) { SetupGuide.shared.skip(.step3) }
                        Spacer(minLength: 0)
                    })
                }
            }
            .task { await FasterEntries.shared.refresh(model: SetupGuide.shared.model) }
        }

        private var rows: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Faster ways in")).hi(.noteStrong).foregroundStyle(Color.sh.foreground)
                ForEach(FasterEntry.allCases) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(e.title).hi(.note).foregroundStyle(Color.sh.foreground)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            trailing(e)
                        }
                        if showHint == e || (e == .backTap && !ready.contains(e)) { Text(e.hint).hi(.margin).foregroundStyle(Color.sh.mutedForeground) }
                    }
                }
            }
        }

        @ViewBuilder private func trailing(_ e: FasterEntry) -> some View {
            if e == .backTap {
                HiChip(ready.contains(e) ? L("Ready") : L("I set it up"), style: ready.contains(e) ? .plain : .outline) {
                    SetupGuide.shared.engagedStep3()
                    FasterEntries.shared.toggleManual(e, model: SetupGuide.shared.model)
                }
            } else if ready.contains(e) {
                Text(L("Ready")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
            } else {
                HiChip(L("Add"), style: .outline) {
                    SetupGuide.shared.engagedStep3()
                    if e == .screenshots { FasterEntries.shared.enableScreenshots(model: SetupGuide.shared.model) }
                    else { Motion.animate(Motion.smooth) { showHint = showHint == e ? nil : e } }
                }
            }
        }
    }
}
