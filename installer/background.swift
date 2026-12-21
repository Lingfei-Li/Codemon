import AppKit

let size = NSSize(width: 660, height: 440)
guard CommandLine.arguments.count == 3,
      let artwork = NSImage(contentsOfFile: CommandLine.arguments[1]) else {
    fatalError("Usage: background.swift artwork.png output.png")
}
let image = NSImage(size: size)
image.lockFocus()
NSColor(red: 248.0 / 255, green: 241.0 / 255, blue: 233.0 / 255, alpha: 1).setFill()
NSRect(origin: .zero, size: size).fill()
let artworkWidth: CGFloat = 540
let height = artworkWidth * artwork.size.height / artwork.size.width
artwork.draw(in: NSRect(x: (size.width - artworkWidth) / 2, y: 32, width: artworkWidth, height: height),
             from: .zero, operation: .sourceOver, fraction: 1)
let arrowStyle = NSMutableParagraphStyle()
arrowStyle.alignment = .center
("→" as NSString).draw(in: NSRect(x: 296, y: 270, width: 68, height: 50), withAttributes: [
    .font: NSFont.systemFont(ofSize: 36, weight: .light),
    .foregroundColor: NSColor(red: 0.40, green: 0.44, blue: 0.38, alpha: 1),
    .paragraphStyle: arrowStyle
])
image.unlockFocus()
guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else { fatalError("Could not render background") }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
