#if DEBUG
import HiCore
import HiDesign
import SwiftUI
import UIKit

// 仅 DEBUG：`-HiRoute note-gallery [-HiGalleryPage slips|slips2|slips3|stamps|stamps2|composer|composer2|tray|citations]`。
// 加 `-HiGalleryBottom` 则滚到页面底部（截图第二屏）。
// 便笺组件（HiDesign/Note）在所有状态下的画廊。调试页：示例文案用 L(en, zh) 按系统语言取，不进 String Catalog。

private var isZh: Bool { LanguageModel.shared.current == .zhHans }
private func L(_ en: String, _ zh: String) -> String { isZh ? zh : en }
private func at(_ h: Int, _ m: Int, day: Int = 2, month: Int = 12) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: h, minute: m)) ?? Date()
}

/// 占位缩略图（相册内容本就任意；仅用系统动态灰，不引入色值）。
@MainActor private func thumb(_ i: Int) -> Image {
    let size = CGSize(width: 160, height: 160)
    let img = UIGraphicsImageRenderer(size: size).image { ctx in
        UIColor.systemGray5.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        UIColor.systemGray3.setFill()
        ctx.fill(CGRect(x: 16, y: 22, width: 90 + CGFloat(i % 3) * 14, height: 10))
        ctx.fill(CGRect(x: 16, y: 44, width: 120, height: 10))
        ctx.fill(CGRect(x: 16, y: 66, width: 70, height: 10))
        UIColor.systemGray2.setFill()
        ctx.fill(CGRect(x: 16, y: 104 + CGFloat(i % 2) * 8, width: 128, height: 34))
    }
    return Image(uiImage: img)
}

private let waveform: [Float] = (0..<40).map { i in
    let x = Float(i)
    return 0.25 + 0.6 * abs(sin(x * 0.55)) * (0.4 + 0.6 * abs(cos(x * 0.21)))
}

struct NoteGalleryView: View {
    static let pages = ["slips", "slips2", "slips3", "stamps", "stamps2", "composer", "composer2", "tray", "citations"]
    private static var launchPage: String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-HiGalleryPage"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
    @State private var page = NoteGalleryView.launchPage ?? "slips"

    var body: some View {
        VStack(spacing: 0) {
            if NoteGalleryView.launchPage == nil {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Self.pages, id: \.self) { p in
                            HiChip(p, style: p == page ? .primary : .outline) { page = p }
                        }
                    }.padding(.horizontal, 16)
                }.scrollIndicators(.hidden)
            }
            Group {
                switch page {
                case "slips": SlipsPage()
                case "slips2": Slips2Page()
                case "slips3": Slips3Page()
                case "stamps": StampsPage()
                case "stamps2": Stamps2Page()
                case "composer": ComposerPage()
                case "composer2": Composer2Page()
                case "tray": TrayPage()
                default: CitationsPage()
                }
            }
        }
        .background(Color.sh.background)
    }
}

// MARK: - 页面骨架

private struct Page<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HiNote.rowGap) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .hiMarginRule()
        }
        .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-HiGalleryBottom") ? .bottom : .top)
    }
}

private struct Cap: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View {
        Text(text).hi(.time).foregroundStyle(Color.sh.mutedForeground)
            .padding(.leading, HiNote.contentX).padding(.top, 4)
    }
}

private func row<C: View>(_ t: Date?, time: Bool = true, _ src: LucideIcon?, unread: Bool = false, @ViewBuilder _ c: () -> C) -> some View {
    HiMarginRow(time: t, showTime: time, source: src, unread: unread) {
        VStack(alignment: .leading, spacing: 6) { c() }
    }
}

// MARK: - 条 1：文字 / 语音

