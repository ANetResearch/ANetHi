#if DEBUG
import Foundation
import HiCore
import SwiftUI

/// Rich text scenes (doc ux-v4/36 "markdown"). Stage answers rewrite the fixture's main Ask (use `-HiFixture ask-3-sources`); the report
/// scenes write a note with a Markdown document and its media into the vault (use `-HiFixture empty`). Everything is local: the image
/// and the video are bundled fixtures (`App/Resources/DebugDocs/doc-fixture-*`, never in Release) copied into the vault's files area,
/// so the scenes and their UI test never touch the network.
///
/// | Scene | What it shows |
/// |---|---|
/// | `md-answer-short` | a short answer with strong, emphasis, code and citations (CJK emphasis next to punctuation in zh) |
/// | `md-answer-rich` | an answer with a heading, a nested list, a table and a link: the document renderer on the Stage |
/// | `md-answer-streaming` | the same answer cut mid-stream inside an open `**` (`-HiPause stream@f` cuts at a fraction instead) |
/// | `doc-rich` | Peek of a report with text, an image, a video, a link card, a table and code |
/// | `doc-rich-full` | that report full screen |
/// | `doc-rich-image` | that report full screen with its image opened full screen |
@MainActor
enum MarkdownScenes {
    static let reportID = "mem_fixture_doc_rich"

    static func register() {
        DebugScenes.register(name: "md-answer-short") { s in await answer(s, short, state: .done) }
        DebugScenes.register(name: "md-answer-rich") { s in await answer(s, rich, state: .done) }
        DebugScenes.register(name: "md-answer-streaming") { s in
            let full = rich
            let n: Int
            if let f = DebugScenes.pauseFraction("stream") { n = max(1, Int(Double(full.count) * f)) }
            else if let r = full.range(of: zh ? "**截止日" : "**Deadl") { n = full.distance(from: full.startIndex, to: r.upperBound) }
            else { n = full.count / 2 }
            await answer(s, String(full.prefix(n)), state: .streaming)
        }
        DebugScenes.register(name: "doc-rich") { s in
            seedReport(s.store.vault)
            try? await Task.sleep(for: .milliseconds(400))
            s.stage.open(.peek(entryID: reportID))
        }
        DebugScenes.register(name: "doc-rich-full") { s in
            seedReport(s.store.vault)
            try? await Task.sleep(for: .milliseconds(400))
            await DocumentViewer.shared.open(memoryID: reportID, vault: s.store.vault)
        }
        DebugScenes.register(name: "doc-rich-image") { s in
            seedReport(s.store.vault)
            try? await Task.sleep(for: .milliseconds(400))
            await DocumentViewer.shared.open(memoryID: reportID, vault: s.store.vault)
            try? await Task.sleep(for: .milliseconds(1200))
            if let img = UIImage(contentsOfFile: s.store.vault.filesDirectory.appendingPathComponent(chartPath).path) {
                MediaViewer.presentImage(img, label: zh ? "营收（亿元）" : "Revenue, CNY bn")
            }
        }
    }

    private static var zh: Bool { LanguageStore.current == .zhHans }

    private static func answer(_ s: NoteSession, _ text: String, state: AskRecord.State) async {
        let v = s.store.vault
        if var a = (try? v.ask(id: HomeFixtures.mainAskID)) ?? nil {
            a.answer = text; a.state = state
            try? v.upsert(a); s.refreshToday()
        }
        try? await Task.sleep(for: .milliseconds(150))
        V4HomeScenes.present(s)
    }

    // MARK: fixtures

    static var short: String {
        zh ? "合同在**周一的邮件笔记**里[1]。Aria 把截止日期改到了*周五*[2]，签字前先读 `第九条`。"
           : "The contract is in your **email note from Monday**[1]. Aria moved the deadline to *Friday*[2]; read `clause 9` before you sign."
    }

