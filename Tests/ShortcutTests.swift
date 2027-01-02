import Foundation
import CoreGraphics
import IOKit.hidsystem

// Pure event traces. No taps, permissions, physical key presses or wall clock.
@main
struct ShortcutTests {
    static let chord = DictationShortcut(key:49,modifiers:[.maskControl,.maskAlternate])!
    static let fn = DictationShortcut(key:63)!

    static func expect(_ hold:inout ShortcutHold,_ allowed:DictationShortcut?,_ type:CGEventType,
                       _ key:CGKeyCode,_ flags:CGEventFlags,_ action:ShortcutHold.Action,
                       consume:Bool = false,repeated:Bool = false,line:UInt = #line) {
        let result = hold.handle(type,key:key,flags:flags,repeated:repeated,allowed:allowed)
        precondition(result.action == action && result.consume == consume,
                     "key \(key): expected \(action)/\(consume), got \(result)",line:line)
        if action == .start { precondition(allowed != nil && hold.active == allowed,line:line) }
        if action == .finish || action == .cancel { precondition(hold.active == nil,line:line) }
    }

    static func preferences() {
        let name = "local.talpo.tests.shortcut." + UUID().uuidString
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        func load() -> ShortcutPreferences { ShortcutPreferences(defaults:defaults) }
        var prefs = load()
        precondition(!prefs.enabled && prefs.binding == nil && prefs.active == nil)
        prefs.enabled = true
        precondition(prefs.active == nil)
        for key in [chord,fn,DictationShortcut(key:61)!] {
            prefs.binding = key
            prefs.enabled = true
            prefs.save(to:defaults)
            precondition(load() == prefs && load().active == key)
            prefs.enabled = false
            prefs.save(to:defaults)
            precondition(load().binding == key && load().active == nil && !load().enabled)
        }
        prefs.binding = nil
        prefs.save(to:defaults)
        precondition(defaults.object(forKey:"keyboardShortcut") == nil)
        defaults.set(true,forKey:"keyboardShortcutEnabled")
        let bad:[Any] = ["Space",[49],[49,0],[61,1],[65536,0],[49,0,0],["not","numbers"]]
        for value in bad {
            defaults.set(value,forKey:"keyboardShortcut")
            precondition(load().active == nil)
        }
    }

    static func recording() {
        var recorder = ShortcutRecorder()
        precondition(recorder.receive(.flagsChanged,key:59,flags:.maskControl) == .waiting)
        precondition(recorder.receive(.keyDown,key:53,flags:.maskControl) == .cancel)
        precondition(recorder.receive(.flagsChanged,key:59,flags:[]) == .waiting)
        precondition(recorder.receive(.keyDown,key:0,flags:.maskAlphaShift) == .invalid)
        precondition(recorder.receive(.keyDown,key:49,flags:[]) == .invalid)
        precondition(recorder.receive(.keyDown,key:255,flags:.maskCommand) == .invalid)
        precondition(recorder.receive(.keyUp,key:49,flags:[]) == .waiting)
        precondition(recorder.receive(.flagsChanged,key:59,flags:.maskControl) == .waiting)
        precondition(recorder.receive(.flagsChanged,key:58,flags:chord.modifiers) == .waiting)
        let flags = chord.modifiers.union(.maskAlphaShift)
        precondition(recorder.receive(.keyDown,key:49,flags:flags) == .waiting)
        precondition(recorder.receive(.keyDown,key:49,flags:flags) == .waiting)
        precondition(recorder.receive(.flagsChanged,key:59,flags:.maskAlternate) == .waiting)
        precondition(recorder.receive(.keyUp,key:49,flags:[]) == .accept(chord))
        precondition(chord.label == "⌃ + ⌥ + Space")
        precondition(recorder.receive(.flagsChanged,key:58,flags:.maskControl) == .waiting)
        precondition(recorder.receive(.flagsChanged,key:59,flags:[]) == .waiting)
        // An Fn flag synthesized for a cursor/function key isn't a physical Fn press.
        for key:CGKeyCode in [123,122,64,79,80,90] {
            let system:CGEventFlags = [.maskSecondaryFn,.maskNumericPad]
            let bound = DictationShortcut(key:key,modifiers:.maskCommand)!
            precondition(recorder.receive(.keyDown,key:key,flags:system) == .invalid)
            precondition(recorder.receive(.keyDown,key:key,flags:system.union(.maskCommand)) == .waiting)
            precondition(recorder.receive(.keyUp,key:key,flags:system) == .accept(bound))
            precondition(DictationShortcut(key:key,modifiers:.maskSecondaryFn) == nil)
        }
        let fnA = DictationShortcut(key:0,modifiers:.maskSecondaryFn)!
        precondition(recorder.receive(.flagsChanged,key:63,flags:.maskSecondaryFn) == .waiting)
        precondition(recorder.receive(.keyDown,key:0,flags:.maskSecondaryFn) == .waiting)
        precondition(recorder.receive(.keyUp,key:0,flags:.maskSecondaryFn) == .accept(fnA))
        precondition(recorder.receive(.keyDown,key:0,flags:.maskShift) == .invalid)
        precondition(recorder.receive(.keyDown,key:49,flags:chord.modifiers) == .waiting)
        precondition(recorder.receive(.keyDown,key:53,flags:[]) == .cancel)
        precondition(recorder.receive(.keyUp,key:49,flags:[]) == .waiting)
        precondition(recorder.receive(.flagsChanged,key:63,flags:[]) == .waiting)
        precondition(fnA.label == "🌐 + A" && !fnA.isGlobe)
        var hold = ShortcutHold()
        expect(&hold,fnA,.flagsChanged,63,.maskSecondaryFn,.none)
        expect(&hold,fnA,.keyDown,0,.maskSecondaryFn,.start,consume:true)
        expect(&hold,fnA,.flagsChanged,63,[],.finish)
        expect(&hold,fnA,.keyUp,0,[],.none,consume:true)
        precondition(DictationShortcut(key:0) == nil)
        precondition(DictationShortcut(key:63,modifiers:.maskCommand) == nil)
        precondition(DictationShortcut(key:49,modifiers:.maskAlphaShift) == nil)
    }

