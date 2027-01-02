import AppKit

extension DropTarget {
    static func checkWebApps() {
        precondition(webApps == [
            "com.bytedance.macos.feishu","com.larksuite.lark.mac","com.openai.codex","com.openai.chat","com.google.Chrome",
            "com.tinyspeck.slackmacgap","com.hnc.Discord","notion.id","com.todesktop.230313mzl4w4u92",
            "com.microsoft.VSCode","company.thebrowser.Browser","com.anthropic.claudefordesktop","md.obsidian","com.linear"
        ])
    }

    func acceptsTestFocus(_ node:AXUIElement?,bundle:String)->Bool {
        resolveFocus(node,bundle:bundle) != nil
    }
}

private final class TestLaunch:NSRunningApplication, @unchecked Sendable {
    let id:pid_t
    var exited = false
    init(_ id:pid_t) { self.id = id; super.init() }
    override var processIdentifier:pid_t { id }
    override var isTerminated:Bool { exited }
    override func isEqual(_ object:Any?)->Bool { self === object as AnyObject }
}

private func checkManualAccessibility() {
    let attempts = ManualAccessibilityAttempts()
    let first = TestLaunch(41), other = TestLaunch(42)
    let claimed = DispatchSemaphore(value:0)
    DispatchQueue.concurrentPerform(iterations:128) { _ in
        if attempts.claim(first) { claimed.signal() }
    }
    precondition(claimed.wait(timeout:.now()) == .success)
    precondition(claimed.wait(timeout:.now()) == .timedOut)
    precondition(attempts.claim(other) && !attempts.claim(first))
    let reused = TestLaunch(41)
    precondition(attempts.claim(reused)) // Even before the old exit is observed.
    first.exited = true
    precondition(!attempts.claim(first) && !attempts.claim(reused))
    other.exited = true
    precondition(!attempts.claim(other) && attempts.claim(TestLaunch(42)))
    precondition(!attempts.claim(TestLaunch(-1)))
}

