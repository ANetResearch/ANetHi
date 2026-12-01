import AVFoundation
import HiCore
import HiDesign
import Observation
import SwiftUI

// MARK: - 就地播放（点 ▶ 不进 E2，§5.5）

@MainActor @Observable
final class InlinePlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playingID: String?
    private(set) var progress: Double = 0
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    func toggle(id: String, url: URL) {
        if playingID == id { stop(); return }
        stop()
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = self
        p.play()
        player = p; playingID = id; progress = 0
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, let p = self.player else { return }
                self.progress = p.duration > 0 ? p.currentTime / p.duration : 0
            }
        }
    }

    func stop() {
        ticker?.cancel(); ticker = nil
        player?.stop(); player = nil
        playingID = nil; progress = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.stop() }
    }
}

// MARK: - 分发

struct SlipBody: View {
    let slip: SlipModel
    var body: some View {
        switch slip.payload {
        case .voice(let p): VoiceSlip(slip: slip, p: p)
        case .media(let p): MediaSlip(slip: slip, p: p)
        case .link(let p): LinkSlip(slip: slip, p: p)
        case .showAndTell(let p): TellSlip(slip: slip, p: p)
        case .file(let p): FileSlip(slip: slip, p: p)
        case .ask(let p): AskSlip(slip: slip, p: p)
        case .dayNote(let c): DayNoteSlip(slip: slip, counts: c)
        default: RegistrySlip(slip: slip)
        }
    }
}

/// 条的章：默认成功态不留章；刚落盘的条 `SAVED` 落下 1.2s 后淡出。
private func stampFor(_ slip: SlipModel, fresh: Bool) -> (kind: HiStampKind?, fade: Double?) {
    if let s = slip.stamp { return (s.hi, nil) }
    if fresh { return (.saved, 1.2) }
    return (nil, nil)
}

