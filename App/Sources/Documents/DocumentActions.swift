import HiCore
import SafariServices
import UIKit

/// UIKit actions of the document viewer: open a link in an in-app Safari view, share / export the document file, print.
/// All present from the top-most view controller (the full-screen cover when it is up).
@MainActor
enum DocumentActions {
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.first { $0.activationState == .foregroundActive }?.keyWindow ?? scenes.first?.keyWindow
        var top = window?.rootViewController
        while let p = top?.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    /// http(s) in a Safari view (its own process: no cookies or data shared with Hi); mailto through the system. Nothing else opens.
    static func open(_ url: URL) {
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard let top = topViewController() else { return }
            let config = SFSafariViewController.Configuration()
            config.entersReaderIfAvailable = false
            let vc = SFSafariViewController(url: url, configuration: config)
            vc.dismissButtonStyle = .close
            vc.modalPresentationStyle = .pageSheet
            top.present(vc, animated: true)
        case "mailto":
            UIApplication.shared.open(url)
        default:
            break
        }
    }

    /// A temporary copy named after the title (`<title>.md` / `.html`) for the share sheet, so Save to Files keeps a readable name.
    /// The previous copy is removed first: at most one exported document sits in tmp.
    static func exportFile(_ ref: DocumentRef) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DocumentShare", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName(ref.title) + "." + ref.format.fileExtension)
        try Data(ref.content.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }

    static func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t").union(.controlCharacters)
        let cleaned = title.unicodeScalars.map { bad.contains($0) ? "-" : String($0) }.joined().trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".-")))
        return cleaned.isEmpty ? "Hi report" : String(cleaned.prefix(80))
    }

    static func share(_ ref: DocumentRef, from source: UIView? = nil) {
        guard let top = topViewController(), let url = try? exportFile(ref) else { return }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = source ?? top.view
        vc.completionWithItemsHandler = { @Sendable _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        top.present(vc, animated: true)
    }

    /// The system print panel (it saves a PDF too). HTML prints the live page; Markdown prints its HTML rendering.
    static func print(_ ref: DocumentRef, formatter: UIPrintFormatter?) {
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = fileName(ref.title)
        let pc = UIPrintInteractionController.shared
        pc.printInfo = info
        pc.printFormatter = formatter ?? UIMarkupTextPrintFormatter(markupText: MarkdownHTML.page(MarkdownDocument(parsing: ref.content), title: ref.title))
        pc.present(animated: true)
    }
}
