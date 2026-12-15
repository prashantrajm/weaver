#if os(iOS)
import SwiftUI
import WeaverCore
import InspectorKit

/// Pin, highlight and note actions for a request, for menus.
struct FlowMarkMenuItems: View {
    @EnvironmentObject var marks: FlowMarks
    let flowID: Flow.ID
    let editNote: () -> Void

    var body: some View {
        let mark = marks[flowID]
        Button(mark.isPinned ? "Unpin" : "Pin to Top", systemImage: mark.isPinned ? "pin.slash" : "pin") {
            marks.togglePin(flowID)
        }
        Picker(selection: marks.highlightBinding(flowID)) {
            Text("None").tag(FlowMark.Highlight?.none)
            ForEach(FlowMark.Highlight.allCases) { highlight in
                Label { Text(highlight.title) } icon: { Image(uiImage: Self.swatch(highlight)) }
                    .tag(Optional(highlight))
            }
        } label: {
            Label("Highlight", systemImage: "highlighter")
        }
        .pickerStyle(.menu)
        Button(mark.note.isEmpty ? "Add Note…" : "Edit Note…", systemImage: "note.text", action: editNote)
    }

    /// Menus draw symbols in one color unless the image carries its own.
    private static func swatch(_ highlight: FlowMark.Highlight) -> UIImage {
        (UIImage(systemName: "circle.fill") ?? UIImage())
            .withTintColor(UIColor(highlight.color), renderingMode: .alwaysOriginal)
    }
}

/// Sheet for writing a request's note. Saving an empty note removes it.
struct NoteEditorSheet: View {
    @EnvironmentObject var marks: FlowMarks
    @Environment(\.dismiss) private var dismiss
    let flow: Flow
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .focused($focused)
                .padding(.horizontal, 12)
                .navigationTitle("Note")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", role: .cancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            marks.setNote(text, for: flow.id)
                            dismiss()
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            text = marks[flow.id].note
            focused = true
        }
    }
}

/// Shown while a saved session replaces the live list.
struct SessionBanner: View {
    let session: CaptureSession
    let close: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(session.skipped > 0
                     ? "Saved session · \(session.skipped) unreadable entries left out"
                     : "Saved session · live capture is hidden")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Close", action: close)
                .font(.subheadline.weight(.medium))
                .buttonStyle(.glass)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .padding(.horizontal, 16)
    }
}

/// The requests in the list as a shareable file, written only when the user
/// picks where to send it.
struct SessionExport: Transferable {
    enum Format { case weaver, har }
    let format: Format
    let flows: [Flow]
    let marks: [Flow.ID: FlowMark]

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .data) { export in
            let data: Data, name: String
            switch export.format {
            case .weaver:
                data = try SessionFile.encode(export.flows, marks: export.marks)
                name = "Weaver Session.\(SessionFile.fileExtension)"
            case .har:
                data = try HARDocument.data(flows: export.flows, marks: export.marks)
                name = "Weaver Session.har"
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// Share links for the current list: Weaver's own format and HAR.
struct SessionShareItems: View {
    @EnvironmentObject var store: IOSCaptureStore

    var body: some View {
        ShareLink(item: export(.weaver), preview: SharePreview("Weaver Session")) {
            Label("Save Session", systemImage: "square.and.arrow.down")
        }
        ShareLink(item: export(.har), preview: SharePreview("Weaver Session (HAR)")) {
            Label("Export HAR", systemImage: "square.and.arrow.up")
        }
    }

    private func export(_ format: SessionExport.Format) -> SessionExport {
        SessionExport(format: format, flows: store.flows, marks: store.marks.marks)
    }
}
#endif
