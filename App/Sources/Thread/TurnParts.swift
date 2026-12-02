import HiCore
import HiDesign
import SwiftUI
import UIKit

// 话轮的小零件：缩略图、语音行、落位动效、tap-reveal 动作行、日标记、周摘要。

enum ThreadFormat {
    static func dayTitle(_ d: Date, now: Date, calendar: Calendar) -> String {
        _ = LanguageModel.shared.current
        if calendar.isDate(d, inSameDayAs: now) { return V3.thread("day.today") }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return V3.thread("day.yesterday") }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(.hi))
    }

    static func timeCaption(_ d: Date, now: Date, calendar: Calendar) -> String {
        _ = LanguageModel.shared.current
        if calendar.isDate(d, inSameDayAs: now) { return d.formatted(.dateTime.hour().minute().locale(.hi)) }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(.hi))
    }

    static func shortDate(_ d: Date) -> String {
        _ = LanguageModel.shared.current
        return d.formatted(.dateTime.day().month(.abbreviated).locale(.hi))
    }

    static func digestText(_ w: WeekDigest) -> String {
        _ = LanguageModel.shared.current
        var parts = w.titles
        if w.pictures > 0 { parts.append(V3.format("digest.shots", .thread, w.pictures)) }
        let sep = LanguageModel.shared.current == .zhHans ? "、" : ", "
        return V3.format("week.digest", .thread, shortDate(w.weekStart), parts.joined(separator: sep))
    }

    static func hiText(_ b: HiBody) -> String {
        let stop = LanguageModel.shared.current == .zhHans ? "。" : "."
        return b.lines.map(\.rendered).filter { !$0.isEmpty }.map { $0.last?.isNumber == true ? $0 + stop : $0 }.joined(separator: b.stacked ? "\n" : " ")
    }

    static func caption(_ c: ThreadCaption, now: Date, calendar: Calendar) -> String {
        switch c {
        case .sentence(let s): s.rendered
        case .time(let d): timeCaption(d, now: now, calendar: calendar)
        case .verbatim(let s), .mono(let s): s
        }
    }
}

/// 缩略图（降采样 + 缓存；缺素材时中性占位）。框是 `FramedThumb`（唯一允许描边 / 裁切的地方）。
struct ThreadThumb: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.displayScale) private var scale
    let ref: ThumbRef
    var width: CGFloat
    var height: CGFloat
    @State private var image: UIImage?

    var body: some View {
        FramedThumb(width: width, height: height) {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { ThumbPlaceholderFill() }
        }
        .task(id: ref.path) {
            guard let path = ref.path else { return }
            let url = session.store.vault.filesDirectory.appendingPathComponent(path)
            let px = max(width, height) * max(scale, 2)
            if let hit = ThumbCache.shared.cached("\(url.path)#\(Int(px))") { image = hit; return }
            image = await ThumbCache.shared.load(url: url, maxPixel: px)
        }
        .accessibilityHidden(true)
    }
}

/// 落位动效：`send`（你的话升起 56 pt，M2）/ `capture`（缩放 0.96->1 + 模糊 6->0，M3）。减弱动效：只淡入。
struct LandingEffect: ViewModifier {
    let active: Bool
    let kind: ThreadItem.Landing
    @Environment(\.conversationReduceMotion) private var reduce
    @State private var p: Double

    init(active: Bool, kind: ThreadItem.Landing) {
        self.active = active; self.kind = kind
        var start = active ? 0.0 : 1.0
        #if DEBUG
        if active, kind == .send, let f = DebugScenes.pauseFraction("send-lift") { start = f }
        #endif
        _p = State(initialValue: start)
    }

    func body(content: Content) -> some View {
        content
            .opacity(reduce ? p : min(1, p * 1.6))
            .offset(y: reduce || kind != .send ? 0 : CGFloat(1 - p) * 56)
            .scaleEffect(reduce || kind != .capture ? 1 : 0.96 + 0.04 * p, anchor: .leading)
            .blur(radius: reduce || kind != .capture ? 0 : CGFloat(1 - p) * 6)
            .onAppear {
                guard active, p < 1 else { return }
                #if DEBUG
                if DebugScenes.pauseFraction("send-lift") != nil, kind == .send { return }
                #endif
                withAnimation(ConversationMotion.animation(kind == .send ? .sendLift : .captureLanding, reduceMotion: reduce)) { p = 1 }
            }
    }
}

