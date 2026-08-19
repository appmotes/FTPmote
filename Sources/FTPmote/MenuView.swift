import AppKit
import SwiftUI

// MARK: - Farver

/// Panelets palet. Den er låst i kode og ikke bundet til systemets accentfarve,
/// fordi panelet altid tegnes på hvid i lyst tema — så skal farverne også holde
/// den samme kontrast hver gang.
///
/// Blå til blågrøn er de samme to farver som app-ikonets gradient.
extension Color {
    static let ftpBrand = Color(.sRGB, red: 0.17, green: 0.48, blue: 1.00)
    static let ftpBrandDeep = Color(.sRGB, red: 0.04, green: 0.65, blue: 0.72)
    static let ftpSuccess = Color(.sRGB, red: 0.11, green: 0.62, blue: 0.35)
    static let ftpDanger = Color(.sRGB, red: 0.84, green: 0.19, blue: 0.20)
    static let ftpWarning = Color(.sRGB, red: 0.92, green: 0.55, blue: 0.09)

    static let ftpGradient = LinearGradient(
        colors: [.ftpBrand, .ftpBrandDeep], startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

// MARK: - Indhold

/// Binder de delte objekter til panelet. Al præsentation ligger i `MenuPanel`,
/// som kun kender rene værdier — så kan enhver tilstand tegnes i preview uden
/// at have hverken lager eller FTP med.
struct MenuContent: View {
    static let width: CGFloat = 380

    @ObservedObject private var store = ConnectionStore.shared
    @ObservedObject private var engine = SyncEngine.shared

    /// Panelet er et vindue vi selv styrer, så det skal have besked når
    /// indholdet skifter højde.
    let onHeightChange: (CGFloat) -> Void
    let onClose: () -> Void

    var body: some View {
        MenuPanel(
            connections: store.connections,
            states: store.connections.reduce(into: [:]) { $0[$1.id] = engine.state(for: $1.id) },
            loadError: store.loadError,
            isBusy: engine.isBusy,
            onSync: { engine.sync($0) },
            onCancel: { engine.cancel($0.id) },
            onSyncAll: { engine.syncAll(store.connections) },
            onEdit: { connection in
                onClose()
                ConnectionEditorWindow.shared.open(connection)
            },
            onAdd: {
                onClose()
                ConnectionEditorWindow.shared.open(nil)
            },
            onReveal: { NSWorkspace.shared.activateFileViewerSelecting([$0.localURL]) },
            onMove: { store.move($0, by: $1) },
            onAbout: { onClose(); showAbout() },
            onQuit: { NSApp.terminate(nil) }
        )
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: PanelHeightKey.self, value: proxy.size.height)
            }
        )
        .onPreferenceChange(PanelHeightKey.self) { onHeightChange($0) }
    }
}

private struct PanelHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - Panel

struct MenuPanel: View {
    let connections: [FTPConnection]
    let states: [UUID: SyncState]
    let loadError: String?
    let isBusy: Bool
    let onSync: (FTPConnection) -> Void
    let onCancel: (FTPConnection) -> Void
    let onSyncAll: () -> Void
    let onEdit: (FTPConnection) -> Void
    let onAdd: () -> Void
    let onReveal: (FTPConnection) -> Void
    /// Flytter en forbindelse op (-1) eller ned (+1) i listen.
    let onMove: (FTPConnection, Int) -> Void
    let onAbout: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(subtitle: subtitle, tone: tone)

            if let loadError {
                Notice(text: loadError)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }

            if connections.isEmpty {
                EmptyState()
            } else {
                ScrollView(.vertical) {
                    VStack(spacing: 6) {
                        ForEach(Array(connections.enumerated()), id: \.element.id) { index, connection in
                            ConnectionRow(
                                connection: connection,
                                state: states[connection.id] ?? SyncState(),
                                canMoveUp: index > 0,
                                canMoveDown: index < connections.count - 1,
                                onSync: { onSync(connection) },
                                onCancel: { onCancel(connection) },
                                onEdit: { onEdit(connection) },
                                onReveal: { onReveal(connection) },
                                onMove: { onMove(connection, $0) }
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
                .frame(maxHeight: 460)
            }

            Footer(
                canSyncAll: !connections.isEmpty && !isBusy,
                onSyncAll: onSyncAll,
                onAdd: onAdd,
                onAbout: onAbout,
                onQuit: onQuit
            )
        }
        .frame(width: MenuContent.width)
        .background(Color.white)
        // Knapper og fremdriftslinjer arver herfra, så farven kun står ét sted.
        .tint(Color.ftpBrand)
    }

    /// Overskriftens farve følger det værste der er sket: en fejl skal kunne
    /// ses uden at læse.
    private var tone: Color {
        if states.values.contains(where: { $0.phase.isRunning }) { return .ftpBrand }
        if states.values.contains(where: { $0.phase == .failed }) { return .ftpDanger }
        return .secondary
    }

    private var subtitle: String {
        let running = states.values.filter { $0.phase.isRunning }.count
        if running > 0 { return running == 1 ? "1 synkronisering kører" : "\(running) synkroniseringer kører" }
        if connections.isEmpty { return "Ingen forbindelser endnu" }
        let failed = states.values.filter { $0.phase == .failed }.count
        if failed > 0 { return failed == 1 ? "1 forbindelse fejlede" : "\(failed) forbindelser fejlede" }
        return connections.count == 1 ? "1 forbindelse" : "\(connections.count) forbindelser"
    }
}

// MARK: - Rækker

private struct ConnectionRow: View {
    let connection: FTPConnection
    let state: SyncState
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onSync: () -> Void
    let onCancel: () -> Void
    let onEdit: () -> Void
    let onReveal: () -> Void
    let onMove: (Int) -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 9) {
                StatusDot(phase: state.phase)
                    .padding(.top, 3)

                VStack(alignment: .leading, spacing: 3) {
                    Text(connection.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)

                    Path(connection)

                    Text(state.summary)
                        .font(.system(size: 11))
                        .foregroundStyle(statusColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 5) {
                    SyncButton(isRunning: state.phase.isRunning, onSync: onSync, onCancel: onCancel)
                    // Indstillingerne dukker først op under musen, så rækken er
                    // rolig at kigge på når man bare vil se status.
                    Button(action: onEdit) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.ftpBrand)
                    }
                    .buttonStyle(.plain)
                    .opacity(isHovering ? 1 : 0)
                    .help("Redigér forbindelsen")
                }
            }

            if state.phase.isRunning {
                ProgressBar(value: state.fileProgress)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(rowTint.opacity(isHovering ? 0.11 : 0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(rowTint.opacity(state.phase == .idle ? 0 : 0.22), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Redigér …", action: onEdit)
            Button("Vis kildemappe i Finder", action: onReveal)
            Divider()
            Button("Flyt op") { onMove(-1) }.disabled(!canMoveUp)
            Button("Flyt ned") { onMove(1) }.disabled(!canMoveDown)
        }
        .animation(.easeInOut(duration: 0.2), value: state.phase)
    }

    /// Rækkens farve fortæller status på afstand. Kun det der kræver et blik får
    /// kulør — er der ikke sket noget, er baggrunden neutral.
    private var rowTint: Color {
        switch state.phase {
        case .connecting, .transferring: return .ftpBrand
        case .failed:                    return .ftpDanger
        case .cancelled:                 return .ftpWarning
        case .idle, .succeeded:          return Color(white: 0.45)
        }
    }

    private var statusColor: Color {
        switch state.phase {
        case .failed:    return .ftpDanger
        case .succeeded: return .ftpSuccess
        case .cancelled: return .ftpWarning
        case .idle:      return .secondary
        default:         return .ftpBrand
        }
    }
}

/// Kilde og destination med pilen imellem. Pilen er farvet, så retningen er det
/// første man ser — det er hele appens pointe.
private struct Path: View {
    let connection: FTPConnection

    init(_ connection: FTPConnection) { self.connection = connection }

    var body: some View {
        HStack(spacing: 5) {
            Text(connection.localName)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Color.ftpBrand.opacity(0.75))
            Text(connection.remoteSummary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}

/// Fremdriften tegnes selv frem for med ProgressView. En NSProgressIndicator
/// bliver grå når vinduet ikke er forgrundsvindue, og panelet er det sjældent.
private struct ProgressBar: View {
    /// Nil mens der forbindes: så vises kun sporet, for der er ikke noget at
    /// måle endnu.
    let value: Double?

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.black.opacity(0.07))
                if let value {
                    Capsule()
                        .fill(Color.ftpGradient)
                        .frame(width: max(4, proxy.size.width * min(max(value, 0), 1)))
                }
            }
        }
        .frame(height: 5)
        .animation(.linear(duration: 0.15), value: value)
    }
}

