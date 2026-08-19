import AppKit
import SwiftUI

@main
struct FTPmoteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Menubar-ikonet og panelet laves i AppKit af MenuBarPanel. Se noten
        // der om hvorfor MenuBarExtra ikke kan bruges til en hvid baggrund.
        // Settings-scenen er blot noget at give SwiftUI; den vises aldrig i en
        // LSUIElement-app.
        Settings { EmptyView() }
    }
}

/// Holder appen ude af docken også når den kører via `swift run` (i .app-bundlen
/// gør LSUIElement det samme) og bygger menubar-ikonet.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarPanel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        menuBar = MenuBarPanel()

        // Første gang appen starter er der ingen forbindelser, og et ikon der
        // ikke gør noget er svært at gennemskue. Så folder panelet sig ud.
        if ConnectionStore.shared.connections.isEmpty {
            menuBar?.show()
        }
    }
}