    static func singleKeys() {
        let pairs:[(CGKeyCode,CGKeyCode,CGEventFlags,Int32,Int32,String)] = [
            (55,54,.maskCommand,NX_DEVICELCMDKEYMASK,NX_DEVICERCMDKEYMASK,"⌘"),
            (56,60,.maskShift,NX_DEVICELSHIFTKEYMASK,NX_DEVICERSHIFTKEYMASK,"⇧"),
            (58,61,.maskAlternate,NX_DEVICELALTKEYMASK,NX_DEVICERALTKEYMASK,"⌥"),
            (59,62,.maskControl,NX_DEVICELCTLKEYMASK,NX_DEVICERCTLKEYMASK,"⌃")
        ]
        for (left,right,flag,l,r,name) in pairs {
            for (code,other,bit,opposite,prefix) in [(left,right,l,r,"Left "),(right,left,r,l,"Right ")] {
                let key = DictationShortcut(key:code)!
                let own = flag.union(CGEventFlags(rawValue:UInt64(bit)))
                let theirs = flag.union(CGEventFlags(rawValue:UInt64(opposite)))
                precondition(key.single && key.label == prefix + name)
                precondition(key.isDown(own,mainKeyDown:false) && key.isDown(flag,mainKeyDown:false))
                precondition(!key.isDown(theirs,mainKeyDown:true))
                var recorder = ShortcutRecorder()
                precondition(recorder.receive(.flagsChanged,key:code,flags:own) == .waiting)
                precondition(recorder.receive(.flagsChanged,key:code,flags:[]) == .accept(key))
                var hold = ShortcutHold()
                expect(&hold,key,.flagsChanged,other,theirs,.none)
                expect(&hold,key,.flagsChanged,code,theirs,.none)
                expect(&hold,key,.flagsChanged,code,own,.start)
                expect(&hold,key,.flagsChanged,code,own,.none)
                expect(&hold,key,.flagsChanged,code,[],.finish)
                expect(&hold,key,.flagsChanged,code,[],.none)
                // Passing ordinary shortcuts through must not paste a partial dictation.
                expect(&hold,key,.flagsChanged,code,own,.start)
                expect(&hold,key,.keyDown,0,own,.cancel)
                expect(&hold,key,.keyUp,0,own,.none)
                expect(&hold,key,.flagsChanged,code,[],.none)
                expect(&hold,key,.flagsChanged,code,own,.start)
                expect(&hold,key,.flagsChanged,other,own.union(theirs),.cancel)
                expect(&hold,key,.flagsChanged,code,theirs,.none)
                expect(&hold,key,.flagsChanged,other,[],.none)
            }
        }
        var recorder = ShortcutRecorder()
        precondition(recorder.receive(.flagsChanged,key:63,flags:.maskSecondaryFn) == .waiting)
        precondition(recorder.receive(.flagsChanged,key:63,flags:[]) == .accept(fn))
        precondition(fn.label == "🌐" && fn.isGlobe)
        var hold = ShortcutHold()
        expect(&hold,nil,.flagsChanged,63,.maskSecondaryFn,.none)
        expect(&hold,fn,.keyDown,123,.maskSecondaryFn,.none)
        expect(&hold,fn,.flagsChanged,63,[.maskSecondaryFn,.maskControl],.none)
        expect(&hold,fn,.flagsChanged,63,.maskSecondaryFn,.start)
        expect(&hold,fn,.flagsChanged,63,[],.finish)
        expect(&hold,fn,.flagsChanged,63,.maskSecondaryFn,.start)
        expect(&hold,fn,.flagsChanged,55,[.maskSecondaryFn,.maskCommand],.cancel)
    }

