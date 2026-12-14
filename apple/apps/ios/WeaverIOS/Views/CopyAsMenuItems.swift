#if os(iOS)
import SwiftUI
import UIKit
import WeaverCore
import InspectorKit

/// One "Copy as …" button per snippet format (cURL, fetch, Python, Swift,
/// Go), for menus and context menus.
struct CopyAsMenuItems: View {
    let flow: Flow

    var body: some View {
        ForEach(RequestSnippet.allCases) { format in
            Button(format.copyTitle, systemImage: format == .curl ? "terminal" : "chevron.left.forwardslash.chevron.right") {
                UIPasteboard.general.string = format.render(flow)
            }
        }
    }
}
#endif
