#if DEBUG
import Foundation
import HiCore
import SwiftUI

/// Note document scenes (doc ux-v4/34). Each writes a fixture note with a document into the session's vault (use a fixture vault:
/// `-HiFixture empty` or `typical-day`), then shows it:
///
/// | Scene | What it shows |
/// |---|---|
/// | `doc-md` | Peek of a Markdown report (title, first lines, Open, Read here) |
/// | `doc-md-full` | the Markdown report full screen |
/// | `doc-html` | Peek of an HTML report |
/// | `doc-html-full` | the HTML report full screen (remote content blocked) |
///
/// The documents follow the app language (`-HiLang`). The HTML one has a table, a button that counts taps ("Clicks: n") and probes that
/// try the network (fetch, an image, a CSS url(), an iframe, a WebSocket): it writes "Remote: blocked" when none of them got through.
@MainActor
enum DocumentScenes {
    static let markdownID = "mem_fixture_doc_md"
    static let htmlID = "mem_fixture_doc_html"

    static func register() {
        DebugScenes.register(name: "doc-md") { s in await seedAndPeek(s, markdownID) }
        DebugScenes.register(name: "doc-md-full") { s in await seedAndOpen(s, markdownID) }
        DebugScenes.register(name: "doc-html") { s in await seedAndPeek(s, htmlID) }
        DebugScenes.register(name: "doc-html-full") { s in await seedAndOpen(s, htmlID) }
    }

    static func seed(_ vault: Vault) {
        let zh = LanguageStore.current == .zhHans
        let now = Date()
        func put(_ id: String, _ title: String, _ format: DocumentFormat, _ body: String, _ plain: String) {
            guard let asset = try? DocumentStore.write(body, format: format, memoryID: id, in: vault) else { return }
            let m = MemoryItem(id: id, kind: .text, capturedAt: now, entry: .agent, title: title, contentText: plain, sourceApp: "hi-agent", assets: [asset], status: .ready)
            try? vault.upsert(m)
        }
        let md = zh ? markdownZH : markdownEN
        put(markdownID, zh ? "康冠科技调研报告" : "Kangguan research", .markdown, md, MarkdownParser.plainText(MarkdownParser.parse(md)))
        let html = zh ? htmlPage(zh: true) : htmlPage(zh: false)
        put(htmlID, zh ? "交互式报告" : "Interactive report", .html, html, HTMLPlain.text(html))
    }

    private static func seedAndPeek(_ s: NoteSession, _ id: String) async {
        seed(s.store.vault)
        try? await Task.sleep(for: .milliseconds(400))
        s.stage.open(.peek(entryID: id))
    }

    private static func seedAndOpen(_ s: NoteSession, _ id: String) async {
        seed(s.store.vault)
        try? await Task.sleep(for: .milliseconds(400))
        await DocumentViewer.shared.open(memoryID: id, vault: s.store.vault)
    }

    // MARK: fixtures

    static let markdownEN = """
    # Kangguan Technology: research report

    Kangguan Technology (001308) makes **smart displays**: interactive flat panels for classrooms and offices, and TVs sold under
    customers' brands [1]. This report covers *2024 and 2025* and reads the annual report and two news pieces.

    ## Business at a glance

    | Item | 2024 | 2025 | Change | Note |
    | :--- | ---: | ---: | ---: | :--- |
    | Revenue (CNY bn) | 13.7 | 15.0 | +9.5% | Interactive panels led the growth |
    | Overseas share | 48% | 53% | +5 pt | Mostly Europe and Latin America |
    | Gross margin | 17.2% | 16.4% | -0.8 pt | Panel prices rose in the second half |
    | R&D spend (CNY m) | 610 | 702 | +15.1% | `R&D` includes the display lab |

    ## What to watch

    1. Panel prices: a rise of 10% cuts the gross margin by about 1 pt [2].
    2. Currency: more than half of revenue is in USD and EUR.
       - Hedged share: about 40%
       - Unhedged: the rest
    3. Customers: the top five buy ~45% of output.

    ## Follow-ups

    - [x] Read the 2025 annual report
    - [ ] Compare with BOE's panel price outlook
    - [ ] Ask the IR team about the Mexico plant

    > Interactive panels kept the company's growth while TV margins narrowed. The overseas share is the number to watch next year.

    ```
    revenue_growth = (15.0 - 13.7) / 13.7  # 0.0949, about 9.5% year on year, from the consolidated income statement
    ```

    ---

    ## Sources

    [1] Company profile, https://news.example.com/ktc-profile
    [2] Annual report 2025, https://ir.example.com/ktc/annual-2025
    """

