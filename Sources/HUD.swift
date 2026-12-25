import AppKit
import QuartzCore
import CoreText

/// Center the actual ink, including CJK fallback fonts and Latin descenders.
/// Cache the layout until the transcript changes; hover never reflows it.
private struct CardText {
    private struct Row {
        let line:CTLine
        let ink:CGRect
    }
    private var rows:[Row] = []
    private var outline = CGRect.null
    private let strideY:CGFloat = 19
    var width:CGFloat { outline.width }
    var height:CGFloat { outline.height }

    init(_ value:String,font:NSFont,width:CGFloat) {
        let string = value as NSString
        let rich = NSAttributedString(string:value,attributes:[
            .font:font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String):true])
        let typesetter = CTTypesetterCreateWithAttributedString(rich)
        var start = 0
        while start < string.length {
            var count = CTTypesetterSuggestLineBreak(typesetter,start,Double(width))
            if count == 0 { count = string.rangeOfComposedCharacterSequence(at:start).length }
            let line = CTTypesetterCreateLine(typesetter,CFRange(location:start,length:count))
            var rect = CTLineGetBoundsWithOptions(line,.useGlyphPathBounds)
            if rect.isEmpty || rect.isNull { rect = CTLineGetBoundsWithOptions(line,[]) }
            if !rect.isEmpty && !rect.isNull { rows.append(Row(line:line,ink:rect)) }
            start += count
        }
        if rows.count > 4 { rows = Array(rows.suffix(4)) }
        for (i,row) in rows.enumerated() {
            outline = outline.union(row.ink.offsetBy(dx:-row.ink.minX,dy:-strideY*CGFloat(i)))
        }
    }

    func draw(centerX:CGFloat,centerY:CGFloat,color:NSColor) {
        guard !rows.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.setFillColor(color.cgColor)
        let left = centerX - outline.width/2
        let baseline = centerY - outline.midY
        for (i,row) in rows.enumerated() {
            context.textPosition = CGPoint(x:left-row.ink.minX,y:baseline-CGFloat(i)*strideY)
            CTLineDraw(row.line,context)
        }
        context.restoreGState()
    }
}

enum BubbleMode { case countdown, record, ready, finish, notice }

final class Bubble: NSView {
    var mode = BubbleMode.notice
    private(set) var progress = 0.0
    func countdown(_ value:Double) {
        if mode != .countdown {
            reset()
            mode = .countdown
            setFrameSize(.init(width:30,height:30))
        }
        progress = max(0,min(1,value))
        needsDisplay = true
    }
    private func drawCountdown() {
        let center = CGPoint(x:bounds.midX,y:bounds.midY)
        ink(0x181818,0.97).setFill()
        NSBezierPath(ovalIn:bounds.insetBy(dx:1,dy:1)).fill()
        let track = NSBezierPath(ovalIn:bounds.insetBy(dx:5,dy:5))
        track.lineWidth = 2
        ink(0xffffff,0.25).setStroke()
        track.stroke()
        let arc = NSBezierPath()
        arc.appendArc(withCenter:center,radius:10,startAngle:90,endAngle:90-360*progress,clockwise:true)
        arc.lineCapStyle = .round
        arc.lineWidth = 2
        NSColor.white.setStroke()
        arc.stroke()
    }
    var phase = 0.0
    private var timer: Timer?
    private func animate(_ next:BubbleMode) {
        guard next != mode else { return }
        timer?.invalidate()
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        phase = 0
        guard !reduced && (next == .finish || next == .record) else { return }
        let start = CACurrentMediaTime()
        let t = Timer(timeInterval:1.0/60,repeats:true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            self.phase = CACurrentMediaTime()-start
            if next == .record && self.phase >= 0.22 { t.invalidate() }
            self.needsDisplay = true
        }
        timer = t
        RunLoop.main.add(t,forMode:.common)
    }

    func reset() {
        timer?.invalidate(); timer = nil
        hoverTimer?.invalidate(); hoverTimer = nil
        phase = 0; mode = .notice
        overEditor = false; emphasis = 0; exitScale = 1
        body = ""; label = ""; lines = nil
        levels = Array(repeating:0.1,count:7)
    }
    static let instruction = "Click the field to paste"
    private(set) var overEditor = false
    private(set) var emphasis:CGFloat = 0
    private var hoverTimer:Timer?
    private var textSize = CGSize.zero
    private var promptSize = CGSize.zero
    private var rightAligned = false
    private var bottomAligned = false
    var exitScale:CGFloat = 1 { didSet { needsDisplay = true } }
    private let font = NSFont.systemFont(ofSize:14,weight:.medium)
    private let prompt = CardText(instruction,font:.systemFont(ofSize:13,weight:.medium),width:290)
    private var lines:CardText?