private struct SlipsPage: View {
    @State private var expanded = false
    var body: some View {
        Page {
            HiDayBreak(date: at(14, 0), count: 7, onTap: {})
            row(at(8, 41), .penLine) {
                Text(L("Run the quote by the client once more before the call", "接客户前再对一遍报价")).hi(.note)
                HiMarginNote(L("Quote check · Fri 12-05", "客户报价复核 · 周五 12-05"))
            }
            Cap(L("VOICE · live", "语音 · 录制中"))
            row(at(9, 2), .mic) {
                HiSlip(label: L("VOICE", "语音"), stamp: .live) {
                    HStack(spacing: 10) {
                        Text("00:12").hi(.time)
                        HiLevelMeterGallery()
                    }
                    Text(L("“…check whether that price includes tax or not…", "「…报价那里再核对一下含税还是不…"))
                        .hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(2)
                }
            }
            Cap(L("VOICE · done (tap to expand)", "语音 · 已存(点开展开)"))
            row(at(9, 30), .mic) {
                HiSlip(label: L("VOICE", "语音"), sub: "00:47", stamp: .saved) {
                    HStack(spacing: 10) {
                        Icon(.play, size: 14).frame(width: 24, height: 24)
                        HiWaveform(samples: waveform, progress: 0.35)
                    }
                    Text(L("Before the client call, go over the quote once more: tax-inclusive price and the delivery terms",
                           "接客户前再对一遍报价,含税价和交付条款先确认一下,不一致的话要提前和财务沟通。"))
                        .hi(.note).lineLimit(expanded ? nil : 2)
                    HiChip(expanded ? L("Collapse", "收起") : L("Expand", "展开"), trailingIcon: expanded ? .chevronUp : .chevronDown, style: .plain) { expanded.toggle() }
                }
                HiMarginNote(L("Quote check · transcribed on this phone", "客户报价复核 · 本机转写"))
            }
            Cap(L("VOICE · transcribing", "语音 · 转写中"))
            row(at(9, 41), .mic) {
                HiSlip(label: L("VOICE", "语音"), sub: "01:05") {
                    HStack(spacing: 10) {
                        Icon(.play, size: 14).frame(width: 24, height: 24)
                        HiWaveform(samples: waveform)
                    }
                    ShSkeleton(height: 14, radius: 4)
                    ShSkeleton(width: 180, height: 14, radius: 4)
                    Text(L("Transcribing…", "转写中…")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                }
            }
            Cap(L("VOICE · failed (audio kept)", "语音 · 失败(音频保留)"))
            row(at(10, 6), .mic) {
                HiSlip(label: L("VOICE", "语音"), sub: "00:19", stamp: .retry) {
                    HStack(spacing: 10) {
                        Icon(.play, size: 14).frame(width: 24, height: 24)
                        HiWaveform(samples: waveform)
                    }
                } actions: {
                    HiChip(L("Couldn't transcribe · Retry", "转写没成功 · 重试"), icon: .refreshCw) {}
                }
            }
            Cap(L("NOTE LINE · saving / not saved", "文字行 · 保存中 / 未保存"))
            row(at(10, 12), .penLine) {
                Text(L("Send the demo to Xiaolin by Friday", "周五前把 demo 发给小林")).hi(.note).opacity(0.6)
            }
            row(at(10, 14), time: false, .penLine) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(L("Quote v3 is ready to go out", "报价 v3 可以发出了")).hi(.note)
                    HiStamp(.notSaved)
                }
                HiChip(L("Retry", "重试"), icon: .refreshCw) {}
            }
        }
    }
}

/// 画廊用：带动态电平的电平条。
private struct HiLevelMeterGallery: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HiLevelMeter(level: Float(0.35 + 0.5 * abs(sin(t * 3.1))))
        }
        .frame(width: 110, height: 24)
    }
}

// MARK: - 条 2：截图 / 链接 / S&T / 文件 / 结果 / 日结

