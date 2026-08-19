// verify-sync.swift — kører SyncRunner mod en FTP-server og kontrollerer at
// filerne kommer frem uændret.
//
// Kør via Scripts/verify-sync.sh, der selv starter Scripts/test-ftpd.py.
//
// Det er den rigtige kode fra appen der køres — ikke en efterligning. Kun
// nøgleringen er uden om: koden gives med som argument, præcis som SyncEngine
// gør det når den har slået den op.

import Foundation

let a = CommandLine.arguments
guard a.count == 8 else {
    fputs("brug: verify-sync <vært> <port> <bruger> <kode> <serversti> <kildemappe> <kopi|flyt>\n", stderr)
    exit(2)
}
let host = a[1], user = a[3], secret = a[4], remote = a[5], local = a[6], mode = a[7]
guard let port = Int(a[2]) else { fputs("ugyldig port\n", stderr); exit(2) }

var connection = FTPConnection()
connection.name = "verify"
connection.host = host
connection.port = port
connection.username = user
connection.localPath = local
connection.remotePath = remote
connection.includeSubfolders = true
connection.transferMode = mode == "flyt" ? .move : .copy

let done = DispatchSemaphore(value: 0)
var failures = 0

Task {
    // Opdateringerne kommer én ad gangen fra kørslen, så de kan skrives
    // direkte ud i den rækkefølge de sker.
    let result = await SyncRunner.run(connection, password: secret) { update in
        switch update {
        case .planned(let total): print("  planlagt: \(total) filer")
        case .started(let name):  print("  sender: \(name)")
        case .transferred:        print("    ✓")
        case .skipped:            print("  sprunget over")
        case .progress:           break
        }
    }

    switch result {
    case .success(let outcome):
        print("  → \(outcome.message)")
    case .failure(let error):
        print("  FEJL: \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
        failures += 1
    }
    done.signal()
}
done.wait()
exit(failures == 0 ? 0 : 1)