    // Both layouts retain their own line breaks. Only the containing card morphs.
    func anchor(right:Bool,bottom:Bool) {
        guard right != rightAligned || bottom != bottomAligned else { return }
        rightAligned = right; bottomAligned = bottom; needsDisplay = true
    }
    var anchorPoint:CGPoint {
        CGPoint(x:rightAligned ? bounds.maxX : 0,y:bottomAligned ? 0 : bounds.maxY)
    }
    var cardFrame:CGRect {
        let u = textSize.width < promptSize.width ? 1-pow(1-emphasis,3) : pow(emphasis,3)
        let w = textSize.width+(promptSize.width-textSize.width)*u
        let h = textSize.height+(promptSize.height-textSize.height)*emphasis*emphasis
        return CGRect(x:rightAligned ? bounds.width-w : 0, y:bottomAligned ? 0 : bounds.height-h,
                      width:w,height:h).insetBy(dx:1,dy:1)
    }
    private func highlight(_ active:Bool) {
        guard active != overEditor else { return }
        overEditor = active
        hoverTimer?.invalidate()
        let target:CGFloat = active ? 1 : 0
        let initial = emphasis
        let duration = 0.21 * sqrt(abs(target-initial))
        guard duration > 0.01, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            emphasis = target
            return
        }
        let start = CACurrentMediaTime()
        let timer = Timer(timeInterval:1.0/60,repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = min(1,(CACurrentMediaTime()-start)/duration)
            self.emphasis = t == 1 ? target : initial + (target-initial)*t*t*(3-2*t)
            self.needsDisplay = true
            self.window?.invalidateShadow()
            if t == 1 { timer.invalidate() }
        }
        hoverTimer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func freezeMotion() {
        hoverTimer?.invalidate()
        hoverTimer = nil
    }
    var label = ""
    var body = ""
    var levels = Array(repeating:CGFloat(0.1), count:7)
    func receive(_ power: Double) {
        levels.removeFirst()
        levels.append(min(1,max(0.11,CGFloat(sqrt(power*9)))))
        needsDisplay = true
    }
    func update(_ m:BubbleMode,_ title:String,_ text:String, overEditor:Bool) {
        highlight(overEditor && m == .ready)
        label = title
        body = text.count > 72 ? "…" + String(text.suffix(70)) : text
        animate(m)
        mode = m
        let display = body.isEmpty ? title : body
        let extra:CGFloat = (mode == .notice || mode == .ready) ? 28 : 54
        let layout = CardText(display,font:font,width:324-extra)
        lines = layout
        let w = min(324,max(62,ceil(layout.width)+extra+2))
        textSize = CGSize(width:w,height:max(38,24+ceil(layout.height)))
        promptSize = mode == .ready ? CGSize(width:ceil(prompt.width)+30,height:34) : textSize
        // An invisible envelope avoids window jumps even at screen edges.
        setFrameSize(.init(width:max(w,promptSize.width),height:max(textSize.height,promptSize.height)))
        needsDisplay = true
    }

    private func drawReady() {
        let r = cardFrame
        let radius = 12+3*emphasis
        let shape = NSBezierPath(roundedRect:r,xRadius:radius,yRadius:radius)
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        // Let each label clear before the other arrives. The letters move
        // just a few points inside the changing surface, without reflow.
        let t = emphasis
        let shade = t*t*(3-2*t)
        NSColor(white:1-0.89*shade,alpha:1).setFill()
        r.fill()
        let outgoing = max(0,1-t/0.48)
        if outgoing > 0 {
            lines?.draw(centerX:r.midX,centerY:r.midY+5*(1-outgoing),color:ink(0x181818,outgoing))
        }
        let incoming = max(0,(t-0.48)/0.52)
        if incoming > 0 {
            prompt.draw(centerX:r.midX,centerY:r.midY-5*(1-incoming),color:.white.withAlphaComponent(incoming))
        }
        NSGraphicsContext.restoreGraphicsState()
        if emphasis > 0 {
            ink(0x000000,0.33*emphasis).setStroke()
            shape.lineWidth = 0.8
            shape.stroke()
        }
    }

