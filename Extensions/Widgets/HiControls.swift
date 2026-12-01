import AppIntents
import HiCore
import SwiftUI
import WidgetKit

// 控制中心 / 锁屏控件。图标是 Lucide 转出的自定义 SF Symbol（Symbols.xcassets，design ux-v2 D1：
// 只有 ControlWidget 因系统要求用 symbol 格式；其余界面一律 Lucide 矢量）。无红色：控件用系统着色。

struct RecordingValue: ControlValueProvider {
    var previewValue: Bool { false }
    func currentValue() async throws -> Bool { HiShared.recordingSince != nil }
}

/// 录一段：Toggle。开 = 开始录，关 = 停并保存；锁屏下不需解锁。
struct RecordControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: HiShared.recordKind, provider: RecordingValue()) { recording in
            ControlWidgetToggle(isOn: recording, action: ToggleRecordingIntent()) {
                Label("Record", image: recording ? "hi.stop" : "hi.mic")
            } valueLabel: { on in
                Text(on ? "Recording" : "Ready")
            }
        }
        .displayName("Record with Hi")
        .description("Start recording in one tap. When you finish, it’s transcribed and saved as a memory.")
    }
}

/// 讲给 Hi：打开 Hi 的 Show & Tell。
struct TellControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "chat.anet.hi.control.tell") {
            ControlWidgetButton(action: TellHiIntent()) {
                Label("Tell Hi", image: "hi.monitor-play")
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
                Label("Quick note", image: "hi.pen-line")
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
                Label("Lock Hi", image: locked ? "hi.lock" : "hi.lock-open")
            } valueLabel: { on in
                Text(on ? "Locked" : "Open")
            }
        }
        .displayName("Lock Hi")
        .description("Hi stops taking instructions and only captures. For meetings or when lending your phone.")
    }
}