    static let markdownZH = """
    # 康冠科技调研报告

    康冠科技（001308）是一家**智能显示**产品制造商：主营教育与办公用的智能交互平板，并为客户品牌代工智能电视 [1]。
    本报告覆盖 *2024 与 2025 年*，资料来自年报与两篇报道。

    ## 业务概览

    | 指标 | 2024 | 2025 | 变化 | 备注 |
    | :--- | ---: | ---: | ---: | :--- |
    | 营业收入（亿元） | 137 | 150 | +9.5% | 交互平板拉动增长 |
    | 境外收入占比 | 48% | 53% | +5 个百分点 | 以欧洲与拉美为主 |
    | 毛利率 | 17.2% | 16.4% | -0.8 个百分点 | 下半年面板涨价 |
    | 研发投入（百万元） | 610 | 702 | +15.1% | `研发` 含显示实验室 |

    ## 看点与风险

    1. 面板价格：上涨 10% 约使毛利率下降 1 个百分点 [2]。
    2. 汇率：一半以上收入以美元和欧元结算。
       - 已对冲：约 40%
       - 未对冲：其余部分
    3. 客户集中：前五大客户约占出货的 45%。

    ## 后续跟进

    - [x] 读完 2025 年年报
    - [ ] 对比京东方的面板价格展望
    - [ ] 向投资者关系部门询问墨西哥工厂

    > 交互平板撑住了增长，电视业务的利润在收窄。明年最该看的数字是境外收入占比。

    ```
    revenue_growth = (150 - 137) / 137  # 0.0949，同比约 9.5%，取自合并利润表
    ```

    ---

    ## 来源

    [1] 公司简介, https://news.example.com/ktc-profile
    [2] 2025 年年报, https://ir.example.com/ktc/annual-2025
    """

    static func htmlPage(zh: Bool) -> String {
        let t = zh ? "交互式报告" : "Interactive report"
        let intro = zh ? "这是一份自包含的网页报告：样式与脚本都写在页面里。" : "A self-contained web report: its styles and script are inside the page."
        let add = zh ? "加一" : "Add one"
        let clicks = zh ? "点击" : "Clicks"
        return """
        <!DOCTYPE html>
        <html lang="\(zh ? "zh-Hans" : "en")"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(t)</title>
        <style>
        :root { color-scheme: light dark; --fg: #0a0a0a; --muted: #737373; --line: #e5e5e5; --bg: #ffffff; }
        @media (prefers-color-scheme: dark) { :root { --fg: #fafafa; --muted: #a1a1a1; --line: rgba(255,255,255,.12); --bg: #0a0a0a; } }
        body { font: 16px/1.55 -apple-system, "PingFang SC", sans-serif; color: var(--fg); background: var(--bg); margin: 0; padding: 8px 20px 40px; }
        h1 { font-size: 24px; margin: 8px 0 4px; } p { color: var(--muted); }
        table { border-collapse: collapse; width: 100%; margin: 16px 0; } th, td { text-align: left; padding: 8px 4px; border-bottom: .5px solid var(--line); }
        td.n { text-align: right; font-variant-numeric: tabular-nums; }
        .bar { height: 8px; background: var(--fg); border-radius: 4px; transition: width .3s; }
        button { font: inherit; padding: 8px 16px; border-radius: 8px; border: .5px solid var(--line); background: transparent; color: var(--fg); }
        .probe { background-image: url(https://example.com/hi-probe-css.png); }
        </style></head>
        <body>
        <h1>\(t)</h1>
        <p>\(intro)</p>
        <table><thead><tr><th>\(zh ? "指标" : "Item")</th><th>2024</th><th>2025</th></tr></thead>
        <tbody><tr><td>\(zh ? "营业收入（亿元）" : "Revenue (CNY bn)")</td><td class="n">13.7</td><td class="n">15.0</td></tr>
        <tr><td>\(zh ? "境外收入占比" : "Overseas share")</td><td class="n">48%</td><td class="n">53%</td></tr></tbody></table>
        <div class="bar" id="bar" style="width: 20%"></div>
        <p><button id="add" type="button">\(add)</button> <span id="count">\(clicks): 0</span></p>
        <p id="remote">Remote: checking</p>
        <div class="probe"></div>
        <img id="img" src="https://example.com/hi-probe.png" alt="" width="1" height="1">
        <iframe id="frame" src="https://example.com/hi-probe-frame" width="1" height="1" style="border:0"></iframe>
        <p><a href="https://example.com/hi-link">example.com</a></p>
        <script>
        var n = 0;
        document.getElementById('add').addEventListener('click', function () {
          n += 1; document.getElementById('count').textContent = '\(clicks): ' + n;
          document.getElementById('bar').style.width = Math.min(100, 20 + n * 20) + '%';
        });
        var got = [];
        function done() { document.getElementById('remote').textContent = got.length ? 'Remote: loaded ' + got.join(',') : 'Remote: blocked'; }
        var img = document.getElementById('img');
        var checks = [
          fetch('https://example.com/hi-probe-fetch', { cache: 'no-store' }).then(function () { got.push('fetch'); }, function () {}),
          new Promise(function (r) { try { var x = new XMLHttpRequest(); x.open('GET', 'https://example.com/hi-probe-xhr');
            x.onload = function () { got.push('xhr'); r(); }; x.onerror = r; x.send(); } catch (e) { r(); } }),
          new Promise(function (r) { try { var w = new WebSocket('wss://example.com/hi-probe-ws');
            w.onopen = function () { got.push('ws'); r(); }; w.onerror = r; w.onclose = r; } catch (e) { r(); } })
        ];
        Promise.all(checks).then(function () { setTimeout(function () { if (img.complete && img.naturalWidth > 0) { got.push('img'); } done(); }, 1500); });
        </script>
        </body></html>
        """
    }
}
#endif
