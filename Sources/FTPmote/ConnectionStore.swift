import Foundation

// MARK: - Model

/// En navngiven forbindelse: hvor filerne kommer fra, hvor de skal hen, og
/// hvordan der logges på. Adgangskoden står ikke her — den ligger i
/// nøgleringen under `id`.
struct FTPConnection: Identifiable, Codable, Hashable {
    enum Security: String, Codable, CaseIterable, Identifiable {
        case plain          // almindelig FTP, som regel port 21
        case implicitTLS    // FTPS med TLS fra første byte, som regel port 990

        var id: String { rawValue }

        var label: String {
            switch self {
            case .plain:       return "FTP"
            case .implicitTLS: return "FTPS (implicit)"
            }
        }

        var defaultPort: Int {
            switch self {
            case .plain:       return 21
            case .implicitTLS: return 990
            }
        }
    }

    /// Om de lokale filer bliver liggende efter en vellykket overførsel.
    enum TransferMode: String, Codable, CaseIterable, Identifiable {
        case copy   // filen bliver liggende lokalt
        case move   // filen slettes lokalt når serveren har kvitteret

        var id: String { rawValue }

        var label: String {
            switch self {
            case .copy: return "Kopiér"
            case .move: return "Flyt"
            }
        }

        var explanation: String {
            switch self {
            case .copy: return "Filerne bliver liggende i kildemappen."
            case .move: return "Filerne slettes lokalt når serveren har kvitteret."
            }
        }
    }

    var id: UUID = UUID()
    var name: String = ""
    var host: String = ""
    var port: Int = 21
    var username: String = ""
    var security: Security = .plain
    var allowUntrustedCertificate: Bool = false

    /// Lokal kildemappe og servermappen der lægges op i.
    var localPath: String = ""
    var remotePath: String = "/"

    var transferMode: TransferMode = .copy
    var includeSubfolders: Bool = false
    var includeHiddenFiles: Bool = false
    /// Spring filer over der allerede ligger på serveren i samme størrelse.
    var skipUnchanged: Bool = true

    var localURL: URL { URL(fileURLWithPath: (localPath as NSString).expandingTildeInPath) }

    /// Navnet i menuen. Tomt navn ville give en tom række, så værten træder til.
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? (host.isEmpty ? "Uden navn" : host) : trimmed
    }

    var localName: String {
        localPath.isEmpty ? "ingen mappe" : ((localPath as NSString).lastPathComponent)
    }

    var remoteSummary: String {
        let path = remotePath.isEmpty ? "/" : remotePath
        return host.isEmpty ? path : "\(host)\(path.hasPrefix("/") ? "" : "/")\(path)"
    }

    /// Det der skal være på plads før "Sync nu" giver mening.
    var validationError: String? {
        if host.trimmingCharacters(in: .whitespaces).isEmpty { return "Værten mangler." }
        if username.trimmingCharacters(in: .whitespaces).isEmpty { return "Brugernavnet mangler." }
        if localPath.isEmpty { return "Kildemappen mangler." }
        if !(1...65535).contains(port) { return "Porten skal være mellem 1 og 65535." }
        return nil
    }
}

// MARK: - Lager

/// Forbindelserne på disk. Én JSON-fil i Application Support, skrevet hver gang
/// noget ændrer sig — listen er kort nok til at det ikke kan mærkes.
@MainActor
final class ConnectionStore: ObservableObject {
    static let shared = ConnectionStore()

    @Published private(set) var connections: [FTPConnection] = []
    @Published private(set) var loadError: String?

    nonisolated static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("FTPmote/Connections.json")
    }

    private init() {
        load()
    }

    func connection(withID id: UUID) -> FTPConnection? {
        connections.first { $0.id == id }
    }

    // MARK: Redigering

    func add(_ connection: FTPConnection) {
        connections.append(connection)
        save()
    }

    func update(_ connection: FTPConnection) {
        guard let index = connections.firstIndex(where: { $0.id == connection.id }) else { return }
        connections[index] = connection
        save()
    }

    func remove(_ connection: FTPConnection) {
        connections.removeAll { $0.id == connection.id }
        Keychain.remove(connection.id.uuidString)
        save()
    }

    func move(_ connection: FTPConnection, by offset: Int) {
        guard let index = connections.firstIndex(where: { $0.id == connection.id }) else { return }
        let target = index + offset
        guard connections.indices.contains(target) else { return }
        connections.swapAt(index, target)
        save()
    }

    // MARK: Disk

    func load() {
        let url = Self.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            connections = []
            loadError = nil
            return
        }
        do {
            let data = try Data(contentsOf: url)
            connections = try JSONDecoder().decode([FTPConnection].self, from: data)
            loadError = nil
        } catch {
            // Listen tømmes ikke ved en læsefejl: så ville et gemt kunne
            // overskrive en fil der bare var midlertidigt ulæselig.
            loadError = "Connections.json kunne ikke læses: \(error.localizedDescription)"
        }
    }

    private func save() {
        let url = Self.fileURL
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(connections).write(to: url, options: .atomic)
            loadError = nil
        } catch {
            loadError = "Kunne ikke gemme forbindelserne: \(error.localizedDescription)"
        }
    }
}