private struct Slips2Page: View {
    @State private var dayNote = true
    var body: some View {
        Page {
            Cap(L("SHOT + OCR + recognised chips", "截图 · OCR · 识别 chip"))
            row(at(10, 30), .image) {
                HiSlip(label: L("SHOT", "截图"), sub: L("Screenshot", "屏幕截图"), stamp: .saved) {
                    HStack(alignment: .top, spacing: 10) {
                        thumb(0).resizable().scaledToFill().frame(width: 56, height: 56).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.sh.border, lineWidth: 1) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Order no. 8832-1190", "订单号 8832-1190")).hi(.note).lineLimit(1)
                            Text(L("Paid ¥1,280.00", "实付 ¥1,280.00")).hi(.note).lineLimit(1)
                            Text(L("11-30 · from Photos", "11-30 · 来自相册")).hi(.time).foregroundStyle(Color.sh.mutedForeground)
                        }
                    }
                } actions: {
                    HiChip(L("Invoice", "发票")) {}
                    HiChip(L("Add to calendar", "加到日程")) {}
                }
            }
            Cap(L("SHOT · duplicate / no text", "截图 · 重复 / 没认出文字"))
            row(at(10, 33), .image) {
                HiSlip(label: L("SHOT", "截图"), sub: L("Screenshot", "屏幕截图"), stamp: .dup) {
                    Text(L("Order no. 8832-1190", "订单号 8832-1190")).hi(.note)
                }
                HiMarginNote(L("No text found", "没认出文字"))
            }
            Cap(L("LINK", "链接"))
            row(at(11, 15), .share2) {
                HiSlip(label: L("LINK", "链接"), sub: L("WeChat", "微信"), stamp: .saved) {
                    Text(L("What the next generation of on-device models changes", "关于新一代端侧模型,我们想清楚的三件事"))
                        .hi(.noteStrong).lineLimit(2)
                    Text("mp.weixin.qq.com").hi(.time).foregroundStyle(Color.sh.mutedForeground)
                }
                HiMarginNote(L("Summary will be made on this phone", "摘要稍后在本机生成"))
            }
            Cap(L("SHOW & TELL · live / done", "录屏讲解 · 录制中 / 已存"))
            row(at(13, 8), .monitorPlay) {
                HiSlip(label: L("SHOW & TELL", "录屏讲解"), stamp: .live) {
                    Text(L("00:08  Recording the screen · listening too", "00:08 屏幕录制中 · 同时在听你讲")).hi(.note)
                    Text(L("“The button is in the wrong place, it should…", "「这里的按钮位置不对,应该…"))
                        .hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                }
            }
            row(at(13, 40), .monitorPlay) {
                HiSlip(label: L("SHOW & TELL", "录屏讲解"), sub: "01:12") {
                    HStack(spacing: 6) { ForEach(0..<4, id: \.self) { i in
                        thumb(i).resizable().scaledToFill().frame(width: 56, height: 56).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.sh.border, lineWidth: 1) }
                    } }
                    Text(L("Transcript: the button is in the wrong place…", "转写:这里的按钮位置不对…")).hi(.note).lineLimit(1)
                } actions: {
                    HiChip(L("Hand to agent to fix this page", "交给 Agent 改这一页"), icon: .bot) {}
                }
            }
            Cap(L("FILE · RESULT (unread) · DAY NOTE", "文件 · 结果(未读)· 日结"))
            row(at(14, 2), .clipboard) {
                HiSlip(label: "FILE", sub: "PDF") {
                    Text("合同_v3.pdf").hi(.noteStrong)
                    Text(L("2.1 MB · 12 pages", "2.1 MB · 12 页")).hi(.time).foregroundStyle(Color.sh.mutedForeground)
                }
            }
            row(at(14, 22), .bot, unread: true) {
                HiSlip(label: "RESULT", sub: "Mail") {
                    Text(L("Sent the demo to Xiaolin (14:22)", "已把 demo 发给小林(14:22)")).hi(.note)
                }
                HiMarginNote(L("From Mail Agent · saved to memory", "来自 Mail Agent · 已存入记忆"))
            }
            row(at(21, 0), time: false, nil) {
                HiSlip(label: "DAY NOTE", sub: L("Tuesday", "周二"), collapsed: Binding(get: { !dayNote }, set: { dayNote = !$0 })) {
                    Text(L("7 items · 1 waiting · 0 open tasks", "7 条 · 待办 1 · 未完成任务 0")).hi(.note)
                }
            }
        }
    }
}

// MARK: - 条 3：任务 / 审批 / 权限 / 设置 / 引导

