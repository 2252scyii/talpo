import AppKit
import QuartzCore

// Capture the native card, without sampling other windows or posting input.
@main struct Motion {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let hud = HUD()
        let text = "明天下午三点见。"
        let long = String(repeating:"这是多行中文转写。",count:7)
        hud.countdown(0.5)
        let panel = NSApp.windows.first { $0.contentView is Bubble }!
        let card = panel.contentView as! Bubble
        precondition(panel.isVisible && card.mode == .countdown && card.progress == 0.5)
        hud.cancelCountdown()
        precondition(!panel.isVisible)
        hud.countdown(0.99)
        hud.show(.record,"Listening…")
        precondition(panel.isVisible && panel.alphaValue == 1 && card.mode == .record)
        hud.show(.record,"",text)
        precondition(card.body == text && panel.alphaValue == 1)
        hud.cancelCountdown()
        precondition(panel.isVisible)
        hud.show(.ready,"",text)
        let original = card.cardFrame.size
        var images = [NSImage]()
        func save() {
            let bitmap = card.bitmapImageRepForCachingDisplay(in:card.bounds)!
            card.cacheDisplay(in:card.bounds,to:bitmap)
            let image = NSImage(size:card.bounds.size)
            image.addRepresentation(bitmap)
            images.append(image)
        }
        func after(_ time:Double, _ action:@escaping ()->Void) {
            DispatchQueue.main.asyncAfter(deadline:.now()+time,execute:action)
        }
        after(0.18) { save(); hud.show(.ready,"",text,overEditor:true) }
        after(0.245) { save() }
        after(0.29) { save() }
        after(0.68) {
            precondition(card.emphasis == 1 && card.body == text)
            precondition(card.cardFrame.size != original)
            save()
            hud.show(.ready,"",text)
        }
        after(1.18) {
            precondition(card.emphasis == 0 && card.cardFrame.size == original && card.body == text)
            save()
            hud.show(.ready,"",text,overEditor:true)
        }
        after(1.26) { hud.show(.ready,"",text) }
        after(1.76) {
            precondition(card.emphasis == 0 && !card.overEditor)
            hud.show(.ready,"",long)
            precondition(card.cardFrame.height > 60)
            save()
            hud.show(.ready,"",long,overEditor:true)
        }
        after(1.86) { save() }
        after(2.26) {
            precondition(card.emphasis == 1 && card.body == long && card.cardFrame.height == 32)
            save()
            let point = CGPoint(x:panel.frame.minX+card.anchorPoint.x-17,y:panel.frame.minY+card.anchorPoint.y+19)
            hud.dismiss(into:point)
        }
        after(2.36) { save() }
        after(2.76) {
            precondition(!panel.isVisible && images.count == 9)
            let sheet = NSImage(size:NSSize(width:1032,height:360))
            sheet.lockFocus()
            NSColor(white:0.94,alpha:1).setFill()
            NSRect(origin:.zero,size:sheet.size).fill()
            for (i,image) in images.enumerated() {
                image.draw(at:NSPoint(x:10+CGFloat(i%3)*344,y:350-CGFloat(i/3)*120-image.size.height),from:.zero,operation:.sourceOver,fraction:1)
            }
            sheet.unlockFocus()
            let data = NSBitmapImageRep(data:sheet.tiffRepresentation!)!.representation(using:.png,properties:[:])!
            try! data.write(to:URL(fileURLWithPath:"motion.png"))
            print("AppKit: short and multiline morphs, reversal, unchanged transcript and click dismissal passed")
            exit(0)
        }
        app.run()
    }
}
