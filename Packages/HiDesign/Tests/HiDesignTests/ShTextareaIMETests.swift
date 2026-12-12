import Observation
import SwiftUI
import Testing
import UIKit
@testable import HiDesign

/// 规格 10.1 项 4：在真实的 `UITextView`（`UIHostingController` 放进 `UIWindow`）上像拼音输入法那样驱动 UITextInput。
/// 断言：文本、标记状态、UITextView 身份、第一响应者、焦点绑定、`isComposing`。
/// 这些合成输入只保护我们自己的响应者逻辑；真实拼音键盘能不能用要在真机上试（Doc14 s3 的局限）。
@MainActor @Observable final class IMEModel {
    var text = ""
    var focus = false
    var composing = false
    let handle = ShTextHandle()
}

private struct IMEHost: View {
    @Bindable var m: IMEModel
    var body: some View {
        // 与 HomeComposer 同形：焦点是 Binding<Bool>（@State），不是 FocusState。
        ShTextarea(text: $m.text, placeholder: "placeholder", lines: 1...5,
                   focus: Binding(get: { m.focus }, set: { m.focus = $0 }),
                   isComposing: $m.composing, handle: m.handle)
            .frame(width: 360)
    }
}

@MainActor private struct Rig {
    let model: IMEModel
    let window: UIWindow
    let tv: UITextView

    static func find(_ v: UIView) -> UITextView? {
        if let t = v as? UITextView { return t }
        for c in v.subviews { if let t = find(c) { return t } }
        return nil
    }
    static func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }

    static func make() async -> Rig? {
        let m = IMEModel()
        let host = UIHostingController(rootView: IMEHost(m: m))
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        w.rootViewController = host
        w.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        await settle(200)
        guard let tv = find(host.view) else { return nil }
        return Rig(model: m, window: w, tv: tv)
    }
}

@Suite(.serialized) @MainActor struct ShTextareaIMETests {
    /// A：逐键拼音（setMarkedText）+ insertText 选字。标记文本不进绑定，提交后才进。
    @Test func pinyinLoopKeepsIdentityAndFocus() async throws {
        let r = try #require(await Rig.make())
        let id = ObjectIdentifier(r.tv)
        r.model.focus = true; await Rig.settle(300)
        #expect(r.tv.isFirstResponder, "programmatic focus true must make the UITextView first responder")
        var committed = ""
        for _ in 0..<5 {
            for (py, hz) in [("ni hao", "你好"), ("shi jie", "世界"), ("zhong wen", "中文")] {
                var acc = ""
                for ch in py {
                    acc.append(ch)
                    r.tv.setMarkedText(acc, selectedRange: NSRange(location: acc.utf16.count, length: 0)); await Rig.settle(20)
                    #expect(r.tv.text == committed + acc)
                    #expect(r.tv.markedTextRange != nil)
                    #expect(r.model.text == committed, "marked text must not reach the binding")
                    #expect(r.model.composing)
                    #expect(r.tv.isFirstResponder && r.model.focus)
                    #expect(ObjectIdentifier(Rig.find(r.window.rootViewController!.view)!) == id)
                }
                r.tv.insertText(hz); committed += hz; await Rig.settle(20)
                #expect(r.tv.text == committed && r.model.text == committed)
                #expect(r.tv.markedTextRange == nil && !r.model.composing)
                #expect(r.tv.isFirstResponder && r.model.focus)
            }
        }
    }

    /// B：setMarkedText(汉字) + unmarkText 的提交方式。
    @Test func unmarkCommits() async throws {
        let r = try #require(await Rig.make())
        r.model.focus = true; await Rig.settle(300)
        var committed = ""
        for _ in 0..<8 {
            r.tv.setMarkedText("shu ru fa", selectedRange: NSRange(location: 9, length: 0)); await Rig.settle(20)
            r.tv.setMarkedText("输入法", selectedRange: NSRange(location: 3, length: 0)); await Rig.settle(20)
            #expect(r.model.text == committed && r.model.composing)
            r.tv.unmarkText(); committed += "输入法"; await Rig.settle(20)
            #expect(r.model.text == committed && !r.model.composing && r.tv.isFirstResponder)
        }
    }

