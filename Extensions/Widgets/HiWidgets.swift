import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct HiWidgetBundle: WidgetBundle {
    var body: some Widget {
        VoiceControl()
        NoteControl()
        CaptureLiveActivity()
    }
}

/// 控制中心 / 锁屏 / Action Button：一键录音。
struct VoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "chat.anet.hi.control.voice") {
            ControlWidgetButton(action: StartVoiceCaptureIntent()) {
                Label("Hi 录音", systemImage: "waveform")
            }
        }
        .displayName("Hi 录音")
        .description("一键开始录音，录完自动转写存为记忆。")
    }
}

/// 控制中心 / 锁屏：快速文字（打开 Hi 并聚焦输入）。
struct NoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "chat.anet.hi.control.note") {
            ControlWidgetButton(action: OpenHiNoteIntent()) {
                Label("Hi 记一下", systemImage: "square.and.pencil")
            }
        }
        .displayName("Hi 记一下")
        .description("打开 ANet Hi 直接输入。")
    }
}

/// 录音 / 录屏进行中：灵动岛 + 锁屏。
struct CaptureLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CaptureActivityAttributes.self) { ctx in
            HStack {
                Image(systemName: ctx.attributes.mode == .voice ? "waveform" : "rectangle.dashed.badge.record")
                    .foregroundStyle(.red)
                Text(ctx.attributes.mode == .voice ? "ANet Hi 正在录音" : "ANet Hi 正在录屏").font(.headline)
                Spacer()
                Text(ctx.state.startedAt, style: .timer).monospacedDigit().frame(width: 64)
                Button(intent: StopVoiceCaptureIntent()) { Image(systemName: "stop.circle.fill").font(.title) }
                    .buttonStyle(.plain).tint(.red)
            }
            .padding()
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Hi", systemImage: ctx.attributes.mode == .voice ? "waveform" : "record.circle").foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(ctx.state.startedAt, style: .timer).monospacedDigit().frame(width: 60)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Button(intent: StopVoiceCaptureIntent()) { Label("停止并保存", systemImage: "stop.fill") }
                        .tint(.red)
                }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(.red)
            } compactTrailing: {
                Text(ctx.state.startedAt, style: .timer).monospacedDigit().frame(width: 40)
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(.red)
            }
        }
    }
}
