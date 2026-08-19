import AppKit

/// Menubar-ikonet.
///
/// Samme figur i alle tilstande, kun stregvægten skifter — så bliver det til at
/// se om noget kører uden at menubaren blinker. `key` afgør om billedet
/// overhovedet skal tegnes om.
enum MenuBarIcon {
    enum Status {
        case idle
        case syncing
        case failed
    }

    struct Descriptor {
        let symbol: String
        let weight: NSFont.Weight
        let key: String
    }

    static func descriptor(for status: Status) -> Descriptor {
        let sync = "arrow.triangle.2.circlepath"
        switch status {
        case .idle:    return Descriptor(symbol: sync, weight: .light, key: "idle")
        case .syncing: return Descriptor(symbol: sync, weight: .bold, key: "syncing")
        case .failed:  return Descriptor(symbol: "exclamationmark.triangle", weight: .semibold, key: "failed")
        }
    }

    static func image(_ descriptor: Descriptor) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: descriptor.weight)
        let image = NSImage(systemSymbolName: descriptor.symbol, accessibilityDescription: "FTPmote")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
    }
}
