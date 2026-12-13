#if os(iOS)
import SwiftUI
import InspectorKit
import RiveRuntime

/// Animated preview of a captured Rive (`.riv`) file, with artboard and state
/// machine pickers, pause/play and restart. `RiveDetector` decides which
/// bodies get one; `data` is the unwrapped `.riv` bytes.
struct RivePreviewView: View {
    let data: Data
    /// Inline card in the detail (fixed height) or the full-screen player.
    var isFullScreen = false

    @StateObject private var model: RivePreviewModel

    init(data: Data, isFullScreen: Bool = false) {
        self.data = data
        self.isFullScreen = isFullScreen
        _model = StateObject(wrappedValue: RivePreviewModel(data: data))
    }

    var body: some View {
        VStack(spacing: 10) {
            canvas
                .frame(maxWidth: .infinity)
                .frame(height: isFullScreen ? nil : 240)
                .frame(maxHeight: isFullScreen ? .infinity : nil)
                .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
                .clipShape(.rect(cornerRadius: 12))

            if model.phase == .ready {
                controls
            }

            Text([model.summary, FlowPresentation.byteString(model.byteCount)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
        .task { await model.load() }
    }

    @ViewBuilder
    private var canvas: some View {
        switch model.phase {
        case .loading:
            ProgressView()
        case .failed(let message):
            ContentUnavailableView("Can't play this Rive file", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        case .ready:
            if let rive = model.rive {
                RiveUIViewRepresentable(rive: rive)
                    .paused(model.isPaused)
                    .id(ObjectIdentifier(rive))
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if model.artboardNames.count > 1 {
                picker("Artboard", systemImage: "rectangle.on.rectangle",
                       options: model.artboardNames, selection: model.selectedArtboard) { name in
                    Task { await model.selectArtboard(name) }
                }
            }
            if model.stateMachineNames.count > 1 {
                picker("State Machine", systemImage: "point.3.connected.trianglepath.dotted",
                       options: model.stateMachineNames, selection: model.selectedStateMachine) { name in
                    Task { await model.selectStateMachine(name) }
                }
            }
            Spacer(minLength: 0)
            Button(model.isPaused ? "Play" : "Pause",
                   systemImage: model.isPaused ? "play.fill" : "pause.fill") {
                model.isPaused.toggle()
            }
            .labelStyle(.iconOnly)
            Button("Restart", systemImage: "arrow.counterclockwise") {
                Task { await model.restart() }
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .sensoryFeedback(.selection, trigger: model.isPaused)
    }

    private func picker(_ title: String, systemImage: String, options: [String], selection: String?,
                        choose: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(options, id: \.self) { name in
                Button {
                    choose(name)
                } label: {
                    if name == selection { Label(name, systemImage: "checkmark") } else { Text(name) }
                }
            }
        } label: {
            Label(selection ?? title, systemImage: systemImage)
                .lineLimit(1)
        }
        .accessibilityLabel(title)
    }
}

/// Full-screen Rive player, pushed from the detail's Body section.
struct RivePreviewScreen: View {
    let title: String
    let data: Data

    var body: some View {
        RivePreviewView(data: data, isFullScreen: true)
            .padding(16)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