private struct SlipSub {
    static func with(_ base: String?, pinned: Bool) -> String? {
        let parts = [base, pinned ? nL("Pinned") : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - 语音 §5.5

struct VoiceSlip: View {
    let slip: SlipModel
    let p: VoicePayload
    @Environment(NoteViewModel.self) private var vm
    private var expanded: Bool { vm.expandedSlips.contains(slip.id) }

    var body: some View {
        let st = stampFor(slip, fresh: vm.fresh.contains(slip.id))
        let sub = SlipSub.with(NoteFormat.duration(p.duration), pinned: slip.pinned)
        Group {
            if p.state == .failed {
                HiSlip(label: nL("VOICE"), sub: sub, stamp: st.kind, stampFadeAfter: st.fade) { content } actions: {
                    HiChip(nL("Couldn’t transcribe · Retry"), icon: .refreshCw) { vm.retryVoice(slip.id) }
                }
            } else {
                HiSlip(label: nL("VOICE"), sub: sub, stamp: st.kind, stampFadeAfter: st.fade) { content }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var content: some View {
        switch p.state {
        case .live:
            HStack(spacing: 10) {
                Text(timerInterval: slip.at...Date.distantFuture, pauseTime: nil, countsDown: false, showsHours: false)
                    .hi(.time).monospacedDigit()
                HiLevelMeter(level: vm.model.voice.currentID == slip.id ? vm.model.voice.level : 0.25, live: vm.model.voice.currentID == slip.id)
            }
        case .transcribing:
            playRow
            ShSkeleton(height: 14, radius: 4)
            ShSkeleton(width: 180, height: 14, radius: 4)
            Text(nL("Transcribing…")).hi(.margin).foregroundStyle(Color.sh.mutedForeground)
        case .ready, .failed:
            playRow
            if p.state == .ready, let body = slip.body, !body.isEmpty {
                let full = expanded ? (vm.fullText(for: slip.id) ?? body) : body
                Text(full).hi(.note).foregroundStyle(Color.sh.foreground).lineLimit(expanded ? nil : 2)
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                if body.count > 60 || body.hasSuffix("…") {
                    HiChip(expanded ? nL("Collapse") : nL("Expand"), trailingIcon: expanded ? .chevronUp : .chevronDown, style: .plain) {
                        Motion.animate(Motion.smooth) { if expanded { vm.expandedSlips.remove(slip.id) } else { vm.expandedSlips.insert(slip.id) } }
                    }
                }
            }
        }
    }

    private var playRow: some View {
        let playing = vm.player.playingID == slip.id
        return HStack(spacing: 10) {
            Button {
                if let path = p.assetPath { vm.player.toggle(id: slip.id, url: vm.store.vault.filesDirectory.appendingPathComponent(path)) }
            } label: {
                MorphIcon(playing ? .pause : .play, size: 14).frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.sh.foreground)
            .hiHitArea(vertical: 10, horizontal: 10)
            .accessibilityLabel(playing ? nL("Pause") : nL("Play"))
            HiWaveform(samples: noteWaveform(seed: slip.id), progress: playing ? vm.player.progress : 0)
        }
    }
}

// MARK: - 截图 / 照片 §5.6

struct MediaSlip: View {
    let slip: SlipModel
    let p: MediaPayload
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.noteNS) private var ns
    @Environment(\.dynamicTypeSize) private var dts

    var body: some View {
        let st = stampFor(slip, fresh: vm.fresh.contains(slip.id))
        let isShot = slip.kind == .shot
        HiSlip(label: isShot ? nL("SHOT") : nL("PHOTO"), sub: SlipSub.with(isShot ? nL("Screenshot") : nil, pinned: slip.pinned),
               stamp: st.kind, stampFadeAfter: st.fade) {
            let layout = dts.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            layout {
                thumb
                VStack(alignment: .leading, spacing: 3) {
                    if p.processing {
                        ShSkeleton(height: 12, radius: 4)
                        ShSkeleton(width: 120, height: 12, radius: 4)
                    } else {
                        if let b = slip.body, !b.isEmpty {
                            Text(b).hi(.note).foregroundStyle(Color.sh.foreground).lineLimit(2).textSelection(.enabled)
                        } else if !isShot, let t = slip.title {
                            Text(t).hi(.note).foregroundStyle(Color.sh.foreground).lineLimit(2)
                        }
                        Text(meta).hi(.time).foregroundStyle(Color.sh.mutedForeground)
                    }
                }
            }
        }
    }

    private var meta: String {
        [slip.at.formatted(.dateTime.month(.twoDigits).day(.twoDigits)), p.sourceApp.map { nF("from %@", $0) }].compactMap { $0 }.joined(separator: " · ")
    }

    private var thumb: some View {
        Button { vm.openMedia(slip) } label: {
            NoteThumb(path: p.assetPath, seed: slip.id, side: dts.isAccessibilitySize ? 120 : 56)
                .modifier(ZoomSource(id: slip.id, ns: ns))
                .hiHitArea(vertical: 0)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(nL("Open image"))
    }
}

struct ZoomSource: ViewModifier {
    let id: String
    let ns: Namespace.ID?
    func body(content: Content) -> some View {
        if let ns { content.matchedTransitionSource(id: id, in: ns) } else { content }
    }
}

// MARK: - 链接 §5.7

struct LinkSlip: View {
    let slip: SlipModel
    let p: LinkPayload
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.openURL) private var openURL

    var body: some View {
        let st = stampFor(slip, fresh: vm.fresh.contains(slip.id))
        HiSlip(label: nL("LINK"), sub: SlipSub.with(p.sourceApp, pinned: slip.pinned), stamp: st.kind, stampFadeAfter: st.fade) {
            Button { if let u = URL(string: p.url) { openURL(u) } } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(slip.title ?? p.host).hi(.noteStrong).foregroundStyle(Color.sh.foreground).lineLimit(2).multilineTextAlignment(.leading)
                    Text(p.host).hi(.time).foregroundStyle(Color.sh.mutedForeground)
                    if let b = slip.body, !b.isEmpty {
                        Text(b).hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(2).multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Show & Tell §5.8

struct TellSlip: View {
    let slip: SlipModel
    let p: TellPayload
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.noteNS) private var ns

    var body: some View {
        let st = stampFor(slip, fresh: vm.fresh.contains(slip.id))
        let sub = SlipSub.with(NoteFormat.duration(p.duration), pinned: slip.pinned)
        if p.state == .live {
            HiSlip(label: nL("SHOW & TELL"), sub: sub, stamp: st.kind, stampFadeAfter: st.fade) {
                HStack(spacing: 8) {
                    Text(timerInterval: slip.at...Date.distantFuture, pauseTime: nil, countsDown: false, showsHours: false).hi(.time).monospacedDigit()
                    Text(nL("Recording the screen · listening too")).hi(.note).foregroundStyle(Color.sh.foreground)
                }
            }
        } else {
            HiSlip(label: nL("SHOW & TELL"), sub: sub, stamp: st.kind, stampFadeAfter: st.fade) {
                if !p.keyframePaths.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(Array(p.keyframePaths.prefix(4).enumerated()), id: \.offset) { i, path in
                            Button { vm.openMedia(slip) } label: { NoteThumb(path: path, seed: slip.id + "\(i)", side: 56) }
                                .buttonStyle(.plain)
                                .modifier(ZoomSource(id: slip.id + (i == 0 ? "" : "#\(i)"), ns: ns))
                        }
                    }
                } else if p.state == .processing {
                    ShSkeleton(height: 14, radius: 4)
                }
                if let b = slip.body, !b.isEmpty {
                    Text(nL("Transcript:") + " " + b).hi(.note).foregroundStyle(Color.sh.foreground).lineLimit(2)
                }
            } actions: {
                HiChip(nL("Hand to agent to fix this page"), icon: .bot) { vm.handToAgent(from: slip) }
            }
        }
    }
}

// MARK: - 文件 §5.20a

struct FileSlip: View {
    let slip: SlipModel
    let p: FilePayload
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.noteNS) private var ns

    var body: some View {
        let st = stampFor(slip, fresh: vm.fresh.contains(slip.id))
        let ext = (p.name as NSString).pathExtension.uppercased()
        HiSlip(label: nL("FILE"), sub: SlipSub.with(ext.isEmpty ? nil : ext, pinned: slip.pinned), stamp: st.kind, stampFadeAfter: st.fade) {
            Button { vm.openMedia(slip) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).hi(.noteStrong).foregroundStyle(Color.sh.foreground).lineLimit(2).multilineTextAlignment(.leading)
                    Text(NoteFormat.bytes(p.bytes)).hi(.time).foregroundStyle(Color.sh.mutedForeground)
                    if p.referenceOnly { Text(nL("Stored as a reference only")).hi(.margin).foregroundStyle(Color.sh.mutedForeground) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(ZoomSource(id: slip.id, ns: ns))
        }
    }
}

// MARK: - DAY NOTE §5.20a

struct DayNoteSlip: View {
    let slip: SlipModel
    let counts: DayNoteCounts
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        let open = vm.expandedSlips.contains(slip.id)
        HiSlip(label: nL("DAY NOTE"), sub: NoteFormat.weekday(slip.at),
               collapsed: Binding(get: { !open }, set: { c in if c { vm.expandedSlips.remove(slip.id) } else { vm.expandedSlips.insert(slip.id) } })) {
            Text(NoteFormat.dayNote(counts)).hi(.note).foregroundStyle(Color.sh.foreground)
        }
    }
}

// MARK: - WP4 / WP5 的条（SlipRegistry）；没有 provider 时中性占位

struct RegistrySlip: View {
    let slip: SlipModel
    @Environment(NoteViewModel.self) private var vm

    private var label: String {
        switch slip.kind {
        case .taskDraft, .task: nL("TASK")
        case .approve: nL("APPROVE")
        case .result: nL("RESULT")
        case .setting: nL("SETTING")
        case .permission: nL("PERMISSION")
        case .setup: nL("SETUP")
        default: nL("NOTE")
        }
    }

    private var sub: String? {
        switch slip.payload {
        case .task(let t): t.agent
        default: nil
        }
    }

    var body: some View {
        if let r = SlipRegistry.shared.resolve(slip) {
            if r.ownsChrome { r.view } else {
                HiSlip(label: label, sub: SlipSub.with(sub, pinned: slip.pinned), stamp: slip.stamp?.hi, collapsed: collapsedBinding) { r.view }
            }
        } else {
            HiSlip(label: label, sub: SlipSub.with(sub, pinned: slip.pinned), stamp: slip.stamp?.hi) {
                if case .mark = slip.payload {} else if case .setting = slip.payload {} else if let t = slip.title, !t.isEmpty { Text(t).hi(.note).foregroundStyle(Color.sh.foreground).lineLimit(3) }
                if let b = slip.body, !b.isEmpty { Text(b).hi(.margin).foregroundStyle(Color.sh.mutedForeground).lineLimit(2) }
            }
        }
    }

    /// 已处理的任务/审批：条可折叠（轻点标签栏）。
    private var collapsedBinding: Binding<Bool>? {
        guard slip.stamp == .done || slip.stamp == .allowed || slip.stamp == .denied || slip.stamp == .expired else { return nil }
        return Binding(get: { vm.collapsedSlips.contains(slip.id) }, set: { c in
            if c { vm.collapsedSlips.insert(slip.id) } else { vm.collapsedSlips.remove(slip.id) }
        })
    }
}

// MARK: - 条外的 Hi 批注（Ask 的状态说明等）

struct SlipNotes: View {
    let slip: SlipModel
    @Environment(NoteViewModel.self) private var vm
    var body: some View {
        switch slip.payload {
        case .ask(let p):
            if p.state == .local {
                if p.failure == "noModel" {
                    HiMarginNote(nL("No cloud model · searching on this phone"), editable: false)
                    HiChip(nL("Settings")) { vm.showIndex = true }.padding(.leading, HiNote.annotationInset + 1)
                } else {
                    HiMarginNote(nL("Offline · here are related memories"), editable: false)
                }
            } else if p.state == .failed {
                HiMarginNote(AskSlip.reason(p.failure), editable: false)
            } else if p.state == .done {
                HiMarginNote(nL("Ask more…"), editable: false)
            }
        case .media(let p):
            if p.noText && slip.annotations.isEmpty { HiMarginNote(nL("No text found"), editable: false) }
        default: EmptyView()
        }
    }
}

// MARK: - 问 Hi 条 §5.12

struct AskSlip: View {
    let slip: SlipModel
    let p: AskPayload
    @Environment(NoteViewModel.self) private var vm
    @Environment(\.accessibilityReduceMotion) private var reduce

    private var expanded: Bool { vm.expandedSlips.contains(slip.id) }
    private var answer: String { vm.answerText[slip.id] ?? slip.body ?? "" }
    private var streaming: Bool { p.state == .streaming || p.state == .searching }

    static func reason(_ f: String?) -> String {
        switch f {
        case "offline": nL("No network")
        case "blocked": nL("Blocked: sensitive information")
        case "interrupted": nL("Interrupted")
        default: nL("Something went wrong")
        }
    }

    var body: some View {
        let sub: String? = p.state == .searching ? nL("Searching") : p.state == .local ? nL("On this phone") : nil
        let stamp = slip.stamp?.hi
        Group {
            if p.state == .failed {
                HiSlip(label: nL("ASK"), sub: sub, stamp: stamp) { content } actions: {
                    HiChip(nL("Retry"), icon: .refreshCw) { vm.redoAsk(slip.id) }
                }
            } else {
                HiSlip(label: nL("ASK"), sub: SlipSub.with(sub, pinned: slip.pinned), stamp: stamp) { content }
            }
        }
        .task(id: p.state) {
            var tries = 0
            repeat {
                if let t = vm.fullText(for: slip.id), !t.isEmpty, vm.answerText[slip.id] != t { vm.answerText[slip.id] = t }
                guard p.state == .streaming || p.state == .searching, tries < 400 else { break }
                tries += 1
                try? await Task.sleep(for: .milliseconds(250))
            } while !Task.isCancelled
        }
    }

    @ViewBuilder private var content: some View {
        if let a = p.rangeFrom, let b = p.rangeTo {
            HiChip(nL("Range") + " " + NoteFormat.rangeText(a, b), trailingIcon: .penLine, style: .outline) {
                vm.rangeDialogAsk = slip; vm.showRangeDialog = true
            }
        }
        if p.state == .searching {
            ForEach(0..<3, id: \.self) { _ in ShSkeleton(height: 14, radius: 4) }
        } else {
            if !answer.isEmpty {
                Text(answer)
                    .hi(.answer).foregroundStyle(Color.sh.foreground)
                    .lineLimit(expanded ? nil : 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .hiLand(active: p.state == .streaming)
                if answer.count > 150 {
                    HiChip(expanded ? nL("Collapse") : nL("Expand"), trailingIcon: expanded ? .chevronUp : .chevronDown, style: .plain) {
                        Motion.animate(Motion.smooth) { if expanded { vm.expandedSlips.remove(slip.id) } else { vm.expandedSlips.insert(slip.id) } }
                    }
                }
            } else if p.state == .done && p.citations.isEmpty {
                Text(nL("Nothing relevant found.")).hi(.answer).foregroundStyle(Color.sh.foreground)
                HiChip(nF("Search instead for “%@”", String(p.question.prefix(18))), icon: .search) { vm.searchInstead(p.question) }
            }
            if !p.citations.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(p.citations.enumerated()), id: \.element.id) { i, c in
                        HiCitationChip(index: i + 1, title: NoteFormat.citationTitle(c), source: c.icon.lucide, isDeleted: c.deleted) { vm.jump(to: c.id) }
                            .hiLand(active: p.state == .streaming, delay: Motion.stagger * Double(i))
                    }
                }
            }
            if p.state == .done || p.state == .local, p.used > 0 || p.state == .done && !p.citations.isEmpty {
                HiDashedRule()
                HiPrivacyLine(used: p.used > 0 ? p.used : p.citations.count, redacted: p.redacted, blocked: p.blocked,
                              model: p.state == .local ? nil : NoteFormat.modelName(p.model)) {
                    vm.showSent(slip.id, text: p.question)
                }
            }
        }
    }
}

/// 条内细分隔线（1px `border`）。
struct HiDashedRule: View {
    var body: some View { Rectangle().fill(Color.sh.border).frame(height: 1).accessibilityHidden(true) }
}
