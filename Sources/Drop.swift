import AppKit
import ApplicationServices

let syntheticTag: Int64 = 0x56444F505F31
func cocoaPoint(_ p:CGPoint) -> CGPoint {
    CGPoint(x:p.x,y:(NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
}

private func attr(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element,key as CFString,&result) == .success else { return nil }
    return result
}

private func element(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

private func pid(_ item: AXUIElement) -> pid_t {
    var p: pid_t = 0
    AXUIElementGetPid(item,&p)
    return p
}

private func isWritable(_ item: AXUIElement, _ key:String) -> Bool {
    var settable: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(item,key as CFString,&settable) == .success && settable.boolValue
}

private func isProtected(_ item: AXUIElement) -> Bool {
    let sub = attr(item,"AXSubrole") as? String
    let role = attr(item,"AXRole") as? String
    return sub == "AXSecureTextField" || role == "AXSecureTextField" ||
        attr(item,"AXProtectedContent") as? Bool == true
}

private func rect(_ el:AXUIElement)->CGRect? {
    guard let p = attr(el,"AXPosition"), let s = attr(el,"AXSize"),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    guard AXValueGetValue(p as! AXValue,.cgPoint,&pt),AXValueGetValue(s as! AXValue,.cgSize,&sz),
          sz.width > 0, sz.height > 0 else { return nil }
    return CGRect(origin:pt,size:sz)
}

private let barriers:Set<String> = ["AXApplication","AXWindow","AXButton","AXMenuItem","AXLink","AXToolbar","AXTab","AXCheckBox","AXRadioButton","AXPopUpButton","AXSlider","AXImage"]
private let inputs:Set<String> = ["AXTextArea","AXTextField","AXComboBox","AXSearchField"]
private func role(_ el:AXUIElement)->String { attr(el,"AXRole") as? String ?? "" }
private func blocked(_ el:AXUIElement)->Bool {
    isProtected(el) || attr(el,"AXEnabled") as? Bool == false || barriers.contains(role(el))
}

private func editable(_ item:AXUIElement)->AXUIElement? {
    // Web editors may report a text node, an inline span or the field editor.
    var cur:AXUIElement? = item
    var possible:AXUIElement?
    for _ in 0..<12 {
        guard let el = cur else { break }
        let r = role(el)
        if isProtected(el) || attr(el,"AXEnabled") as? Bool == false { return nil }
        if barriers.contains(r) { break }
        if inputs.contains(r) && attr(el,"AXEditable") as? Bool != false { return el }
        // Container views can forward AXSelectedText for the entire document.
        // That setter alone says nothing about a text insertion point.
        if r == "AXWebArea" || r == "AXScrollArea" { break }
        if attr(el,"AXEditable") as? Bool == true && possible == nil { possible = el }
        if let parent = element(attr(el,"AXEditableAncestor")), !CFEqual(el,parent),
           !blocked(parent), pid(parent)==pid(item), role(parent) != "AXWebArea",
           attr(parent,"AXEditable") as? Bool != false { return parent }
        cur = element(attr(el,"AXParent"))
    }
    return possible
}

private func contained(_ child:AXUIElement, in ancestor:AXUIElement)->Bool {
    if CFEqual(child,ancestor) { return true }
    var node = child
    for _ in 0..<12 {
        if blocked(node) || role(node) == "AXWebArea" { return false }
        guard let parent = element(attr(node,"AXParent")) else { break }
        if CFEqual(parent,ancestor) { return true }
        node = parent
    }
    return false
}

enum TargetCheck {
    static func sameBox(_ a:CGRect,_ b:CGRect,at p:CGPoint)->Bool {
        a.contains(p) && b.contains(p) && abs(a.minX-b.minX)<=4 && abs(a.minY-b.minY)<=4 &&
            abs(a.width-b.width)<=8 && abs(a.height-b.height)<=8
    }
}

private func sameEditor(_ a:AXUIElement,_ b:AXUIElement,at p:CGPoint)->Bool {
    guard pid(a) == pid(b), !blocked(a), !blocked(b) else { return false }
    if CFEqual(a,b) { return true }
    if let w1 = element(attr(a,"AXWindow")), let w2 = element(attr(b,"AXWindow")), CFEqual(w1,w2) {
        if contained(a,in:b) || contained(b,in:a) { return true }
        if let r1 = rect(a), let r2 = rect(b),TargetCheck.sameBox(r1,r2,at:p) { return true }
    }
    return false
}

private func hit(_ p:CGPoint,in system:AXUIElement)->AXUIElement? {
    var result:AXUIElement?
    guard AXUIElementCopyElementAtPosition(system,Float(p.x),Float(p.y),&result) == .success else { return nil }
    return result
}

private func focused(_ id:pid_t)->AXUIElement? {
    let app = AXUIElementCreateApplication(id)
    AXUIElementSetMessagingTimeout(app,0.20)
    return element(attr(app,"AXFocusedUIElement")) ?? element(attr(AXUIElementCreateSystemWide(),"AXFocusedUIElement"))
}

private func editorAt(_ p:CGPoint,_ node:AXUIElement,_ id:pid_t)->AXUIElement? {
    guard !blocked(node) else { return nil }
    if let e = editable(node) { return e }
    if let active = focused(id), let edit = editable(active),pid(edit)==id,
       let bounds = rect(edit),bounds.contains(p),
       let a = element(attr(node,"AXWindow")),let b = element(attr(edit,"AXWindow")),CFEqual(a,b),
       contained(node,in:edit) || contained(edit,in:node) { return edit }
    // A scroll view can be the sole result until the web tree is ready.
    // Look inside its web document only along the pointer's path.
    let scroll = role(node) == "AXScrollArea"
    // Contenteditable placeholders often sit on top of the actual text control.
    // Inspect nearby descendants only, never the contents of their text.
    var current:AXUIElement? = node
    var budget = scroll ? 88 : 40
    func search(_ root:AXUIElement,_ depth:Int)->AXUIElement? {
        guard depth>0,budget>0 else { return nil }
        var list:CFArray?
        guard AXUIElementCopyAttributeValues(root,"AXChildren" as CFString,0,12,&list) == .success,
              let children = list as? [AXUIElement] else { return nil }
        for el in children.reversed() {
            budget -= 1
            if budget < 0 { return nil }
            guard let bounds = rect(el),bounds.contains(p),pid(el)==id,!blocked(el) else { continue }
            if inputs.contains(role(el)), attr(el,"AXEditable") as? Bool != false { return el }
            if let nested = search(el,depth-1) { return nested }
            if role(el) != "AXWebArea" && attr(el,"AXEditable") as? Bool == true { return el }
        }
        return nil
    }
    for _ in 0..<3 {
        guard let el = current,!blocked(el) else { break }
        if let e = search(el,scroll ? 32 : 4) { return e }
        if scroll || role(el) == "AXWebArea" { break }
        current = element(attr(el,"AXParent"))
    }
    return nil
}

enum DropError:String, Error {
    case moved = "Target changed"
    case focus = "No typing focus"
    case clipboard = "Clipboard unavailable"
    case timeout = "Editor timed out"
    case access = "Accessibility off"
}

// Start on main. Run slow AX lookups off the event tap, one at a time.
// This helper has no access to the pasteboard or the text being inserted.
enum ClickProbe {
    static func resolve<T>(on queue:DispatchQueue, until deadline:DispatchTime,
                           valid:@escaping ()->Bool, read:@escaping ()->Result<T,DropError>,
                           finish:@escaping (Result<T,DropError>)->Void) {
        guard valid() else { return }
        guard DispatchTime.now() < deadline else { finish(.failure(.timeout)); return }
        queue.async {
            let result = read()
            DispatchQueue.main.async {
                guard valid() else { return }
                guard DispatchTime.now() < deadline else { finish(.failure(.timeout)); return }
                if case .failure(.focus) = result {
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.075) {
                        resolve(on:queue,until:deadline,valid:valid,read:read,finish:finish)
                    }
                } else {
                    finish(result)
                }
            }
        }
    }
}

private final class ManualAccessibilityAttempts {
    private let lock = NSLock()
    private var attempts = [pid_t:NSRunningApplication]()

    func claim(_ app:NSRunningApplication)->Bool {
        lock.withLock {
            let id = app.processIdentifier
            // Compare running instances too: a new launch can reuse the PID.
            guard id > 0, !app.isTerminated, attempts[id] != app else { return false }
            attempts = attempts.filter { !$0.value.isTerminated }
            attempts[id] = app
            return true
        }
    }
}

struct DropTarget {
    let point:CGPoint
    let process:pid_t
    let field:AXUIElement
    let bounds:CGRect?
    let window:AXUIElement?
    private static let webApps:Set<String> = [
        "com.bytedance.macos.feishu","com.larksuite.lark.mac","com.openai.codex","com.openai.chat","com.google.Chrome",
        "com.tinyspeck.slackmacgap","com.hnc.Discord","notion.id","com.todesktop.230313mzl4w4u92",
        "com.microsoft.VSCode","company.thebrowser.Browser","com.anthropic.claudefordesktop","md.obsidian","com.linear"
    ]
    private static let manualAttempts = ManualAccessibilityAttempts()
    private var web:Bool {
        Self.webApps.contains(NSRunningApplication(processIdentifier:process)?.bundleIdentifier ?? "")
    }

    static func prepareWebEditor(at p:CGPoint) {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.20)
        guard let node = hit(p,in:system) else { return }
        prepareWebEditor(process:pid(node))
    }

    static func prepareWebEditor(process id:pid_t,bundle expected:String? = nil) {
        guard id > 0, id != getpid(), let running = NSRunningApplication(processIdentifier:id),
              let bundle = running.bundleIdentifier, expected == nil || expected == bundle,
              webApps.contains(bundle), !running.isTerminated else { return }
        let first = manualAttempts.claim(running)
        guard first || bundle == "com.openai.codex" else { return }
        let app = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(app,0.12)
        // Codex can expose just its full-window scroll view until the
        // web accessibility tree is enabled. Read back the runtime flag
        // on later probes, as the setter can report an unsupported value.
        if bundle == "com.openai.codex", attr(app,"AXEnhancedUserInterface") as? Bool == false {
            _ = AXUIElementSetAttributeValue(app,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        }
        if first, attr(app,"AXManualAccessibility") as? Bool != true {
            _ = AXUIElementSetAttributeValue(app,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        }
    }

    static func at(_ p:CGPoint)->DropTarget? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.20)
        guard let node = hit(p,in:system) else { return nil }
        let id = pid(node)
        guard id>0, id != getpid() else { return nil }
        AXUIElementSetMessagingTimeout(node,0.20)
        guard !blocked(node) else { return nil }
        let app = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(app,0.20)
        var found = editorAt(p,node,id)
        if found == nil, let local = hit(p,in:app), pid(local)==id, !CFEqual(local,node) {
            found = editorAt(p,local,id)
        }
        guard let field = found,pid(field)==id,!blocked(field) else { return nil }
        let frame = rect(field)
        guard frame?.contains(p) != false else { return nil }
        return DropTarget(point:p,process:id,field:field,bounds:frame,window:element(attr(field,"AXWindow")))
    }

    private func focusedEditor()->AXUIElement? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier == process else { return nil }
        return resolveFocus(focused(process),bundle:front.bundleIdentifier)
    }

    private func resolveFocus(_ node:AXUIElement?,bundle:String?)->AXUIElement? {
        if let node {
            guard pid(node)==process, !blocked(node) else { return nil }
            if let edit = editable(node) {
                return sameEditor(field,edit,at:point) ? edit : nil
            }
            guard web, ["AXGroup","AXWebArea","AXScrollArea"].contains(role(node)),
                  let window, let root = element(attr(node,"AXWindow")), CFEqual(root,window),
                  contained(field,in:node) else { return nil }
        } else {
            // Codex can omit both focused-element pointers while the actual
            // AXTextArea still reports AXFocused. Never infer focus from a
            // click, an enabled Paste menu item or an empty document.
            guard bundle == "com.openai.codex", let window else { return nil }
            let app = AXUIElementCreateApplication(process)
            AXUIElementSetMessagingTimeout(app,0.12)
            guard let active = element(attr(app,"AXFocusedWindow")) ?? element(attr(app,"AXMainWindow")),
                  CFEqual(window,active) else { return nil }
        }
        guard pid(field)==process, !blocked(field),
              inputs.contains(role(field)) || attr(field,"AXEditable") as? Bool == true,
              attr(field,"AXEditable") as? Bool != false,
              attr(field,"AXFocused") as? Bool == true,
              rect(field)?.contains(point) == true else { return nil }
        return field
    }

    // A web composer may replace the placeholder node on focus. Use the
    // pre-click geometry only in the same window, then require live focus.
    func matches(_ current:DropTarget,at p:CGPoint)->Bool {
        guard current.process == process else { return false }
        if let window, let other = current.window, !CFEqual(window,other) { return false }
        if sameEditor(field,current.field,at:p) { return true }
        guard web, let window, let other = current.window, CFEqual(window,other),
              let before = bounds, let after = current.bounds else { return false }
        return TargetCheck.sameBox(before,after,at:p)
    }

    // Only this read-only step can be retried. A different window or editor
    // stops the transaction, even if it happens to have typing focus.
    func recheck(at p:CGPoint)->Result<DropTarget,DropError> {
        guard let current = Self.at(p) else { return .failure(.focus) }
        guard matches(current,at:p) else { return .failure(.moved) }
        guard current.focusedEditor() != nil else { return .failure(.focus) }
        return .success(current)
    }

    func insert(_ text:String,stillValid:()->Bool)->DropError? {
        guard stillValid(), !text.isEmpty else { return .moved }
        let prefersPaste = web
        func insertSelection() -> DropError? {
            guard let edit = focusedEditor(), stillValid() else { return .focus }
            guard isWritable(edit,"AXSelectedText"), stillValid(),
                  AXUIElementSetAttributeValue(edit,"AXSelectedText" as CFString,text as CFString) == .success
            else { return .clipboard }
            return nil
        }
        if !prefersPaste {
            let result = insertSelection()
            if result != .clipboard { return result }
        }
        // Prefer a real Paste command for web document models. Check focus
        // again after taking the clipboard snapshot.
        var failure = DropError.clipboard
        let sent = Self.paste(text,into:process,verify:{
            guard stillValid(), focusedEditor() != nil, stillValid() else { failure = .focus; return false }
            return true
        })
        if sent { return nil }
        // No command was sent. Preserve direct insertion for writable editors
        // when the original clipboard cannot be safely restored.
        if prefersPaste && failure == .clipboard && stillValid() { return insertSelection() }
        return failure
    }

    // Editors without writable AXSelectedText get one Paste command, never Return.
    private static func paste(_ text:String, into id:pid_t, verify:()->Bool) -> Bool {
        guard let down = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),
              let up = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false) else { return false }
        return TemporaryPasteboard.shared.use(text,verify:{
            verify() && NSWorkspace.shared.frontmostApplication?.processIdentifier == id
        }) {
            for event in [down,up] {
                event.flags = .maskCommand
                event.setIntegerValueField(.eventSourceUserData,value:syntheticTag)
                event.postToPid(id)
            }
        }
    }
}

