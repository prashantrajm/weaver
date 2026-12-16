import SwiftUI
import InspectorKit
import RiveRuntime

/// Preview tab for a captured Rive (`.riv`) body: plays it with the Rive
/// runtime, with artboard / state machine pickers, pause/play and restart.
/// The body is unwrapped (gzip) off the main thread when the flow changes.
struct RivePreviewPane: View {
    let data: Data?

    private enum Phase {
        case loading
        case ready(RivePreviewModel)
        case invalid
    }

    @State private var phase: Phase = .loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let model):
                RivePlayer(model: model)
            case .invalid:
                EmptyPane(text: "Not a Rive file")
            }
        }
        .task(id: data) {
            phase = .loading
            let rive = await Task.detached(priority: .userInitiated) { [data] in
                RiveDetector.riveData(from: data)
            }.value
            phase = rive.map { .ready(RivePreviewModel(data: $0)) } ?? .invalid
        }
    }
}

private struct RivePlayer: View {
    @ObservedObject var model: RivePreviewModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if model.artboardNames.count > 1 {
                    Picker("Artboard", selection: Binding(
                        get: { model.selectedArtboard ?? "" },
                        set: { name in Task { await model.selectArtboard(name) } })) {
                        ForEach(model.artboardNames, id: \.self) { Text($0).tag($0) }
                    }
                    .frame(maxWidth: 200)
                }
                if model.stateMachineNames.count > 1 {
                    Picker("State Machine", selection: Binding(
                        get: { model.selectedStateMachine ?? "" },
                        set: { name in Task { await model.selectStateMachine(name) } })) {
                        ForEach(model.stateMachineNames, id: \.self) { Text($0).tag($0) }
                    }
                    .frame(maxWidth: 240)
                }
                Spacer()
                Button(model.isPaused ? "Play" : "Pause",
                       systemImage: model.isPaused ? "play.fill" : "pause.fill") {
                    model.isPaused.toggle()
                }
                .labelStyle(.iconOnly)
                .help(model.isPaused ? "Play" : "Pause")
                Button("Restart", systemImage: "arrow.counterclockwise") {
                    Task { await model.restart() }
                }
                .labelStyle(.iconOnly)
                .help("Restart")
            }
            .controlSize(.small)
            .disabled(model.phase != .ready)
            .padding(.horizontal, 10).padding(.vertical, 5)
            Hairline()

            Group {
                switch model.phase {
                case .loading:
                    ProgressView()
                case .failed(let message):
                    EmptyPane(text: "Can't play this Rive file: \(message)")
                case .ready:
                    if let rive = model.rive {
                        RiveUIViewRepresentable(rive: rive)
                            .paused(model.isPaused)
                            .id(ObjectIdentifier(rive))
                            .padding(10)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Text([model.summary, FlowPresentation.byteString(model.byteCount)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.inkMuted)
                .padding(.bottom, 6)
        }
        .task { await model.load() }
    }
}
