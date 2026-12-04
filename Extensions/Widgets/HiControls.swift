import AppIntents
import HiCore
import SwiftUI
import WidgetKit

// 控制中心 / 锁屏控件。图标是 Lucide 转出的自定义 SF Symbol（Symbols.xcassets，design ux-v2 D1：
// 只有 ControlWidget 因系统要求用 symbol 格式；其余界面一律 Lucide 矢量）。无红色：控件用系统着色。

/// 控制中心标签：按 App 内语言查表（§10.4；系统只在重载控件时重新取）。
func hl(_ key: String) -> String { Bundle.main.hi.localizedString(forKey: key, value: nil, table: nil) }

struct RecordingValue: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { HiShared.recordingSince != nil }
}

/// 录一段：Toggle。开 = 开始录，关 = 停并保存；锁屏下不需解锁。
struct RecordControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: HiShared.recordKind, provider: RecordingValue()) { recording in
            ControlWidgetToggle(isOn: recording, action: ToggleRecordingIntent()) {
                Label(hl("Record"), image: recording ? "hi.stop" : "hi.mic")
            } valueLabel: { on in
                Text(verbatim: hl(on ? "Recording" : "Ready"))
            }
        }
        .displayName("Record with Hi")
        .description("Start recording in one tap. When you finish, it’s transcribed and saved as a memory.")
    }
}

/// Ask Hi / 问 Hi (round 5): the Action Button's control (Settings > Action Button > Controls > ANet Hi > Ask Hi), also usable in
/// Control Center and on the Lock Screen. Opens Hi straight into listening; pressing again ends it. Its glyph is Lucide
/// audio-lines, not the mic of "Record" (`RecordControl`), so the two Hi controls are told apart in the picker (round 5 review).
struct AskHiControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: HiShared.listenKind) {
            ControlWidgetButton(action: AskHiControlIntent()) {
                Label(hl("Ask Hi"), image: "hi.audio-lines")
            }
        }
        .displayName("Ask Hi")
        .description("Open ANet Hi and start listening. Press again to finish.")
    }
}

/// 讲给 Hi：打开 Hi 的 Show & Tell。
struct TellControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "chat.anet.hi.control.tell") {
            ControlWidgetButton(action: TellHiIntent()) {
                Label(hl("Tell Hi"), image: "hi.monitor-play")
            }
        }
        .displayName("Tell Hi")
        .description("Open ANet Hi and show it your screen while you explain.")
    }
}

/// 快速写：打开 Hi，键盘聚焦。
struct NoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "chat.anet.hi.control.note") {
            ControlWidgetButton(action: OpenHiNoteIntent()) {
                Label(hl("Quick note"), image: "hi.pen-line")
            }
        }
        .displayName("Hi quick note")
        .description("Open ANet Hi and start typing.")
    }
}

struct LockValue: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { HiLock.isOn }
}

/// 锁定 Hi：T0，Hi 拒绝一切下指令，只采集。
struct LockControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: HiShared.lockKind, provider: LockValue()) { locked in
            ControlWidgetToggle(isOn: locked, action: ToggleLockIntent()) {
                Label(hl("Lock Hi"), image: locked ? "hi.lock" : "hi.lock-open")
            } valueLabel: { on in
                Text(verbatim: hl(on ? "Locked" : "Open"))
            }
        }
        .displayName("Lock Hi")
        .description("Hi stops taking instructions and only captures. For meetings or when lending your phone.")
    }
}
