import Foundation
import HiCore
import HiDesign
import SwiftUI

/// *Changed {n} files* (ia-spec 3.3): the names of the files a task changed, no diffs. *View on {computer}* comes with handover (0.2)
/// and is absent until then. The names come from the task's compact transcript (the Inbox session's tool calls), as held on the phone.
struct ChangesDrawer: View {
    let session: NoteSession
    let taskID: String

    var body: some View {
        let _ = LanguageModel.shared.current
        let files = ChangedFiles.of(taskID)
        VStack(spacing: 0) {
            ShDrawerHeader {
                ShDrawerTitle(V4.tasks("task.changes.title"))
                ShDrawerDescription(files.count == 1 ? V4.tasks("task.pill.changed.one") : V4.tasks("task.pill.changed", files.count))
            }
            ScrollView {
                ShItemGroup(spacing: 2) {
                    ForEach(files, id: \.self) { f in
                        ShItem(variant: .default, size: .xs) {
                            ShItemMedia(.icon(.fileText))
                            ShItemContent {
                                ShItemTitle((f as NSString).lastPathComponent)
                                if (f as NSString).lastPathComponent != f { ShItemDescription(f, lines: 2) }
                            }
                        }
                    }
                }
                .padding(.horizontal, HomeMetrics.contentInset).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// The files a task changed, from the cached compact transcript of its session.
@MainActor
enum ChangedFiles {
    static func fold(_ taskID: String) -> TaskFold { TaskFold.count(calls(taskID)) }

    /// The tool calls of the cached compact transcript, oldest first: the fold sentence's counts and its lines when expanded.
    static func calls(_ taskID: String) -> [(name: String, label: String?)] {
        guard let c = InboxWiring.center else { return [] }
        let ref: String?
        if InboxRefs.isInbox(session: taskID) { ref = taskID } else { ref = c.session(forTask: taskID)?.id }
        guard let ref else { return [] }
        return c.transcript(ref).compactMap { e in
            guard e.role == InboxTranscriptEntry.toolRole, let t = e.tool else { return nil }
            return (name: t.name, label: t.label)
        }
    }

    static func of(_ taskID: String) -> [String] { fold(taskID).changedFiles }
}
