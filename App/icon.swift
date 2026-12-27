// Draws App/AppIcon.icns from the mark of the page, with the margin that macOS wants: swift App/icon.swift
import AppKit

let set = FileManager.default.temporaryDirectory.appendingPathComponent("Aforesaid-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: set) }
guard let mark = NSImage(contentsOfFile: "web/public/icon.svg") else { fatalError("Run this in the folder of the project.") }
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale, side = CGFloat(pixels) * 824 / 1024, edge = (CGFloat(pixels) - side) / 2
        let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        mark.draw(in: NSRect(x: edge, y: edge, width: side, height: side))
        NSGraphicsContext.current?.flushGraphics()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try image.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
let make = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "App/AppIcon.icns"])
make.waitUntilExit()
print(make.terminationStatus == 0 ? "Wrote App/AppIcon.icns" : "iconutil failed")