@main struct DropCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DropTarget.checkWebApps()
        checkManualAccessibility()
        print("14 web apps, concurrent manual accessibility, exit and PID reuse passed")
        let queue = DispatchQueue(label:"test.click")
        var probes = 0, deliveries = 0
        var moved = 0, canceled = false, expired = false
        let scratch = NSPasteboard.withUniqueName()
        let temporary = TemporaryPasteboard(scratch)
        let item = NSPasteboardItem()
        let sample = Data([0,255,12,5])
        item.setData(sample,forType:.png)
        item.setString("original",forType:.string)
        scratch.writeObjects([item])
        var sends = 0
        precondition(!temporary.use("ignored",verify:{ false }) { sends += 1 })
        precondition(temporary.use("first",verify:{ true }) { sends += 1 })
        precondition(temporary.use("second",verify:{ true }) { sends += 1 })
        precondition(scratch.string(forType:.string) == "second" && sends == 2)
        temporary.restore()
        precondition(scratch.string(forType:.string) == "original" && scratch.data(forType:.png) == sample)
        precondition(temporary.use("temporary",verify:{ true }) {})
        scratch.clearContents()
        scratch.setString("New copy",forType:.string)
        temporary.restore()
        precondition(scratch.string(forType:.string) == "New copy")
        scratch.clearContents()
        let bitmap = NSPasteboard.PasteboardType("test.talpo.bitmap")
        let large = Data(repeating:7,count:16*1024*1024)
        scratch.setData(large,forType:bitmap)
        precondition(temporary.use("screenshot test",verify:{ true }) { sends += 1 })
        temporary.restore()
        precondition(scratch.data(forType:bitmap) == large && sends == 3)
        print("16 MiB clipboard restored byte-for-byte")
        scratch.clearContents()
        precondition(temporary.use("once",verify:{ true }) {})
        precondition(scratch.string(forType:.string) == "once")
        let w = NSWindow(contentRect:NSRect(x:0,y:0,width:440,height:350),styleMask:[.titled],backing:.buffered,defer:false)
        w.title = "talpo · Local editor test"
        let plain = NSTextField(string:"Example")
        plain.frame = NSRect(x:20,y:190,width:400,height:30)
        let secure = NSSecureTextField(frame:NSRect(x:20,y:140,width:400,height:30))
        let rich = NSTextView(frame:NSRect(x:20,y:20,width:400,height:90))
        rich.isRichText = true
        rich.string = "Example draft"
        let empty = NSTextField(string:"")
        empty.placeholderString = "Type here"
        empty.frame = NSRect(x:20,y:240,width:400,height:30)
        let label = NSTextField(labelWithString:"Not an editor")
        label.frame = NSRect(x:20,y:290,width:400,height:30)
        let fields:[NSView] = [plain,secure,rich,empty,label]
        for v in fields { w.contentView!.addSubview(v) }
        // Focusing a text field here can open an AppKit suggestion panel
        // above the controls we are about to hit-test.
        w.initialFirstResponder = nil
        w.level = .floating;w.center();w.orderFrontRegardless()
        w.makeFirstResponder(nil)
        // Start deadlines after synchronous pasteboard and window setup.
        // Waiting for the callbacks keeps the original 1 s and 20 ms checks.
        let completed = DispatchGroup()
        DispatchQueue.main.async {
            completed.enter()
            completed.enter()
            completed.enter()
            ClickProbe.resolve(on:queue,until:.now()+1,valid:{ true },read:{ () -> Result<Int,DropError> in
                probes += 1
                return probes < 3 ? .failure(.focus) : .success(42)
            },finish:{ result in
                precondition((try? result.get()) == 42)
                deliveries += 1
                completed.leave()
            })
            ClickProbe.resolve(on:queue,until:.now()+1,valid:{ true },read:{ () -> Result<Int,DropError> in
                .failure(.moved)
            },finish:{ result in
                guard case .failure(.moved) = result else { fatalError("Unexpected click result") }
                moved += 1
                completed.leave()
            })
            ClickProbe.resolve(on:queue,until:.now()+1,valid:{ !canceled },read:{ Result<Int,DropError>.success(42) },
                               finish:{ _ in fatalError("Canceled click was delivered") })
            canceled = true
            ClickProbe.resolve(on:queue,until:.now()+0.02,valid:{ true },read:{ () -> Result<Int,DropError> in
                Thread.sleep(forTimeInterval:0.05)
                return .success(42)
            },finish:{ result in
                guard case .failure(.timeout) = result else { fatalError("Expired click was delivered") }
                expired = true
                completed.leave()
            })
            completed.notify(queue:.main) {
                DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { checkEditors() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+8) { fatalError("Editor checks timed out") }
        @MainActor func checkEditors() {
            precondition(probes == 3 && deliveries == 1 && moved == 1 && expired)
            print("Transient focus, one delivery, changed target, cancellation and deadline passed")
            precondition(scratch.string(forType:.string) == nil)
            scratch.releaseGlobally()
            print("Private test pasteboard: automatic timeout, original formats, empty board, new copy and overlapping pastes passed")
            let own = AXUIElementCreateApplication(getpid())
            func probe(_ view:NSView)->(CGPoint,AXUIElement)? {
                let p = cocoaPoint(w.convertPoint(toScreen:view.convert(CGPoint(x:min(355,view.bounds.width-12),y:view.bounds.midY),to:nil)))
                // A newly opened test window can expose only its AXWindow
                // while AppKit is still publishing child controls.
                var item = hit(p,in:own)
                for _ in 0..<5 {
                    if let item, role(item) != "AXWindow" { break }
                    RunLoop.current.run(until:Date().addingTimeInterval(0.04))
                    item = hit(p,in:own)
                }
                guard let item else { return nil }
                return (p,item)
            }
            guard let (p1,x) = probe(plain),let (_,secret) = probe(secure),let (p2,y) = probe(rich) else { exit(2) }
            guard let (pe,placeholder) = probe(empty),let (pl,staticLabel) = probe(label),
                  editorAt(pe,placeholder,getpid()) != nil,
                  editorAt(pl,staticLabel,getpid()) == nil else { exit(5) }
            print("Placeholder accepted, static label skipped")
            let first = editorAt(p1,x,getpid())
            let second = editorAt(p2,y,getpid())
            print("Native field:",role(x),first != nil,"Rich editor:",role(y),second != nil,"Secure:",isProtected(secret))
            guard let first,let second,isProtected(secret), editable(secret) == nil,
                  !sameEditor(first,second,at:p1),sameEditor(first,first,at:p1) else { exit(3) }
            let target = DropTarget(point:p1,process:getpid(),field:first,bounds:rect(first),
                                    window:element(attr(first,"AXWindow")))
            precondition(!target.acceptsTestFocus(second,bundle:"com.openai.codex"))
            precondition(!target.acceptsTestFocus(secret,bundle:"com.openai.codex"))
            precondition(!target.acceptsTestFocus(nil,bundle:"test.other"))
            precondition(target.acceptsTestFocus(first,bundle:"com.openai.codex"))
            let other = DropTarget(point:p2,process:getpid(),field:second,bounds:rect(second),
                                   window:element(attr(second,"AXWindow")))
            precondition(!other.acceptsTestFocus(nil,bundle:"com.openai.codex"))
            print("Explicit focus, missing focus, unrelated editor and secure field checks passed")
            let a = CGRect(x:8,y:20,width:200,height:50)
            let b = CGRect(x:10,y:20,width:201,height:51)
            precondition(TargetCheck.sameBox(a,b,at:.init(x:18,y:25)))
            precondition(!TargetCheck.sameBox(a,b,at:.init(x:0,y:10)))
            precondition(!TargetCheck.sameBox(a,b.offsetBy(dx:0,dy:51),at:.init(x:18,y:25)))
            w.makeFirstResponder(rich)
            rich.setSelectedRange(NSRange(location:0,length:0))
            let result = AXUIElementSetAttributeValue(second,"AXSelectedText" as CFString,"Test ✓ " as CFString)
            print("Native rich insertion:",result.rawValue,rich.string == "Test ✓ Example draft")
            w.orderOut(nil)
            exit(result == .success && rich.string == "Test ✓ Example draft" ? 0 : 4)
        }
        app.run()
    }
}
