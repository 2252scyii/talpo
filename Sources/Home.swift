import SwiftUI
import AppKit

enum Provider:String, CaseIterable {
    case local = "Local", deep = "DeepSeek", qwen = "Qwen Live"
}
final class Model: ObservableObject {
    @Published var mic = false
    @Published var micWaiting = false
    @Published var micDenied = false
    @Published var guidance = ""
    @Published var reveal = false
    var revealApp = { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
    var restart = {}
    @Published var access = false
    @Published var enabled = true
    @Published var shortcutEnabled = false
    @Published var shortcutLabel = ""
    @Published var recordingShortcut = false
    @Published var shortcutHint = ""
    var setShortcutEnabled: (Bool) -> Void = { _ in }
    var recordShortcut = {}
    var cancelShortcut = {}
    var clearShortcut = {}
    @Published var engine = "Preparing dictation…"
    @Published var loaded = false
    @Published var localEnhanced = false
    @Published var retry = false
    @Published var recent = ""
    @Published var copied = false
    @Published var issue = ""
    @Published var settings = false
    @Published var overPad = false
    @Published var provider = Provider(rawValue:UserDefaults.standard.string(forKey:"provider") ?? "") ??
        (UserDefaults.standard.bool(forKey:"asrEnabled") ? .deep : .local) {
        didSet { UserDefaults.standard.set(provider.rawValue,forKey:"provider") }
    }
    @Published var editing:Provider = .local
    @Published var hasDeep = UserDefaults.standard.bool(forKey:"keySaved")
    @Published var hasQwen = UserDefaults.standard.bool(forKey:"qwenSaved")
    @Published var workspace = UserDefaults.standard.string(forKey:"workspace") ?? ""
    @Published var hotwords = UserDefaults.standard.string(forKey:"qwenTerms") ?? "talpo, Figma, GitHub, DeepSeek, Codex"
    @Published var localTerms = UserDefaults.standard.string(forKey:"localTerms") ?? "talpo, Figma, GitHub, DeepSeek, Codex, ChatGPT, UI, API, 飞书, 交互动效, 原型图, 语音转文字, 需求评审"
    @Published var cloudMessage = ""
    var hasKey:Bool { editing == .deep ? hasDeep : editing == .qwen && hasQwen }
    var cloud:Bool { provider == .deep && hasDeep }
    func openSettings() {
        editing = provider
        settings = true
    }
    func store(_ value:String,host:String,terms:String) -> Bool {
        if editing == .qwen && CloudSetup.host(host) == nil {
            cloudMessage = "Enter a Beijing workspace ID or a valid Model Studio base URL."
            return false
        }
        let key = value.trimmingCharacters(in:.whitespacesAndNewlines)
        if editing != .local && (!hasKey || !key.isEmpty) {
            guard key.count >= 8, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
                cloudMessage = "Enter a valid API key."
                return false
            }
            guard Vault.save(key,provider:editing.rawValue) else { cloudMessage = "Couldn’t save to Keychain."; return false }
            if editing == .qwen { hasQwen = true } else { hasDeep = true }
            UserDefaults.standard.set(true,forKey:editing == .qwen ? "qwenSaved" : "keySaved")
        }
        if editing == .qwen {
            workspace = host.trimmingCharacters(in:.whitespacesAndNewlines)
            hotwords = terms
            UserDefaults.standard.set(workspace,forKey:"workspace")
            UserDefaults.standard.set(hotwords,forKey:"qwenTerms")
        } else if editing == .local {
            localTerms = terms
            UserDefaults.standard.set(localTerms,forKey:"localTerms")
        }
        cloudMessage = ""
        provider = editing
        return true
    }
    func erase() {
        if provider == editing { provider = .local }
        guard Vault.remove(editing.rawValue) else { cloudMessage = "Couldn’t delete the key."; return }
        if editing == .qwen { hasQwen = false } else { hasDeep = false }
        cloudMessage = ""
        UserDefaults.standard.removeObject(forKey:editing == .qwen ? "qwenSaved" : "keySaved")
    }
    weak var padView: NSView?
    var requestMic = {}
    var requestAccess = {}
    var prepare = {}
    var close = {}
    var toggle = {}
    var copy = {}
    var ready:Bool { mic && access && loaded && enabled && issue.isEmpty }
}

