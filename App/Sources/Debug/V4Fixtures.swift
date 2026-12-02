#if DEBUG
import Foundation
import HiCore

/// UX v4 夹具分发（WP0 拥有，冻结）。`-HiFixture <name>`：先 `HomeFixtures`（WP2），再 `PageFixtures`（WP3），都没有则回落到 v3 夹具。
/// 夹具必须确定（固定种子 / `StreamFixtures.referenceNow`）；每个夹具一个独立临时库，不碰真实记忆。
enum V4Fixtures {
    @MainActor static func named(_ name: String) -> NoteStore? {
        HomeFixtures.named(name) ?? PageFixtures.named(name)
    }
}
#endif
