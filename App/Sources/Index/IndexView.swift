import SwiftUI

/// E4 档案公共入口（design ux-v2 §3.3 / §13.1）。WP3 页眉只调用 `IndexView()`（sheet 里）；WP5 替换 body，保持这个无参 init。
struct IndexView: View {
    var body: some View {
        // TODO(WP5): 便笺背面（§5.20 E4）。
        Color.clear
    }
}