struct PadMarker: NSViewRepresentable {
    let model:Model
    func makeNSView(context:Context)->NSView {
        let view = NSView()
        model.padView = view
        return view
    }
    func updateNSView(_ nsView:NSView,context:Context) {}
}

struct Home: View {
    @ObservedObject var m: Model
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var key = ""
    @State private var host = ""
    @State private var terms = ""
    private var motion:Animation? { reduceMotion ? nil : .easeOut(duration:0.16) }
    private var white: Color { scheme == .dark ? Color(white:0.105) : .white }
    private var black: Color { scheme == .dark ? .white : Color(white:0.075) }
    private var subtle: Color { scheme == .dark ? Color(white:0.71) : Color(white:0.35) }
    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            if m.settings {
                preferences.transition(.opacity)
            } else {
                main.transition(.opacity)
            }
        }
        .animation(motion,value:m.settings)
        .buttonStyle(.plain).foregroundStyle(black)
        .padding(.horizontal,22).padding(.top,21).padding(.bottom,22)
        .frame(width:328)
        .background(white)
        .environment(\.locale,Locale(identifier:"en_US"))
        .tint(black)
        .onChange(of:m.settings) { active in
            if !active && m.recordingShortcut { m.cancelShortcut() }
            resetFields()
        }
        .onChange(of:m.editing) { _ in resetFields() }
    }
    private var main: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Image(nsImage: scheme == .dark ? TalpoArt.whiteLogo : TalpoArt.logo)
                    .renderingMode(.original).resizable().scaledToFit()
                    .frame(width: 98, height: 28)
                    .accessibilityLabel("talpo")
                Spacer()
                Button { m.openSettings() } label: {
                    Image(systemName:"slider.horizontal.3").font(.system(size:14,weight:.medium))
                        .frame(width:24,height:24).foregroundStyle(subtle).contentShape(Rectangle())
                }.help("Transcription Setting").accessibilityLabel("Transcription Setting")
                Button(action:m.close) {
                    Image(systemName:"xmark").font(.system(size:13,weight:.medium))
                        .frame(width:22,height:24).foregroundStyle(subtle).contentShape(Rectangle())
                }.help("Close window and keep talpo in the menu bar")
            }
            Text(m.enabled ? "\(DropConfig.holdHint) to speak. Release, then click a text field to paste." : "Disabled")
                .font(.system(size:14)).foregroundStyle(subtle).fixedSize(horizontal:false,vertical:true).lineSpacing(2).padding(.top,9)
            if !m.enabled {
                action("Enable",m.toggle,true).padding(.top,17)
            } else {
                if !m.mic || !m.access {
                    HStack(spacing:10) {
                        if !m.mic {
                            action(m.micWaiting ? "Waiting…" : (m.micDenied ? "Mic Settings" : "Allow Mic"),m.requestMic,true)
                                .disabled(m.micWaiting)
                        }
                        if !m.access { action("Accessibility ↗",m.requestAccess,m.mic) }
                    }.padding(.top,16)
                }
                if !m.guidance.isEmpty {
                    VStack(alignment:.leading,spacing:6) {
                        Text(m.guidance).foregroundStyle(subtle).fixedSize(horizontal:false,vertical:true).lineSpacing(2)
                        if m.reveal {
                            Button("Show talpo in Finder",action:m.revealApp).fontWeight(.medium)
                        }
                    }.font(.system(size:12)).padding(.top,11)
                }
                if !m.issue.isEmpty || !m.loaded {
                    HStack {
                        Text(m.issue.isEmpty ? m.engine : m.issue).fixedSize(horizontal:false,vertical:true)
                        if m.retry { Button("Retry",action:m.prepare).fontWeight(.semibold) }
                        if !m.issue.isEmpty { Button("Restart",action:m.restart).fontWeight(.semibold) }
                    }.font(.system(size:13)).padding(.top,14)
                }
            }
            if m.mic && m.enabled && m.loaded {
                HStack(spacing:10) {
                    if m.recent.isEmpty {
                        Text("Try pasting here").foregroundStyle(subtle).frame(maxWidth:.infinity,alignment:.center)
                    } else {
                        Text(m.recent).lineLimit(3).frame(maxWidth:.infinity,alignment:.leading)
                            .contentShape(Rectangle()).onDrag { NSItemProvider(object:m.recent as NSString) }
                            .help("Drag the full transcript")
                        Button(action:m.copy) {
                            Image(systemName:m.copied ? "checkmark" : "doc.on.doc").frame(width:24,height:24)
                        }.help("Copy transcript")
                    }
                }.font(.system(size:13)).padding(.horizontal,12).padding(.vertical,10)
                 .frame(minHeight:48)
                 .background(black.opacity(m.overPad ? 0.13 : 0.05),in:RoundedRectangle(cornerRadius:10))
                 .overlay(RoundedRectangle(cornerRadius:10).stroke(black.opacity(m.overPad ? 0.65 : 0),lineWidth:1))
                 .animation(motion,value:m.overPad)
                 .animation(motion,value:m.recent)
                 .animation(motion,value:m.copied)
                 .background(PadMarker(model:m)).padding(.top,16)
            }
        }
    }
    private var note:String {
        switch m.editing {
        case .local:
            if !Voice.usesAppleSpeech { return "SenseVoice dictation. Audio stays on this Mac." }
            return m.localEnhanced
            ? "Apple live preview · SenseVoice final text. Audio stays on this Mac."
            : "Apple dictation. Audio stays on this Mac."
        case .deep: return "Preview locally. Send the recording to DeepSeek when you stop. Usage charges apply."
        case .qwen: return "Stream audio and vocabulary to Alibaba Cloud as you speak. Usage charges apply."
        }
    }
    private var preferences: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:8) {
                Button { m.settings = false } label: {
                    Image(systemName:"chevron.left").font(.system(size:14,weight:.semibold))
                        .frame(width:20,height:24).contentShape(Rectangle())
                }.help("Back").keyboardShortcut(m.recordingShortcut ? nil : .cancelAction)
                Text("Transcription Setting").font(.system(size:15,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.88)
                Spacer()
                Text(m.provider.rawValue + " active").font(.system(size:11)).foregroundStyle(subtle).fixedSize()
            }
            HStack(spacing:2) {
                ForEach(Provider.allCases,id: \.self) { mode in
                    Button { m.editing = mode; m.cloudMessage = "" } label:{
                        Text(mode.rawValue).font(.system(size:12,weight:.medium)).lineLimit(1)
                            .frame(maxWidth:.infinity).frame(height:28)
                            .background(m.editing == mode ? white : .clear,in:RoundedRectangle(cornerRadius:6))
                            .contentShape(Rectangle())
                    }
                }
            }.padding(3).background(black.opacity(0.075),in:RoundedRectangle(cornerRadius:9)).padding(.top,14)
            Text(note).font(.system(size:13)).foregroundStyle(subtle)
                .fixedSize(horizontal:false,vertical:true).lineSpacing(2).padding(.top,12)
            if m.editing == .qwen {
                field("Beijing workspace ID or base URL",$host)
            }
            if m.editing != .local {
                SecureField(m.hasKey ? "Key saved · Enter to replace" : (m.editing == .qwen ? "Alibaba Cloud API key" : "DeepSeek API key"),text:$key)
                    .textFieldStyle(.plain).font(.system(size:13))
                    .disabled(m.recordingShortcut)
                    .padding(.horizontal,11).frame(height:36)
                    .background(black.opacity(0.06),in:RoundedRectangle(cornerRadius:9)).padding(.top,9)
            }
            if m.editing != .deep {
                Text("Vocabulary").font(.system(size:12,weight:.medium)).padding(.top,14)
                field("Separate names with commas",$terms)
            }
            if !m.cloudMessage.isEmpty {
                Text(m.cloudMessage).font(.system(size:12)).foregroundStyle(subtle).padding(.top,7).fixedSize(horizontal:false,vertical:true)
            }
            HStack(spacing:10) {
                if m.hasKey {
                    Button("Delete key") { m.erase(); key = "" }
                        .font(.system(size:13)).foregroundStyle(subtle).padding(.horizontal,6)
                }
                action(m.editing == .local ? (m.provider == .local ? "Save" : "Use on-device only") : "Save and enable", {
                    if m.store(key,host:host,terms:terms) { m.settings = false }
                },true)
            }.padding(.top,14).disabled(m.recordingShortcut)
            Divider().padding(.vertical,13)
            shortcutSettings
        }.onAppear { resetFields() }
    }
    private var shortcutHint: String {
        if !m.shortcutHint.isEmpty { return m.shortcutHint }
        if m.recordingShortcut { return "Press Esc to cancel." }
        if m.shortcutLabel.isEmpty { return "Try Right Option, Fn, or a key combination." }
        if m.provider == .qwen && m.hasQwen { return "Qwen streams as soon as you press. Choose a dedicated combination." }
        if m.shortcutLabel == "Fn" { return "In System Settings → Keyboard, set Globe to “Do Nothing”." }
        return "Hold to speak. Release, then click to paste."
    }
    private var shortcutSettings: some View {
        VStack(alignment:.leading,spacing:8) {
            Toggle(isOn:Binding(get:{ m.shortcutEnabled },set:m.setShortcutEnabled)) {
                Text("Keyboard Shortcut").font(.system(size:13,weight:.medium))
                    .frame(maxWidth:.infinity,alignment:.leading)
            }.toggleStyle(.switch).controlSize(.small)
            if m.shortcutEnabled {
                HStack(spacing:12) {
                    if m.recordingShortcut {
                        Text("Press a shortcut…").font(.system(size:13,weight:.medium))
                            .foregroundStyle(white)
                            .frame(maxWidth:.infinity).frame(height:36)
                            .background(black,in:RoundedRectangle(cornerRadius:9))
                        Button("Cancel",action:m.cancelShortcut).fixedSize().keyboardShortcut(.cancelAction)
                    } else {
                        let label = m.shortcutLabel.isEmpty ? "Record Shortcut…" : m.shortcutLabel
                        action(label,m.recordShortcut,false)
                            .lineLimit(1).minimumScaleFactor(0.82)
                            .help(m.shortcutLabel.isEmpty ? "Record shortcut" : "Change shortcut")
                        if !m.shortcutLabel.isEmpty {
                            Button("Clear",action:m.clearShortcut).fixedSize()
                        }
                    }
                }.font(.system(size:13))
                if m.access || m.recordingShortcut || !m.shortcutHint.isEmpty {
                    Text(shortcutHint).font(.system(size:12)).foregroundStyle(subtle)
                        .fixedSize(horizontal:false,vertical:true)
                }
                if !m.access && !m.recordingShortcut {
                    Button("Allow talpo in Accessibility ↗",action:m.requestAccess)
                        .font(.system(size:12,weight:.medium))
                }
            }
        }
    }
    private func resetFields() {
        key = ""
        host = m.workspace
        terms = m.editing == .qwen ? m.hotwords : m.localTerms
    }
    private func field(_ label:String,_ value:Binding<String>)->some View {
        TextField(label,text:value).textFieldStyle(.plain).font(.system(size:13)).autocorrectionDisabled()
            .disabled(m.recordingShortcut)
            .padding(.horizontal,11).frame(height:36)
            .background(black.opacity(0.06),in:RoundedRectangle(cornerRadius:9)).padding(.top,9)
    }
    func action(_ title:String,_ run:@escaping ()->Void,_ primary:Bool)->some View {
        Button(action:run) {
            Text(title).font(.system(size:13,weight:.medium))
                .foregroundStyle(primary ? white : black)
                .frame(maxWidth:.infinity).frame(height:36)
                .background(primary ? black : black.opacity(0.065),in:RoundedRectangle(cornerRadius:9))
                .contentShape(Rectangle())
        }
    }
}
