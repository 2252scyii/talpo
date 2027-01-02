import Foundation
import CoreGraphics
import IOKit.hidsystem

// Store physical key codes and modifier bits only. Never read an event's text.
struct DictationShortcut: Equatable {
    let key: CGKeyCode
    let modifiers: CGEventFlags
    private static let mask: CGEventFlags = [.maskControl,.maskAlternate,.maskShift,.maskCommand,.maskSecondaryFn]
    private static let sides: [CGKeyCode:(name:String, flag:CGEventFlags, side:Int32, other:Int32)] = [
        54: ("Right ⌘",.maskCommand,NX_DEVICERCMDKEYMASK,NX_DEVICELCMDKEYMASK),
        55: ("Left ⌘",.maskCommand,NX_DEVICELCMDKEYMASK,NX_DEVICERCMDKEYMASK),
        56: ("Left ⇧",.maskShift,NX_DEVICELSHIFTKEYMASK,NX_DEVICERSHIFTKEYMASK),
        60: ("Right ⇧",.maskShift,NX_DEVICERSHIFTKEYMASK,NX_DEVICELSHIFTKEYMASK),
        58: ("Left ⌥",.maskAlternate,NX_DEVICELALTKEYMASK,NX_DEVICERALTKEYMASK),
        61: ("Right ⌥",.maskAlternate,NX_DEVICERALTKEYMASK,NX_DEVICELALTKEYMASK),
        59: ("Left ⌃",.maskControl,NX_DEVICELCTLKEYMASK,NX_DEVICERCTLKEYMASK),
        62: ("Right ⌃",.maskControl,NX_DEVICERCTLKEYMASK,NX_DEVICELCTLKEYMASK),
        63: ("🌐",.maskSecondaryFn,0,0)
    ]
    private static let names: [CGKeyCode:String] = {
        var names: [CGKeyCode:String] = [
            36:"Return",48:"Tab",49:"Space",51:"Delete",65:"Keypad .",67:"Keypad *",69:"Keypad +",
            71:"Clear",75:"Keypad /",76:"Enter",78:"Keypad −",81:"Keypad =",114:"Help",115:"Home",
            116:"⇞",117:"⌦",119:"End",121:"⇟",123:"←",124:"→",125:"↓",126:"↑"
        ]
        for (i,c) in "ASDFHGZXCV§BQWERYT123465=97-80]OU[IP".enumerated() { names[CGKeyCode(i)] = String(c) }
        for (i,c) in "LJ'K;\\,/NM.".enumerated() { names[CGKeyCode(i+37)] = String(c) }
        names[50] = "\u{60}"
        for (i,k) in [82,83,84,85,86,87,88,89,91,92].enumerated() { names[CGKeyCode(k)] = "Keypad \(i)" }
        for (i,k) in [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90].enumerated() {
            names[CGKeyCode(k)] = "F\(i+1)"
        }
        return names
    }()

    init?(key:CGKeyCode, modifiers:CGEventFlags = []) {
        if Self.sides[key] != nil {
            guard modifiers.isEmpty else { return nil }
        } else {
            guard Self.names[key] != nil, !modifiers.isEmpty,
                  Self.normalized(modifiers,for:key) == modifiers else { return nil }
            // A capital letter or punctuation must remain ordinary typing.
            if modifiers == .maskShift && (key <= 50 || (65...92).contains(key) && ![79,80,90].contains(key)) {
                return nil
            }
        }
        self.key = key
        self.modifiers = modifiers
    }

    var label: String {
        if let single = Self.sides[key] { return single.name }
        let labels:[(CGEventFlags,String)] = [(.maskSecondaryFn,"🌐"),(.maskControl,"⌃"),
            (.maskAlternate,"⌥"),(.maskShift,"⇧"),(.maskCommand,"⌘")]
        var parts = labels.compactMap { modifiers.contains($0.0) ? $0.1 : nil }
        if let name = Self.names[key] { parts.append(name) }
        return parts.joined(separator:" + ")
    }

    var single:Bool { modifiers.isEmpty }
    var isGlobe:Bool { Self.sides[key]?.flag == .maskSecondaryFn }

    static func normalized(_ flags:CGEventFlags, for key:CGKeyCode) -> CGEventFlags {
        var result = flags.intersection(mask)
        // Arrow, navigation and F keys can carry the Fn bit without a physical Fn press.
        if key >= 96 || [64,79,80,90].contains(key) { result.remove(.maskSecondaryFn) }
        return result
    }

