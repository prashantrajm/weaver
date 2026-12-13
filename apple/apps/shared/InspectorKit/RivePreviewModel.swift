import Foundation
import Combine
import RiveRuntime

/// Loads a captured Rive (`.riv`) file into the Rive runtime for an animated
/// preview, and lets the user switch artboard and state machine. Shared by
/// the iOS and macOS preview views, which render `rive` with
/// `RiveUIViewRepresentable`.
@MainActor
public final class RivePreviewModel: ObservableObject {
    public enum Phase: Equatable {
        case loading
        case ready
        case failed(String)
    }

    @Published public private(set) var phase: Phase = .loading
    /// What the view renders; replaced when the artboard or state machine changes.
    @Published public private(set) var rive: Rive?
    @Published public private(set) var artboardNames: [String] = []
    @Published public private(set) var stateMachineNames: [String] = []
    @Published public private(set) var selectedArtboard: String?
    @Published public private(set) var selectedStateMachine: String?
    /// Authored size of the selected artboard.
    @Published public private(set) var artboardSize: CGSize?
    @Published public var isPaused = false

    /// Header details, available before the runtime loads.
    public let info: RiveFileInfo?
    public let byteCount: Int

    private let data: Data
    private var file: RiveRuntime.File?

    /// - Parameter data: `.riv` bytes, already unwrapped by `RiveDetector.riveData(from:)`.
    public init(data: Data) {
        self.data = data
        self.info = RiveFileInfo(data: data)
        self.byteCount = data.count
    }

    /// One-line description for captions, e.g. "Rive 7.0 · 400×300 · 2 artboards".
    public var summary: String {
        var parts: [String] = []
        if let info { parts.append("Rive \(info.versionString)") }
        if let size = artboardSize { parts.append("\(Int(size.width))×\(Int(size.height))") }
        if artboardNames.count > 1 { parts.append("\(artboardNames.count) artboards") }
        return parts.joined(separator: " · ")
    }

    public func load() async {
        guard file == nil else { return }
        phase = .loading
        do {
            let worker = try await Self.sharedWorker()
            let file = try await RiveRuntime.File(source: .data(data), worker: worker)
            self.file = file
            artboardNames = try await file.getArtboardNames()
            try await show(artboard: artboardNames.first, stateMachine: nil)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    public func selectArtboard(_ name: String) async {
        guard name != selectedArtboard else { return }
        await apply { try await self.show(artboard: name, stateMachine: nil) }
    }

    public func selectStateMachine(_ name: String) async {
        guard name != selectedStateMachine else { return }
        await apply { try await self.show(artboard: self.selectedArtboard, stateMachine: name) }
    }

    /// Restarts the current artboard and state machine from the beginning.
    public func restart() async {
        await apply { try await self.show(artboard: self.selectedArtboard, stateMachine: self.selectedStateMachine) }
    }

    private func apply(_ change: () async throws -> Void) async {
        do { try await change() } catch { phase = .failed(error.localizedDescription) }
    }

    private func show(artboard name: String?, stateMachine machineName: String?) async throws {
        guard let file else { return }
        let artboard = try await file.createArtboard(name)
        let machines = (try? await artboard.getStateMachineNames()) ?? []
        // nil asks the runtime for the artboard's default state machine.
        let machine = try await artboard.createStateMachine(machineName ?? machines.first)
        let size = try? await artboard.size()
        let rive = try await Rive(file: file, artboard: artboard, stateMachine: machine)

        selectedArtboard = name
        stateMachineNames = machines
        selectedStateMachine = machineName ?? machines.first
        artboardSize = size
        isPaused = false
        self.rive = rive
        phase = .ready
    }

    // One runtime worker for the whole app; it owns the Metal device and
    // decodes files off the main thread.
    private static var workerTask: Task<Worker, Error>?

    private static func sharedWorker() async throws -> Worker {
        if let workerTask { return try await workerTask.value }
        let task = Task { @MainActor in try await Worker() }
        workerTask = task
        do {
            return try await task.value
        } catch {
            workerTask = nil
            throw error
        }
    }
}
