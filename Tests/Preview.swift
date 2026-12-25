import AppKit
import SwiftUI

func save(_ v:NSView,_ name:String) {
    v.layoutSubtreeIfNeeded()
    let rect = v.bounds
    print("view",rect,"fitting",v.fittingSize)
    let bmp = v.bitmapImageRepForCachingDisplay(in:rect)!
    v.cacheDisplay(in:rect,to:bmp)
    try! bmp.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
}
@main struct Preview {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let m = Model()
        m.loaded = true
        m.engine = "On-device dictation"
        let c = NSHostingController(rootView:Home(m:m))
        c.safeAreaRegions = []
        c.sizingOptions = [.preferredContentSize,.minSize,.maxSize]
        let w = NSWindow(contentViewController:c)
        w.styleMask = [.titled,.closable,.miniaturizable,.fullSizeContentView]
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.setContentSize(c.view.fittingSize)
        let hud = HUD()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
            save(c.view,"home")
            m.settings = true; m.editing = .qwen
            m.recent = "明天下午三点见。"
            m.mic = true
            m.access = true
            hud.show(.ready,"",m.recent,overEditor:true)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) {
                save(c.view,"second")
                for panel in NSApp.windows where panel.contentView is Bubble { save(panel.contentView!,"bubble") }
                hud.hide()
                _ = w
                exit(0)
            }
        }
        app.run()
    }
}
