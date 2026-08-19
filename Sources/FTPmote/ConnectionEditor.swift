import AppKit
import SwiftUI

// MARK: - Vinduet

/// Editoren bor i et almindeligt vindue og ikke i panelet: felterne skal kunne
/// have tastaturfokus i fred, og panelet lukker sig selv så snart man klikker
/// udenfor.
///
/// Ét vindue ad gangen. Beder man om at redigere mens et andet er åbent, skifter
/// det eksisterende vindue indhold i stedet for at stable vinduer.
@MainActor
final class ConnectionEditorWindow: NSObject, NSWindowDelegate {
    static let shared = ConnectionEditorWindow()

    private var window: NSWindow?

    /// `connection` er nil når der oprettes en ny.
    func open(_ connection: FTPConnection?) {
        let editing = connection != nil
        let draft = connection ?? FTPConnection()

        let view = ConnectionEditorView(
            draft: draft,
            isEditing: editing,
            onSave: { [weak self] saved, password in
                if editing {
                    ConnectionStore.shared.update(saved)
                } else {
                    ConnectionStore.shared.add(saved)
                }
                Keychain.set(password, for: saved.id.uuidString)
                self?.close()
            },
            onDelete: { [weak self] target in
                // Uden dette ville forbindelsens sidste fejl blive ved med at
                // farve menubar-ikonet rødt efter at den var slettet.
                SyncEngine.shared.forget(target.id)
                ConnectionStore.shared.remove(target)
                self?.close()
            },
            onCancel: { [weak self] in self?.close() }
        )

        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)

        let window = self.window ?? makeWindow()
        self.window = window
        window.title = editing ? draft.displayName : "Ny forbindelse"
        window.contentView = host
        window.setContentSize(host.fittingSize)
        if !window.isVisible { window.center() }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
        window = nil
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.level = .normal
        return window
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
    }
}

// MARK: - Formularen

struct ConnectionEditorView: View {
    @State var draft: FTPConnection
    let isEditing: Bool
    let onSave: (FTPConnection, String) -> Void
    let onDelete: (FTPConnection) -> Void
    let onCancel: () -> Void

    /// Koden hentes fra nøgleringen når vinduet åbner, så "Test forbindelse"
    /// virker uden at man skal skrive den igen.
    @State private var password: String = ""
    @State private var test: TestResult = .none
    @State private var isTesting = false

