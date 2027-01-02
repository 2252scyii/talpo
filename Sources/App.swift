import SwiftUI
import AppKit
import AVFoundation
import ApplicationServices

private func monitor(_ proxy:CGEventTapProxy,_ kind:CGEventType,_ event:CGEvent,_ ref:UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let ref else { return Unmanaged.passUnretained(event) }
    let app = Unmanaged<Controller>.fromOpaque(ref).takeUnretainedValue()
    return app.handle(kind,event) ? Unmanaged.passUnretained(event) : nil
}

@main struct talpo {
    static func main() {
        let a = NSApplication.shared
        a.setActivationPolicy(.accessory)
        let c = Controller()
        a.delegate = c
        withExtendedLifetime(c) { a.run() }
    }
}

final class Controller: NSObject,NSApplicationDelegate,NSMenuDelegate {
    let m = Model()
    private var window:NSWindow!
    private var status:NSStatusItem!
    @MainActor private lazy var updates = UpdateChecker()
    private var updateNotice: NSPopover?
    private let hud = HUD()
    private var history = TranscriptHistory()
    private var manualBoard = NSPasteboard.general
    private var offerCopy = false
    private var format: AVAudioFormat?
    private var language = Language.preferred()
    private var preparing: Task<Void, Never>?
    private var preparation = UUID()
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var local: Any?
    private var hold = Hold()
    private var shortcuts = ShortcutPreferences()
    private var shortcut = ShortcutHold()
    private var recorder = ShortcutRecorder()
    private var recordingMonitor: Any?
    private var armTimer: Timer?
    private var ringTimer: Timer?
    private var primed: Voice?
    private var activity: NSObjectProtocol?
    private var clock: Timer?
    private var capture = false
    private var swallowUntilUp = false
    private var session: Voice?
    private var clip: Clip?
    private var localClip:Clip?
    private var localJob:LocalASR.Job?
    private var localResult:String?
    private var live:Realtime?
    private var streamingText = ""
    private var localDone = false
    private var remote: Task<Void,Never>?
    private var fallback: String?
    private enum Destination {
        case trial
        case editor(DropTarget)
    }
    private let probes = DispatchQueue(label:"local.talpo.hover",qos:.userInitiated)
    private let clicks = DispatchQueue(label:"local.talpo.click",qos:.userInitiated)
    private var probing = false
    private var lastProbe = -1.0
    private var lastPoint:CGPoint?
    private var hover:Destination?
    private var selected:Destination?
    private var click = PasteClick()
    private var attempt = 0
    private var value = ""
    private var started: TimeInterval = 0
    private var audioStatus = CaptureStatus()
    private var timedOut = false
    private var finishing = false
    private var ready = false
    private var released = false
    private var sequence = 0
    private var pending = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func applicationDidFinishLaunching(_ notification: Notification) {
        m.close = { [weak self] in self?.window.orderOut(nil) }
        m.shortcutEnabled = shortcuts.enabled
        m.shortcutLabel = shortcuts.binding?.label ?? ""
        m.setShortcutEnabled = { [weak self] enabled in
            self?.shortcuts.enabled = enabled
            self?.saveShortcut()
        }
        m.recordShortcut = { [weak self] in self?.recordShortcut() }
        m.cancelShortcut = { [weak self] in self?.stopRecorder() }
        m.clearShortcut = { [weak self] in self?.shortcuts.binding = nil; self?.saveShortcut() }
        m.restart = { [weak self] in self?.restart() }
        m.requestMic = { [weak self] in self?.mic() }
        m.requestAccess = { [weak self] in self?.access() }
        m.prepare = { [weak self] in self?.prepare() }
        m.toggle = { [weak self] in self?.toggle() }
        m.copy = { [weak self] in if self?.capture == false { self?.copyLast() } }
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status.button?.toolTip = "talpo · \(DropConfig.holdHint)"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        status.button?.sendAction(on:[.leftMouseDown,.rightMouseDown])
        updateIcon()
        let host = NSHostingController(rootView:Home(m:m))
        host.safeAreaRegions = []
        host.sizingOptions = [.preferredContentSize,.minSize,.maxSize]
        window = NSWindow(contentViewController:host)
        window.title = "talpo"
        window.styleMask = [.titled,.closable,.miniaturizable,.fullSizeContentView]
        for button in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.setContentSize(host.view.fittingSize)
        window.center()
        NotificationCenter.default.addObserver(self,selector:#selector(stopRecorder),
            name:NSWindow.didResignKeyNotification,object:window)
        window.setFrameAutosaveName("talpoHome")
        buildAppMenu()
        prepare()
        refresh()
        let timer = Timer(timeInterval:1,repeats:true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer,forMode:.common)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(sleepNow),name:NSWorkspace.willSleepNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(sleepNow),name:NSWorkspace.sessionDidResignActiveNotification,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(checkIfDue),name:NSWorkspace.didWakeNotification,object:nil)
        checkIfDue()
        show()
    }

    private func buildAppMenu() {
        let menu = NSMenu()
        let edit = NSMenu(title:"Edit")
        let root = menu.addItem(withTitle:"talpo",action:nil,keyEquivalent:"")
        root.submenu = NSMenu()
        root.submenu?.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        root.submenu?.addItem(withTitle:"Quit talpo",action:#selector(NSApp.terminate(_:)),keyEquivalent:"q")
        menu.addItem(withTitle:"Edit",action:nil,keyEquivalent:"").submenu = edit
        for (name,action,key) in [("Undo","undo:","z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle:name,action:Selector(action),keyEquivalent:key)
        }
        NSApp.mainMenu = menu
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool { show(); return true }
    func applicationWillTerminate(_ notification:Notification) {
        stopRecorder()
        cancel(false)
        TemporaryPasteboard.shared.restore()
        uninstallTap()
    }
    @objc private func sleepNow() {
        stopRecorder()
        TemporaryPasteboard.shared.restore()
        cancel(false)
        shortcut = ShortcutHold()
    }
    @objc private func show() {
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        window.makeFirstResponder(nil)
    }
    @objc private func preferences() {
        m.openSettings()
        show()
    }
    @objc private func toggle() {
        m.enabled.toggle()
        if !m.enabled { stopRecorder(); cancel(false) }
        refresh()
        updateIcon()
    }
    @objc private func copyHeld() {
        guard capture, ready, released, !pending else { return }
        copyTranscript(value)
    }
    @objc private func copyEntry(_ sender:NSMenuItem) {
        guard let text = sender.representedObject as? String, history.entries.contains(text),
              !pending, !capture || (ready && released) else { return }
        copyTranscript(text)
    }
    @objc private func copyLast() {
        guard !capture else { return }
        copyTranscript(m.recent)
    }
    private func copyTranscript(_ text:String) {
        guard !text.isEmpty else { return }
        manualBoard.clearContents()
        guard manualBoard.setString(text,forType:.string) else {
            hud.toast("Copy failed · Try History again")
            return
        }
        if capture { cancel(false) }
        offerCopy = false
        m.recent = text
        m.copied = true
        hud.toast("Copied · ⌘V to paste")
        DispatchQueue.main.asyncAfter(deadline:.now()+1.6) { [weak self] in self?.m.copied = false }
    }
    @objc private func forget() {
        if ready || pending { cancel(false) }
        history.clear()
        offerCopy = false
        m.recent = ""
    }
    @objc private func recall(_ sender:NSMenuItem) {
        guard let text = sender.representedObject as? String,
              history.entries.contains(text), m.enabled, !pending, !capture || (ready && released) else { return }
        cancel(false)
        fallback = nil
        value = text
        released = true
        capture = true
        ready = true
        hud.show(.ready,"",text)
        startTracking()
    }
    private func historyMenu() -> NSMenu {
        let list = NSMenu(title:"History")
        list.autoenablesItems = false
        if history.entries.isEmpty {
            list.addItem(withTitle:"No transcripts yet",action:nil,keyEquivalent:"").isEnabled = false
        } else {
            let copies = NSMenu(title:"Copy Text")
            copies.autoenablesItems = false
            for text in history.entries {
                let row = list.addItem(withTitle:TranscriptHistory.title(text),action:#selector(recall(_:)),keyEquivalent:"")
                row.representedObject = text
                row.toolTip = "Attach to pointer for one paste"
                row.target = self
                let copy = copies.addItem(withTitle:row.title,action:#selector(copyEntry(_:)),keyEquivalent:"")
                copy.target = self
                copy.representedObject = text
                copy.isEnabled = !pending && (!capture || (ready && released))
                row.isEnabled = m.enabled && copy.isEnabled
            }
            list.addItem(.separator())
            list.addItem(withTitle:"Copy Text",action:nil,keyEquivalent:"").submenu = copies
            list.addItem(withTitle:"Clear History",action:#selector(forget),keyEquivalent:"").target = self
        }
        return list
    }
    private func updateIcon() {
        if m.enabled && !(capture && !released && audioStatus.phase == .listening) {
            status.button?.image = TalpoArt.menuIcon
        } else {
            let icon = m.enabled ? "waveform.circle.fill" : "pause.circle"
            status.button?.image = NSImage(systemSymbolName: icon, accessibilityDescription: m.enabled ? "talpo recording" : "talpo disabled")
            status.button?.image?.isTemplate = true
        }
    }
    @MainActor @objc private func checkIfDue() {
        Task { await updates.check() }
    }

    @MainActor @objc private func checkForUpdates() {
        guard let button = status.button else { return }
        updateNotice?.close()
        let notice = NSPopover()
        notice.behavior = .transient
        notice.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        notice.presentUpdate(Text("Checking for updates…"))
        updateNotice = notice
        notice.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        Task {
            await updates.check { [weak notice] result in
                // Closing the popover dismisses this check's feedback for good.
                guard let notice, notice.isShown else { return }
                let text: String
                switch result {
                case .available(let release):
                    let view = VStack(spacing: 12) {
                        Text("talpo \(release.label) is available").fontWeight(.medium)
                        Button("Open GitHub Release") { [weak notice] in
                            notice?.close()
                            NSWorkspace.shared.open(release.page)
                        }
                    }
                    notice.presentUpdate(view)
                    return
                case .current: text = "talpo is up to date."
                case .failed: text = "Couldn’t check for updates. Try again later."
                }
                notice.presentUpdate(Text(text))
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak notice] in notice?.close() }
            }
        }
    }

    // Feedback is deliberately user-initiated. Do not include a transcript,
    // clipboard data, workspace identifier or credentials in any URL.
    private func projectLink(_ key: String, host: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              let url = URL(string: value), url.scheme == "https", url.host == host,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
    @MainActor private func addCommunityLinks(to menu: NSMenu) {
        let repository = projectLink("TalpoRepository", host: "github.com")
        let invite = projectLink("TalpoDiscord", host: "discord.gg")
            ?? projectLink("TalpoDiscord", host: "discord.com")
        func link(_ title: String, _ url: URL) {
            let row = menu.addItem(withTitle: title, action: #selector(openCommunityLink(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = url
        }
        menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        if let release = updates.available {
            link("Update Available (\(release.label))", release.page)
        } else if let repository {
            link("View Releases…", repository.appendingPathComponent("releases"))
        }
        if let invite { link("Join Discord…", invite) }
        if let repository {
            var form = URLComponents(url: repository.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)
            form?.queryItems = [URLQueryItem(name: "template", value: "bug.yml")]
            if let url = form?.url { link("Report a Bug…", url) }
        }
        menu.addItem(.separator())
    }
    @objc private func openCommunityLink(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { NSWorkspace.shared.open(url) }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ text:String,_ action:Selector?) {
            let option = menu.addItem(withTitle:text,action:action,keyEquivalent:"")
            option.target = self
        }
        let statusText: String
        if !m.enabled { statusText = "Disabled" }
        else if !m.loaded { statusText = m.retry ? language.rawValue + " unavailable" : m.engine }
        else { statusText = m.ready ? DropConfig.holdHint : "Setup required" }
        item("talpo  ·  " + statusText,nil)
        item("Open talpo…",#selector(show))
        if !m.mic { item("Microphone Settings…",#selector(mic)) }
        if !m.access { item("Accessibility Settings…",#selector(access)) }
        let languages = NSMenu()
        for lang in Language.available {
            let choice = languages.addItem(withTitle:lang.rawValue,action:#selector(chooseLanguage(_:)),keyEquivalent:"")
            choice.target = self
            choice.state = language == lang ? .on : .off
        }
        menu.addItem(withTitle:"Dictation Language",action:nil,keyEquivalent:"").submenu = languages
        item("Transcription Setting…",#selector(preferences))
        item(m.enabled ? "Disable" : "Enable",#selector(toggle))
        menu.addItem(.separator())
        if capture && ready && released && !pending { item("Copy Transcript",#selector(copyHeld)) }
        else if !capture && offerCopy { item("Copy Transcript",#selector(copyLast)) }
        menu.addItem(withTitle:"History",action:nil,keyEquivalent:"").submenu = historyMenu()
        menu.addItem(.separator())
        addCommunityLinks(to: menu)
        menu.addItem(withTitle:"Quit talpo",action:#selector(NSApp.terminate(_:)),keyEquivalent:"q")
    }
    private enum Pane: String { case mic = "Microphone", access = "Accessibility" }
    private var showingHelp: Pane?
    @objc private func mic() {
        refresh()
        guard !m.mic, !m.micWaiting else { return }
        showingHelp = .mic
        m.reveal = false
        switch AVCaptureDevice.authorizationStatus(for:.audio) {
        case .notDetermined:
            m.micWaiting = true
            m.guidance = "Choose Allow in the macOS microphone prompt."
            AVCaptureDevice.requestAccess(for:.audio) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.m.micWaiting = false
                    self.refresh()
                    if !granted, self.showingHelp == .mic { self.m.guidance = "Open Mic Settings and turn on talpo." }
                }
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+7) { [weak self] in
                guard let self, self.m.micWaiting else { return }
                self.m.micWaiting = false
                if self.showingHelp == .mic && !self.m.mic {
                    self.m.guidance = "Check System Settings → Privacy & Security → Microphone."
                    self.privacy(.mic)
                }
            }
        case .restricted:
            m.guidance = "Microphone access is restricted on this Mac."
        case .denied:
            m.guidance = "Turn on talpo in Microphone settings."
            privacy(.mic)
        default: refresh()
        }
    }
    private func privacy(_ pane:Pane) {
        let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane.rawValue)!
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(url,configuration:config) { [weak self] app,error in
            DispatchQueue.main.async {
                guard let self, self.showingHelp == pane else { return }
                if let app, error == nil { app.activate(options:[.activateAllWindows]) }
                else {
                    self.m.guidance = "Open System Settings → Privacy & Security → " + pane.rawValue + " and enable talpo."
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.apple.systempreferences") {
                        NSWorkspace.shared.openApplication(at:url,configuration:.init())
                    }
                }
            }
        }
    }
    @objc private func access() {
        refresh()
        guard !m.access else { return }
        showingHelp = .access
        m.guidance = "Turn on talpo in Accessibility. If it’s missing, click + and select talpo.app."
        m.reveal = true
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { [weak self] in
            guard let self, self.showingHelp == .access, !self.m.access else { return }
            self.privacy(.access)
        }
    }
    private func restart() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at:Bundle.main.bundleURL,configuration:config) { app,_ in
            DispatchQueue.main.async { if app != nil { NSApp.terminate(nil) } }
        }
    }
    func applicationDidBecomeActive(_ notification: Notification) { if window != nil { refresh() } }

    @objc private func chooseLanguage(_ choice:NSMenuItem) {
        guard let target = Language(rawValue:choice.title), target != language || m.retry else { return }
        cancel(false)
        language = target
        UserDefaults.standard.set(target.rawValue,forKey:"dictation")
        prepare()
    }
    private func prepare() {
        disarm()
        preparing?.cancel()
        let selected = language
        let id = UUID()
        preparation = id
        m.loaded = false
        m.localEnhanced = false
        format = nil
        m.retry = false
        m.engine = "Preparing " + selected.rawValue + "…"
        // A system download can stall without reporting an error. Keep the
        // language menu usable, and allow a manual retry while it finishes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self, self.preparation == id, !self.m.loaded, !self.m.retry else { return }
            self.m.engine = selected.rawValue + " is taking longer than expected. Retry or choose another language."
            self.m.retry = true
        }
        preparing = Task { @MainActor in
            do {
                let audio = try await Voice.prepare(selected) { [weak self] in
                    guard let self, self.preparation == id else { return }
                    self.m.engine = "Downloading " + selected.rawValue + " dictation…"
                }
                guard preparation == id else { return }
                format = audio
                m.retry = false
                m.loaded = true
                m.engine = "On-device dictation"
                if Voice.usesAppleSpeech && language == .mandarin && audio.sampleRate == 16000 && audio.channelCount == 1 &&
                    audio.commonFormat == .pcmFormatInt16 {
                    LocalASR.shared.warm { [weak self] loaded in
                        guard let self, self.preparation == id else { return }
                        self.m.localEnhanced = loaded
                    }
                }
                refresh()
            } catch {
                guard preparation == id else { return }
                m.retry = true
                m.engine = Voice.usesAppleSpeech
                    ? selected.rawValue + " is unavailable. Check your connection or choose another language."
                    : "Local model unavailable. Reinstall talpo and try again."
            }
        }
    }

    // Only the settings window records a binding. The global tap passes through
    // while this local monitor is active, including the currently bound shortcut.
    private func recordShortcut() {
        guard shortcuts.enabled, m.settings, window.isKeyWindow, recordingMonitor == nil else { return }
        guard !capture, !pending, shortcut.active == nil else { m.shortcutHint = "Finish dictation or press Esc first."; return }
        guard window.makeFirstResponder(nil) else { return }
        disarm()
        recorder = ShortcutRecorder()
        m.shortcutHint = ""
        m.recordingShortcut = true
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching:[.flagsChanged,.keyDown,.keyUp]) { [weak self] e in
            guard let self, self.m.recordingShortcut, self.m.settings, self.window.isKeyWindow,
                  let event = e.cgEvent else { return e }
            if e.type == .keyDown && e.isARepeat { return nil }
            switch self.recorder.receive(event.type,key:e.keyCode,flags:event.flags) {
            case .waiting: break
            case .cancel: self.stopRecorder()
            case .invalid: self.m.shortcutHint = "Try ⌃⌥Space or press Esc to cancel."
            case .accept(let binding):
                self.shortcuts.binding = binding
                self.saveShortcut()
            }
            return e.type == .flagsChanged ? e : nil
        }
    }
    @objc private func stopRecorder() {
        if let monitor = recordingMonitor { NSEvent.removeMonitor(monitor); recordingMonitor = nil }
        recorder = ShortcutRecorder()
        m.recordingShortcut = false
        m.shortcutHint = ""
    }
    private func saveShortcut() {
        stopRecorder()
        if shortcut.active != nil { cancel(false) }
        shortcuts.save()
        m.shortcutEnabled = shortcuts.enabled
        m.shortcutLabel = shortcuts.binding?.label ?? ""
        // Request flags and key-up only when there is an enabled binding.
        uninstallTap()
        refresh()
    }

    private func refresh() {
        let auth = AVCaptureDevice.authorizationStatus(for:.audio)
        let mic = auth == .authorized
        if m.micDenied != (auth == .denied) { m.micDenied = auth == .denied }
        let ax = AXIsProcessTrusted()
        if (showingHelp == .access && ax) || (showingHelp == .mic && mic) {
            showingHelp = nil
            m.reveal = false
            m.guidance = ""
        }
        if mic != m.mic { m.mic = mic }
        if !ax && !m.issue.isEmpty { m.issue = "" }
        if m.access != ax { m.access = ax }
        if !m.mic || !m.access || !m.loaded || !m.enabled {
            if !mic && capture && !released { fail(VoiceError.permission.localizedDescription) }
            else if tap != nil { cancel(false) }
            if tap != nil { uninstallTap() }
            if m.mic && m.loaded && m.enabled && local == nil { installLocal() }
            if !m.mic || !m.enabled { removeLocal() }
            return
        }
        if tap == nil {
            var kinds:[CGEventType] = [.leftMouseDown,.leftMouseUp,.leftMouseDragged,.rightMouseDown,.keyDown]
            if shortcuts.active != nil { kinds += [.flagsChanged,.keyUp] }
            let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
            if let t = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
                         eventsOfInterest:mask,callback:monitor,userInfo:Unmanaged.passUnretained(self).toOpaque()) {
                tap = t
                let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault,t,0)
                tapSource = source
                CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
                CGEvent.tapEnable(tap:t,enable:true)
                removeLocal()
                m.issue = ""
            } else if m.issue.isEmpty { m.issue = "Restart talpo to finish enabling Accessibility." }
        }
    }
    private func installLocal() {
        local = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp,.leftMouseDragged,.keyDown]) { [weak self] e in
            guard let self, let cg = e.cgEvent,
                 (e.window == self.window || self.capture || self.hold.origin != nil) else { return e }
            if e.type == .leftMouseDragged && self.capture && !self.released { return nil }
            return self.handle(cg.type,cg) ? e : nil
        }
    }
    private func removeLocal() {
        if let local { NSEvent.removeMonitor(local); self.local = nil }
    }
    private func uninstallTap() {
        if let tap { CGEvent.tapEnable(tap:tap,enable:false); CFMachPortInvalidate(tap) }
        if let source = tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        tap = nil; tapSource = nil
        shortcut = ShortcutHold()
    }

    private func handleShortcut(_ kind:CGEventType,_ event:CGEvent) -> Bool {
        let code = CGKeyCode(truncatingIfNeeded:event.getIntegerValueField(.keyboardEventKeycode))
        let canStart = m.ready && !capture && !pending && hold.origin == nil && !swallowUntilUp &&
            !(m.settings && window.isKeyWindow && window.firstResponder is NSTextView)
        let result = shortcut.handle(kind,key:code,flags:event.flags,
            repeated:kind == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            allowed:canStart ? shortcuts.active : nil)
        switch result.action {
        case .start:
            // Leave the event tap before touching the audio device or the Keychain.
            // No timer. A release, cancellation or newer session invalidates this start.
            sequence += 1
            let id = sequence
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sequence == id, self.shortcut.active != nil else { return }
                guard !self.capture, self.m.ready, let format = self.format else { self.shortcut.stop(); return }
                self.activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep,.latencyCritical], reason:"Dictate with a keyboard shortcut")
                self.beginListening(format)
            }
        case .finish:
            if capture { endListening() }
        case .cancel:
            if capture { cancel(false) }
        case .none: break
        }
        return result.consume
    }

    // Keep this callback short. Match key codes only, never typed characters.
    func handle(_ kind: CGEventType,_ event:CGEvent) -> Bool {
        if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap:tap,enable:true) }
            shortcut = ShortcutHold()
            cancel(false)
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != syntheticTag else { return true }
        if m.recordingShortcut { return true }
        if shortcuts.active != nil, kind == .flagsChanged || kind == .keyDown || kind == .keyUp {
            if handleShortcut(kind,event) { return false }
        }
        switch kind {
        case .leftMouseDown:
            if let binding = shortcut.active {
                if binding.single { cancel(false) } // ordinary Option-click / modified drag
                return true
            }
            if pending { cancel(false); return true }
            let plain = event.flags.intersection([.maskCommand,.maskControl,.maskAlternate,.maskShift]).isEmpty
            if capture {
                guard released, ready else { return true }
                invalidateClick()
                // Leave both mouse events untouched so the user places the caret.
                if plain {
                    selected = hover
                    if case .editor(let t) = selected, t.bounds?.contains(event.location) == false { selected = nil }
                    click.down(event.location)
                }
                return true
            }
            swallowUntilUp = false
            disarm()
            guard plain, event.getIntegerValueField(.mouseEventClickState) <= 1 else { return true }
            // The event and systemUptime use the same monotonic time base.
            let received = now
            let pressed = Double(event.timestamp) / 1_000_000_000
            hold.down(event.location,at:pressed > 0 ? min(pressed,received) : received)
            activity = ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep,.latencyCritical], reason:"Track a long press and follow the pointer")
            scheduleTrigger()
            let ring = Timer(timeInterval:1.0/60,repeats:true) { [weak self] _ in self?.updateHold() }
            ring.fireDate = Date(timeIntervalSinceNow:max(0,hold.remaining(now)-DropConfig.hold+DropConfig.ringDelay))
            ringTimer = ring
            RunLoop.main.add(ring,forMode:.common)
        case .leftMouseDragged:
            if shortcut.active != nil { return true }
            if capture && released {
                click.move(event.location)
            } else if capture || swallowUntilUp {
                event.type = .mouseMoved
            } else if hold.origin != nil {
                hold.moved(event.location)
                if hold.origin == nil { disarm() }
            }
        case .leftMouseUp:
            if shortcut.active != nil { return true }
            disarm()
            swallowUntilUp = false
            if capture && !released {
                endListening()
            } else if capture, ready, let p = click.up(event.location) {
                if let selected { confirm(selected,at:p) }
                else { checkQuickClick(at:p) }
                selected = nil
            } else { selected = nil }
        case .keyDown,.rightMouseDown:
            disarm()
            let esc = kind == .keyDown && event.getIntegerValueField(.keyboardEventKeycode) == 53
            if pending { cancel(false); return !esc }
            if (capture || shortcut.active != nil) && (esc || kind == .rightMouseDown) {
                let wasHolding = !released && shortcut.active == nil
                cancel(esc)
                swallowUntilUp = wasHolding
                return !esc
            }
            if capture && released { invalidateClick() }
        default: break
        }
        return true
    }
    // A separate deadline keeps activation independent of the next animation frame.
    private func scheduleTrigger() {
        let timer = Timer(fire:Date(timeIntervalSinceNow:hold.remaining(now)),interval:0,repeats:false) {
            [weak self] _ in self?.trigger()
        }
        armTimer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    private func updateHold() {
        guard let progress = hold.progress(now) else { return }
        if progress >= 1 { trigger(); return }
        guard CGEventSource.buttonState(.hidSystemState,button:.left),
              m.enabled, m.mic, let format else { disarm(); return }
        hud.countdown(progress)
        // Only prepare the language model here. No audio device or network.
        if primed == nil && progress >= 0.2 {
            let voice = Voice(format:format,language:language)
            primed = voice
            voice.prewarm()
        }
    }
    private func disarm() {
        hold.reset(); armTimer?.invalidate(); armTimer = nil
        ringTimer?.invalidate(); ringTimer = nil
        primed?.cancel(); primed = nil
        if !capture { hud.cancelCountdown() }
        if !capture || released, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }
    private func trigger() {
        guard hold.origin != nil else { return }
        guard hold.due(now) else { scheduleTrigger(); return }
        guard CGEventSource.buttonState(.hidSystemState,button:.left),
              m.enabled, m.mic, let format else { disarm(); return }
        if let p = CGEvent(source:nil)?.location { hold.moved(p) }
        guard hold.origin != nil else { disarm(); return }
        beginListening(format)
    }
    private func beginListening(_ format:AVAudioFormat) {
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized else {
            shortcut.stop()
            disarm()
            hud.toast(VoiceError.permission.localizedDescription)
            return
        }
        let warmed = primed
        primed = nil
        capture = true
        disarm()
        sequence += 1
        let id = sequence
        started = now
        value = ""
        released = false
        finishing = false
        ready = false
        timedOut = false
        audioStatus = CaptureStatus()
        showCapture()
        updateIcon()
        let voice = warmed ?? Voice(format:format,language:language)
        fallback = nil
        clip = m.cloud ? Clip() : nil
        // Capture the chosen provider at press time. No local clip may be
        // repurposed for a network request, even if settings change mid-press.
        localClip = Voice.usesAppleSpeech && m.provider == .local && language == .mandarin && format.sampleRate == 16000
            && format.channelCount == 1 && format.commonFormat == .pcmFormatInt16 ? Clip() : nil
        localResult = nil
        voice.clip = localClip ?? clip
        voice.vocabulary = CloudSetup.vocabulary(m.localTerms)
        streamingText = ""
        localDone = false
        if m.provider == .qwen && m.hasQwen {
            if format.sampleRate == 16000, format.channelCount == 1, format.commonFormat == .pcmFormatInt16,
               let key = Vault.read(Provider.qwen.rawValue),
               let stream = Realtime(host:m.workspace,key:key,terms:CloudSetup.vocabulary(m.hotwords)) {
                live = stream
                voice.realtime = stream
                stream.partial = { [weak self] text in
                    guard let self, self.sequence == id, self.live != nil, !self.ready,
                          self.streamingText != text else { return }
                    self.streamingText = text
                    if !self.released && !self.finishing { self.showCapture() }
                }
                stream.result = { [weak self] text,error in
                    guard let self, self.sequence == id, self.live != nil, !self.ready else { return }
                    self.live = nil
                    if let text, !text.isEmpty {
                        self.value = text
                        self.m.cloudMessage = ""
                        self.session?.cancel()
                        self.session = nil
                        self.markReady()
                    } else {
                        self.m.cloudMessage = error ?? "Qwen unavailable"
                        self.fallback = self.m.cloudMessage + " · Using local text"
                        self.streamingText = ""
                        if self.localDone { self.freeze() }
                        else if !self.finishing && !self.released { self.showCapture() }
                    }
                }
            } else {
                m.cloudMessage = "Check Qwen settings · Using local text"
                fallback = m.cloudMessage
            }
        }
        session = voice
        voice.onText = { [weak self] text in
            guard let self, self.sequence == id, !self.ready, !text.isEmpty, text != self.value else { return }
            self.value = text
            if !self.streamingText.isEmpty || self.finishing { return }
            if !self.released { self.showCapture() }
        }
        voice.onEnd = { [weak self] error in
            guard let self, self.sequence == id, !self.ready else { return }
            if let voice = self.session { self.audioStatus = voice.captured }
            self.session = nil
            self.localDone = true
            if let stream = self.live {
                self.finishing = true
                stream.finish()
                return
            }
            if error != nil, self.value.isEmpty, self.localJob == nil, self.localResult == nil {
                self.fail(self.audioStatus.heardSignal ? "Transcription failed. Try again." : self.audioStatus.emptyMessage())
                return
            }
            self.freeze()
        }
        do {
            try voice.start()
            live?.start()
            startTracking()
        } catch { fail("Microphone unavailable. Check Sound settings.") }
    }
    private func showCapture() {
        guard capture, !released, !ready, !finishing else { return }
        let text = streamingText.isEmpty ? value : streamingText
        switch audioStatus.phase {
        case .starting: hud.show(.finish,"Starting mic…")
        case .reconnecting: hud.show(.finish,"Reconnecting mic…")
        case .waiting where text.isEmpty: hud.show(.finish,"Speak now…")
        case .listening, .waiting: hud.show(.record,"Listening…",text)
        case .failed: break
        }
    }

    private func checkMicrophone() {
        guard let session, !ready && !finishing else { return }
        let previous = audioStatus
        audioStatus = session.pollInput()
        if case .failed(let reason) = audioStatus.phase {
            if audioStatus.heardSignal {
                // Keep whatever was captured before the disconnect.
                endListening()
            } else { fail(reason.localizedDescription) }
            return
        }
        if audioStatus.phase != previous.phase {
            updateIcon()
            showCapture()
        }
        if audioStatus.frames != previous.frames { hud.level(audioStatus.level) }
    }

    private func startTracking() {
        // Let Codex publish its web controls while we listen, before the
        // first hover or the first click on a recalled transcript.
        if m.access, let front = NSWorkspace.shared.frontmostApplication,
           let bundle = front.bundleIdentifier, bundle == "com.openai.codex" {
            let pid = front.processIdentifier
            probes.async { DropTarget.prepareWebEditor(process:pid,bundle:bundle) }
        }
        clock?.invalidate()
        let t = Timer(timeInterval:1.0/60,repeats:true) { [weak self] _ in self?.tick() }
        clock = t
        RunLoop.main.add(t,forMode:.common)
    }
    private func tick() {
        guard capture else { return }
        hud.move()
        if !released {
            // Reconcile a lost release across app switches and secure input.
            if now-started > 0.3 && !triggerIsDown() {
                endListening()
            } else { checkMicrophone() }
        } else if ready && !pending {
            track(NSEvent.mouseLocation)
        }
    }

    private func triggerIsDown() -> Bool {
        guard let binding = shortcut.active else {
            return CGEventSource.buttonState(.hidSystemState,button:.left)
        }
        return binding.isDown(CGEventSource.flagsState(.hidSystemState),
                              mainKeyDown:CGEventSource.keyState(.hidSystemState,key:binding.key))
    }

    private func endListening() {
        guard !released else { return }
        shortcut.stop()
        released = true
        disarm()
        // Seal synchronously on release, before any delayed device startup
        // or recognition completion can observe a still-open session.
        if let session {
            session.stopInput()
            audioStatus = session.captured
        }
        let id = sequence
        DispatchQueue.main.async { [weak self] in
            guard let self, self.sequence == id, self.capture else { return }
            self.updateIcon()
            if self.ready { self.track(NSEvent.mouseLocation) }
        }
        guard !finishing && !ready else { return }
        finishing = true
        if !audioStatus.heardSignal && value.isEmpty && streamingText.isEmpty {
            fail(audioStatus.emptyMessage())
            return
        }
        if let audio = localClip?.takePCM() { refine(audio) }
        localClip = nil
        live?.finish()
        hud.show(.finish,"Finishing…",live == nil ? value : streamingText)
        // A cold on-device model can still be preparing at release. Keep
        // the fast preview path, but allow a first result to arrive later.
        // The offline engine may still be decoding a full window on an older CPU.
        let timeout:TimeInterval = Voice.usesAppleSpeech ? (value.isEmpty && audioStatus.heardSignal ? 10 : 2) : 30
        DispatchQueue.main.asyncAfter(deadline:.now()+timeout) { [weak self] in
            guard let self, self.sequence == id, self.finishing, self.remote == nil, !self.ready else { return }
            self.timedOut = true
            self.session?.cancel()
            self.session = nil
            self.live?.cancel()
            self.live = nil
            self.localDone = true
            self.freeze()
        }
    }
    private func refine(_ audio:Data) {
        let id = sequence
        let job = LocalASR.shared.recognize(audio,terms:CloudSetup.vocabulary(m.localTerms)) { [weak self] result in
            guard let self, self.sequence == id, self.localJob != nil, !self.ready else { return }
            self.localJob = nil
            self.localResult = result
            if self.localDone { self.freeze() }
        }
        localJob = job
        let timeout = min(7.0,(value.isEmpty ? 4.0 : 1.4)+Double(audio.count)/32000*0.06)
        DispatchQueue.main.asyncAfter(deadline:.now()+timeout) { [weak self] in
            guard let self,self.sequence == id, self.localJob === job else { return }
            job.cancel()
            self.localJob = nil
            if self.localDone { self.freeze() }
        }
    }
    private func freeze() {
        guard localJob == nil, !ready else { return }
        if let result = localResult {
            value = LocalASR.choose(result,preview:value)
            localResult = nil
        }
        guard !value.isEmpty else { fail(audioStatus.emptyMessage(timedOut:timedOut)); return }
        guard let audio = clip, m.cloud else { markReady(); return }
        clip = nil
        guard let wav = audio.take() else { useLocal("Recording too long"); return }
        guard let key = Vault.read() else { useLocal("Check Keychain"); return }
        finishing = true
        let id = sequence
        hud.show(.finish,"DeepSeek",value)
        remote = Task { @MainActor [weak self] in
            do {
                let text = try await SpeechService.recognize(wav,key:key)
                guard let self, self.sequence == id, !Task.isCancelled else { return }
                self.value = text
                self.m.cloudMessage = ""
                self.markReady()
            } catch {
                guard let self, self.sequence == id, !Task.isCancelled else { return }
                self.useLocal((error as? SpeechService.Failure)?.message ?? "Network timeout")
            }
        }
    }
    private func useLocal(_ reason:String) {
        fallback = reason + " · Using local text"
        m.cloudMessage = fallback ?? ""
        markReady()
    }
    private func markReady() {
        clip = nil
        remote = nil
        ready = true
        finishing = false
        history.save(value)
        hud.show(.ready,"",value)
        if released { track(NSEvent.mouseLocation) }
    }
    private func overTrial(_ location:CGPoint)->Bool {
        guard window.isVisible, !m.settings, let pad = m.padView, let host = pad.window,
              pad.bounds.contains(pad.convert(host.convertPoint(fromScreen:location),from:nil)) else { return false }
        return NSWindow.windowNumber(at:location,belowWindowWithWindowNumber:0) == host.windowNumber
    }
    private func setHover(_ destination:Destination?) {
        let changed = (hover == nil) != (destination == nil)
        hover = destination
        var pad = false
        if case .trial = destination { pad = true }
        if pad != m.overPad { m.overPad = pad }
        if changed { hud.show(.ready,"",value,overEditor:destination != nil) }
    }

    private func track(_ location:CGPoint) {
        let p = cocoaPoint(location)
        if overTrial(location) {
            setHover(.trial)
            return
        }
        switch hover {
        case .trial: setHover(nil)
        case .editor(let target):
            if let box = target.bounds {
                if !box.contains(p) { setHover(nil) }
            } else if hypot(p.x-target.point.x,p.y-target.point.y) > 5 { setHover(nil) }
        case nil: break
        }
        guard m.access, !probing, now-lastProbe >= (lastPoint == p ? 0.32 : 0.055) else { return }
        probing = true
        lastPoint = p
        lastProbe = now
        let id = sequence
        // AX requests to another application can stall. Only one probe at a time.
        probes.async { [weak self] in
            DropTarget.prepareWebEditor(at:p)
            let hit = DropTarget.at(p)
            DispatchQueue.main.async {
                guard let self else { return }
                self.probing = false
                guard self.sequence == id, self.capture, self.ready, self.released, !self.pending else { return }
                let here = NSEvent.mouseLocation
                guard !self.overTrial(here) else { return }
                let q = cocoaPoint(here)
                guard hypot(q.x-p.x,q.y-p.y) <= 5 || hit?.bounds?.contains(q) == true else { return }
                self.setHover(hit.map(Destination.editor))
            }
        }
    }

    private func invalidateClick() {
        attempt += 1
        selected = nil
        click = PasteClick()
        pending = false
    }

    // A real click can arrive before the next hover probe, especially when
    // an editor only exposes its text control after a user places the caret.
    private func checkQuickClick(at point:CGPoint) {
        let id = sequence, serial = attempt
        let deadline = DispatchTime.now() + 0.50
        func valid()->Bool {
            self.sequence == id && self.attempt == serial && self.capture &&
            self.ready && self.released && !self.pending
        }
        DispatchQueue.main.async {
            guard valid() else { return }
            let here = cocoaPoint(point)
            if self.overTrial(here) { self.confirm(.trial,at:point); return }
            guard self.m.access else { return }
            let number = NSWindow.windowNumber(at:here,belowWindowWithWindowNumber:0)
            guard number > 0 else { return }
            ClickProbe.resolve(on:self.clicks,until:deadline,valid:{
                valid() && self.m.access && number == NSWindow.windowNumber(at:here,belowWindowWithWindowNumber:0)
            },read:{ () -> Result<DropTarget,DropError> in
                DropTarget.prepareWebEditor(at:point)
                guard let target = DropTarget.at(point) else { return .failure(.focus) }
                return .success(target)
            },finish:{ result in
                if case .success(let target) = result { self.confirm(.editor(target),at:point) }
            })
        }
    }

    private func confirm(_ target:Destination,at point:CGPoint) {
        let id = sequence, serial = attempt
        // Consume a recognized click before waiting for the receiving app.
        // Neither focus failures nor slow callbacks can re-arm this transcript.
        pending = true
        hover = nil
        m.overPad = false
        clock?.invalidate()
        clock = nil
        hud.dismiss(into:cocoaPoint(point))
        func valid()->Bool { self.sequence == id && self.attempt == serial && self.pending }
        let deadline = DispatchTime.now() + 1.2
        DispatchQueue.main.asyncAfter(deadline:deadline) {
            if valid() { self.completePaste(error:.timeout) }
        }
        // Wait for the physical click to establish focus. Slow hover probes
        // cannot queue ahead of this click.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.065) {
            guard valid() else { return }
            switch target {
            case .trial:
                guard self.overTrial(cocoaPoint(point)) else { self.completePaste(error:.moved); return }
                self.completePaste(error:nil)
            case .editor(let candidate):
                ClickProbe.resolve(on:self.clicks,until:deadline,valid:valid,read:{
                    candidate.recheck(at:point)
                },finish:{ result in
                    guard self.m.access else { self.completePaste(error:.access); return }
                    switch result {
                    case .failure(let reason): self.completePaste(error:reason)
                    case .success(let current):
                        let error = current.insert(self.value,stillValid:{
                            valid() && self.m.access && DispatchTime.now() < deadline
                        })
                        if valid() { self.completePaste(error:error) }
                    }
                })
            }
        }
    }

    private func completePaste(error:DropError?) {
        guard pending else { return }
        m.recent = value
        cancel(false,keepExit:true)
        offerCopy = error != nil
        if let error { hud.toast(error.rawValue + " · Menu → Copy Transcript") }
        else if let fallback { hud.toast(fallback) }
    }

    private func fail(_ message:String) {
        let down = !released && shortcut.active == nil
        cancel(false)
        swallowUntilUp = down
        hud.toast(message)
    }
    private func cancel(_ feedback:Bool,keepExit:Bool = false) {
        sequence += 1
        capture = false; pending = false
        shortcut.stop()
        disarm()
        swallowUntilUp = false
        released = false; value = ""; ready = false; finishing = false
        live?.cancel(); live = nil; streamingText = ""; localDone = false
        remote?.cancel(); remote = nil; clip = nil
        localJob?.cancel(); localJob = nil; localClip = nil; localResult = nil
        invalidateClick()
        hover = nil; lastPoint = nil; lastProbe = -1
        if m.overPad { m.overPad = false }
        session?.cancel(); session = nil
        clock?.invalidate(); clock = nil
        updateIcon()
        if feedback { hud.toast("Canceled") } else if !keepExit { hud.hide() }
    }
}

private extension NSPopover {
    func presentUpdate<Content: View>(_ content: Content) {
        let host = NSHostingController(rootView: content.padding().fixedSize())
        contentViewController = host
        contentSize = host.view.fittingSize
    }
}
