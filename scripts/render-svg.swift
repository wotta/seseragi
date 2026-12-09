import AppKit
// Renders an SVG to a PNG with AppKit. Usage: swift scripts/render-svg.swift <svg> <png> <width>
let a = CommandLine.arguments
let image = NSImage(contentsOf: URL(filePath: a[1]))!
let width = Double(a[3])!
let height = width * image.size.height / image.size.width
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: a[2]))
