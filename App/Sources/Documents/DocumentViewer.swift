import HiCore
import HiDesign
import SwiftUI
import UIKit

/// A note document ready to show: what `DocumentViewer` presents full screen (doc ux-v4/34 section 3).
nonisolated struct DocumentRef: Identifiable, Equatable, Sendable {
    /// The note's memory id.
    let id: String
    let title: String
    let format: DocumentFormat
    let content: String
    /// Who wrote it: an agent's report may load https media (doc 36 "markdown" 4); the owner's own text never fetches.
    var origin: MarkdownOrigin = .agent

    /// Reads a note's document off the main actor. nil = the note is gone, carries no document, or its file is missing.
    static func load(memoryID: String, vault: Vault) async -> DocumentRef? {
        await Task.detached(priority: .userInitiated) { () -> DocumentRef? in
            guard let m = (try? vault.get(id: memoryID)) ?? nil, m.deletedAt == nil, let d = m.document,
                  let text = DocumentStore.read(d, in: vault) else { return nil }
            let title = m.title.isEmpty ? (d.format == .html ? HTMLPlain.title(text) : nil) ?? "" : m.title
            return DocumentRef(id: m.id, title: title, format: d.format, content: text, origin: m.entry == .agent ? .agent : .owner)
        }.value
    }
}

/// The one entry point to the full-screen document viewer. Peek opens it; other streams (history rows, the Stage) call
/// `DocumentViewer.shared.open(memoryID:vault:)` too. The viewer is presented from the top-most view controller (over a Peek drawer
/// if one is up, which SwiftUI's own presentation cannot do from the root while a sheet is showing), full screen and over the
/// current context, so a pull down reveals what was underneath.
@MainActor @Observable
final class DocumentViewer {
    static let shared = DocumentViewer()

    /// The document on screen, nil = closed.
    private(set) var presented: DocumentRef?
    /// A load in flight (a second tap while reading a 2 MB file does not open twice).
    private var loading: String?
    private weak var controller: UIViewController?

    /// Opens a note's document full screen. Returns false when the note has no readable document.
    @discardableResult
    func open(memoryID: String, vault: Vault) async -> Bool {
        if presented?.id == memoryID, controller?.presentingViewController != nil { return true }
        guard loading == nil else { return false }
        loading = memoryID
        defer { loading = nil }
        guard let ref = await DocumentRef.load(memoryID: memoryID, vault: vault) else { return false }
        return present(ref, vault: vault)
    }

    /// Shows a document that is already loaded. `vault` keeps the owner's remote-content choice (nil = not kept).
    @discardableResult
    func present(_ ref: DocumentRef, vault: Vault?) -> Bool {
        // Dismissed by something else (a scene reset): forget it.
        if presented != nil, controller?.presentingViewController == nil { presented = nil; controller = nil }
        guard presented == nil, let top = DocumentActions.topViewController() else { return false }
        var root = AnyView(DocumentScreen(ref: ref, vault: vault).hiLanguage())
        #if DEBUG
        if let t = DebugScenes.launch.dynamicType { root = AnyView(root.dynamicTypeSize(t)) }
        #endif
        let hc = UIHostingController(rootView: root)
        hc.modalPresentationStyle = .overFullScreen
        hc.view.backgroundColor = .clear
        #if DEBUG
        if let a = DebugScenes.launch.appearance { hc.overrideUserInterfaceStyle = a == .dark ? .dark : .light }
        #endif
        presented = ref
        controller = hc
        top.present(hc, animated: true)
        return true
    }

    func close() {
        controller?.dismiss(animated: true)
        controller = nil
        presented = nil
    }
}
