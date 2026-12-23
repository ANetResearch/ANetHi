import Foundation
import HiCore
import HiDesign
import SwiftUI

// The pill row above the composer (ia-spec 4.1 T4): *Subtasks {w} working · {d} done*, *Steps {i} of {n}*, *Changed {n} files*, in
// that order. A pill appears only when it has content; once one has appeared the row keeps its height, so the conversation never moves.

struct TaskPills: Equatable {
    /// Subtask counts; nil without contract 1.3 `subtasks` (0.2).
    var subtasks: (working: Int, done: Int)?
    var steps: (current: Int, total: Int)?
    var changedFiles: Int = 0

    var isEmpty: Bool { subtasks == nil && steps == nil && changedFiles == 0 }

    static func == (a: TaskPills, b: TaskPills) -> Bool {
        a.subtasks?.working == b.subtasks?.working && a.subtasks?.done == b.subtasks?.done
            && a.steps?.current == b.steps?.current && a.steps?.total == b.steps?.total && a.changedFiles == b.changedFiles
    }
}

struct PillRow: View {
    let pills: TaskPills
    var onSubtasks: () -> Void = {}
    var onSteps: () -> Void = {}
    var onChanges: () -> Void = {}
    @State private var reserved = false

    var body: some View {
        let _ = LanguageModel.shared.current
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if let s = pills.subtasks {
                    ShButton(V4.tasks("task.pill.subtasks", s.working, s.done), variant: .outline, size: .sm) { onSubtasks() }
                        .accessibilityIdentifier("pill.subtasks")
                }
                if let s = pills.steps {
                    ShButton(V4.tasks("task.pill.steps", s.current, s.total), variant: .outline, size: .sm) { onSteps() }
                        .accessibilityIdentifier("pill.steps")
                }
                if pills.changedFiles > 0 {
                    let title = pills.changedFiles == 1 ? V4.tasks("task.pill.changed.one") : V4.tasks("task.pill.changed", pills.changedFiles)
                    ShButton(title, variant: .outline, size: .sm) { onChanges() }
                        .accessibilityIdentifier("pill.changes")
                }
            }
            .padding(.horizontal, HomeMetrics.chromeInset)
        }
        .scrollIndicators(.hidden)
        .frame(height: reserved || !pills.isEmpty ? 44 : 0)
        .clipped()
        .onChange(of: pills.isEmpty, initial: true) { _, empty in if !empty { reserved = true } }
    }
}

/// The fold sentence of a finished turn (4.1): up to three counts joined by commas, in their order, then "and more".
@MainActor
enum FoldWords {
    static func sentence(_ f: TaskFold) -> String? {
        let s = f.sentence
        guard !s.parts.isEmpty else { return nil }
        var words: [String] = []
        for (part, n) in s.parts { words.append(word(part, n)) }
        return join(words, more: s.more)
    }

    /// "Read 12 files, ran 3 commands": the parts after the first start in lower case, as in a sentence (Chinese has no case).
    static func join(_ words: [String], more: Bool) -> String {
        var parts: [String] = []
        for (i, w) in words.enumerated() {
            parts.append(i == 0 ? w : String(w.prefix(1)).lowercased() + String(w.dropFirst()))
        }
        var line = parts.joined(separator: V4.tasks("task.fold.separator"))
        if more { line += V4.tasks("task.fold.more") }
        return line
    }

    static func word(_ p: TaskFold.Part, _ n: Int) -> String {
        let key = "task.fold." + p.rawValue
        return n == 1 ? V4.tasks(key + ".one") : V4.tasks(key, n)
    }
}
