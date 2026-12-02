import SwiftUI

/// WP3 拥有 body。横向两页：便笺（428）+ 抽屉（160）；`isOpen` 双向绑定；`isLocked` 为真时禁用翻页（录音期间）。
/// 提交规则 / 手感数字见规格 §6.1。WP0 stub：只显示便笺，抽屉打开时并排铺在右侧，无手势。
struct StripPager<Note: View, Strip: View>: View {
    @Binding var isOpen: Bool
    var isLocked: Bool
    let note: Note
    let strip: Strip

    init(isOpen: Binding<Bool>, isLocked: Bool = false, @ViewBuilder note: () -> Note, @ViewBuilder strip: () -> Strip) {
        _isOpen = isOpen
        self.isLocked = isLocked
        self.note = note()
        self.strip = strip()
    }

    var body: some View {
        HStack(spacing: 0) {
            note.frame(maxWidth: .infinity)
            if isOpen { strip.frame(width: 160) }
        }
    }
}