extension View {
    func landing(_ active: Bool, _ kind: ThreadItem.Landing) -> some View { modifier(LandingEffect(active: active && kind != .none, kind: kind)) }
}

/// tap-reveal 动作行：`14:22 · Copy · Pin · Delete`（caption + 三个文字词，44 pt 命中）。6 s 或滚动后自动收起。
struct TapRevealLine: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.threadActions) private var actions
    let item: ThreadItem

    var body: some View {
        if let id = item.entryID {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 20) {
                    Text(verbatim: ThreadFormat.timeCaption(item.at, now: session.now, calendar: session.calendar)).conversationText(.caption)
                    TextAction(V3.thread("menu.copy"), secondary: true, underlined: false) { session.copy(id); session.thread.hideTapReveal() }
                    TextAction(V3.thread(item.pinned ? "menu.unpin" : "menu.pin"), secondary: true, underlined: false) { session.pin(id, !item.pinned); session.thread.hideTapReveal() }
                    TextAction(V3.thread("menu.delete"), secondary: true, underlined: false) { session.delete(id); session.thread.hideTapReveal() }
                    Spacer(minLength: 0)
                }
                if let info = session.infoText[id] {
                    Text(verbatim: info).conversationText(.mono).fixedSize(horizontal: false, vertical: true)
                }
            }
            .transition(.opacity)
        }
    }
}

/// 一行文字动作（左对齐、可换行成多行的水平排列）。
struct ActionRow: View {
    let actions: [HiAction]
    let onCommand: (ThreadCommand) -> Void

    var body: some View {
        if !actions.isEmpty {
            HStack(spacing: 28) {
                ForEach(actions) { a in
                    if a.hold {
                        HoldWord(a.title.rendered, secondary: a.secondary, onAssistive: { onCommand(a.command) }, onConfirm: { onCommand(a.command) })
                    } else {
                        TextAction(a.title.rendered, secondary: a.secondary, underlined: a.underlined) { onCommand(a.command) }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// 语音行：波形下划线 + `Play` 词 + `0:42`（mono）。播放时播放头扫过下划线。
struct VoiceRow: View {
    @Environment(NoteSession.self) private var session
    @Environment(\.conversationReduceMotion) private var reduce
    let item: ThreadItem
    let info: VoiceInfo
    @State private var draw: Double

    init(item: ThreadItem, info: VoiceInfo, drawIn: Bool) {
        self.item = item; self.info = info
        _draw = State(initialValue: drawIn ? 0 : 1)
    }

    var body: some View {
        let id = item.entryID ?? item.id
        let playing = session.player.playingID == id
        HStack(spacing: 14) {
            WaveformUnderline(samples: noteWaveform(seed: id), progress: playing ? session.player.progress : 0, draw: draw)
                .frame(maxWidth: .infinity)
            if info.state == .ready, let path = info.assetPath {
                TextAction(V3.thread(playing ? "voice.pause" : "voice.play"), underlined: false) {
                    session.player.toggle(id: id, url: session.store.vault.filesDirectory.appendingPathComponent(path))
                }
            }
            Text(verbatim: ThreadMapper.clock(info.duration)).conversationText(.mono)
        }
        .frame(minHeight: ConversationTokens.minHit)
        .onAppear {
            guard draw < 1 else { return }
            withAnimation(.easeOut(duration: reduce ? 0.15 : 0.42)) { draw = 1 }
        }
    }
}

/// 日标记行。
struct DayRow: View {
    @Environment(NoteSession.self) private var session
    let date: Date
    var body: some View {
        DayMarker(ThreadFormat.dayTitle(date, now: session.now, calendar: session.calendar)) {
            session.navigate(.memory(day: date))
        }
    }
}

/// 周摘要行（§4.4）：`digest` 15 pt，最多 2 行。点按原位展开那一周；展开后 `Collapse`。
struct DigestRow: View {
    @Environment(NoteSession.self) private var session
    let digest: WeekDigest
    let expanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: ThreadFormat.digestText(digest))
                .conversationText(.digest)
                .lineLimit(expanded ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if expanded {
                TextAction(V3.thread("collapse"), secondary: true, underlined: false) {
                    withAnimation(Motion.smooth) { _ = session.thread.expandedDigests.remove(digest.id) }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard !expanded else { return }
            withAnimation(Motion.smooth) { _ = session.thread.expandedDigests.insert(digest.id) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
