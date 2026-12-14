import AppKit
import Foundation

@MainActor
private func renderIcon(to outputURL: URL) throws {
    let canvasSize = NSSize(width: 1024, height: 1024)
    let image = NSImage(size: canvasSize)
    image.lockFocus()

    let bounds = NSRect(origin: .zero, size: canvasSize)
    let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 20, dy: 20), xRadius: 220, yRadius: 220)
    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.22, green: 0.50, blue: 0.93, alpha: 1),
        NSColor(calibratedRed: 0.20, green: 0.28, blue: 0.69, alpha: 1)
    ])!
    gradient.draw(in: background, angle: 135)

    let bell = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: "Bell Schedule")!
    let sizeConfiguration = NSImage.SymbolConfiguration(pointSize: 560, weight: .medium)
    let whitePalette = NSImage.SymbolConfiguration(paletteColors: [NSColor.white])
    let whiteBell = bell.withSymbolConfiguration(sizeConfiguration.applying(whitePalette)) ?? bell
    let bellRect = NSRect(x: 232, y: 238, width: 560, height: 560)
    whiteBell.draw(in: bellRect, from: .zero, operation: .sourceOver, fraction: 1)

    image.unlockFocus()
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        throw IconError.renderFailed
    }
    try png.write(to: outputURL, options: .atomic)
}

private enum IconError: Error { case renderFailed }

@MainActor
private func run(_ executable: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.standardError
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw IconError.renderFailed }
}

@MainActor
private func makeIconSet(from pngURL: URL, at iconsetURL: URL) throws {
    let iconSizes: [(String, Int)] = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024)
    ]
    try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
    for (name, size) in iconSizes {
        try run("/usr/bin/sips", ["-z", String(size), String(size), pngURL.path, "--out", iconsetURL.appendingPathComponent(name).path])
    }
}

@MainActor
private func setFileIcon(imageURL: URL, fileURL: URL) throws {
    guard let image = NSImage(contentsOf: imageURL),
          NSWorkspace.shared.setIcon(image, forFile: fileURL.path, options: []) else {
        throw IconError.renderFailed
    }
}

@main
private struct DiskImageIconTool {
    @MainActor
    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 2 || (arguments.count == 4 && arguments[2] == "--set") else {
            fputs("Usage: MakeDiskImageIcon.swift <output.icns> [--set <file-to-icon>]\n", stderr)
            exit(64)
        }

        let icnsURL = URL(fileURLWithPath: arguments[1]).standardizedFileURL
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BellScheduleIcon-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

        let pngURL = temporaryDirectory.appendingPathComponent("BellScheduleIcon.png")
        let iconsetURL = temporaryDirectory.appendingPathComponent("BellSchedule.iconset", isDirectory: true)
        try renderIcon(to: pngURL)
        try makeIconSet(from: pngURL, at: iconsetURL)
        try FileManager.default.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try run("/usr/bin/iconutil", ["-c", "icns", iconsetURL.path, "-o", icnsURL.path])

        if arguments.count == 4, arguments[2] == "--set" {
            try setFileIcon(imageURL: icnsURL, fileURL: URL(fileURLWithPath: arguments[3]))
        }
    }
}
