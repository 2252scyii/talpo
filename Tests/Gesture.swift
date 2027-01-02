
// Exercises the production event handler without installing a global monitor,
// opening the microphone, posting system events or using a real user's editor.
extension Controller {
    func checkGesture() {
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        let pad = NSView(frame:NSRect(x:0,y:0,width:300,height:120))
        window = NSWindow(contentRect:pad.frame,styleMask:[.titled],backing:.buffered,defer:false)
        window.contentView = pad
        // A floating window from another app can cover the center of the
        // screen. Use an unobstructed point, keeping real hit testing active.
        window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        window.level = .floating
        window.animationBehavior = .none
        m.padView = pad
        let frame = NSScreen.main!.visibleFrame
        window.setFrameOrigin(CGPoint(x:frame.minX+32,y:frame.minY+60))
        window.orderFrontRegardless()
        let point = window.convertPoint(toScreen:CGPoint(x:100,y:50))
        // WindowServer publishes the hit-test region after orderFront returns.
        let deadline = DispatchTime.now() + 2
        func waitForPad() {
            if overTrial(point) { exerciseGesture(inside:cocoaPoint(point)); return }
            precondition(DispatchTime.now() < deadline, "Test window obscured. Run on an unlocked desktop.")
            DispatchQueue.main.asyncAfter(deadline:.now()+0.03,execute:waitForPad)
        }
        waitForPad()
    }

