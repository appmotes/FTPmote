import Foundation

// MARK: - Tilstand

/// Hvad der er sket med én forbindelse. Panelet læser kun herfra, så en
/// igangværende overførsel kan tegnes uden at kende noget til FTP.
struct SyncState: Equatable {
    enum Phase: Equatable {
        case idle
        case connecting
        case transferring
        case succeeded
        case failed
        case cancelled

        var isRunning: Bool { self == .connecting || self == .transferring }
    }

    var phase: Phase = .idle
    /// Filen der er i gang lige nu.
    var currentFile: String?
    var transferred: Int = 0
    var skipped: Int = 0
    var total: Int = 0
    /// 0-1 for filen der overføres. Nil når der ikke er noget at vise.
    var fileProgress: Double?
    var message: String?
    var finishedAt: Date?

    /// Linjen under forbindelsens navn i menuen.
    var summary: String {
        switch phase {
        case .idle:
            return message ?? "Ikke kørt endnu"
        case .connecting:
            return "Forbinder …"
        case .transferring:
            let position = total > 0 ? " \(min(transferred + skipped + 1, total))/\(total)" : ""
            return "Overfører\(position): \(currentFile ?? "…")"
        case .succeeded, .failed, .cancelled:
            guard let message else { return "Færdig" }
            guard let finishedAt else { return message }
            return "\(message) · \(Self.clock.string(from: finishedAt))"
        }
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

// MARK: - Motor

/// Kører synkroniseringerne og holder deres tilstand.
///
/// Én kørsel per forbindelse ad gangen; flere forbindelser kan sagtens køre
/// samtidig, fordi hver har sin egen opgave og sin egen FTP-forbindelse.
@MainActor
final class SyncEngine: ObservableObject {
    static let shared = SyncEngine()

    @Published private(set) var states: [UUID: SyncState] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]

    private init() {}

    func state(for id: UUID) -> SyncState { states[id] ?? SyncState() }

    var isBusy: Bool { states.values.contains { $0.phase.isRunning } }

    var hasFailure: Bool { states.values.contains { $0.phase == .failed } }

    func syncAll(_ connections: [FTPConnection]) {
        for connection in connections where connection.validationError == nil {
            sync(connection)
        }
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
    }

    /// Kaldes når en forbindelse slettes. Uden det ville dens sidste fejl blive
    /// ved med at farve menubar-ikonet rødt.
    func forget(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        states[id] = nil
    }

    func sync(_ connection: FTPConnection) {
        guard tasks[connection.id] == nil else { return }

        if let problem = connection.validationError {
            finish(connection.id, phase: .failed, message: problem)
            return
        }

        states[connection.id] = SyncState(phase: .connecting)

        let password = Keychain.password(for: connection.id.uuidString)

        tasks[connection.id] = Task { [weak self] in
            let engine = self
            let result = await SyncRunner.run(connection, password: password) { update in
                Task { @MainActor in engine?.apply(update, to: connection.id) }
            }
            await MainActor.run { [weak self] in
                self?.tasks[connection.id] = nil
                switch result {
                case .success(let outcome):
                    self?.finish(connection.id, phase: .succeeded, message: outcome.message,
                                 transferred: outcome.transferred, skipped: outcome.skipped, total: outcome.total)
                case .failure(let error) where error is CancellationError:
                    self?.finish(connection.id, phase: .cancelled, message: "Afbrudt")
                case .failure(let error):
                    self?.finish(connection.id, phase: .failed,
                                 message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                }
            }
        }
    }

    private func apply(_ update: SyncRunner.Update, to id: UUID) {
        var state = states[id] ?? SyncState()
        guard state.phase.isRunning else { return }
        switch update {
        case .planned(let total):
            state.phase = .transferring
            state.total = total
        case .started(let name):
            state.phase = .transferring
            state.currentFile = name
            state.fileProgress = 0
        case .progress(let fraction):
            state.fileProgress = fraction
        case .transferred:
            state.transferred += 1
            state.fileProgress = nil
            state.currentFile = nil
        case .skipped:
            state.skipped += 1
            state.currentFile = nil
        }
        states[id] = state
    }

    private func finish(_ id: UUID, phase: SyncState.Phase, message: String,
                        transferred: Int = 0, skipped: Int = 0, total: Int = 0) {
        var state = states[id] ?? SyncState()
        state.phase = phase
        state.currentFile = nil
        state.fileProgress = nil
        state.message = message
        state.finishedAt = Date()
        if phase == .succeeded {
            state.transferred = transferred
            state.skipped = skipped
            state.total = total
        }
        states[id] = state
    }
}
