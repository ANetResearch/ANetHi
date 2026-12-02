import HiCore
import HiDesign
import SwiftUI

/// WP1 拥有 body。便笺页：线程（`ScrollView` + `LazyVStack`，底部锚定）+ 置顶的等待条 + 内嵌 `ComposerZone(session:)`。
/// WP0 stub：用真实的 `ConversationTypography` / `GreetingPolicy` 渲染问候 hero，证明令牌可用。
struct ConversationPage: View {
    let session: NoteSession

    init(session: NoteSession) { self.session = session }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: ConversationTokens.captionGap) {
                if let g = session.greeting {
                    let step = HeroStep.of(V3.render(g), LanguageModel.shared.current)
                    Text(verbatim: V3.render(g))
                        .conversationText(g.isFirstRun ? .display : ConversationRole.forHero(step))
                    if let cap = g.captionKey {
                        Text(verbatim: V3.thread(cap)).conversationText(.caption)
                    }
                } else {
                    Text(verbatim: V3.thread("hero.empty")).conversationText(.hero)
                }
            }
            .padding(.horizontal, ConversationTokens.margin)
            .padding(.bottom, ConversationTokens.turnGap)
            ComposerZone(session: session)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .conversationPaper()
    }
}
