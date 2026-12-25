import AppKit
@main struct Icon {
    static func main() throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath:CommandLine.arguments[1])
        for size in [16,32,128,256,512] {
            for factor in [1,2] {
                let n = size * factor
                let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:rep)
                TalpoArt.appIcon(CGFloat(n)).draw(at:.zero,from:.zero,operation:.sourceOver,fraction:1)
                NSGraphicsContext.restoreGraphicsState()
                let name = "icon_\(size)x\(size)" + (factor == 2 ? "@2x" : "") + ".png"
                try rep.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent(name))
            }
        }
    }
}