private struct SyncButton: View {
    let isRunning: Bool
    let onSync: () -> Void
    let onCancel: () -> Void

    var body: some View {
        Button(action: isRunning ? onCancel : onSync) {
            Text(isRunning ? "Stop" : "Sync nu")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isRunning ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.white))
                .frame(minWidth: 54)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isRunning ? AnyShapeStyle(Color.black.opacity(0.08)) : AnyShapeStyle(Color.ftpGradient))
                )
        }
        // Systemets egen prominente knap tegner sig grå når panelet ikke er
        // forgrundsvindue, og panelet er sjældent det. Derfor males den selv.
        .buttonStyle(.plain)
    }
}

private struct StatusDot: View {
    let phase: SyncState.Phase

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .overlay(
                Circle()
                    .stroke(color.opacity(0.28), lineWidth: 3.5)
                    .opacity(phase == .idle ? 0 : 1)
            )
    }

    private var color: Color {
        switch phase {
        case .idle:                      return Color(white: 0.72)
        case .connecting, .transferring: return .ftpBrand
        case .succeeded:                 return .ftpSuccess
        case .failed:                    return .ftpDanger
        case .cancelled:                 return .ftpWarning
        }
    }
}

// MARK: - Top og bund

private struct Header: View {
    let subtitle: String
    let tone: Color

    var body: some View {
        HStack(spacing: 9) {
            // Samme motiv som app-ikonet, så panelet og ikonet hænger sammen.
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.ftpGradient)
                .frame(width: 24, height: 24)
                .overlay(
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("FTPmote")
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(tone)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 11)
        .background(
            LinearGradient(
                colors: [Color.ftpBrand.opacity(0.10), Color.ftpBrand.opacity(0)],
                startPoint: .top, endPoint: .bottom
            )
        )
    }
}

/// Ingen knap her: den står i bunden af panelet, og to ens knapper ved siden af
/// hinanden er ét valg for meget.
private struct EmptyState: View {
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.ftpBrand.opacity(0.10))
                    .frame(width: 52, height: 52)
                Image(systemName: "arrow.up.doc")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(Color.ftpGradient)
            }

            Text("Kom i gang")
                .font(.system(size: 12, weight: .semibold))

            Text("En forbindelse er en mappe på Mac'en, en mappe på serveren og en knap der flytter det ene sted hen til det andet.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 30)
        .padding(.top, 6)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
    }
}

private struct Notice: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11))
        .foregroundStyle(Color.ftpDanger)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.ftpDanger.opacity(0.09))
        )
    }
}

private struct Footer: View {
    let canSyncAll: Bool
    let onSyncAll: () -> Void
    let onAdd: () -> Void
    let onAbout: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.5)
            HStack(spacing: 8) {
                Button(action: onSyncAll) {
                    Label("Synkronisér alle", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(canSyncAll ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(canSyncAll
                                      ? AnyShapeStyle(Color.ftpGradient)
                                      : AnyShapeStyle(Color.black.opacity(0.05)))
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canSyncAll)

                Button(action: onAdd) {
                    Label("Ny forbindelse", systemImage: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.ftpBrand)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.ftpBrand.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)

                Spacer()

                Menu {
                    Button("Om FTPmote", action: onAbout)
                    Divider()
                    Button("Afslut FTPmote", action: onQuit)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 20)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - Om

@MainActor
private func showAbout() {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String

    let alert = NSAlert()
    alert.messageText = version.map { "FTPmote \($0)" } ?? "FTPmote"
    alert.informativeText = """
        Menubar-værktøj der lægger filer fra en mappe på Mac'en op i en mappe på \
        en FTP-server.

        Adgangskoderne ligger i nøgleringen. Forbindelserne står i \
        \(ConnectionStore.fileURL.path).

        Understøtter almindelig FTP og implicit FTPS. Eksplicit FTPS (AUTH TLS) \
        er ikke med.
        """
    alert.addButton(withTitle: "OK")
    alert.addButton(withTitle: "Vis Connections.json")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertSecondButtonReturn {
        NSWorkspace.shared.activateFileViewerSelecting([ConnectionStore.fileURL])
    }
}
