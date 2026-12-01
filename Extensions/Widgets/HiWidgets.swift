import ActivityKit
import AppIntents
import HiDesign
import SwiftUI
import WidgetKit

@main
struct HiWidgetBundle: WidgetBundle {
    init() { HiDesign.bootstrap() }
    var body: some Widget {
        VoiceControl()
        NoteControl()
        CaptureLiveActivity()
    }
}

// 例外说明：Control Center 的 Label 由系统渲染，只接受 SF Symbol 名或 asset 图片。
// 这里用 Lucide 生成的模板 asset（Assets/Icons.xcassets，矢量保留），不用 SF Symbols。
// 若真机上 Control 的自定义 asset 渲染异常，回退方案见 docs/design/visual/morphicons-swift-port.md §3。

/// 控制中心 / 锁屏 / Action Button：一键录音。
struct VoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "chat.anet.hi.control.voice") {
            ControlWidgetButton(action: StartVoiceCaptureIntent()) {
                Label("Record with Hi", image: "lucide-audio-lines")
            }
        }
        .displayName("Record with Hi")
        .description("Start recording in one tap. When you finish, it’s transcribed and saved as a memory.")
    }
}

/// 控制中心 / 锁屏：快速文字（打开 Hi 并聚焦输入）。
struct NoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "chat.anet.hi.control.note") {
            ControlWidgetButton(action: OpenHiNoteIntent()) {
                Label("Hi quick note", image: "lucide-message-circle")
            }
        }
        .displayName("Hi quick note")
        .description("Open ANet Hi and start typing.")
    }
}

/// 录音 / 录屏进行中：灵动岛 + 锁屏。图标用 HiDesign 的 Lucide 矢量，品牌红表示“进行中”。
struct CaptureLiveActivity: Widget {
    private func glyph(_ mode: CaptureActivityAttributes.Mode) -> LucideIcon { mode == .voice ? .audioLines : .screenShare }

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CaptureActivityAttributes.self) { ctx in
            HStack(spacing: 12) {
                Icon(glyph(ctx.attributes.mode), size: 20).foregroundStyle(Color.sh.brand)
                Text(ctx.attributes.mode == .voice ? LocalizedStringKey("ANet Hi is recording audio") : LocalizedStringKey("ANet Hi is recording your screen"))
                    .font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground)
                Spacer()
                Text(ctx.state.startedAt, style: .timer).font(.shMono(.sm)).monospacedDigit().foregroundStyle(Color.sh.mutedForeground)
                    .frame(width: 64, alignment: .trailing)
                Button(intent: StopVoiceCaptureIntent()) { Icon(.stop, size: 16) }
                    .buttonStyle(.sh(.outline, size: .icon))
            }
            .padding(16)
            .background(Color.sh.background)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) { Icon(glyph(ctx.attributes.mode), size: 16).foregroundStyle(Color.sh.brand); Text("Hi").font(.sh(.sm, .semibold)) }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(ctx.state.startedAt, style: .timer).font(.shMono(.sm)).monospacedDigit().frame(width: 60)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Button(intent: StopVoiceCaptureIntent()) {
                        HStack(spacing: 8) { Icon(.stop, size: 14); Text("Stop and save") }
                    }
                    .buttonStyle(.sh(.secondary, size: .sm))
                }
            } compactLeading: {
                Icon(.audioLines, size: 14).foregroundStyle(Color.sh.brand)
            } compactTrailing: {
                Text(ctx.state.startedAt, style: .timer).font(.shMono(.xs)).monospacedDigit().frame(width: 40)
            } minimal: {
                Icon(.audioLines, size: 14).foregroundStyle(Color.sh.brand)
            }
        }
    }
}
