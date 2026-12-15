import AppKit

/// The menu bar battery: a solid battery shape with the charge cut out of it as a number, and a bolt
/// beside the number while charging. It is a template image, so macOS colours it for a light or dark bar.
enum MenuBarIcon {
    private static let bodyHeight: CGFloat = 13
    private static let corner: CGFloat = 4
    private static let padding: CGFloat = 4.5
    private static let minimumBody: CGFloat = 24
    private static let capWidth: CGFloat = 1.5
    private static let capHeight: CGFloat = 5
    private static let capGap: CGFloat = 1
    private static let boltGap: CGFloat = 0.5
    private static let font = NSFont.systemFont(ofSize: 10, weight: .bold)

    static func name(percent: Int, charging: Bool) -> String {
        "battery-\(percent)-\(charging ? "bolt" : "plain")"
    }

    static func image(percent: Int, charging: Bool) -> NSImage {
        let number = NSAttributedString(
            string: "\(min(100, max(0, percent)))",
            attributes: [.font: font, .foregroundColor: NSColor.black, .kern: -0.2]
        )
        let numberWidth = ceil(number.size().width)
        let bolt = charging ? boltSymbol() : nil
        let boltSize = bolt?.size ?? .zero
        let content = numberWidth + (bolt == nil ? 0 : boltGap + boltSize.width)
        let bodyWidth = max(minimumBody, ceil(content + padding * 2))
        let size = NSSize(width: bodyWidth + capGap + capWidth, height: bodyHeight)

        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: bodyWidth, height: bodyHeight), xRadius: corner, yRadius: corner).fill()
            // The terminal on the right end, a little fainter, as on the system's own battery.
            NSColor.black.withAlphaComponent(0.5).setFill()
            NSBezierPath(
                roundedRect: NSRect(x: bodyWidth + capGap, y: (bodyHeight - capHeight) / 2, width: capWidth, height: capHeight),
                xRadius: capWidth / 2, yRadius: capWidth / 2
            ).fill()

            // Cut the number and the bolt out of the body.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            var x = (bodyWidth - content) / 2
            // Centre the digits by their own height, not by the line's, so they sit in the middle of the shape.
            number.draw(at: NSPoint(x: x, y: (bodyHeight - font.capHeight) / 2 + font.descender))
            x += numberWidth + boltGap
            if let bolt {
                bolt.draw(
                    in: NSRect(x: x, y: (bodyHeight - boltSize.height) / 2, width: boltSize.width, height: boltSize.height),
                    from: .zero, operation: .destinationOut, fraction: 1
                )
            }
            return true
        }
        image.isTemplate = true
        image.setName(name(percent: percent, charging: charging))
        return image
    }

    private static func boltSymbol() -> NSImage? {
        NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 8, weight: .bold))
    }

    /// The icon as it looks on a dark or a light menu bar, enlarged, for checking by eye and by script.
    static func preview(percent: Int, charging: Bool, dark: Bool, scale: CGFloat = 8) -> NSBitmapImageRep? {
        let icon = image(percent: percent, charging: charging)
        let margin: CGFloat = 6
        let points = NSSize(width: icon.size.width + margin * 2, height: icon.size.height + margin * 2)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(points.width * scale), pixelsHigh: Int(points.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = points
        let tinted = NSImage(size: icon.size, flipped: false) { rect in
            icon.draw(in: rect)
            (dark ? NSColor.white : NSColor.black).setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.9, alpha: 1)).setFill()
        NSRect(origin: .zero, size: points).fill()
        tinted.draw(in: NSRect(x: margin, y: margin, width: icon.size.width, height: icon.size.height))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }
}
