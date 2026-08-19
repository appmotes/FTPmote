import AppKit
import Combine
import SwiftUI

/// Menubar-ikonet og panelet under det.
///
/// Bygget i AppKit frem for `MenuBarExtra(.window)`, fordi baggrunden skal være
/// ugennemsigtig hvid: MenuBarExtra komponerer sit indhold gennemsigtigt, og
/// hverken `Color.white` eller et lag-understøttet NSView gør fladen tæt. Et
/// vindue vi selv opretter kan bare males hvidt.
///
/// Til gengæld står vi selv for placering og afvisning. Højden skifter mens en
/// overførsel kører, så panelet måler sit indhold og følger med i stedet for at
/// sætte størrelsen én gang ved åbning.
@MainActor
final class MenuBarPanel: NSObject {
    private let statusItem: NSStatusItem
    private var panel: Panel?
    private var host: NSHostingView<MenuContent>?
    private var monitors: [Any] = []
    private var iconKey: String?
    private var cancellables: Set<AnyCancellable> = []

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)
        statusItem.button?.toolTip = "FTPmote"
        apply()

        SyncEngine.shared.$states
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.apply() }
            .store(in: &cancellables)
    }

    /// Åbner panelet udefra — bruges når den sidste forbindelse er slettet, og
    /// når editoren beder om at komme tilbage til listen.
    func show() {
        if panel?.isVisible != true { open() }
    }

    private func apply() {
        let engine = SyncEngine.shared
        let status: MenuBarIcon.Status = engine.isBusy ? .syncing : (engine.hasFailure ? .failed : .idle)
        let icon = MenuBarIcon.descriptor(for: status)
        guard icon.key != iconKey else { return }
        iconKey = icon.key
        statusItem.button?.image = MenuBarIcon.image(icon)
    }

    @objc private func toggle() {
        panel?.isVisible == true ? close() : open()
    }

    private func open() {
        let panel = self.panel ?? makePanel()
        self.panel = panel

        resize(to: host?.fittingSize.height ?? panel.frame.height)
        panel.makeKeyAndOrderFront(nil)

        // En global monitor ser kun klik der går til *andre* apps. Vores eget
        // ikon og vores eget panel rammer den ikke, så den kan ikke komme på
        // tværs af at klikke ikonet for at lukke.
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.close() }
            },
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }   // 53 = Escape
                Task { @MainActor in self?.close() }
                return nil
            }
        ].compactMap { $0 }
    }

    func close() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        panel?.orderOut(nil)
    }

    /// Panelet hænger fast under menubaren og vokser nedad, så rækkerne ikke
    /// hopper når en overførsel folder en fremdriftslinje ud.
    private func resize(to height: CGFloat) {
        guard let panel, let host else { return }
        let clamped = max(120, min(height.rounded(.up), maxHeight))
        let size = NSSize(width: MenuContent.width, height: clamped)
        guard abs(panel.frame.height - clamped) > 0.5 || panel.frame.width != size.width else {
            panel.setFrameOrigin(origin(for: size))
            return
        }
        panel.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        panel.setFrameOrigin(origin(for: size))
    }

    private var maxHeight: CGFloat {
        let visible = (statusItem.button?.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        return visible - 24
    }

    private func makePanel() -> Panel {
        let panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: MenuContent.width, height: 300),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false          // så hjørnerne udenfor radius er gennemsigtige
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.isMovable = false
        panel.animationBehavior = .utilityWindow
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]

        let backdrop = NSView()
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor.white.cgColor
        backdrop.layer?.cornerRadius = 12
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true

        let host = NSHostingView(rootView: MenuContent(
            onHeightChange: { [weak self] height in self?.resize(to: height) },
            onClose: { [weak self] in self?.close() }
        ))
        // Baggrunden er hvid, så udseendet låses til lyst. Ellers ville mørkt
        // systemtema give hvid tekst på hvidt.
        host.appearance = NSAppearance(named: .aqua)
        host.autoresizingMask = [.width, .height]
        backdrop.addSubview(host)
        self.host = host

        panel.contentView = backdrop
        return panel
    }

    /// Panelet hænges under ikonet og holdes indenfor skærmen, så det ikke ryger
    /// ud over kanten for ikoner yderst til højre.
    private func origin(for size: NSSize) -> NSPoint {
        guard let button = statusItem.button, let buttonWindow = button.window else { return .zero }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        return NSPoint(x: x, y: anchor.minY - size.height - 6)
    }

    /// Et borderless vindue kan ellers ikke blive key, og så kan hverken
    /// tekstfelter tage imod tastetryk eller Esc opfanges.
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }
}
