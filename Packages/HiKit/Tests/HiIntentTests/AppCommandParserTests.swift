import Testing
import HiCore
@testable import HiIntent

@Suite struct AppCommandParserTests {
    private let table: [(String, AppCommand?)] = [
        // 语言
        ("切换到中文", .setLanguage(.zhHans)),
        ("切换到英文", .setLanguage(.en)),
        ("set the language to Chinese please", .setLanguage(.zhHans)),
        ("switch the app to English", .setLanguage(.en)),
        ("换成英语", .setLanguage(.en)),
        ("请把语言改成简体中文", .setLanguage(.zhHans)),
        ("用中文界面", .setLanguage(.zhHans)),
        ("switch to English", .setLanguage(.en)),
        ("Switch to Chinese please", .setLanguage(.zhHans)),
        ("change language to english", .setLanguage(.en)),
        ("set language to Chinese", .setLanguage(.zhHans)),
        ("use English", .setLanguage(.en)),
        // 页面
        ("open approvals", .openPage(.approvals)),
        ("Open the settings page", .openPage(.settings)),
        ("go to calendar", .openPage(.calendar)),
        ("show me my tasks", .openPage(.tasks)),
        ("take me to insights", .openPage(.insights)),
        ("open agents", .openPage(.agents)),
        ("view memory", .openPage(.memory)),
        ("打开审批", .openPage(.approvals)),
        ("打开设置", .openPage(.settings)),
        ("请打开任务页面", .openPage(.tasks)),
        ("进入记忆库", .openPage(.memory)),
        ("去日历", .openPage(.calendar)),
        ("帮我打开洞察", .openPage(.insights)),
        ("切换到设置", .openPage(.settings)),
        ("打开代理", .openPage(.agents)),
        ("我要看审批。", .openPage(.approvals)),
        // 撤销 / 删除最后一条
        ("撤销", .undoLast),
        ("撤销刚才的操作", .undoLast),
        ("撤回上一步", .undoLast),
        ("undo", .undoLast),
        ("Undo that", .undoLast),
        ("please undo the last one", .undoLast),
        ("删掉刚才那条", .deleteLastKept),
        ("把刚才那条删掉", .deleteLastKept),
        ("删除上一条笔记", .deleteLastKept),
        ("delete the last one", .deleteLastKept),
        ("delete last note", .deleteLastKept),
        ("remove what you just kept", .deleteLastKept),
        // 搜索
        ("search tea ceremony", .search("tea ceremony")),
        ("Search for Anna's number", .search("Anna's number")),
        ("search my notes for parking", .search("parking")),
        ("搜索 茶会", .search("茶会")),
        ("搜一下停车", .search("停车")),
        ("查找 B2-35", .search("B2-35")),
        // 不是命令
        ("用中文回答我", nil),
        ("delete the last paragraph of my report", nil),
        ("open a bank account tomorrow", nil),
        ("我想把设置里的字体调大", nil),
        ("undo the changes in the file", nil),
        ("删掉刚才那条提醒的备注", nil),
        ("search", nil),
        ("搜索", nil),
        ("你好", nil),
        ("", nil),
        ("明天要交报告", nil),
        ("打开冰箱拿牛奶", nil),
        ("switch to the other plan", nil),
        ("go to the dentist at 3", nil),
    ]

    @Test func parsesTable() {
        var bad: [String] = []
        for (text, want) in table {
            let got = AppCommandParser.parse(text)
            if got != want { bad.append("\(text) -> \(String(describing: got)) want \(String(describing: want))") }
        }
        #expect(bad.isEmpty, "\(bad.joined(separator: "\n"))")
    }

    @Test func coversEveryPageAndCommandKind() {
        var pages = Set<AppPage>()
        for (_, want) in table { if case .openPage(let p)? = want { pages.insert(p) } }
        #expect(pages == Set(AppPage.allCases))
    }

    @Test func tooLongIsNotACommand() {
        #expect(AppCommandParser.parse("open " + String(repeating: "settings ", count: 20)) == nil)
    }
}
