#if DEBUG
import Foundation
import HiCore
import HiDesign
import Observation
import SwiftUI
import UIKit

/// 仅 DEBUG：`-HiScene ime-selftest`。在真实 HomeComposer + 真实 NoteSession 上，像拼音输入法一样驱动 UITextInput：
/// setMarkedText(拼音) 多次 -> insertText(汉字) / unmarkText，直到折行，再来一次超长的单次组合。逐步断言文本、标记区间、
/// 第一响应者、UITextView 实例是否被保持；结果写到 tmp/ime-result.txt 并 print（`simctl launch --console` 可读）。
@MainActor
enum ImeSelfTest {
    static func register() {
        DebugScenes.register(name: "ime-selftest") { s in
            V4HomeScenes.present(s)
            try? await Task.sleep(for: .milliseconds(500))
            await run(s)
        }
        DebugScenes.registerGallery(name: "ime-selftest-fields") { _ in AnyView(FieldsHost()) }
        DebugScenes.register(name: "ime-selftest-fields") { _ in
            try? await Task.sleep(for: .milliseconds(900))
            await runFields()
        }
    }

    static func findTV(_ v: UIView) -> UITextView? {
        if let t = v as? UITextView { return t }
        for c in v.subviews { if let t = findTV(c) { return t } }
        return nil
    }
    static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }
    }
    static func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }

    static func run(_ s: NoteSession) async {
        var log: [String] = []
        func out(_ x: String) { log.append(x); print("IMETEST " + x) }
        var fails = 0
        func fail(_ x: String) { fails += 1; out("FAIL " + x) }
        guard let w = window, let tv0 = findTV(w) else { out("FAIL no UITextView"); flush(log); return }
        let id0 = ObjectIdentifier(tv0)
        let sw = w.bounds.width
        out("start width=\(sw) tv=\(id0) first=\(tv0.isFirstResponder) tvWidth=\(tv0.bounds.width) focused=\(s.isComposerFocused)")
        // 收起态：未聚焦、草稿空
        if tv0.isFirstResponder { _ = tv0.resignFirstResponder(); await settle(500) }
        let collapsedW = tv0.bounds.width, collapsedH = tv0.bounds.height
        out("collapsed tvWidth=\(collapsedW) tvHeight=\(collapsedH)")

        // 收起 -> 展开：同一个 UITextView，且一直是第一响应者
        s.requestFocus(); await settle(900)
        guard let tv1 = findTV(w) else { fail("textview gone after focus"); flush(log); return }
        if ObjectIdentifier(tv1) != id0 { fail("identity changed across collapse -> expand") }
        if !tv1.isFirstResponder { fail("not first responder after expand") }
        if !s.isComposerFocused { fail("composer focus flag not set") }
        let expandedW = tv1.bounds.width
        out("expanded tvWidth=\(expandedW) tvHeight=\(tv1.bounds.height) first=\(tv1.isFirstResponder)")
        if expandedW < collapsedW + 80 { fail("expanded field not wider than collapsed (\(expandedW) vs \(collapsedW))") }
        let tv = tv1

        func check(_ tag: String, _ expectText: String, committed: String, marked: Bool) {
            guard let cur = window.flatMap(findTV) else { fail("[\(tag)] textview gone"); return }
            var bad: [String] = []
            if ObjectIdentifier(cur) != id0 { bad.append("identity changed") }
            if !cur.isFirstResponder { bad.append("lost first responder") }
            if cur.text != expectText { bad.append("tv.text=\(cur.text.debugDescription) expect=\(expectText.debugDescription)") }
            if (cur.markedTextRange != nil) != marked { bad.append("marked=\(cur.markedTextRange != nil) expect=\(marked)") }
            if s.isComposing != marked { bad.append("session.isComposing=\(s.isComposing) expect=\(marked)") }
            if s.draft != committed { bad.append("draft=\(s.draft.debugDescription) expect committed=\(committed.debugDescription)") }
            if !bad.isEmpty { fail("[\(tag)] " + bad.joined(separator: "; ") + " sel=\(cur.selectedRange)") }
        }
        var committed = ""

        // A. 逐键拼音 + insertText 选字：标记文本不进 draft，提交后才进
        let pairs: [(String, String)] = [("ni hao", "你好"), ("shi jie", "世界"), ("zhong wen", "中文"), ("shu ru", "输入")]
        for round in 0..<6 {
            for (py, hz) in pairs {
                var acc = ""
                for ch in py {
                    acc.append(ch)
                    tv.setMarkedText(acc, selectedRange: NSRange(location: acc.utf16.count, length: 0))
                    await settle()
                    check("A r\(round) key '\(acc)'", committed + acc, committed: committed, marked: true)
                }
                tv.insertText(hz)
                committed += hz
                await settle()
                check("A r\(round) commit '\(hz)'", committed, committed: committed, marked: false)
            }
        }
        out("A done len=\(committed.count) frame=\(tv.frame)")

        // B. setMarkedText(汉字) + unmarkText 的提交方式
        for i in 0..<10 {
            let hz = "输入法"
            tv.setMarkedText("shu ru fa", selectedRange: NSRange(location: 9, length: 0)); await settle()
            check("B\(i) mark py", committed + "shu ru fa", committed: committed, marked: true)
            tv.setMarkedText(hz, selectedRange: NSRange(location: 3, length: 0)); await settle()
            check("B\(i) mark hz", committed + hz, committed: committed, marked: true)
            tv.unmarkText(); committed += hz; await settle()
            check("B\(i) unmark", committed, committed: committed, marked: false)
        }
        out("B done len=\(committed.count) frame=\(tv.frame)")

        // C. 超长单次组合（跨行的标记文本）
        let longPy = String(repeating: "nihaoshijie", count: 6)
        var acc = ""
        for ch in longPy {
            acc.append(ch)
            tv.setMarkedText(acc, selectedRange: NSRange(location: acc.utf16.count, length: 0))
            await settle(25)
            if acc.count % 11 == 0 { check("C '\(acc.count) chars'", committed + acc, committed: committed, marked: true) }
        }
        tv.insertText("你好世界"); committed += "你好世界"; await settle()
        check("C commit", committed, committed: committed, marked: false)

        // E. 发送遇到组合态：commit 闭包提交标记文本再读草稿；发送键只为已提交文字亮起
        s.clearDraft(); await settle(200)
        check("E clear", "", committed: "", marked: false)
        tv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0)); await settle()
        if s.canSend { fail("[E] canSend lit while only marked text exists") }
        s.textHandle.commit(); await settle()
        if s.draft != "ni" || tv.markedTextRange != nil || s.isComposing { fail("[E] commit while composing: draft=\(s.draft.debugDescription) marked=\(tv.markedTextRange != nil) isComposing=\(s.isComposing)") }
        if !s.canSend { fail("[E] canSend not lit after commit") }

        // F. 宽度验收：第一行能放多少个汉字（TextKit glyph 矩形计数），428 pt >= 20，375 pt >= 17
        s.clearDraft(); await settle(200)
        let sample = String(repeating: "中", count: 60)
        tv.insertText(sample); await settle(400)
        let lm = tv.layoutManager
        var eff = NSRange(location: 0, length: 0)
        let r0 = lm.lineFragmentRect(forGlyphAt: 0, effectiveRange: &eff)
        let need = sw >= 420 ? 20 : 17
        out("F width=\(sw) line1 glyphs=\(eff.length) lineRect=\(r0) container=\(tv.textContainer.size.width) need>=\(need)")
        if eff.length < need { fail("[F] only \(eff.length) CJK chars on line one at \(sw) pt, need \(need)") }
        let sized = tv.sizeThatFits(CGSize(width: tv.bounds.width, height: .greatestFiniteMagnitude))
        out("F sizeThatFits=\(sized) tvFrame=\(tv.frame)")

        // G. 清空 + 失焦：回到收起，UITextView 仍是同一个
        s.clearDraft(); await settle(200)
        _ = tv.resignFirstResponder(); await settle(700)
        guard let tv2 = findTV(w) else { fail("[G] textview gone"); flush(log); return }
        if ObjectIdentifier(tv2) != id0 { fail("[G] identity changed on collapse") }
        if abs(tv2.bounds.width - collapsedW) > 1 { fail("[G] did not collapse: width=\(tv2.bounds.width) expect \(collapsedW)") }
        out("G collapsed again width=\(tv2.bounds.width)")

        out(fails == 0 ? "PASS" : "FAILS=\(fails)")
        flush(log)
    }

    // MARK: 其它输入框（规格 10.1 项 6）：ShInput / ShCommand 用 SwiftUI TextField + .focused

    @MainActor @Observable final class FieldsModel { var a = ""; var b = ""; var c = "" }
    static let fieldsModel = FieldsModel()

    struct FieldsHost: View {
        @Bindable var m = ImeSelfTest.fieldsModel
        var body: some View {
            VStack(spacing: 16) {
                ShInput("Plain input", text: $m.a)
                ShInput("Second input", text: $m.b)
                ShCommand(query: $m.c, placeholder: "Search") { Color.clear.frame(height: 40) }
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Color.sh.background)
        }
    }

    static func findFields(_ v: UIView) -> [UITextField] {
        var r: [UITextField] = []
        if let t = v as? UITextField { r.append(t) }
        for c in v.subviews { r += findFields(c) }
        return r
    }

    static func runFields() async {
        var log: [String] = []
        func out(_ x: String) { log.append(x); print("IMETEST " + x) }
        var fails = 0
        func fail(_ x: String) { fails += 1; out("FAIL " + x) }
        guard let w = window else { out("FAIL no window"); flush(log, name: "ime-fields-result.txt"); return }
        let fields = findFields(w)
        out("fields found=\(fields.count)")
        if fields.count < 3 { fail("expected 3 text fields, found \(fields.count)") }
        for (i, f) in fields.enumerated() {
            let id = ObjectIdentifier(f)
            _ = f.becomeFirstResponder(); await settle(400)
            if !f.isFirstResponder { fail("field \(i) did not become first responder"); continue }
            var committed = ""
            for round in 0..<4 {
                for (py, hz) in [("ni hao", "你好"), ("shi jie", "世界")] {
                    var acc = ""
                    for ch in py {
                        acc.append(ch)
                        f.setMarkedText(acc, selectedRange: NSRange(location: acc.utf16.count, length: 0)); await settle(40)
                        if !f.isFirstResponder { fail("field \(i) r\(round) lost focus while composing '\(acc)'") }
                    }
                    f.insertText(hz); committed += hz; await settle(60)
                    if f.text != committed { fail("field \(i) text=\(f.text.debugDescription) expect=\(committed.debugDescription)") }
                    if !f.isFirstResponder { fail("field \(i) lost focus after commit") }
                }
            }
            let cur = findFields(w)
            if !cur.contains(where: { ObjectIdentifier($0) == id }) { fail("field \(i) identity changed") }
            let model = [fieldsModel.a, fieldsModel.b, fieldsModel.c][min(i, 2)]
            if model != committed { fail("field \(i) binding=\(model.debugDescription) expect=\(committed.debugDescription)") }
            out("field \(i) ok text=\(committed.count) chars")
        }
        out(fails == 0 ? "PASS" : "FAILS=\(fails)")
        flush(log, name: "ime-fields-result.txt")
    }

    static func flush(_ log: [String], name: String = "ime-result.txt") {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
        try? log.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
#endif
