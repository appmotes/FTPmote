import Foundation
import Network

// MARK: - Fejl

enum FTPError: LocalizedError {
    case network(String)
    case timeout
    case cancelled
    case closed
    case malformedReply(String)
    case rejected(command: String, code: Int, text: String)
    case missingPassword
    case localFolderMissing(String)

    var errorDescription: String? {
        switch self {
        case .network(let message):     return message
        case .timeout:                  return "Serveren svarede ikke i tide."
        case .cancelled:                return "Afbrudt."
        case .closed:                   return "Serveren lukkede forbindelsen."
        case .malformedReply(let line): return "Uforståeligt svar fra serveren: \(line)"
        case .rejected(let command, let code, let text):
            // Serverens egen tekst er næsten altid mere præcis end noget vi
            // selv kunne finde på, så den vises som den er — med kommandoen
            // foran, så det er til at se hvad der gik galt.
            return "\(command) → \(code): \(text)"
        case .missingPassword:          return "Der er ikke gemt en adgangskode for forbindelsen."
        case .localFolderMissing(let path):
            return "Kildemappen findes ikke: \(path)"
        }
    }
}

// MARK: - Socket

/// Tynd async-skal om NWConnection. Kun det FTP har brug for: åbn, send, modtag,
/// luk skrivesiden. Bruges både til kontrol- og dataforbindelsen.
private final class FTPSocket: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "dk.ftpmote.socket")

    init(host: String, port: UInt16, tls: Bool, allowUntrusted: Bool) {
        let parameters: NWParameters
        if tls {
            let options = NWProtocolTLS.Options()
            if allowUntrusted {
                // Mange FTP-servere kører med et selvsigneret certifikat. Det
                // er kun tilladt når brugeren selv har slået det til på
                // forbindelsen — ellers gælder systemets normale validering.
                sec_protocol_options_set_verify_block(
                    options.securityProtocolOptions,
                    { _, _, complete in complete(true) },
                    queue
                )
            }
            parameters = NWParameters(tls: options, tcp: .init())
        } else {
            parameters = NWParameters(tls: nil, tcp: .init())
        }

        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port) ?? 21,
            using: parameters
        )
    }

    /// Åbner forbindelsen. `.waiting` tælles som en fejl: NWConnection bliver
    /// ellers hængende og prøver igen i det uendelige når porten er lukket,
    /// og her vil vi hellere sige det med det samme.
    func open(timeout: TimeInterval) async throws {
        let gate = Gate()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { [connection, queue] in
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    connection.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            gate.once { continuation.resume() }
                        case .failed(let error), .waiting(let error):
                            gate.once { continuation.resume(throwing: FTPError.network(Self.describe(error))) }
                        case .cancelled:
                            gate.once { continuation.resume(throwing: FTPError.cancelled) }
                        default:
                            break
                        }
                    }
                    connection.start(queue: queue)
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw FTPError.timeout
            }
            try await group.next()
            group.cancelAll()
        }
        // Handleren har gjort sit; uden at nulstille den holder den fast i
        // continuation-boksen så længe forbindelsen lever.
        connection.stateUpdateHandler = nil
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: FTPError.network(Self.describe(error)))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    /// Tom Data betyder at modparten har lukket (EOF).
    func receive() async throws -> Data {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: FTPError.network(Self.describe(error)))
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(returning: Data())
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    /// Sender FIN. Det er sådan en FTP-upload afsluttes: serveren læser til
    /// dataforbindelsen lukkes og svarer så 226 på kontrolforbindelsen.
    func closeSend() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true,
                            completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: FTPError.network(Self.describe(error)))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    func close() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED: return "Forbindelsen blev afvist — tjek vært og port."
            case .ETIMEDOUT:    return "Forbindelsen løb tør for tid."
            case .ENOTCONN, .ECONNRESET: return "Forbindelsen blev afbrudt."
            case .EHOSTUNREACH, .ENETUNREACH: return "Serveren kan ikke nås."
            default:            return "Netværksfejl (\(code))."
            }
        case .dns:
            return "Værtsnavnet kunne ikke slås op."
        case .tls:
            return "TLS-håndtrykket fejlede — tjek om serveren bruger implicit FTPS."
        default:
            return error.localizedDescription
        }
    }

    /// Sørger for at en continuation kun genoptages én gang, uanset hvor mange
    /// tilstandsskift NWConnection når at fyre af.
    private final class Gate: @unchecked Sendable {
        private var used = false
        private let lock = NSLock()
        func once(_ body: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            guard !used else { return }
            used = true
            body()
        }
    }
}