    static var rich: String {
        zh ? """
        合同有三处变化[1]：

        ## 变化

        - **期限**：从 12 个月改为 24 个月
        - **截止日期（周五）**的安排[2]
          - Aria 周四发来最终数字
        - ~~口头确认~~ 改为书面确认

        | 条款 | 之前 | 现在 |
        | --- | --- | --- |
        | 第 9 条 续约 | 12 个月 | 24 个月 |
        | 第 14 条 付款 | 30 天 | 45 天 |

        签字前请看[北风公司条款](https://northwind.example.com/terms)。
        """ : """
        Three things changed in the contract[1]:

        ## Changes

        - **Term**: from 12 to 24 months
        - **Deadline**: moved to *Friday*[2]
          - Aria sends the final numbers on Thursday
        - ~~Verbal OK~~ now in writing

        | Clause | Before | Now |
        | --- | --- | --- |
        | 9. Renewal | 12 months | 24 months |
        | 14. Payment | 30 days | 45 days |

        Read [the Northwind terms](https://northwind.example.com/terms) before you sign.
        """
    }

    static let chartPath = "docs/media/rev-chart.jpg"
    static let clipPath = "docs/media/walkthrough.mp4"

    static func seedReport(_ vault: Vault) {
        let fm = FileManager.default
        let dir = vault.filesDirectory.appendingPathComponent("docs/media", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (name, ext, path) in [("doc-fixture-chart", "jpg", chartPath), ("doc-fixture-clip", "mp4", clipPath)] {
            let to = vault.filesDirectory.appendingPathComponent(path)
            if !fm.fileExists(atPath: to.path), let from = Bundle.main.url(forResource: name, withExtension: ext) { try? fm.copyItem(at: from, to: to) }
        }
        let md = zh ? reportZH : reportEN
        guard let asset = try? DocumentStore.write(md, format: .markdown, memoryID: reportID, in: vault) else { return }
        let m = MemoryItem(id: reportID, kind: .text, capturedAt: Date(), entry: .agent, title: zh ? "康冠科技：智能显示" : "Kangguan: smart displays",
                           contentText: MarkdownParser.plainText(MarkdownParser.parse(md)), sourceApp: "hi-agent", assets: [asset], status: .ready)
        try? vault.upsert(m)
    }

    static let reportEN = """
    # Kangguan Technology: smart displays

    Kangguan (001308) makes **interactive flat panels** for classrooms and offices, and TVs sold under customers' brands [1]. Revenue grew *9.5%* in 2025.

    ![Revenue, CNY bn, 2023 to 2026E](docs/media/rev-chart.jpg)

    ## The numbers

    | Item | 2024 | 2025 | Change |
    | :--- | ---: | ---: | ---: |
    | Revenue (CNY bn) | 13.7 | 15.0 | +9.5% |
    | Overseas share | 48% | 53% | +5 pt |
    | Gross margin | 17.2% | 16.4% | -0.8 pt |

    ## The product in one minute

    ![A one-minute walk-through of the panel](docs/media/walkthrough.mp4)

    - Panels for classrooms and offices
      - 65 to 98 inches, Android and Windows modules
    - TVs under customers' brands
    - [x] Checked against the 2025 annual report

    > The overseas share is the number to watch next year.

    ```python
    growth = (15.0 - 13.7) / 13.7  # 0.0949, about 9.5% year on year
    ```

    Further reading:

    https://ir.example.com/ktc/annual-2025

    ## Sources

    [1] Company profile, https://news.example.com/ktc-profile
    """

    static let reportZH = """
    # 康冠科技：智能显示

    **康冠科技（001308）**的主营是教育与办公用的**智能交互平板**，并为客户品牌代工智能电视 [1]。2025 年营收增长 *9.5%*。

    ![营收（亿元），2023 至 2026E](docs/media/rev-chart.jpg)

    ## 关键数字

    | 指标 | 2024 | 2025 | 变化 |
    | :--- | ---: | ---: | ---: |
    | 营业收入（亿元） | 137 | 150 | +9.5% |
    | 境外收入占比 | 48% | 53% | +5 个百分点 |
    | 毛利率 | 17.2% | 16.4% | -0.8 个百分点 |

    ## 一分钟看产品

    ![一分钟产品演示](docs/media/walkthrough.mp4)

    - 教育与办公交互平板
      - 65 至 98 英寸，安卓与 Windows 模块
    - 为客户品牌代工电视
    - [x] 已对照 2025 年年报核对

    > 境外收入占比是明年最值得看的数字。

    ```python
    growth = (150 - 137) / 137  # 0.0949，同比约 9.5%
    ```

    延伸阅读：

    https://ir.example.com/ktc/annual-2025

    ## 来源

    [1] 公司简介, https://news.example.com/ktc-profile
    """
}
#endif