private struct Slips3Page: View {
    @State private var holdDone = false
    var body: some View {
        Page {
            Cap(L("TASK · draft", "任务 · 草稿"))
            row(at(14, 10), .penLine) {
                HiSlip(label: "TASK", sub: L("New task", "新建任务"), stamp: .draft) {
                    Text(L("Send the demo to Xiaolin by Friday", "周五前把 demo 发给小林")).hi(.note)
                    HiTrustMeter(level: 1)
                    Text(L("Will send: this text + demo.key · 1 redacted", "将发送 本条文字 + demo.key · 已脱敏 1 处"))
                        .hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                } actions: {
                    HiChip(L("Cancel", "取消")) {}
                    Spacer(minLength: 0)
                    HiChip(L("Save as queued", "存为待发送"), style: .primary) {}
                }
            }
            Cap(L("TASK · queued / running", "任务 · 待发 / 进行中"))
            row(at(14, 12), .penLine) {
                HiSlip(label: "TASK", sub: L("Queued", "待发送"), stamp: .queued) {
                    Text(L("Book a room for Thursday", "周四订个会议室")).hi(.note)
                }
                HiMarginNote(L("Not on ANet yet · queued, will send once paired", "还没连上 ANet · 先存着,连上就发"))
            }
            row(at(14, 18), .bot) {
                HiSlip(label: "TASK", sub: "Mail", stamp: .running) {
                    stepRow(.check, L("Found demo.key", "找到 demo.key"))
                    stepRow(.check, L("Drafted the email", "起草邮件"))
                    stepRow(.loader, L("Waiting to send…", "等待发送…"))
                }
            }
            Cap(L("APPROVE · waiting (low) / high-risk hold", "审批 · 待批(低)/ 高风险按住"))
            row(at(14, 20), .bot, unread: true) {
                HiSlip(label: "APPROVE", sub: "Mail", stamp: .waiting) {
                    Text(L("Send the email to xiaolin@…", "要把邮件发给 xiaolin@…")).hi(.note)
                    Text(L("14 lines · attachment demo.key (2.1 MB)", "内容 14 行 · 附件 demo.key (2.1 MB)")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                    HStack(spacing: 8) {
                        Text(L("Risk", "风险")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                        Text(L("Medium · sends outside", "中 · 对外发送")).hi(.margin)
                    }
                } actions: {
                    HiChip(L("Deny", "拒绝")) {}
                    Spacer(minLength: 0)
                    HiChip(L("Allow once", "允许一次"), trailingIcon: .chevronDown, style: .primary) {}
                }
            }
            row(at(14, 21), time: false, .bot) {
                HiSlip(label: "APPROVE", sub: "Pay", stamp: .waiting) {
                    Text(L("Pay ¥1,280.00 to Acme Ltd.", "向 Acme 有限公司付款 ¥1,280.00")).hi(.note)
                    Text(L("High risk · can't be undone", "高风险 · 不可撤回")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                } actions: {
                    HiChip(L("Deny", "拒绝")) {}
                    Spacer(minLength: 0)
                }
                HiHoldToConfirm(holdDone ? L("Allowed", "已允许") : L("Hold to allow", "按住 0.6 秒允许")) { holdDone = true }
            }
            Cap(L("APPROVE · decided / expired · TASK done / failed", "审批 · 已处理 / 过期 · 任务 完成 / 失败"))
            row(at(14, 23), .bot) {
                HiSlip(label: "APPROVE", sub: "Mail", stamp: .allowed) { Text(L("Sent the email to xiaolin@…", "邮件已发给 xiaolin@…")).hi(.note) }
                HiSlip(label: "APPROVE", sub: "Pay", stamp: .expired) { Text(L("Expired, counted as denied", "已过期,视为拒绝")).hi(.note) }
                HiSlip(label: "TASK", sub: "Mail", stamp: .failed) { Text(L("Couldn't reach the mail server", "没连上邮件服务器")).hi(.note) } actions: {
                    HiChip(L("Retry", "重试")) {}; HiChip(L("Reassign", "改派")) {}
                }
            }
            Cap(L("PERMISSION · ask / denied · SETTING", "权限 · 询问 / 已关 · 设置"))
            row(at(14, 30), nil) {
                HiSlip(label: L("Microphone", "麦克风"), stamp: .custom(L("NEEDED", "需要"))) {
                    Text(L("To record I need the mic and speech recognition. Audio and text stay on this phone.",
                           "要录音,需要麦克风和语音识别。音频与转写只存在这部手机上。")).hi(.note)
                } actions: { Spacer(minLength: 0); HiChip(L("Continue", "继续"), style: .primary) {} }
                HiSlip(label: L("Microphone", "麦克风"), stamp: .custom(L("OFF", "关闭"))) {
                    Text(L("Microphone is off · Open Settings", "麦克风已关闭 · 打开设置")).hi(.note)
                }
                HiSlip(label: "SETTING", stamp: .done) {
                    Text(L("Cloud answers   on → off", "云端提问   开 → 关")).hi(.note)
                    Text(L("From now on, answers stay on this phone.", "之后只在本机作答。")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                } actions: { Spacer(minLength: 0); HiChip(L("Undo", "撤销")) {} }
            }
        }
    }

    private func stepRow(_ icon: LucideIcon, _ t: String) -> some View {
        HStack(spacing: 8) { MorphIcon(icon, size: 14); Text(t).hi(.note) }
    }
}

// MARK: - 章 / 字体 / 信任 / 批注 / 折线 / 簇 / 撤销 / 滑动

private struct StampsPage: View {
    private let kinds: [HiStampKind] = [.saved, .done, .allowed, .denied, .queued, .draft, .running, .live, .retry,
                                        .notSaved, .failed, .expired, .dup, .local, .waiting]
    var body: some View {
        Page {
            Cap(L("STAMPS · outline, secondary, inverted WAITING", "章 · 描边 / 次要 / 反相 待批"))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], alignment: .leading, spacing: 12) {
                ForEach(Array(kinds.enumerated()), id: \.offset) { _, k in HiStamp(k, animate: false) }
            }
            .padding(.leading, HiNote.contentX).padding(.trailing, HiNote.gutter)
            Cap(L("STAMPS · AX size (no frame, [WAITING])", "章 · AX 字号(无描边框)"))
            HStack(spacing: 14) { HiStamp(.waiting, animate: false); HiStamp(.live, animate: false); HiStamp(.done, animate: false) }
                .environment(\.dynamicTypeSize, .accessibility3)
                .padding(.leading, HiNote.contentX)
            Cap(L("TYPE ROLES", "字体角色"))
            VStack(alignment: .leading, spacing: 6) {
                Text(L("note · Your words, in ink", "note · 你写的字,墨色")).hi(.note)
                Text(L("note-strong · Slip title", "note-strong · 条标题")).hi(.noteStrong)
                Text(L("answer · Long answers stay readable, Sans 15", "answer · 回答正文保持可读,Sans 15")).hi(.answer)
                Text(L("margin · Hi's note in the margin, mono grey", "margin · Hi 的批注,mono 灰")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                Text("STAMP · 14:02 · ID 8832-1190").hi(.stamp)
                Text("time · 14:02 · 00:47").hi(.time).foregroundStyle(Color.sh.mutedForeground)
            }
            .padding(.leading, HiNote.contentX).padding(.trailing, HiNote.gutter)
            Cap(L("TRUST METER · T0…T3", "信任刻度 · T0…T3"))
            VStack(alignment: .leading, spacing: 8) { ForEach(0..<4, id: \.self) { HiTrustMeter(level: $0) } }
                .padding(.leading, HiNote.contentX)
            Cap(L("MARGIN ROW · time / icon / unread", "页边栏 · 时间 / 图标 / 未读"))
            row(at(14, 2), .mic, unread: true) { Text(L("Voice · first of the cluster", "语音 · 簇内首条")).hi(.note) }
            row(at(14, 9), time: false, .image) { Text(L("Screenshot · same cluster, icon only", "截图 · 同簇,只显示图标")).hi(.note) }
            row(at(15, 20), .clipboard) { Text(L("Pasted text · new cluster", "粘贴文字 · 新簇")).hi(.note) }
        }
    }
}

private struct Stamps2Page: View {
    @State private var clusterOpen = false
    @State private var clusterOpen2 = true
    @State private var undone = false
    @State private var undo2 = 0
    var body: some View {
        Page {
            Cap(L("DAY BREAK · today / folded", "折线 · 今天 / 折叠"))
            HiDayBreak(date: at(14, 0), count: 7, onTap: {})
            HiDayBreak(date: at(12, 0, day: 28, month: 11), count: 12, folded: true,
                       summary: L("3 voice 4 shots", "3 语音 4 截图"), onTap: {})
            Cap(L("MARGIN NOTE · Hi / accepted (own ink) / actions / long", "批注 · Hi / 变成你的墨 / 三联 / 长文"))
            row(at(14, 2), .penLine) {
                Text(L("Send the demo to Xiaolin by Friday", "周五前把 demo 发给小林")).hi(.note)
                HiMarginNote(L("Fri 12-05 · Xiaolin", "周五 12-05 · 小林"))
                HiMarginNote(L("Fri 12-05 · Xiaolin", "周五 12-05 · 小林"), style: .ownInk)
                HiMarginNote(L("Tap me: Accept turns this into your ink. Discard removes it. Redo asks again with a different angle, this one is intentionally long to show the expand control.",
                               "轻点我:接受后这条批注变成你的墨,丢弃则删掉,再来会换个角度重写。这一条故意写得很长,用来展示展开控件。"))
            }
            Cap(L("CLUSTER · collapsed / expanded", "STACK 簇 · 折叠 / 展开"))
            row(at(10, 30), .image) {
                HiCluster(title: L("3 screenshots", "3 张截图"), thumbs: (0..<3).map { thumb($0) }, range: "10:30–10:34", expanded: $clusterOpen)
            }
            row(at(11, 40), .image) {
                HiCluster(title: L("6 screenshots", "6 张截图"), thumbs: (0..<6).map { thumb($0) }, range: "11:40–11:52", expanded: $clusterOpen2)
            }
            Cap(L("UNDO ROW · 5 s countdown (live)", "撤销行 · 5 秒倒计时(实时)"))
            row(at(14, 2), time: false, nil) {
                if undone {
                    Text(L("Restored", "已恢复")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
                } else {
                    HiUndoRow(L("Deleted", "已删除"), onUndo: { undone = true }, onExpire: {})
                        .id(undo2)
                }
                HiChip(L("Replay", "重播"), style: .plain) { undone = false; undo2 += 1 }
            }
            Cap(L("SWIPE ROW · right = delete, left = pin (drag me)", "滑动行 · 右滑删除 / 左滑钉住(拖我)"))
            HiSwipeRow(
                leading: [HiSwipeAction(id: "del", title: L("Delete", "删除"), icon: .trash, perform: {})],
                trailing: [HiSwipeAction(id: "pin", title: L("Pin", "钉住"), icon: .pin, perform: {})]
            ) {
                row(at(14, 2), .penLine) { Text(L("Drag this line sideways", "把这一行横向拖一下")).hi(.note) }
            }
        }
    }
}

// MARK: - 输入行

private struct ComposerDemo: View {
    @State var text: String
    @State var mode: HiComposer.Mode
    var elapsed: TimeInterval = 12
    var paste: PasteChipModel?
    var chips: [ParseChip] = []
    var attachments: [HiAttachment] = []
    var agent = false
    var transcript = ""
    var scope: String?
    var limit = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HiComposer(text: $text, mode: $mode, level: Float(0.3 + 0.55 * abs(sin(t * 3.3))), elapsed: elapsed,
                       onMic: { g in
                           switch g {
                           case .tap: if case .recording = mode { mode = .idle } else { mode = .recording(locked: true) }
                           case .holdBegan: mode = .recording(locked: false)
                           case .slideLock: mode = .recording(locked: true)
                           case .holdEnded, .slideCancel: mode = .idle
                           }
                       },
                       onSend: { text = ""; mode = .idle }, onAsk: {}, onPlus: { _ in },
                       pasteChip: paste, chips: chips, attachments: attachments, attachLimitReached: limit,
                       showsAgentChip: agent, onAgent: {}, transcript: transcript, searchScope: scope)
        }
    }
}

private struct ComposerPage: View {
    var body: some View {
        Page {
            Cap(L("IDLE", "待录"))
            ComposerDemo(text: "", mode: .idle)
            Cap(L("IDLE + paste chip (clipboard has a link)", "待录 + 粘贴 chip(剪贴板有链接)"))
            ComposerDemo(text: "", mode: .idle, paste: PasteChipModel(host: "mp.weixin…", onTap: {}))
            Cap(L("TYPING · a question (Ask Hi turns primary)", "打字 · 问句(问 Hi 反相强调)"))
            ComposerDemo(text: L("What did we decide about pricing last week?", "上周和老王讨论的方案是什么?"), mode: .typing)
            Cap(L("TYPING · command verb + parse chips", "打字 · 命令动词 + 解析 chip"))
            ComposerDemo(text: L("Send the demo to Xiaolin by Friday", "周五前给小林发 demo"), mode: .typing, chips: [
                ParseChip(id: "d", title: L("Fri 12-05", "周五 12-05"), onRemove: {}),
                ParseChip(id: "p", title: L("Xiaolin", "小林"), onRemove: {}),
            ], agent: true)
        }
    }
}

private struct Composer2Page: View {
    var body: some View {
        Page {
            Cap(L("RECORDING · holding (slide left cancel / up lock)", "录音 · 按住(左滑取消 / 上滑锁定)"))
            ComposerDemo(text: "", mode: .recording(locked: false))
            Cap(L("RECORDING · locked + live transcript", "录音 · 已锁定 + 实时转写"))
            ComposerDemo(text: "", mode: .recording(locked: true), elapsed: 47,
                         transcript: L("“…is it tax-inclusive or not…", "「…含税还是不含税…"))
            Cap(L("ATTACH · + verbs", "附件 · + 动词行"))
            ComposerDemo(text: "", mode: .attach)
            Cap(L("ATTACH · chips + limit reached", "附件 · 已添加 + 达到上限"))
            ComposerDemo(text: "", mode: .attach, attachments: [
                HiAttachment(id: "a", title: "shot.png", icon: .image, onRemove: {}),
                HiAttachment(id: "b", title: "mp.weixin…", icon: .link, onRemove: {}),
            ], limit: true)
            Cap(L("SHOW & TELL", "录屏讲解"))
            ComposerDemo(text: "", mode: .showAndTell, elapsed: 8)
            Cap(L("SEARCH · scope chip + Ask Hi", "搜索 · 范围 chip + 问 Hi"))
            ComposerDemo(text: L("quote", "报价"), mode: .search, scope: L("All time", "全部时间"))
        }
    }
}

// MARK: - 待办夹 / 页眉 / 系统表面

private struct TrayPage: View {
    @State private var scrolled = false
    var body: some View {
        VStack(spacing: 0) {
            HiNoteHeader(pending: 2, scrolled: scrolled, onLogo: {}, onSearch: {}, onMore: {})
            Page {
                Cap(L("HEADER · scrolled glass → tap to toggle", "页眉 · 滚动后玻璃(点此切换)"))
                HiChip(scrolled ? L("scrolled", "已滚动") : L("top", "顶部"), style: .plain) { scrolled.toggle() }
                    .padding(.leading, HiNote.contentX)
                Cap(L("LIVE SLIP · recording / task / approve / share", "迷你条 · 录音 / 任务 / 审批 / 分享"))
                VStack(spacing: 10) {
                    HiLiveSlipView(.recording(elapsed: Date().addingTimeInterval(-47)...Date().addingTimeInterval(3600),
                                              transcript: L("“…is it tax-inclusive or not…", "「…含税还是不含税…"))) {
                        HiChip(L("Stop", "停止"), icon: .stop) {}
                    }
                    HiLiveSlipView(.task(stage: L("Running", "进行中"), step: L("Waiting to send the email…", "等待发送邮件…")))
                    HiLiveSlipView(.approve(summary: L("Send the email to xiaolin@…", "要把邮件发给 xiaolin@…"), risk: 1))
                    HiLiveSlipView(.share(preview: L("What the next generation of models changes…", "关于新一代端侧模型…"), state: .saved))
                    HiLiveSlipView(.share(preview: L("Quote v3.pdf", "报价 v3.pdf"), state: .failed))
                }
                .padding(.leading, HiNote.contentX).padding(.trailing, HiNote.gutter)
            }
            HiPendingTray(count: 2) {
                HiSlip(label: "APPROVE", sub: "Mail", stamp: .waiting) {
                    Text(L("Send the email to xiaolin@…", "要把邮件发给 xiaolin@…")).hi(.note)
                } actions: {
                    HiChip(L("Deny", "拒绝")) {}
                    Spacer(minLength: 0)
                    HiChip(L("Allow once", "允许一次"), trailingIcon: .chevronDown, style: .primary) {}
                }
                HiMoreRow(L("1 more waiting", "另有 1 条待批")) {}
            }
        }
    }
}

// MARK: - 问 Hi / 引用 / 隐私

private struct CitationsPage: View {
    @State private var range = false
    var body: some View {
        Page {
            row(at(11, 20), .penLine) { Text(L("What did we decide last week with Lao Wang?", "上周和老王讨论的方案是什么?")).hi(.note) }
            row(at(11, 20), time: false, nil) {
                HiSlip(label: "ASK", stamp: .done) {
                    HiChip(L("Range", "范围") + " " + L("Nov 24 – 30", "11月24日 – 30日"), trailingIcon: .penLine) {}
                    Text(L("In the 11-27 meeting you went through three options and leaned to option two [1]; Lao Wang asked for a cost table next week [2].",
                           "11-27 的会议里,你们讨论了三个方案,倾向方案二[1];老王要求下周补成本表[2]。"))
                        .hi(.answer)
                    VStack(alignment: .leading, spacing: 0) {
                        HiCitationChip(index: 1, title: L("11-27 voice · meeting", "11-27 语音 · 会议"), source: .mic) {}
                        HiCitationChip(index: 2, title: L("11-28 note · cost table", "11-28 文字 · 补成本表"), source: .penLine) {}
                        HiCitationChip(index: 3, title: L("11-26 link · old thread", "11-26 链接 · 旧讨论"), source: .link, isDeleted: true) {}
                    }
                    ShSeparator()
                    HiPrivacyLine(used: 2, redacted: 3, model: "DeepSeek", onTap: {})
                }
                HiMarginNote(L("Ask more…", "接着问…"), editable: false)
            }
            Cap(L("ASK · searching / local (offline)", "问 Hi · 检索中 / 本机(离线)"))
            row(at(11, 24), .penLine) {
                HiSlip(label: "ASK", sub: L("Searching", "检索中")) {
                    ShSkeleton(height: 14, radius: 4); ShSkeleton(height: 14, radius: 4); ShSkeleton(width: 140, height: 14, radius: 4)
                }
                HiSlip(label: "ASK", sub: L("On this phone", "本机")) {
                    HiCitationChip(index: 1, title: L("11-27 voice · meeting", "11-27 语音 · 会议"), source: .mic) {}
                    HiCitationChip(index: 2, title: L("11-28 note · cost table", "11-28 文字 · 补成本表"), source: .penLine) {}
                }
                HiMarginNote(L("Offline · here are related memories", "没有网络 · 先给你相关的记忆"))
            }
            Cap(L("PRIVACY LINE · blocked > 0 · local only", "隐私行 · 有未发送 · 仅本机"))
            row(at(11, 30), time: false, nil) {
                HiPrivacyLine(used: 4, redacted: 7, blocked: 2, model: "DeepSeek", onTap: {})
                HiPrivacyLine(used: 1, redacted: 0, model: nil, onTap: {})
            }
            Cap(L("ASK · failed / nothing found", "问 Hi · 失败 / 没找到"))
            row(at(11, 33), time: false, nil) {
                HiSlip(label: "ASK", stamp: .failed) {
                    Text(L("Didn't work · Retry", "没成功 · 重试")).hi(.note)
                } actions: { HiChip(L("Retry", "重试"), icon: .refreshCw) {} }
                HiSlip(label: "ASK", stamp: .done) {
                    Text(L("Nothing relevant found.", "没找到相关记忆。")).hi(.note)
                } actions: { HiChip(L("Search for “quote” instead", "改为搜索「报价」")) {} }
            }
        }
    }
}
#endif
