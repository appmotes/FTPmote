#!/usr/bin/env swift
// make-icon.swift — tegner app-ikonet og skriver Resources/AppIcon.icns.
//
// Kør via Scripts/make-icon.sh. Ikonet tegnes i kode frem for at ligge som en
// binær fil, så det kan rettes og regenereres.
//
// Motivet er en pil der går fra en mappe og op i en sky af skrå linjer — den
// samme bevægelse som appen laver: lokalt op til serveren.

import AppKit
import Foundation

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources"

/// macOS-ikoner har en squircle-silhuet med luft omkring. Apple bruger cirka
/// 824/1024 til motivet; resten er gennemsigtig margin så ikonet flugter med
/// systemets andre ikoner i Launchpad og Dock.
let contentRatio: CGFloat = 824.0 / 1024.0
let cornerRatio: CGFloat = 185.0 / 824.0

func color(_ hex: UInt32) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
        green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255,
        alpha: 1
    )
}

// Blå til blågrøn: læses som "netværk" uden at ligne noget bestemt firma.
let topColor = color(0x2b7cff)
let bottomColor = color(0x0aa5b8)

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    defer { image.unlockFocus() }

    guard let ctx = NSGraphicsContext.current else { return image }
    ctx.imageInterpolation = .high
    ctx.cgContext.setShouldAntialias(true)

    let content = size * contentRatio
    let inset = (size - content) / 2
    let rect = NSRect(x: inset, y: inset, width: content, height: content)
    let radius = content * cornerRatio

    let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    NSGradient(starting: topColor, ending: bottomColor)?.draw(in: squircle, angle: -90)

    // Blødt lys øverst, så fladen ikke virker helt flad.
    squircle.addClip()
    NSGradient(colors: [
        NSColor(white: 1, alpha: 0.22),
        NSColor(white: 1, alpha: 0.0)
    ])?.draw(in: NSRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2), angle: -90)

    let unit = content / 100
    let center = NSPoint(x: rect.midX, y: rect.midY)
    NSColor.white.setFill()
    NSColor.white.setStroke()

    // Serveren: tre vandrette skiver øverst, som et rack set forfra.
    let trayWidth = unit * 46
    let trayHeight = unit * 7.5
    for index in 0..<3 {
        let y = center.y + unit * (16 + CGFloat(index) * 10.5)
        let tray = NSRect(x: center.x - trayWidth / 2, y: y, width: trayWidth, height: trayHeight)
        let path = NSBezierPath(roundedRect: tray, xRadius: trayHeight / 2, yRadius: trayHeight / 2)
        NSColor.white.withAlphaComponent(1 - CGFloat(index) * 0.22).setFill()
        path.fill()
    }

    // Pilen op mod racket. Skaftet er en afrundet stang, hovedet en trekant.
    NSColor.white.setFill()
    let shaft = NSRect(x: center.x - unit * 4, y: center.y - unit * 33,
                       width: unit * 8, height: unit * 34)
    NSBezierPath(roundedRect: shaft, xRadius: unit * 4, yRadius: unit * 4).fill()

    let head = NSBezierPath()
    head.move(to: NSPoint(x: center.x, y: center.y + unit * 10))
    head.line(to: NSPoint(x: center.x - unit * 15, y: center.y - unit * 6))
    head.line(to: NSPoint(x: center.x + unit * 15, y: center.y - unit * 6))
    head.close()
    head.fill()

    return image
}

// iconutil kræver netop disse navne/størrelser i en .iconset-mappe.
let variants: [(name: String, pixels: CGFloat)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024)
]

let fm = FileManager.default
let iconset = URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)

for variant in variants {
    // Tegnes i den endelige pixelstørrelse frem for at skaleres ned, så de små
    // størrelser bliver skarpe.
    let image = drawIcon(size: variant.pixels)
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        FileHandle.standardError.write(Data("kunne ikke rendere \(variant.name)\n".utf8))
        exit(1)
    }
    try png.write(to: iconset.appendingPathComponent("\(variant.name).png"))
}

print("tegnede \(variants.count) størrelser i \(iconset.path)")