    private enum TestResult: Equatable {
        case none
        case success(String)
        case failure(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Section("Forbindelse") {
                        Field("Navn") {
                            TextField("fx Kampagnebilleder", text: $draft.name)
                        }
                        Field("Vært") {
                            HStack(spacing: 8) {
                                TextField("ftp.eksempel.dk", text: $draft.host)
                                Text("Port")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                TextField("21", value: $draft.port, format: .number.grouping(.never))
                                    .frame(width: 56)
                            }
                        }
                        Field("Sikkerhed") {
                            VStack(alignment: .leading, spacing: 6) {
                                Picker("", selection: $draft.security) {
                                    ForEach(FTPConnection.Security.allCases) { option in
                                        Text(option.label).tag(option)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .onChange(of: draft.security) { _, new in
                                    // Porten følger med til den nye standard,
                                    // men kun hvis den stod på den gamle.
                                    let others = FTPConnection.Security.allCases.map(\.defaultPort)
                                    if others.contains(draft.port) { draft.port = new.defaultPort }
                                }

                                if draft.security == .implicitTLS {
                                    Toggle("Tillad selvsigneret certifikat", isOn: $draft.allowUntrustedCertificate)
                                        .font(.system(size: 11))
                                }
                            }
                        }
                    }

                    Section("Login") {
                        Field("Brugernavn") {
                            TextField("", text: $draft.username)
                        }
                        Field("Adgangskode") {
                            SecureField("", text: $password)
                        }
                    }

                    Section("Mapper") {
                        Field("Kilde på Mac") {
                            HStack(spacing: 8) {
                                Text(draft.localPath.isEmpty ? "Ingen mappe valgt" : draft.localPath)
                                    .font(.system(size: 11))
                                    .foregroundStyle(draft.localPath.isEmpty ? .secondary : .primary)
                                    .lineLimit(1)
                                    .truncationMode(.head)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button("Vælg …", action: chooseFolder)
                                    .controlSize(.small)
                            }
                        }
                        Field("Mappe på server") {
                            TextField("/", text: $draft.remotePath)
                        }
                        Text("Mapper der mangler på serveren bliver oprettet.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Section("Overførsel") {
                        Picker("", selection: $draft.transferMode) {
                            ForEach(FTPConnection.TransferMode.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 180)

                        Text(draft.transferMode.explanation)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                        Toggle("Spring filer over der allerede ligger på serveren i samme størrelse",
                               isOn: $draft.skipUnchanged)
                        Toggle("Tag undermapper med", isOn: $draft.includeSubfolders)
                        Toggle("Tag skjulte filer med", isOn: $draft.includeHiddenFiles)
                    }
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                }
                .padding(20)
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                if case .success(let text) = test {
                    Label(text, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.ftpSuccess)
                        .fixedSize(horizontal: false, vertical: true)
                } else if case .failure(let text) = test {
                    Label(text, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.ftpDanger)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let problem = draft.validationError {
                    Text(problem)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button("Test forbindelse", action: runTest)
                        .disabled(draft.validationError != nil || isTesting)

                    if isTesting {
                        ProgressView().controlSize(.small).scaleEffect(0.6)
                    }

                    if isEditing {
                        Button("Slet", role: .destructive, action: confirmDelete)
                    }

                    Spacer()

                    Button("Annullér", action: onCancel)
                        .keyboardShortcut(.cancelAction)

                    Button("Gem") { onSave(trimmed(draft), password) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(draft.validationError != nil)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Color.ftpBrand.opacity(0.05))
        }
        .frame(width: 460)
        .tint(Color.ftpBrand)
        .frame(minHeight: 520, maxHeight: 680)
        .onAppear {
            password = Keychain.password(for: draft.id.uuidString) ?? ""
            if !isEditing && draft.port == 0 { draft.port = draft.security.defaultPort }
        }
    }

    // MARK: Handlinger

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Vælg"
        panel.message = "Vælg mappen filerne skal hentes fra."
        if !draft.localPath.isEmpty {
            panel.directoryURL = draft.localURL
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        draft.localPath = url.path
        if draft.name.trimmingCharacters(in: .whitespaces).isEmpty {
            draft.name = url.lastPathComponent
        }
    }

    /// Logger på og går til servermappen — altså præcis det en synkronisering
    /// gør, lige indtil den første fil. Så fanges forkert kode og forkert sti,
    /// uden at der bliver rørt ved noget.
    private func runTest() {
        let connection = trimmed(draft)
        let secret = password
        test = .none
        isTesting = true

        Task {
            let client = FTPClient(
                host: connection.host,
                port: UInt16(connection.port),
                tls: connection.security == .implicitTLS,
                allowUntrusted: connection.allowUntrustedCertificate
            )
            do {
                try await client.connect(username: connection.username, password: secret)
                let path = connection.remotePath.trimmingCharacters(in: .whitespaces)
                if !path.isEmpty && path != "/" {
                    try await client.changeDirectory(creatingPath: path)
                }
                await client.disconnect()
                let count = (try? SyncRunner.listFiles(connection).count) ?? 0
                test = .success("Forbundet. \(count) \(count == 1 ? "fil" : "filer") klar i kildemappen.")
            } catch {
                await client.disconnect()
                test = .failure((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            isTesting = false
        }
    }

    private func confirmDelete() {
        let alert = NSAlert()
        alert.messageText = "Slet \(draft.displayName)?"
        alert.informativeText = "Forbindelsen og dens adgangskode fjernes. Filerne bliver hvor de er — både lokalt og på serveren."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Slet")
        alert.addButton(withTitle: "Annullér")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        onDelete(draft)
    }

    /// Mellemrum i en vært eller et brugernavn er altid en tastefejl, og de er
    /// umulige at få øje på bagefter.
    private func trimmed(_ connection: FTPConnection) -> FTPConnection {
        var copy = connection
        copy.name = copy.name.trimmingCharacters(in: .whitespaces)
        copy.host = copy.host.trimmingCharacters(in: .whitespaces)
        copy.username = copy.username.trimmingCharacters(in: .whitespaces)
        copy.remotePath = copy.remotePath.trimmingCharacters(in: .whitespaces)
        if copy.remotePath.isEmpty { copy.remotePath = "/" }
        return copy
    }
}

// MARK: - Byggeklodser

private struct Section<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.ftpBrand)
                .kerning(0.6)
            content
        }
    }
}

/// Etiket til venstre i fast bredde, så felterne står på linje ned gennem hele
/// formularen uden et Form-layout der ville se anderledes ud end panelet.
private struct Field<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .trailing)
            content
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
        }
    }
}
