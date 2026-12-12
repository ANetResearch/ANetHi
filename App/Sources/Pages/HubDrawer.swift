import HiCore
import HiDesign
import SwiftUI

/// Hub address (spec 5.2): one input, validated by `HubURLPolicy` (https; http only to the local network in DEBUG).
struct HubDrawer: View {
    let session: NoteSession
    @State private var model = NodeModel.shared
    @State private var text = ""
    @State private var invalid = false
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        let _ = LanguageModel.shared.current
        VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.node("node.hub.address"))
                ShDrawerDescription(V4.node("node.hub.d"))
            }
            VStack(alignment: .leading, spacing: 8) {
                ShInput(HubDefaults.url().absoluteString, text: $text, invalid: invalid, focus: $focused)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .onChange(of: text) { _, _ in invalid = false }
                    .onSubmit { save() }
                if invalid { ShFieldError(V4.node("node.hub.invalid")) }
                if model.status.hubURL != nil {
                    ShField(V4.node("node.hub.status")) {
                        HStack(spacing: 6) {
                            if model.isReady { ShDot(size: 6) }
                            Text(model.stateSentence).hiType(.caption).foregroundStyle(Color.sh.mutedForeground)
                        }
                    }
                    .padding(.top, 16)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, HomeMetrics.contentInset).padding(.top, 8)
            Spacer(minLength: 0)
            ShDrawerFooter {
                ShButton(V4.node("node.hub.save"), variant: .default, loading: busy, fill: true) { save() }
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                if model.status.hubURL != nil {
                    ShButton(V4.node("node.checkNow"), variant: .outline, loading: model.checking, fill: true) { Task { await model.checkNow() } }
                        .disabled(busy)
                }
            }
        }
        .onAppear {
            // The hub in use, or the default (the production hub) as a starting point: one tap on Save when it is the right one.
            if text.isEmpty { text = (model.status.hubURL ?? HubDefaults.url()).absoluteString }
            #if DEBUG
            if DebugScenes.launch.scene == "hub-drawer-invalid" { text = "ftp://nope"; invalid = true }
            #endif
        }
    }

    private func save() {
        guard !busy else { return }
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw.contains("://") ? raw : "https://" + raw), (try? HubURLPolicy.validate(url)) != nil else {
            invalid = true; Haptics.error(); return
        }
        busy = true
        Task {
            do { try await model.configureHub(url); Haptics.success(); session.menu.dismissDrawer() }
            catch { invalid = true; Haptics.error() }
            busy = false
        }
    }
}
