import Foundation
import Observation

/// 便笺流的契约（§9.4）。WP3/4/5 对此协议与 `StreamFixtures` 开发。
public protocol NoteStreaming: AnyObject, Observable {
    /// 当前内存窗口（≤400 行；按日分段，升序，最新在末尾）。视图直接观察。
    var entries: [StreamEntry] { get }
    var hasMoreBefore: Bool { get }
    var hasMoreAfter: Bool { get }
    /// 页眉 `待办 N`：待批审批 + QUEUED 任务。
    var pendingCount: Int { get }

    func window(around day: Date, filter: StreamFilter) async -> StreamWindow
    func loadEarlier() async
    func loadLater() async
    func entry(_ id: String) -> StreamEntry?               // 引用跳转
    /// 先落盘后返回（<50ms）；标题/实体/OCR/转写由后台任务写批注。
    func submitText(_ text: String, attachments: [Attachment]) async -> String
    func ask(_ question: String, range: ClosedRange<Date>?) -> AsyncStream<AskEvent>
    func delete(_ id: String)
    func undoDelete(_ id: String)
    func pin(_ id: String, _ on: Bool)
    func acceptAnnotation(_ id: String)
    func dismissAnnotation(_ id: String)
    func revertRewrite(_ id: String)

    // 契约之外的必要补充
    /// 展开/折叠旧日。
    func setDay(_ day: Date, expanded: Bool)
    /// 展开时按 id 取全文（OCR/转写/回答/长文字）。
    func fullText(_ id: String) -> String?
    /// 条进入视口 ≥1 秒：熄灭未读点。
    func markSeen(_ id: String)
}