    func isDown(_ flags:CGEventFlags, mainKeyDown:Bool) -> Bool {
        guard let side = Self.sides[key] else {
            return mainKeyDown && flags.isSuperset(of:modifiers)
        }
        guard flags.contains(side.flag) else { return false }
        let bits = Int32(truncatingIfNeeded:flags.rawValue)
        return bits & (side.side | side.other) == 0 || bits & side.side != 0
    }

    func matches(_ type:CGEventType, key code:CGKeyCode, flags:CGEventFlags) -> Bool {
        guard key == code else { return false }
        if let side = Self.sides[key] {
            return type == .flagsChanged && flags.intersection(Self.mask) == side.flag &&
                isDown(flags,mainKeyDown:true)
        }
        return type == .keyDown && Self.normalized(flags,for:key) == modifiers
    }
}

struct ShortcutPreferences: Equatable {
    var enabled = false
    var binding: DictationShortcut?
    var active: DictationShortcut? { enabled ? binding : nil }

    init(defaults:UserDefaults = .standard) {
        enabled = defaults.bool(forKey:"keyboardShortcutEnabled")
        if let pair = defaults.array(forKey:"keyboardShortcut") as? [UInt64], pair.count == 2,
           let key = CGKeyCode(exactly:pair[0]) {
            binding = DictationShortcut(key:key,modifiers:CGEventFlags(rawValue:pair[1]))
        }
    }
    func save(to defaults:UserDefaults = .standard) {
        defaults.set(enabled,forKey:"keyboardShortcutEnabled")
        if let binding {
            defaults.set([UInt64(binding.key),binding.modifiers.rawValue],forKey:"keyboardShortcut")
        } else { defaults.removeObject(forKey:"keyboardShortcut") }
    }
}

struct ShortcutRecorder {
    enum Result: Equatable { case waiting, cancel, invalid, accept(DictationShortcut) }
    private var candidate: DictationShortcut?
    private var chord: DictationShortcut?

    // A modifier is only a standalone shortcut if released without another key.
    mutating func receive(_ type:CGEventType, key:CGKeyCode, flags:CGEventFlags) -> Result {
        if type == .keyDown && key == 53 { self = ShortcutRecorder(); return .cancel }
        if let binding = chord {
            guard type == .keyUp && binding.key == key else { return .waiting }
            chord = nil
            return .accept(binding)
        }
        if type == .keyDown {
            candidate = nil
            let mods = DictationShortcut.normalized(flags,for:key)
            guard let binding = DictationShortcut(key:key,modifiers:mods), !binding.single else { return .invalid }
            chord = binding // keep consuming repeats until the matching release
            return .waiting
        }
        guard type == .flagsChanged else { return .waiting }
        if let first = candidate {
            candidate = nil
            if first.key == key, !first.isDown(flags,mainKeyDown:true) { return .accept(first) }
        } else if let single = DictationShortcut(key:key), single.matches(type,key:key,flags:flags) {
            candidate = single
        }
        return .waiting
    }
}

// A chord owns its main key until key-up, even if a modifier ended capture first.
// Modifier flags still reach the foreground app so its keyboard state stays paired.
struct ShortcutHold {
    enum Action { case start, finish, cancel, none }
    private(set) var active: DictationShortcut?
    private var consumed: CGKeyCode?

    mutating func handle(_ type:CGEventType, key:CGKeyCode, flags:CGEventFlags, repeated:Bool,
                         allowed:DictationShortcut?) -> (action:Action, consume:Bool) {
        if key == consumed {
            if type == .keyUp {
                consumed = nil
                if active?.key == key { active = nil; return (.finish,true) }
                return (.none,true)
            }
            if repeated || active != nil { return (.none,true) }
            consumed = nil // fresh press after a lost key-up
        }
        if let binding = active {
            if type == .flagsChanged && !binding.isDown(flags,mainKeyDown:true) {
                active = nil
                return (.finish,false)
            }
            if binding.single && ((type == .keyDown && key != 53) ||
                                   (type == .flagsChanged && key != binding.key)) {
                active = nil // let the normal modifier combination through
                return (.cancel,false)
            }
        } else if let binding = allowed, !repeated, binding.matches(type,key:key,flags:flags) {
            active = binding
            if !binding.single { consumed = key }
            return (.start,!binding.single)
        }
        return (.none,false)
    }

    mutating func stop() { active = nil }
}
