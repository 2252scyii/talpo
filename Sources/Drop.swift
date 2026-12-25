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
        if attr(el,"AXEditable") as? Bool == true || isWritable(el,"AXSelectedText") {
            if r != "AXWebArea" && possible == nil { possible = el }
        }
        if r == "AXWebArea" { break }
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
    // Contenteditable placeholders often sit on top of the actual text control.
    // Inspect nearby descendants only, never the contents of their text.
    var current:AXUIElement? = node
    var budget = 40
    func search(_ root:AXUIElement,_ depth:Int)->AXUIElement? {
        guard depth>0,budget>0 else { return nil }
        var list:CFArray?
        guard AXUIElementCopyAttributeValues(root,"AXChildren" as CFString,0,12,&list) == .success,
              let children = list as? [AXUIElement] else { return nil }
        for el in children {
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
        if let e = search(el,4) { return e }
        if role(el) == "AXWebArea" { break }
        current = element(attr(el,"AXParent"))
    }
    return nil
}

enum DropError:String {
    case moved = "Target changed"
    case focus = "No typing focus"
    case clipboard = "Paste unavailable"
    case missing = "No editor found"
}

struct DropTarget {
    let point:CGPoint
    let process:pid_t
    let field:AXUIElement
    let bounds:CGRect?

    static func prepareWebEditor(at p:CGPoint) {
        guard let node = hit(p,in:AXUIElementCreateSystemWide()) else { return }
        let id = pid(node)
        guard id > 0,let bundle = NSRunningApplication(processIdentifier:id)?.bundleIdentifier,
              ["com.bytedance.macos.feishu","com.larksuite.lark.mac","com.openai.codex","com.openai.chat","com.google.Chrome"].contains(bundle) else { return }
        let app = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(app,0.12)
        if attr(app,"AXManualAccessibility") as? Bool != true {
            _ = AXUIElementSetAttributeValue(app,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        }
    }

    static func at(_ p:CGPoint)->DropTarget? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.20)
        guard let node = hit(p,in:system) else { return nil }
        let id = pid(node)
        guard id>0, !blocked(node) else { return nil }
        AXUIElementSetMessagingTimeout(node,0.20)
        let app = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(app,0.20)
        var found = editorAt(p,node,id)
        if found == nil, let local = hit(p,in:app), pid(local)==id, !CFEqual(local,node) {
            found = editorAt(p,local,id)
        }
        guard let field = found,pid(field)==id,!blocked(field) else { return nil }
        let frame = rect(field)
        guard frame?.contains(p) != false else { return nil }
        return DropTarget(point:p,process:id,field:field,bounds:frame)
    }

    private func focusedEditor()->AXUIElement? {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == process,
              let node = focused(process),pid(node)==process,!isProtected(node),
              let edit = editable(node),sameEditor(field,edit,at:point) else { return nil }
        return edit
    }

    // Revalidate the hover result against the real click. Never activate an
    // application or synthesize a mouse event to obtain typing focus.
    func recheck(at p:CGPoint)->DropTarget? {
        guard let current = Self.at(p), current.process == process,
              sameEditor(field,current.field,at:p) else { return nil }
        return current
    }

    func insert(_ text:String,stillValid:@escaping ()->Bool,done:@escaping (DropError?)->Void) {
        guard stillValid(),!text.isEmpty else { done(.moved); return }
        func perform(_ retry:Int) {
            guard stillValid() else { done(.moved); return }
            guard let edit = focusedEditor() else {
                guard retry > 0 else { done(.focus); return }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.085) { perform(retry-1) }
                return
            }
            let bundle = NSRunningApplication(processIdentifier:process)?.bundleIdentifier ?? ""
            let web = ["com.bytedance.macos.feishu","com.larksuite.lark.mac","com.openai.codex","com.openai.chat","com.google.Chrome"].contains(bundle)
            // Web composers consume Paste to update their document and selection models.
            if web, Self.paste(text,into:process,verify:{ stillValid() && focusedEditor() != nil }) { done(nil); return }
            guard stillValid(),focusedEditor() != nil else { done(.focus); return }
            if isWritable(edit,"AXSelectedText"),
               AXUIElementSetAttributeValue(edit,"AXSelectedText" as CFString,text as CFString) == .success { done(nil); return }
            if !web, Self.paste(text,into:process,verify:{ stillValid() && focusedEditor() != nil }) { done(nil); return }
            done(.clipboard)
        }
        perform(5)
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
                guard bytes < 12_000_000, holder.setData(data,forType:type) else { return false }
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