    static func labels() {
        let examples:[(CGKeyCode,CGEventFlags,String)] = [
            (17,.maskCommand,"⌘ + T"),
            (49,.maskAlternate,"⌥ + Space"),
            (17,[.maskAlternate,.maskControl],"⌃ + ⌥ + T"),
            (17,[.maskCommand,.maskShift],"⇧ + ⌘ + T"),
            (123,.maskCommand,"⌘ + ←"),
            (117,.maskCommand,"⌘ + ⌦"),
            (122,.maskControl,"⌃ + F1")
        ]
        for (key,flags,expected) in examples {
            precondition(DictationShortcut(key:key,modifiers:flags)?.label == expected)
        }
    }

    static func chords() {
        let mods = chord.modifiers
        var hold = ShortcutHold()
        expect(&hold,nil,.keyDown,49,mods,.none)
        expect(&hold,chord,.keyDown,49,mods,.none,repeated:true)
        expect(&hold,chord,.keyDown,49,.maskControl,.none)
        expect(&hold,chord,.keyDown,49,mods.union(.maskCommand),.none)
        expect(&hold,chord,.keyDown,0,mods,.none)
        expect(&hold,chord,.keyUp,49,mods,.none)
        for _ in 0..<50 {
            expect(&hold,chord,.keyDown,49,mods,.start,consume:true)
            expect(&hold,chord,.keyDown,49,mods,.none,consume:true,repeated:true)
            expect(&hold,chord,.keyDown,49,mods,.none,consume:true)
            expect(&hold,chord,.keyUp,0,mods,.none)
            precondition(hold.active == chord)
            expect(&hold,chord,.keyUp,49,mods,.finish,consume:true)
            expect(&hold,chord,.keyUp,49,mods,.none)
        }
        // Modifier-up ends the capture. The main key is still owned until key-up.
        expect(&hold,chord,.keyDown,49,mods,.start,consume:true)
        expect(&hold,chord,.flagsChanged,58,.maskControl,.finish)
        expect(&hold,chord,.keyDown,49,.maskControl,.none,consume:true,repeated:true)
        expect(&hold,nil,.keyUp,49,[],.none,consume:true)
        precondition(!chord.isDown(mods,mainKeyDown:false))
        precondition(!chord.isDown(.maskControl,mainKeyDown:true))
        precondition(chord.isDown(mods,mainKeyDown:true))
        // A physical-state watchdog or cancellation can stop without seeing key-up.
        expect(&hold,chord,.keyDown,49,mods,.start,consume:true)
        hold.stop()
        precondition(hold.active == nil)
        expect(&hold,chord,.keyDown,49,mods,.none,consume:true,repeated:true)
        expect(&hold,chord,.keyDown,49,mods,.start,consume:true)
        expect(&hold,nil,.keyUp,49,[],.finish,consume:true)
        expect(&hold,chord,.keyDown,49,mods,.start,consume:true)
        expect(&hold,chord,.flagsChanged,59,.maskAlternate,.finish)
        expect(&hold,chord,.keyDown,49,[],.none)
        expect(&hold,chord,.keyUp,49,[],.none)
    }

    static func independentTimers() {
        var mouse = Hold()
        var keyboard = ShortcutHold()
        precondition(DropConfig.hold == 1.5)
        mouse.down(.zero,at:10)
        precondition(mouse.progress(10) == nil)
        // Immediate key-down to key-up, no countdown tick in between.
        expect(&keyboard,chord,.keyDown,49,chord.modifiers,.start,consume:true)
        expect(&keyboard,chord,.keyUp,49,chord.modifiers,.finish,consume:true)
        expect(&keyboard,fn,.flagsChanged,63,.maskSecondaryFn,.start)
        expect(&keyboard,fn,.flagsChanged,63,[],.finish)
        precondition(mouse.progress(10.75) == 0.5 && !mouse.due(11.499))
        precondition(mouse.progress(11.5) == 1 && mouse.due(11.5))
        mouse.reset()
        precondition(!mouse.due(12))
    }

    static func main() {
        preferences()
        recording()
        singleKeys()
        labels()
        chords()
        independentTimers()
        print("Shortcut preferences, recorder, modifier sides, Fn, chord releases, repeats, recovery and independent mouse hold passed")
    }
}