    /// 发送遇到组合态：`handle.commit()` 先提交标记文本再读绑定。
    @Test func commitClosurePublishesMarkedText() async throws {
        let r = try #require(await Rig.make())
        r.model.focus = true; await Rig.settle(300)
        r.tv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0)); await Rig.settle(30)
        #expect(r.model.text.isEmpty && r.model.composing)
        r.model.handle.commit(); await Rig.settle(30)
        #expect(r.model.text == "ni" && !r.model.composing && r.tv.markedTextRange == nil)
    }

    /// 失焦时提交的组合文本不能丢（`textViewDidEndEditing` 再发布一次）。
    @Test func focusLossKeepsComposedText() async throws {
        let r = try #require(await Rig.make())
        r.model.focus = true; await Rig.settle(300)
        r.tv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0)); await Rig.settle(30)
        _ = r.tv.resignFirstResponder(); await Rig.settle(200)
        #expect(r.model.text == r.tv.text, "binding must equal the view after focus loss (text=\(r.tv.text.debugDescription))")
        #expect(!r.model.composing)
        #expect(!r.model.focus, "didEndEditing writes the focus binding false")
    }

    /// 程序化焦点：true / false 切换响应者；没有标记文本时 false 会 resign。
    @Test func programmaticFocusTogglesResponder() async throws {
        let r = try #require(await Rig.make())
        let id = ObjectIdentifier(r.tv)
        for _ in 0..<3 {
            r.model.focus = true; await Rig.settle(250)
            #expect(r.tv.isFirstResponder)
            r.model.focus = false; await Rig.settle(250)
            #expect(!r.tv.isFirstResponder)
            #expect(ObjectIdentifier(Rig.find(r.window.rootViewController!.view)!) == id)
        }
    }

    /// 组合中绑定被写成 false 也不能 resign（会打断拼音）。
    @Test func neverResignsWhileMarked() async throws {
        let r = try #require(await Rig.make())
        r.model.focus = true; await Rig.settle(300)
        r.tv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0)); await Rig.settle(30)
        r.model.focus = false; await Rig.settle(300)
        #expect(r.tv.isFirstResponder, "must not resign while composing")
    }

    /// The field's font follows the script of its text (doc 36 "type", open item of 2026-12-11): Latin text keeps Geist's quotes; a
    /// committed Han character sets the whole text in the CJK variant (PingFang quotes and ellipsis); marked pinyin never switches it;
    /// deleting the last Han character switches back. The first glyph, the caret, marked text and the field height do not move.
    @Test func fontFollowsTheScriptWithoutMovingTheLine() async throws {
        let r = try #require(await Rig.make())
        r.model.focus = true; await Rig.settle(300)
        func quoteFace() -> String? {
            guard r.tv.textStorage.length > 0, let f = r.tv.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont else { return nil }
            let s = "\u{201C}"
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f]))
            guard let run = (CTLineGetGlyphRuns(line) as! [CTRun]).first else { return nil }
            return CTFontCopyPostScriptName((CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont) as String
        }
        func firstGlyph() -> CGRect {
            let a = r.tv.beginningOfDocument
            guard let b = r.tv.position(from: a, offset: 1), let range = r.tv.textRange(from: a, to: b) else { return .null }
            return r.tv.firstRect(for: range)
        }
        func markedRect() -> CGRect { r.tv.markedTextRange.map { r.tv.firstRect(for: $0) } ?? .null }
        func height() -> CGFloat { r.tv.sizeThatFits(CGSize(width: r.tv.bounds.width, height: .greatestFiniteMagnitude)).height }

        r.tv.insertText("He said \u{201C}ok\u{201D}\u{2026} "); await Rig.settle(40)
        #expect(quoteFace() == "Geist-Regular", "Latin text keeps Geist's quotes")
        let glyph0 = firstGlyph(), caret0 = r.tv.caretRect(for: r.tv.beginningOfDocument), height0 = height()
        r.tv.setMarkedText("ta", selectedRange: NSRange(location: 2, length: 0)); await Rig.settle(30)
        let marked0 = markedRect()
        #expect(quoteFace() == "Geist-Regular", "marked pinyin does not switch the font")
        r.tv.insertText("\u{4ED6}"); await Rig.settle(40)          // the candidate replaces the marked text
        #expect(r.tv.markedTextRange == nil && r.model.text.hasSuffix("\u{4ED6}"))
        #expect(quoteFace() == "PingFangSC-Regular", "a committed Han character switches the field to the CJK variant")
        #expect(firstGlyph() == glyph0 && r.tv.caretRect(for: r.tv.beginningOfDocument) == caret0 && height() == height0)
        r.tv.setMarkedText("shuo", selectedRange: NSRange(location: 4, length: 0)); await Rig.settle(30)
        let marked1 = markedRect()
        #expect(marked1.minY == marked0.minY && marked1.height == marked0.height, "marked text sits on the same line box")
        #expect(quoteFace() == "PingFangSC-Regular")
        r.tv.insertText("\u{8BF4}"); await Rig.settle(40)
        r.tv.deleteBackward(); await Rig.settle(30)
        #expect(quoteFace() == "PingFangSC-Regular", "Han left: still the CJK variant")
        r.tv.deleteBackward(); await Rig.settle(40)
        #expect(r.model.text == "He said \u{201C}ok\u{201D}\u{2026} ")
        #expect(quoteFace() == "Geist-Regular", "the last Han character deleted: back to the Latin variant")
        #expect(firstGlyph() == glyph0 && height() == height0)
        #expect(r.tv.isFirstResponder && r.model.focus)
    }

    /// 编译期守卫：`ShTextarea` 的焦点参数是 `Binding<Bool>?`，不是 `FocusState<Bool>.Binding`。
    /// 若有人改回 FocusState，下面这行不再编译。
    @Test func focusParameterIsPlainBinding() {
        let make: (Binding<String>, Binding<Bool>) -> ShTextarea = { t, f in ShTextarea(text: t, placeholder: "", focus: f) }
        _ = make
        #expect(Bool(true))
    }
}