    override func draw(_ dirtyRect:NSRect) {
        NSColor.clear.setFill()
        bounds.fill(using:.copy)
        if mode == .countdown { drawCountdown(); return }
        if mode == .ready {
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by:anchorPoint.x*(1-exitScale),yBy:anchorPoint.y*(1-exitScale))
            t.scale(by:exitScale)
            t.concat()
            drawReady()
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        let r = bounds.insetBy(dx:1,dy:1)
        let bg = NSBezierPath(roundedRect:r,xRadius:12,yRadius:12)
        ink(0x181818,0.97).setFill()
        bg.fill()
        ink(0xffffff,0.21).setStroke()
        bg.lineWidth = 0.8; bg.stroke()
        let center = r.midY
        let fg = NSColor.white
        fg.setFill()
        if mode == .record {
            for (i,p) in levels.enumerated() {
                // The first frame already contains both waveform and label.
                // A short pulse yields to measured audio, never gating live text.
                let pulse = phase > 0 && phase < 0.22 ? sin(.pi * phase / 0.22) : 0
                let h = 2+16*max(p,pulse*(i % 2 == 0 ? 0.32 : 0.65))
                NSBezierPath(roundedRect:.init(x:12+CGFloat(i)*3,y:center-h/2,width:1.9,height:h),xRadius:0.95,yRadius:0.95).fill()
            }
        } else if mode == .finish {
            for x in [15,20,25] {
                let offset = phase == 0 ? 0 : max(0,sin(phase*8 - Double(x-15)*0.21))*2.7
                NSBezierPath(ovalIn:.init(x:CGFloat(x),y:center-1.25+offset,width:2.5,height:2.5)).fill()
            }
        }
        lines?.draw(centerX:r.midX+(mode == .notice ? 0 : 12),centerY:r.midY,color:fg)
    }
}

final class HUD {
    private let content = Bubble()
    private let window = NSPanel(contentRect:.zero,styleMask:[.nonactivatingPanel,.borderless],backing:.buffered,defer:false)
    private var token = UUID()
    private var exitTimer:Timer?
    private var leftSide = false
    private var above = false
    init() {
        window.level = .popUpMenu
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.transient]
        window.animationBehavior = .none
        window.contentView = content
    }
    func countdown(_ progress:Double) {
        if content.mode != .countdown {
            token = UUID()
            exitTimer?.invalidate(); exitTimer = nil
            window.alphaValue = 1
        }
        content.countdown(progress)
        move()
        if !window.isVisible { window.orderFrontRegardless() }
    }
    func cancelCountdown() {
        if content.mode == .countdown { hide() }
    }
    func show(_ mode:BubbleMode,_ title:String,_ text:String = "",overEditor:Bool = false) {
        token = UUID()
        if let exitTimer {
            exitTimer.invalidate()
            self.exitTimer = nil
            window.alphaValue = 1
            content.reset()
        }
        content.update(mode,title,text,overEditor:overEditor)
        content.needsDisplay = true
        move()
        if mode == .record {
            window.alphaValue = 1
            if !window.isVisible { window.orderFrontRegardless() }
        } else if !window.isVisible {
            let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            window.alphaValue = reduced ? 1 : 0
            window.orderFrontRegardless()
            if !reduced {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.12
                    context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                    window.animator().alphaValue = 1
                }
            }
        }
    }
    func move() {
        let p = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(p,$0.frame,false) } ?? NSScreen.main
        guard let box = screen?.visibleFrame.insetBy(dx:6,dy:6) else { return }
        let s = content.frame.size
        // Keep the pickup offset exact. Once flipped, allow room before flipping back.
        if p.x+17+s.width > box.maxX { leftSide = true }
        else if p.x+17+s.width+45 < box.maxX { leftSide = false }
        if p.y-s.height-19 < box.minY { above = true }
        else if p.y-s.height-19-36 > box.minY { above = false }
        content.anchor(right:leftSide,bottom:above)
        let x = leftSide ? p.x-s.width-17 : p.x+17
        let y = above ? p.y+19 : p.y-s.height-19
        let frame = NSRect(x:max(box.minX,min(x,box.maxX-s.width)),y:min(box.maxY-s.height,max(box.minY,y)),width:s.width,height:s.height)
        if window.frame != frame { window.setFrame(frame,display:true) }
    }
    func level(_ p:Double) { content.receive(p) }
    func dismiss(into point:CGPoint) {
        guard window.isVisible,!NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { hide(); return }
        exitTimer?.invalidate()
        content.freezeMotion()
        let start = CACurrentMediaTime(), origin = window.frame.origin
        let anchor = content.anchorPoint
        let dx = point.x-origin.x-anchor.x, dy = point.y-origin.y-anchor.y
        let t = Timer(timeInterval:1.0/60,repeats:true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let f = min(1,(CACurrentMediaTime()-start)/0.19)
            let slide = f*f*(3-2*f)
            self.content.exitScale = 1-0.94*slide
            self.window.setFrameOrigin(CGPoint(x:origin.x+dx*slide,y:origin.y+dy*slide))
            self.window.invalidateShadow()
            self.window.alphaValue = 1-pow(f,3)
            if f == 1 { self.hide() }
        }
        exitTimer = t
        RunLoop.main.add(t,forMode:.common)
    }
    func hide() {
        exitTimer?.invalidate(); exitTimer = nil
        content.reset(); window.orderOut(nil); leftSide = false; above = false
    }
    func toast(_ s:String) {
        show(.notice,s)
        let key = token
        DispatchQueue.main.asyncAfter(deadline:.now()+1.85) { [weak self] in
            if self?.token == key { self?.hide() }
        }
    }
}
