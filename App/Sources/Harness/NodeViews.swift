import CoreImage
import CoreImage.CIFilterBuiltins
import HiCore
import HiDesign
import SwiftUI
import UIKit

/// Small shared pieces of the node surfaces (Node drawer, Pair drawer). Sh components and Lucide icons only.

enum NodeFormat {
    /// The AID in groups of 5 characters. First and last group are bold: the part people compare (spec 3.2a item 3).
    static func grouped(_ aid: String) -> [String] {
        stride(from: 0, to: aid.count, by: 5).map { i in
            let a = aid.index(aid.startIndex, offsetBy: i), b = aid.index(a, offsetBy: 5, limitedBy: aid.endIndex) ?? aid.endIndex
            return String(aid[a..<b])
        }
    }

    static func attributed(_ aid: String) -> AttributedString {
        let groups = grouped(aid)
        var out = AttributedString()
        for (i, g) in groups.enumerated() {
            var part = AttributedString(g)
            part.font = HiFont.font(.meta, strong: i == 0 || i == groups.count - 1)
            out += part
            if i < groups.count - 1 { var sp = AttributedString(" "); sp.font = HiFont.font(.meta); out += sp }
        }
        return out
    }
}

/// The AID, wrapped in groups, with a copy button (`copy` morphs to `check`).
struct AddressText: View {
    let aid: String
    let copyLabel: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(NodeFormat.attributed(aid)).foregroundStyle(Color.sh.foreground)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
            CopyButton(text: aid, label: copyLabel)
        }
    }
}

struct CopyButton: View {
    let text: String
    let label: String
    @State private var copied = false
    var body: some View {
        ShButton(variant: .ghost, size: .iconSm, action: {
            UIPasteboard.general.string = text
            Haptics.tap()
            Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { copied = true }
            Task { @MainActor in try? await Task.sleep(for: .seconds(1.6)); Motion.animate(Motion.td.smoothOut(Motion.td.fast)) { copied = false } }
        }, label: {
            MorphIcon(!copied ? .copy : .check, size: 16).foregroundStyle(Color.sh.mutedForeground)
        })
        .accessibilityLabel(copied ? V4.node("node.copied") : label)
    }
}

/// A command the owner runs on the computer: caption, monospaced line, copy button.
struct CommandRow: View {
    let caption: String
    let command: String
    var body: some View {
        // The caption over the command line (`meta`): the type scale's stack gap.
        HiTextStack(.caption, above: .meta) {
            Text(caption).hiType(.caption).foregroundStyle(Color.sh.mutedForeground).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 8) {
                Text(command).hiType(.meta).foregroundStyle(Color.sh.foreground)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
                CopyButton(text: command, label: V4.node("node.copy"))
            }
            .padding(.leading, 12).padding(.vertical, 4)
            .background(Color.sh.muted, in: RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous))
        }
    }
}

/// Monochrome QR: `foreground` modules on the page background, nearest-neighbour scaling.
struct QRCodeView: View {
    let text: String
    let side: CGFloat

    var body: some View {
        Group {
            if let cg = Self.mask(text) {
                Image(decorative: cg, scale: 1).renderingMode(.template).interpolation(.none).resizable()
                    .foregroundStyle(Color.sh.foreground)
                    .padding(8)
            } else {
                Color.clear
            }
        }
        .frame(width: side, height: side)
        .background(Color.sh.background, in: RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: ShRadius.lg, style: .continuous).strokeBorder(Color.sh.border, lineWidth: 1) }
        .accessibilityHidden(true)
    }

    /// Black modules become opaque, the rest transparent, so the image can be tinted.
    static func mask(_ text: String) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8); f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let alpha = out.applyingFilter("CIMaskToAlpha")
        let ctx = CIContext(options: [.useSoftwareRenderer: true])
        return ctx.createCGImage(alpha, from: alpha.extent)
    }
}