// MARK: - Svar

private struct FTPReply {
    let code: Int
    let text: String
}

// MARK: - Klient

/// En FTP-klient med præcis det der skal til for at lægge filer op: login,
/// binær type, passiv dataforbindelse, MKD/CWD og STOR.
///
/// Kun to sikkerhedstilstande: ren FTP og implicit FTPS. Eksplicit FTPS
/// (`AUTH TLS` på port 21) mangler, fordi Network.framework ikke kan lægge TLS
/// oven på en forbindelse der allerede er åben.
actor FTPClient {
    private let host: String
    private let port: UInt16
    private let tls: Bool
    private let allowUntrusted: Bool
    private let timeout: TimeInterval

    private var control: FTPSocket?
    private var buffer = Data()

    init(host: String, port: UInt16, tls: Bool, allowUntrusted: Bool, timeout: TimeInterval = 20) {
        self.host = host
        self.port = port
        self.tls = tls
        self.allowUntrusted = allowUntrusted
        self.timeout = timeout
    }

    // MARK: Livscyklus

    func connect(username: String, password: String) async throws {
        let socket = FTPSocket(host: host, port: port, tls: tls, allowUntrusted: allowUntrusted)
        try await socket.open(timeout: timeout)
        control = socket

        _ = try expect(await readReply(), codes: [220], command: "forbindelse")

        let user = try await send("USER \(username)")
        if user.code == 331 {
            _ = try expect(await send("PASS \(password)"), codes: [230, 202], command: "PASS")
        } else if user.code != 230 {
            throw FTPError.rejected(command: "USER", code: user.code, text: user.text)
        }

        if tls {
            // Uden PROT P sender serveren dataforbindelsen i klartekst, og så
            // var der ikke meget ved TLS'en. Svarene ignoreres: servere der
            // ikke kender kommandoerne kører fint videre.
            _ = try? await send("PBSZ 0")
            _ = try? await send("PROT P")
        }

        // Filnavne med æ, ø og å kræver at serveren står i UTF-8. Kender den
        // ikke kommandoen, betyder det som regel at den allerede gør det.
        _ = try? await send("OPTS UTF8 ON")
        _ = try expect(await send("TYPE I"), codes: [200], command: "TYPE I")
    }

    func disconnect() async {
        if control != nil {
            _ = try? await send("QUIT")
        }
        control?.close()
        control = nil
        buffer.removeAll()
    }

    // MARK: Mapper

    /// Går til `path` og opretter de led der mangler undervejs. Serveren
    /// fortæller selv om et led findes — vi prøver CWD først og laver kun MKD
    /// når den siger nej.
    func changeDirectory(creatingPath path: String) async throws {
        let absolute = path.hasPrefix("/")
        if absolute {
            _ = try expect(await send("CWD /"), codes: [250, 200], command: "CWD /")
        }
        for component in path.split(separator: "/").map(String.init) where !component.isEmpty && component != "." {
            let cwd = try await send("CWD \(component)")
            if cwd.code == 250 || cwd.code == 200 { continue }

            let mkd = try await send("MKD \(component)")
            guard mkd.code == 257 || mkd.code == 550 else {
                throw FTPError.rejected(command: "MKD \(component)", code: mkd.code, text: mkd.text)
            }
            _ = try expect(await send("CWD \(component)"), codes: [250, 200], command: "CWD \(component)")
        }
    }

    /// Filens størrelse på serveren, eller nil hvis den ikke findes. Bruges til
    /// at springe filer over der allerede ligger der i samme størrelse.
    func size(of name: String) async throws -> Int? {
        let reply = try await send("SIZE \(name)")
        guard reply.code == 213 else { return nil }
        let digits = reply.text.split(separator: " ").last.map(String.init) ?? ""
        return Int(digits.trimmingCharacters(in: .whitespaces))
    }

    // MARK: Upload

    /// Lægger `url` op under navnet `name` i den aktuelle servermappe.
    /// `progress` kaldes med antal sendte bytes undervejs.
    func upload(_ url: URL, as name: String, progress: @Sendable (Int64) -> Void) async throws {
        let dataPort = try await openPassivePort()
        let data = FTPSocket(host: host, port: dataPort, tls: tls, allowUntrusted: allowUntrusted)
        try await data.open(timeout: timeout)

        var opened = true
        defer { if opened { data.close() } }

        // STOR sendes først når dataforbindelsen står klar; ellers når serveren
        // at svare 425 på en forbindelse der ikke er der endnu.
        let stor = try await send("STOR \(name)")
        guard stor.code == 150 || stor.code == 125 else {
            throw FTPError.rejected(command: "STOR \(name)", code: stor.code, text: stor.text)
        }

        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }

            var sent: Int64 = 0
            while true {
                try Task.checkCancellation()
                let chunk = try handle.read(upToCount: 256 * 1024) ?? Data()
                if chunk.isEmpty { break }
                try await data.send(chunk)
                sent += Int64(chunk.count)
                progress(sent)
            }
            try await data.closeSend()
        } catch {
            // Dataforbindelsen rives ned, så serveren ikke sidder og venter på
            // resten af en fil der aldrig kommer.
            data.close()
            opened = false
            _ = try? await readReply()
            throw error
        }

        data.close()
        opened = false
        _ = try expect(await readReply(), codes: [226, 250], command: "STOR \(name)")
    }

    /// EPSV først: den genbruger kontrolforbindelsens IP og går derfor gennem
    /// NAT. PASV er reserven for servere der ikke kender EPSV.
    private func openPassivePort() async throws -> UInt16 {
        let epsv = try await send("EPSV")
        if epsv.code == 229, let port = Self.parseEPSV(epsv.text) { return port }

        let pasv = try await send("PASV")
        guard pasv.code == 227, let port = Self.parsePASV(pasv.text) else {
            throw FTPError.rejected(command: "PASV", code: pasv.code, text: pasv.text)
        }
        return port
    }

    /// "229 Entering Extended Passive Mode (|||51234|)"
    static func parseEPSV(_ text: String) -> UInt16? {
        guard let open = text.lastIndex(of: "("), let close = text.lastIndex(of: ")"), open < close else { return nil }
        let fields = text[text.index(after: open)..<close].split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count >= 4 else { return nil }
        return UInt16(fields[3])
    }

    /// "227 Entering Passive Mode (10,0,0,4,200,18)". Kun porten bruges —
    /// adressen tages fra kontrolforbindelsen, fordi servere bag NAT ofte
    /// oplyser deres private IP her.
    static func parsePASV(_ text: String) -> UInt16? {
        guard let open = text.lastIndex(of: "("), let close = text.lastIndex(of: ")"), open < close else { return nil }
        let numbers = text[text.index(after: open)..<close].split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count == 6, numbers[4] >= 0, numbers[5] >= 0 else { return nil }
        let port = numbers[4] * 256 + numbers[5]
        guard (1...65535).contains(port) else { return nil }
        return UInt16(port)
    }

    // MARK: Protokol

    @discardableResult
    private func send(_ command: String) async throws -> FTPReply {
        guard let control else { throw FTPError.closed }
        try Task.checkCancellation()
        try await control.send(Data("\(command)\r\n".utf8))
        return try await readReply()
    }

    private func expect(_ reply: FTPReply, codes: [Int], command: String) throws -> FTPReply {
        guard codes.contains(reply.code) else {
            throw FTPError.rejected(command: command, code: reply.code, text: reply.text)
        }
        return reply
    }

    /// Et svar er én linje "250 Ok" eller flere linjer der starter med "250-"
    /// og slutter med "250 ".
    private func readReply() async throws -> FTPReply {
        var lines: [String] = []
        var code: Int?

        while true {
            let line = try await readLine()
            lines.append(line)

            guard line.count >= 4, let value = Int(line.prefix(3)) else {
                if code != nil { continue }          // fortsættelseslinje uden kode
                throw FTPError.malformedReply(line)
            }
            let separator = line[line.index(line.startIndex, offsetBy: 3)]

            if let open = code {
                if separator == " " && value == open { break }
            } else if separator == " " {
                code = value
                break
            } else if separator == "-" {
                code = value
            } else {
                throw FTPError.malformedReply(line)
            }
        }

        let text = lines
            .map { $0.count > 4 ? String($0.dropFirst(4)) : $0 }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return FTPReply(code: code ?? 0, text: text)
    }

    private func readLine() async throws -> String {
        guard let control else { throw FTPError.closed }
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer = Data(buffer[buffer.index(after: newline)...])
                var text = String(decoding: line, as: UTF8.self)
                if text.hasSuffix("\r") { text.removeLast() }
                return text
            }
            let chunk = try await control.receive()
            if chunk.isEmpty { throw FTPError.closed }
            buffer.append(chunk)
        }
    }
}
