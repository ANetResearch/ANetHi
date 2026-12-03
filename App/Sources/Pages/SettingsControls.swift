import HiDesign
import SwiftUI

/// 设置页的开关：`ShSwitch`（shadcn Switch）。
struct SettingsSwitch: View {
    let label: String
    let description: String?
    @Binding var isOn: Bool

    /// With a description the text, not the toggle, sets the row's height: it gets the same breathing room as an `ShItem` row.
    var body: some View {
        ShSwitch(isOn: $isOn, label: label, description: description)
            .padding(.vertical, description == nil ? 0 : 8)
    }
}

/// 设置分组：Geist Mono 大写小标签 + 一个 `outline` 的 `ShItem` 容器，里面的行用 `ShSeparator` 隔开。
struct SettingsGroup<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            PageLabel(title)
            ShItem(variant: .outline, size: .xs) {
                ShItemContent {
                    VStack(alignment: .leading, spacing: 0) { content }
                }
            }
        }
    }
}

/// 一行：标签 + 说明在左，控件在右（`ShField(orientation: .horizontal)`，最小高 44）。
struct SettingsRow<Control: View>: View {
    let label: String
    let description: String?
    let control: Control
    init(_ label: String, description: String? = nil, @ViewBuilder control: () -> Control) {
        self.label = label; self.description = description; self.control = control()
    }
    var body: some View {
        ShField(label, description: description, orientation: .horizontal) { control }
            .padding(.vertical, 4)
    }
}

/// 值文字（等宽小号 muted）。
struct SettingsValue: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground).multilineTextAlignment(.trailing)
    }
}
