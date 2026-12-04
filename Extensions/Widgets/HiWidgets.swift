import ActivityKit
import AppIntents
import HiDesign
import SwiftUI
import WidgetKit

@main
struct HiWidgetBundle: WidgetBundle {
    init() { HiDesign.bootstrap() }
    var body: some Widget {
        // 控制中心 / 锁屏控件（§10.1）
        AskHiControl()           // the Action Button's entry (round 5)
        RecordControl()
        TellControl()
        NoteControl()
        LockControl()
        // Live Activity（§10.2–10.3）
        CaptureLiveActivity()
        AgentLiveActivity()
        AgentPresenceLiveActivity()      // agent presence (one card per run; 17-agent-presence.md)
        // 主屏小组件（§10.6）
        HiMicWidget()
        HiRecentWidget()
    }
}
