import Foundation

/// Selve kørslen: find filerne, log på, læg dem op.
///
/// Ligger for sig selv og uden for hovedtråden. Den kender hverken UI eller
/// nøglering — kun værdier ind, og en callback ud. Det gør den mulig at køre
/// direkte mod en testserver, som `Scripts/verify-sync.sh` gør.
enum SyncRunner {
    enum Update: Sendable {
        case planned(total: Int)
        case started(name: String)
        case progress(Double)
        case transferred
        case skipped
    }

    struct Outcome: Sendable {
        let transferred: Int
        let skipped: Int
        let total: Int

        var message: String {
            if total == 0 { return "Ingen filer at overføre" }
            var parts = ["\(transferred) \(transferred == 1 ? "fil" : "filer") overført"]
            if skipped > 0 { parts.append("\(skipped) sprunget over") }
            return parts.joined(separator: ", ")
        }
    }

    /// Kildemappen tømmes ikke i ét hug: hver fil lægges op og — i flyt-tilstand
    /// — slettes først når serveren har kvitteret for netop den fil. Går noget
    /// galt undervejs, er det kun resten der står tilbage.
    static func run(
        _ connection: FTPConnection,
        password: String?,
        report: @escaping @Sendable (Update) -> Void
    ) async -> Result<Outcome, Error> {
        do {
            let files = try listFiles(connection)
            report(.planned(total: files.count))

            guard !files.isEmpty else {
                return .success(Outcome(transferred: 0, skipped: 0, total: 0))
            }
            guard let password else { throw FTPError.missingPassword }

            let client = FTPClient(
                host: connection.host.trimmingCharacters(in: .whitespaces),
                port: UInt16(connection.port),
                tls: connection.security == .implicitTLS,
                allowUntrusted: connection.allowUntrustedCertificate
            )

            try await client.connect(
                username: connection.username.trimmingCharacters(in: .whitespaces),
                password: password
            )
            defer { Task { await client.disconnect() } }

            let root = normalized(connection.remotePath)
            var transferred = 0
            var skipped = 0
            /// Hvilken servermappe vi står i lige nu. Så bliver det ét CWD per
            /// undermappe i stedet for ét per fil.
            var currentDirectory: String?

            for file in files {
                try Task.checkCancellation()

                let target = file.subpath.isEmpty ? root : join(root, file.subpath)
                if currentDirectory != target {
                    try await client.changeDirectory(creatingPath: target)
                    currentDirectory = target
                }

                if connection.skipUnchanged,
                   let remoteSize = try await client.size(of: file.name),
                   remoteSize == file.size {
                    report(.skipped)
                    skipped += 1
                    continue
                }

                report(.started(name: file.name))
                let total = max(file.size, 1)
                try await client.upload(file.url, as: file.name) { sent in
                    report(.progress(min(Double(sent) / Double(total), 1)))
                }
                report(.transferred)
                transferred += 1

                if connection.transferMode == .move {
                    try? FileManager.default.removeItem(at: file.url)
                }
            }

            return .success(Outcome(transferred: transferred, skipped: skipped, total: files.count))
        } catch {
            return .failure(error)
        }
    }

    // MARK: Stier

    /// Tom sti, "." og "./noget" betyder alle sammen "hvor serveren satte os af".
    static func normalized(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "." : trimmed
    }

    /// Lægger en understi oven på servermappen. En absolut rod skal blive
    /// absolut, ellers ender undermapper som søskende til roden.
    static func join(_ root: String, _ subpath: String) -> String {
        if root == "." || root.isEmpty { return subpath }
        if root == "/" { return "/" + subpath }
        return root.hasSuffix("/") ? root + subpath : root + "/" + subpath
    }

    // MARK: Filer

    struct LocalFile {
        let url: URL
        let name: String
        /// Sti relativt til kildemappen, uden filnavnet. Tom for filer der
        /// ligger direkte i kildemappen.
        let subpath: String
        let size: Int
    }

    /// Filerne i kildemappen, grupperet efter undermappe og ellers i navnorden,
    /// så rækkefølgen er den samme fra kørsel til kørsel.
    static func listFiles(_ connection: FTPConnection) throws -> [LocalFile] {
        let root = connection.localURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw FTPError.localFolderMissing(root.path)
        }

        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !connection.includeHiddenFiles { options.insert(.skipsHiddenFiles) }
        if !connection.includeSubfolders { options.insert(.skipsSubdirectoryDescendants) }

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: options
        ) else { return [] }

        let base = root.resolvingSymlinksInPath().path
        var files: [LocalFile] = []
        for case let url as URL in enumerator {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values?.isRegularFile == true else { continue }
            // .DS_Store følger med enhver mappe man har åbnet i Finder og har
            // aldrig noget på en server at gøre.
            if url.lastPathComponent == ".DS_Store" { continue }

            let path = url.resolvingSymlinksInPath().path
            let relative = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : url.lastPathComponent
            files.append(LocalFile(
                url: url,
                name: url.lastPathComponent,
                subpath: (relative as NSString).deletingLastPathComponent,
                size: values?.fileSize ?? 0
            ))
        }

        return files.sorted {
            $0.subpath == $1.subpath
                ? $0.name.localizedStandardCompare($1.name) == .orderedAscending
                : $0.subpath < $1.subpath
        }
    }
}
