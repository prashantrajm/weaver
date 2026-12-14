import AppKit
import SwiftUI
import WeaverCore
import InspectorKit

/// "Copy as cURL" with the other snippet formats in its menu. Clicking the
/// button copies cURL; the arrow lists every format.
struct CopyAsMenu: View {
    let flow: Flow

    @State private var copied = false

    var body: some View {
        Menu {
            CopyAsMenuItems(flow: flow) { copied = true; resetSoon() }
        } label: {
            Label(copied ? "Copied" : "cURL", systemImage: copied ? "checkmark" : "terminal")
                .font(.system(size: 11))
        } primaryAction: {
            Self.copy(RequestSnippet.curl.render(flow))
            copied = true
            resetSoon()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Copy as cURL, or pick another format")
    }

    private func resetSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { copied = false }
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// One "Copy as …" button per snippet format, for menus and context menus.
struct CopyAsMenuItems: View {
    let flow: Flow
    var didCopy: () -> Void = {}

    var body: some View {
        ForEach(RequestSnippet.allCases) { format in
            Button(format.copyTitle) {
                CopyAsMenu.copy(format.render(flow))
                didCopy()
            }
        }
    }
}
