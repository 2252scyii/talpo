import AppKit

func ink(_ hex:Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat(hex >> 16 & 255)/255,green:CGFloat(hex >> 8 & 255)/255,
            blue:CGFloat(hex & 255)/255,alpha:alpha)
}

enum TalpoArt {
    // Both the icon builder and the app render the same vector masters.
    private static func asset(_ name: String) -> NSImage {
        let resource = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Brand")
        let url = resource ?? URL(fileURLWithPath: "Brand/" + name + ".svg")
        guard let image = NSImage(contentsOf: url), image.isValid else {
            preconditionFailure("Missing or unreadable talpo asset: " + name)
        }
        image.accessibilityDescription = "talpo"
        return image
    }

    static let logo = asset("talpo-logo-black")
    static let whiteLogo = asset("talpo-logo-white")
    private static let symbol = asset("talpo-symbol-black")
    static let menuIcon: NSImage = {
        let image = asset("talpo-symbol-black")
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    static func appIcon(_ size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let tr = NSAffineTransform()
            tr.scale(by: size / 128)
            tr.concat()
            let tile = NSBezierPath(roundedRect: .init(x: 9, y: 9, width: 110, height: 110), xRadius: 25, yRadius: 25)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowBlurRadius = size * 0.027
            shadow.shadowOffset = .init(width: 0, height: -size * 0.015)
            shadow.shadowColor = ink(0x000000, 0.2)
            shadow.set()
            NSColor.white.setFill()
            tile.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .high
            symbol.draw(in: NSRect(x: 22, y: 20, width: 84, height: 84),
                        from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
    }
}
