// make-screenshots.swift — tegner panelet og editoren til PNG i docs/.
//
// Kør via Scripts/make-screenshots.sh.
//
// Viewet tegnes gennem NSHostingView i et vindue uden for skærmen og hentes ud
// med cacheDisplay. Det er bevidst ikke ImageRenderer: den kan ikke tegne
// AppKit-styrede kontroller, så segmenterede pickere og fremdriftslinjer ville
// komme ud som tomme flader. Her tegnes det rigtige view-træ.
//
// Bemærk at det er renderinger af den faktiske UI-kode i rigtige størrelser —
// ikke skærmbilleder af den kørende app.

import AppKit
import SwiftUI

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "docs"

/// Panelet som appen viser det: hvid, runde hjørner, lyst tema.
struct Shot<Content: View>: View {
    let content: Content

    var body: some View {
        content
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(20)
            .background(Color(white: 0.90))
            .environment(\.colorScheme, .light)
    }
}

@MainActor
func write(_ name: String, _ view: some View) {
    let host = NSHostingView(rootView: view)
    host.appearance = NSAppearance(named: .aqua)
    host.frame = NSRect(origin: .zero, size: host.fittingSize)

    // Et vindue langt uden for skærmen, så AppKit-kontrollerne tegner sig
    // rigtigt uden at blinke forbi brugeren.
    let window = NSWindow(
        contentRect: host.frame, styleMask: [.borderless],
        backing: .buffered, defer: false
    )
    window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
    window.contentView = host
    window.displayIfNeeded()

    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
        print("kunne ikke tegne \(name)"); return
    }
    host.cacheDisplay(in: host.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        print("kunne ikke kode \(name)"); return
    }
    try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(name).png"))
    print("  \(name).png  \(Int(host.frame.width))×\(Int(host.frame.height))")
}

// MARK: - Data til billederne

let billeder = FTPConnection(
    name: "Kampagnebilleder", host: "ftp.eksempel.dk", port: 21, username: "bruger",
    localPath: "/Users/bruger/Billeder/Til upload", remotePath: "/web/assets"
)
var rapporter = FTPConnection(
    name: "Natrapporter", host: "files.internt.dk", port: 990, username: "rapport",
    localPath: "/Users/bruger/Documents/Rapporter", remotePath: "/indbakke"
)
rapporter.security = .implicitTLS
rapporter.transferMode = .move
var arkiv = FTPConnection(
    name: "Arkiv", host: "backup.eksempel.dk", port: 21, username: "arkiv",
    localPath: "/Users/bruger/Arkiv", remotePath: "/2026/august"
)
arkiv.includeSubfolders = true

func panel(_ states: [UUID: SyncState], _ connections: [FTPConnection], busy: Bool) -> some View {
    Shot(content: MenuPanel(
        connections: connections,
        states: states,
        loadError: nil,
        isBusy: busy,
        onSync: { _ in }, onCancel: { _ in }, onSyncAll: {}, onEdit: { _ in }, onAdd: {},
        onReveal: { _ in }, onMove: { _, _ in }, onAbout: {}, onQuit: {}
    ))
}

let iGår = Date(timeIntervalSinceNow: -3600)

MainActor.assumeIsolated {
    print("tegner i \(outDir)")

    write("panel-idle", panel([
        billeder.id: SyncState(phase: .succeeded, transferred: 4, skipped: 12, total: 16,
                               message: "4 filer overført, 12 sprunget over", finishedAt: iGår),
        rapporter.id: SyncState(),
        arkiv.id: SyncState(phase: .succeeded, transferred: 0, total: 0,
                            message: "Ingen filer at overføre", finishedAt: iGår)
    ], [billeder, rapporter, arkiv], busy: false))

    write("panel-syncing", panel([
        billeder.id: SyncState(phase: .transferring, currentFile: "forside@2x.png",
                               transferred: 3, skipped: 1, total: 16, fileProgress: 0.62),
        rapporter.id: SyncState(phase: .connecting),
        arkiv.id: SyncState(phase: .succeeded, transferred: 8, total: 8,
                            message: "8 filer overført", finishedAt: iGår)
    ], [billeder, rapporter, arkiv], busy: true))

    write("panel-error", panel([
        billeder.id: SyncState(phase: .failed, message: "PASS → 530: Login incorrect", finishedAt: iGår),
        rapporter.id: SyncState(phase: .failed, message: "Kildemappen findes ikke: /Users/bruger/Documents/Rapporter",
                                finishedAt: iGår),
        arkiv.id: SyncState()
    ], [billeder, rapporter, arkiv], busy: false))

    write("panel-empty", panel([:], [], busy: false))

    write("editor", Shot(content: ConnectionEditorView(
        draft: billeder, isEditing: true,
        onSave: { _, _ in }, onDelete: { _ in }, onCancel: {}
    )))
}