// Keep the original clipboard only for the duration of a single paste.
// History is independent of this object and never reads the clipboard.
final class TemporaryPasteboard {
    static let shared = TemporaryPasteboard(.general)
    private let board:NSPasteboard
    private var original:[NSPasteboardItem] = []
    private var mark:Int?
    private static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    init(_ board:NSPasteboard) { self.board = board }

    func use(_ text:String,verify:()->Bool,send:()->Void)->Bool {
        restore()
        let count = board.changeCount
        let old = board.pasteboardItems ?? []
        if old.isEmpty && !(board.types ?? []).isEmpty { return false }
        var saved = [NSPasteboardItem]()
        var bytes = 0
        for item in old {
            let holder = NSPasteboardItem()
            guard !item.types.isEmpty else { return false }
            for type in item.types {
                guard let data = item.data(forType:type) else { return false }
                bytes += data.count
                // A single Retina screenshot can exceed 20 MiB before compression.
                guard bytes <= 48 * 1024 * 1024, holder.setData(data,forType:type) else { return false }
            }
            saved.append(holder)
        }
        let temp = NSPasteboardItem()
        guard temp.setString(text,forType:.string),temp.setData(Data(),forType:Self.transient),
              verify(),count == board.changeCount else { return false }
        original = saved
        board.prepareForNewContents(with:.currentHostOnly)
        guard board.writeObjects([temp]) else {
            mark = board.changeCount
            restore()
            return false
        }
        let current = board.changeCount
        mark = current
        send()
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) { [weak self] in
            if self?.mark == current { self?.restore() }
        }
        return true
    }

    func restore() {
        guard let mark else { return }
        let items = original
        original = []
        self.mark = nil
        guard board.changeCount == mark else { return } // A newer copy always wins.
        board.prepareForNewContents(with:.currentHostOnly)
        if !items.isEmpty { board.writeObjects(items) }
    }
}