    // All events are passed directly to the controller, never posted to the OS.
    // Drive the press/release edges in one main-loop turn, before device startup.
    private func exerciseShortcuts(inside:CGPoint) {
        func key(_ type:CGEventType, _ code:CGKeyCode, _ flags:CGEventFlags = [], pass:Bool = true,
                 repeated:Bool = false, line:UInt = #line) {
            let e = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:type != .keyUp)!
            e.type = type
            e.flags = flags
            if repeated { e.setIntegerValueField(.keyboardEventAutorepeat,value:1) }
            precondition(handle(type,e) == pass,line:line)
        }
        func mouse(_ type:CGEventType) {
            let e = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:inside,mouseButton:.left)!
            e.flags = []
            e.setIntegerValueField(.mouseEventClickState,value:1)
            precondition(handle(type,e))
        }
        m.access = true; m.mic = true; m.loaded = true
        shortcuts.enabled = false
        shortcuts.binding = DictationShortcut(key:61)
        key(.flagsChanged,61,.maskAlternate)
        precondition(shortcut.active == nil)
        shortcuts.enabled = true
        m.recordingShortcut = true
        key(.flagsChanged,61,.maskAlternate)
        mouse(.leftMouseDown)
        precondition(shortcut.active == nil && hold.origin == nil)
        m.recordingShortcut = false

        mouse(.leftMouseDown)
        key(.flagsChanged,61,.maskAlternate)
        precondition(shortcut.active == nil && hold.origin != nil && armTimer != nil && ringTimer != nil)
        key(.flagsChanged,61)
        mouse(.leftMouseUp)
        key(.flagsChanged,61,.maskAlternate)
        precondition(shortcut.active == shortcuts.binding && armTimer == nil && ringTimer == nil)
        key(.keyDown,53,pass:false)
        precondition(!capture && !swallowUntilUp && shortcut.active == nil)
        key(.flagsChanged,61)
        key(.flagsChanged,61,.maskAlternate)
        mouse(.leftMouseDown) // Option-click must still work.
        precondition(shortcut.active == nil && hold.origin == nil)
        mouse(.leftMouseUp)
        key(.flagsChanged,61)

        let mods:CGEventFlags = [.maskControl,.maskAlternate]
        shortcuts.binding = DictationShortcut(key:49,modifiers:mods)
        key(.keyDown,49,mods,pass:false)
        let id = sequence
        key(.keyDown,49,mods,pass:false,repeated:true)
        precondition(sequence == id && shortcut.active != nil)
        capture = true
        value = "Coffee at three?"
        mouse(.leftMouseUp)
        precondition(!released && shortcut.active != nil && !finishing)
        key(.flagsChanged,59,.maskAlternate)
        precondition(released && finishing && shortcut.active == nil && !pending)
        key(.keyUp,49,pass:false)
        freeze()
        precondition(ready && released && history.entries == ["Coffee at three?"])
        track(cocoaPoint(inside))
        mouse(.leftMouseDown)
        mouse(.leftMouseUp)
        precondition(pending)
        key(.keyDown,53,pass:false)
        precondition(!pending && !capture && !swallowUntilUp)
        history.clear()
        for _ in 0..<12 {
            key(.keyDown,49,mods,pass:false)
            key(.keyUp,49,mods,pass:false)
            precondition(shortcut.active == nil && !capture)
        }
        key(.keyDown,49,mods,pass:false)
        _ = handle(.tapDisabledByTimeout,CGEvent(source:nil)!)
        precondition(shortcut.active == nil && !capture)
        key(.keyDown,49,mods,pass:false)
        sleepNow()
        precondition(shortcut.active == nil && !capture && clock == nil && activity == nil)
        m.access = false; m.mic = false; m.loaded = false
        shortcuts.enabled = false
        print("Controller shortcut dispatch, recorder exclusion, mouse arbitration, release, paste, Esc, rapid taps and interruption passed")
    }

    private func exerciseGesture(inside:CGPoint) {
        let outside = CGPoint(x:inside.x+400,y:inside.y)
        func mouse(_ kind:CGEventType, _ point:CGPoint) {
            let e = CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:point,mouseButton:.left)!
            e.flags = []
            precondition(self.handle(kind,e))
        }
        func escape() {
            let e = CGEvent(keyboardEventSource:nil,virtualKey:53,keyDown:true)!
            precondition(!self.handle(.keyDown,e))
        }
        manualBoard = NSPasteboard.withUniqueName()
        exerciseShortcuts(inside:inside)
        // Drive the same HUD and mouse-up paths used by a real long press.
        capture = true
        showCapture()
        let bubble = NSApp.windows.compactMap { $0.contentView as? Bubble }.first!
        precondition(bubble.mode == .finish && bubble.label == "Starting mic…")
        mouse(.leftMouseUp,inside)
        precondition(!capture && bubble.mode == .notice && bubble.label.contains("starting"))
        capture = true
        audioStatus = CaptureStatus(phase:.waiting,frames:1600)
        showCapture()
        precondition(bubble.mode == .finish && bubble.label == "Speak now…")
        mouse(.leftMouseUp,inside)
        precondition(!capture && bubble.mode == .notice && bubble.label.contains("silent"))
        capture = true
        audioStatus = CaptureStatus(phase:.listening,frames:3200,heardSignal:true)
        showCapture()
        precondition(bubble.mode == .record && bubble.label == "Listening…")
        audioStatus.phase = .reconnecting
        showCapture()
        precondition(bubble.mode == .finish && bubble.label.contains("Reconnecting"))
        audioStatus.phase = .listening
        timedOut = true
        freeze()
        precondition(!capture && bubble.mode == .notice && bubble.label.contains("timed out"))
        timedOut = false
        audioStatus = CaptureStatus()
        print("Startup, release before first frame, silent input, listening, reconnect and recognition timeout HUD passed")
        let sample = String(repeating:"Complete transcript. ",count:12)
        let other = String(repeating:"第二条记录 ✅\n",count:12)
        capture = true
        value = sample
        mouse(.leftMouseUp,inside)
        precondition(released && !pending && m.recent.isEmpty)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { [self] in
            precondition(finishing && !pending)
            mouse(.leftMouseDown,inside)
            mouse(.leftMouseUp,inside)
            precondition(!pending)
            freeze()
            track(cocoaPoint(outside))
            precondition(ready && !m.overPad && !pending && m.recent.isEmpty)
            mouse(.leftMouseDown,outside)
            mouse(.leftMouseUp,outside)
            precondition(capture && !pending && value == sample)
            track(cocoaPoint(inside))
            precondition(m.overPad && NSApp.windows.contains { ($0.contentView as? Bubble)?.overEditor == true })
            precondition(value == sample && history.entries.first == sample)
            track(cocoaPoint(outside))
            precondition(!m.overPad && value == sample && !pending)
            track(cocoaPoint(inside))
            mouse(.leftMouseDown,inside)
            mouse(.leftMouseDragged,outside)
            mouse(.leftMouseUp,inside)
            precondition(!pending && capture)
            mouse(.leftMouseDown,inside)
            mouse(.leftMouseUp,inside)
            precondition(pending)
            escape()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.12) { [self] in
                precondition(!capture && !pending && m.recent.isEmpty)
                capture = true
                released = true
                value = sample
                markReady()
                track(cocoaPoint(inside))
                mouse(.leftMouseDown,inside)
                mouse(.leftMouseUp,inside)
                precondition(pending)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.12) { [self] in
                    precondition(!capture && !pending && !m.overPad && m.recent == sample)
                    precondition(history.entries == [sample])
                    mouse(.leftMouseDown,inside)
                    mouse(.leftMouseUp,inside)
                    precondition(!pending && !capture)
                    for i in 0..<12 { history.save("Line "+String(i)) }
                    history.save(other)
                    history.save(sample)
                    precondition(history.entries.count == 10 && history.entries.last == "Line 4")
                    let menu = NSMenu()
                    menuNeedsUpdate(menu)
                    let updatesRow = menu.item(withTitle: "Check for Updates…")
                    precondition(updatesRow?.action == #selector(checkForUpdates) && updatesRow?.target === self)
                    precondition(menu.item(withTitle: "Transcription Setting…")?.action == #selector(preferences))
                    precondition(menu.item(withTitle: "Disable")?.action == #selector(toggle))
                    m.enabled = false
                    menuNeedsUpdate(menu)
                    precondition(menu.item(withTitle: "Enable")?.action == #selector(toggle))
                    m.enabled = true
                    menuNeedsUpdate(menu)
                    let choices = menu.item(withTitle: "Dictation Language")!.submenu!.items
                    precondition(choices.map(\.title) == Language.available.map(\.rawValue))
                    precondition(choices.filter { $0.state == .on }.map(\.title) == [language.rawValue])
                    guard let list = menu.item(withTitle:"History")?.submenu else { fatalError("Missing History") }
                    precondition(list.items.count == 13 && list.items[0].title.hasSuffix("…"))
                    precondition(list.items[0].representedObject as? String == sample)
                    let before = NSPasteboard.general.changeCount
                    list.performActionForItem(at:0)
                    precondition(capture && released && ready && value == sample && !pending && session == nil)
                    precondition(before == NSPasteboard.general.changeCount)
                    track(cocoaPoint(inside))
                    mouse(.leftMouseDown,inside)
                    mouse(.leftMouseUp,inside)
                    precondition(pending && hover == nil && clock == nil)
                    completePaste(error:.moved)
                    precondition(!capture && !pending && history.entries.first == sample)
                    let recovery = NSMenu()
                    menuNeedsUpdate(recovery)
                    let index = recovery.indexOfItem(withTitle:"Copy Transcript")
                    precondition(index >= 0 && manualBoard.string(forType:.string) == nil)
                    recovery.performActionForItem(at:index)
                    precondition(manualBoard.string(forType:.string) == sample && !offerCopy)
                    list.performActionForItem(at:0)
                    guard let copies = list.item(withTitle:"Copy Text")?.submenu else { fatalError("No direct copy") }
                    copies.performActionForItem(at:1)
                    precondition(manualBoard.string(forType:.string) == other && !capture && !pending)
                    precondition(before == NSPasteboard.general.changeCount)
                    manualBoard.releaseGlobally()
                    print("Manual copy after focus failure and full multiline History copy passed")
                    list.performActionForItem(at:list.items.count-1)
                    precondition(history.entries.isEmpty && m.recent.isEmpty)
                    print("Release, blank click, drag, Esc, one-shot paste and history recall, failure and clearing passed")
                    window.orderOut(nil)
                    NSStatusBar.system.removeStatusItem(status)
                    exit(0)
                }
            }
        }
    }
}
@main struct GestureTest {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let controller = Controller()
        DispatchQueue.main.async { controller.checkGesture() }
        app.run()
    }
}
