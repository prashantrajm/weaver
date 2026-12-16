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
        Button(mark.isPinned ? "Unpin" : "Pin to Top") { marks.togglePin(flowID) }
        Picker("Highlight", selection: marks.highlightBinding(flowID)) {
            Text("None").tag(FlowMark.Highlight?.none)
            ForEach(FlowMark.Highlight.allCases) { highlight in
                Text(highlight.title).tag(Optional(highlight))
            }
        }
        .pickerStyle(.menu)
        Button(mark.note.isEmpty ? "Add Note…" : "Edit Note…", action: editNote)
    }
}

/// Sheet for writing a request's note. Saving an empty note removes it.
struct NoteEditorView: View {
    @EnvironmentObject var marks: FlowMarks
    @Environment(\.dismiss) private var dismiss
    let flow: Flow
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Note").font(.headline)
            Text("\(flow.method) \(flow.host)\(flow.path)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.inkMuted)
                .lineLimit(1).truncationMode(.middle)
            TextEditor(text: $text)
                .font(.body)
                .frame(height: 120)
                .editorSurface()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.pill)
                Button("Save") {
                    marks.setNote(text, for: flow.id)
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(.pill(.primary))
            }
        }
        .padding(16)
        .frame(width: 420)
        .sheetSurface()
        .onAppear { text = marks[flow.id].note }
    }
}

/// Shown while a saved session replaces the live list.
struct SessionBanner: View {
    let session: CaptureSession
    let isCapturing: Bool
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(.brand)
            Text("Viewing “\(session.name)”").font(.system(size: 12, weight: .semibold)).lineLimit(1)
            if session.skipped > 0 {
                Text("\(session.skipped) unreadable entries left out").foregroundStyle(.warning)
            }
            if isCapturing {
                Text("Capture continues in the background").foregroundStyle(.inkMuted)
            }
            Spacer()
            Button("Close Session", action: close).buttonStyle(.pill)
        }
        .font(.system(size: 11))
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 6)
        .background(Color.brand.opacity(0.08))
    }
}
