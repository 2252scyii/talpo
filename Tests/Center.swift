import AppKit

@main struct CheckCenter {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let view = Bubble()
        let panel = NSPanel(contentRect:.zero,styleMask:.borderless,backing:.buffered,defer:false)
        panel.contentView = view
        for value in ["明天下午三点见。", "ABC", "Meeting at 3:30 pm", "飞书 & Figma 你好", "嗯", "第一行包含长句子。\n第二行。", String(repeating:"中文文字和 GitHub 2026 ",count:5)] {
            view.update(.ready,"",value,overEditor:false)
            panel.setContentSize(view.frame.size)
            let bmp = view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bmp)
            var top = Int.max, bottom = -1, first = Int.max, last = -1
            for y in 0..<bmp.pixelsHigh {
                for x in 0..<bmp.pixelsWide {
                    guard let color = bmp.colorAt(x:x,y:y)?.usingColorSpace(.sRGB),color.alphaComponent > 0.9 else { continue }
                    first = min(first,y); last = max(last,y)
                    if color.redComponent < 0.5 { top = min(top,y); bottom = max(bottom,y) }
                }
            }
            print(value.prefix(10),"vertical gaps",top-first,last-bottom)
            precondition(bottom >= 0 && abs((top-first)-(last-bottom)) <= 2)
        }
    }
}
