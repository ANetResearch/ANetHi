#if DEBUG
import HiCore
import HiDesign
import SwiftUI

/// 规格 6.2 的**闸门**：`HiFlowText`（自定义 `Layout`：词视图 + 角标视图）能不能把行内引用角标排好——
/// 3 段、5 个角标、EN + zh（`-HiLang`）。看点：角标不撑高行、「最后一个词 + 角标」不拆行、`[2][3]` 并排、
/// 段尾角标、CJK 逐字换行且收尾标点不落行首、点按角标弹出的预览卡夹在 24 pt 边距内。
struct MarkerSpike: View {
    @State private var preview: Int?
    private var zh: Bool { LanguageStore.current == .zhHans }

    private var text: String {
        zh
        ? "合同在周一的邮件笔记里[1]。它来自北风公司，附有签字版，周五前寄回。\n\nAria 周六晚上打来电话[2]，说截止日期改到周五，周四会发来最终数字；日历上的评审是最后一个检查点[3]。\n\n简短地说：先读第九条，等周四的数字，周五评审之后再签[1][3]。"
        : "The contract is in your email note from Monday[1]. It came from Northwind with a signed copy attached, and the note says to return it by Friday.\n\nAria called on Saturday evening[2] and said the deadline moves to Friday, with the final numbers on Thursday. The review on your calendar is the last checkpoint[3].\n\nIn short: read clause nine, wait for Thursday's numbers, then sign on Friday after the review[1][3]."
    }

    private let titles = ["Contract email", "Voice, Aria call", "Screenshot"]

    var body: some View {
        let markup = AnswerMarkup.parse(text, citationCount: 3)
        VStack(alignment: .leading, spacing: 24) {
            HiText("marker-spike · \(markup.sources.count) sources · \(markup.tokens.filter { if case .marker = $0 { true } else { false } }.count) markers", .caption)
            HiFlowText(markup: markup, size: .title, selected: preview, markerLabel: { "Source \($0)" }, onMarker: { occ, _ in preview = (preview == occ ? nil : occ) })
            Spacer(minLength: 0)
        }
        .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 96).padding(.bottom, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.sh.background)
        .shHoverCard(isPresented: Binding(get: { preview != nil }, set: { if !$0 { preview = nil } }), anchorID: HiFlowText.anchorID(preview ?? 0)) {
            MarkerPreviewContent(info: CitationInfo(id: "x", title: zh ? "语音，Aria 来电" : "Voice, Aria call", icon: .mic, kindLabel: "Voice",
                                                    at: StreamFixtures.referenceNow.addingTimeInterval(-86_400 * 2), deleted: false,
                                                    excerpt: zh ? "截止日期改到周五，周四会发来最终数字" : "deadline moves to Friday, final numbers on Thursday",
                                                    matched: nil, sourceApp: nil, thumbnail: nil, fullText: ""), onOpen: {})
        }
        .task {
            if let a = DebugScenes.launch.drawer, a.kind == "marker", let n = Int(a.arg ?? "") { try? await Task.sleep(for: .milliseconds(400)); preview = n }
        }
    }
}
#endif
