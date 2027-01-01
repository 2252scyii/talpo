import Foundation
import AVFoundation
import Speech
import CoreAudio

enum VoiceError: LocalizedError, Equatable {
    case missing, noInput, convert, permission, interrupted
    var errorDescription: String? {
        switch self {
        case .missing: return "Speech model unavailable."
        case .noInput: return "No mic input. Check Sound → Input."
        case .permission: return "Allow talpo in Privacy & Security → Microphone."
        case .interrupted: return "Mic disconnected. Check Sound → Input."
        case .convert: return "Audio conversion failed. Try again."
        }
    }
}

// Measure the audio delivered to Speech, not a particular hardware channel.
// A stereo interface often has a single mic plugged into input 2.
enum AudioSamples {
    static func rms(_ buffer: AVAudioPCMBuffer, channel: Int = 0) -> Double {
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        func measure<T>(_ samples:UnsafeMutablePointer<T>, scale:Double, value:(T)->Double) -> Double {
            var sum = 0.0
            for i in 0..<count {
                let v = value(samples[i * buffer.stride])
                sum += v*v
            }
            return sqrt(sum / Double(count)) / scale
        }
        if let p = buffer.floatChannelData { return measure(p[channel],scale:1) { Double($0) } }
        if let p = buffer.int16ChannelData { return measure(p[channel],scale:32768) { Double($0) } }
        if let p = buffer.int32ChannelData { return measure(p[channel],scale:2147483648) { Double($0) } }
        return 0
    }

    // Selecting a real input also avoids cancelling opposite-phase pairs and
    // attenuating a quiet mic by averaging it with many empty inputs.
    static func mono(_ buffer:AVAudioPCMBuffer, format:AVAudioFormat) throws -> AVAudioPCMBuffer {
        let channels = Int(buffer.format.channelCount)
        var best = 0, energy = -1.0
        for channel in 0..<channels {
            let power = rms(buffer,channel:channel)
            if power > energy { best = channel; energy = power }
        }
        guard let out = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:buffer.frameLength) else {
            throw VoiceError.convert
        }
        out.frameLength = buffer.frameLength
        func copy<T>(_ src:UnsafeMutablePointer<T>,_ dst:UnsafeMutablePointer<T>) {
            for i in 0..<Int(buffer.frameLength) { dst[i] = src[i * buffer.stride] }
        }
        if let src = buffer.floatChannelData,let dst = out.floatChannelData { copy(src[best],dst[0]) }
        else if let src = buffer.int16ChannelData,let dst = out.int16ChannelData { copy(src[best],dst[0]) }
        else if let src = buffer.int32ChannelData,let dst = out.int32ChannelData { copy(src[best],dst[0]) }
        else { throw VoiceError.convert }
        return out
    }
}

final class PCMBridge {
    private let source: AVAudioFormat
    private let mono: AVAudioFormat?
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let ratio: Double
    init(from:AVAudioFormat, to:AVAudioFormat) throws {
        source = from
        if from.channelCount > 1 && to.channelCount == 1 {
            guard let single = AVAudioFormat(commonFormat:from.commonFormat,sampleRate:from.sampleRate,
                                             channels:1,interleaved:false) else { throw VoiceError.convert }
            mono = single
        } else { mono = nil }
        guard let c = AVAudioConverter(from:mono ?? from, to:to) else { throw VoiceError.convert }
        converter = c
        converter.primeMethod = .none
        target = to
        ratio = to.sampleRate / from.sampleRate
    }
    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0 else { return nil }
        guard buffer.format == source else { throw VoiceError.convert }
        let samples = try mono.map { try AudioSamples.mono(buffer,format:$0) } ?? buffer
        let cap = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat:target, frameCapacity:cap) else { throw VoiceError.convert }
        var given = false
        var error: NSError?
        let result = converter.convert(to:out,error:&error) { _,flag in
            if given { flag.pointee = .noDataNow; return nil }
            flag.pointee = .haveData
            given = true
            return samples
        }
        if let error { throw error }
        if result == .error { throw VoiceError.convert }
        return out.frameLength > 0 ? out : nil
    }
}

enum Language: String, CaseIterable {
    // Raw values are also the stored preferences used by earlier builds.
    case english = "English"
    case mandarin = "Mandarin"
    case japanese = "Japanese"
    case korean = "Korean"
    case spanish = "Spanish"
    case french = "French"
    case german = "German"
    case italian = "Italian"
    case portuguese = "Portuguese"

    static func preferred(in defaults: UserDefaults = .standard) -> Language {
        Language(rawValue: defaults.string(forKey: "dictation") ?? "") ?? .english
    }
    var locale: Locale {
        let id: String
        switch self {
        case .english: id = "en_US"
        case .mandarin: id = "zh_CN"
        case .japanese: id = "ja_JP"
        case .korean: id = "ko_KR"
        case .spanish: id = "es_ES"
        case .french: id = "fr_FR"
        case .german: id = "de_DE"
        case .italian: id = "it_IT"
        case .portuguese: id = "pt_BR"
        }
        return Locale(identifier: id)
    }
    func makeModule() -> any SpeechModule {
        if self == .mandarin {
            return SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        }
        return DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
    }

    // Make space for the next requested model when macOS limits app reservations.
    // Prefer keeping the default language and the Mandarin second-pass workflow.
    func reservationToRelease(_ locales: [Locale], limit: Int) -> Locale? {
        guard locales.count >= limit, !locales.contains(locale) else { return nil }
        return locales.first { $0 != Self.english.locale && $0 != Self.mandarin.locale } ?? locales.first
    }
}

final class Voice {
    static func prepare(_ language: Language = .english,
                        onDownload: @escaping @MainActor () -> Void = {}) async throws -> AVAudioFormat {
        let t = language.makeModule()
        try Task.checkCancellation()
        if let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[t]) { return format }
        guard await AssetInventory.status(forModules: [t]) != .unsupported else { throw VoiceError.missing }
        let reserved = await AssetInventory.reservedLocales
        try Task.checkCancellation()
        if let old = language.reservationToRelease(reserved, limit: AssetInventory.maximumReservedLocales) {
            await AssetInventory.release(reservedLocale: old)
        }
        try Task.checkCancellation()
        if let req = try await AssetInventory.assetInstallationRequest(supporting:[t]) {
            try Task.checkCancellation()
            await onDownload()
            try await req.downloadAndInstall()
        }
        try Task.checkCancellation()
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith:[t]) else { throw VoiceError.missing }
        return format
    }

    private var warmup: Task<Void,Never>?
    private var mic: Microphone?
    func prewarm() {
        guard warmup == nil, !ended else { return }
        warmup = Task { [analyzer, format] in
            // Preparation is an optimization. A cold start is still valid.
            try? await analyzer.prepareToAnalyze(in:format)
        }
    }
    private let stream: AsyncStream<AnalyzerInput>
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let module: any SpeechModule
    private var worker: Task<Void,Never>?
    private var ended = false
    private let format: AVAudioFormat
    var clip: Clip?
    var realtime:Realtime?
    var vocabulary:[String] = []
    var onText: (String)->Void = { _ in }
    private(set) var captured = CaptureStatus()
    func pollInput() -> CaptureStatus {
        if let mic { captured = mic.poll() }
        return captured
    }
    var onEnd: (Error?)->Void = { _ in }

    init(format: AVAudioFormat, language: Language = .english) {
        self.format = format
        module = language.makeModule()
        analyzer = SpeechAnalyzer(modules:[module])
        (stream,input) = AsyncStream.makeStream(of:AnalyzerInput.self)
    }
    func start(testFile: URL? = nil) throws {
        if let testFile {
            let f = try AVAudioFile(forReading:testFile)
            let c = try PCMBridge(from:f.processingFormat,to:format)
            while f.framePosition < f.length {
                let b = AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:1024)!
                try f.read(into:b)
                if let converted = try c.convert(b) {
                        clip?.append(converted)
                        if let realtime,let pcm = converted.int16ChannelData?[0] {
                            realtime.append(Data(bytes:pcm,count:Int(converted.frameLength)*2))
                        }
                        input.yield(AnalyzerInput(buffer:converted))
                    }
            }
            input.finish()
        } else {
            let capture = Microphone(format:format) { [input, clip, realtime] converted in
                clip?.append(converted)
                if let realtime,let pcm = converted.int16ChannelData?[0] {
                    realtime.append(Data(bytes:pcm,count:Int(converted.frameLength)*2))
                }
                input.yield(AnalyzerInput(buffer:converted))
            }
            mic = capture
            capture.start()
        }
        worker = Task { @MainActor [weak self, analyzer, module, stream, warmup] in
            // Input buffers can already queue while preparation completes.
            await warmup?.value
            guard !Task.isCancelled else { return }
            if let words = self?.vocabulary, !words.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings = [.general:words]
                try? await analyzer.setContext(context)
            }
            let reader = Task { @MainActor [weak self] in
                var words = Transcript()
                func add(_ part:any SpeechModuleResult,_ text:AttributedString) {
                    words.accept(start:part.range.start.seconds,end:part.range.end.seconds,
                                 value:String(text.characters),final:part.isFinal)
                    self?.onText(words.text)
                }
                if let t = module as? DictationTranscriber {
                    for try await part in t.results {
                        guard !Task.isCancelled else { return }
                        add(part,part.text)
                    }
                } else if let t = module as? SpeechTranscriber {
                    for try await part in t.results {
                        guard !Task.isCancelled else { return }
                        add(part,part.text)
                    }
                }
            }
            do {
                if let time = try await analyzer.analyzeSequence(stream) {
                    try await analyzer.finalizeAndFinish(through:time)
                } else { await analyzer.cancelAndFinishNow() }
                try await reader.value
                self?.complete(nil)
            } catch {
                reader.cancel()
                self?.complete(error)
            }
        }
    }
    private func complete(_ error: Error?) {
        guard !ended else { return }
        ended = true
        stopInput()
        onEnd(error)
    }
    func stopInput() {
        if let mic { captured = mic.stop() }
        mic = nil
        input.finish()
    }
    func cancel() {
        ended = true
        stopInput()
        warmup?.cancel()
        worker?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}

// "Listening" is a statement about what reached the recognizer. Engine.start()
// can succeed long before the first buffer, or without any buffers at all.
struct CaptureStatus {
    enum Phase: Equatable {
        case starting, waiting, listening, reconnecting, failed(VoiceError)
    }
    var phase: Phase = .starting
    var frames = 0
    var heardSignal = false
    var level = 0.0

    func emptyMessage(timedOut:Bool = false) -> String {
        if case .failed(let error) = phase { return error.localizedDescription }
        if phase == .reconnecting { return VoiceError.interrupted.localizedDescription }
        if frames == 0 { return "Mic was starting. Hold a little longer." }
        if !heardSignal { return "Mic is silent. Check mute and Sound → Input." }
        if timedOut { return "Transcription timed out. Try again." }
        return "Audio received. Check Dictation Language and retry."
    }
}

// One route per generation. Both Core Audio and AVAudioEngine can report the
// same switch. Never rebuild inside the engine's notification callback.
protocol AudioRoute: AnyObject {
    func open(target:AVAudioFormat, current:@escaping ()->Bool,
              receive:@escaping (AVAudioPCMBuffer)->Void, changed:@escaping (VoiceError)->Void) throws
    func close()
}

private final class SystemRoute: AudioRoute {
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultInputDevice,
        mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
    private var listener: AudioObjectPropertyListenerBlock?
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    func open(target:AVAudioFormat, current:@escaping ()->Bool,
              receive:@escaping (AVAudioPCMBuffer)->Void, changed:@escaping (VoiceError)->Void) throws {
        guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized else { throw VoiceError.permission }
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue:device))
        guard AudioObjectGetPropertyData(Self.system,&address,0,nil,&size,&device) == noErr,
              device != kAudioObjectUnknown else { throw VoiceError.noInput }
        let block:AudioObjectPropertyListenerBlock = { _,_ in changed(.interrupted) }
        if AudioObjectAddPropertyListenerBlock(Self.system,&address,.main,block) == noErr { listener = block }
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let hardware = node.inputFormat(forBus:0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else { throw VoiceError.noInput }
        let source = node.outputFormat(forBus:0)
        guard source.sampleRate > 0, source.channelCount > 0 else { throw VoiceError.noInput }
        let bridge = try PCMBridge(from:source,to:target)
        guard current() else { return }
        self.engine = engine
        observer = NotificationCenter.default.addObserver(forName:.AVAudioEngineConfigurationChange,
            object:engine,queue:nil) { _ in changed(.interrupted) }
        // Do not pin the bus to a stale format if hardware changes at startup.
        node.installTap(onBus:0,bufferSize:1024,format:nil) { buffer,_ in
            guard current(), buffer.frameLength > 0 else { return }
            guard buffer.format == source else { changed(.interrupted); return }
            do {
                if let output = try bridge.convert(buffer) { receive(output) }
            } catch { changed(.convert) }
        }
        engine.prepare()
        guard current() else { return }
        try engine.start()
        var active = AudioDeviceID(kAudioObjectUnknown)
        if AudioObjectGetPropertyData(Self.system,&address,0,nil,&size,&active) == noErr, active != device {
            changed(.interrupted)
        }
    }

    func close() {
        if let listener { AudioObjectRemovePropertyListenerBlock(Self.system,&address,.main,listener) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        engine?.stop()
        engine?.inputNode.removeTap(onBus:0)
        engine = nil
    }
}

final class Microphone {
    private static let queue = DispatchQueue(label:"local.talpo.microphone",qos:.userInitiated)
    private let lock = NSLock()
    private let makeRoute: () -> AudioRoute
    private let clock: () -> TimeInterval
    private var route: AudioRoute? // Only accessed on queue.
    private let format: AVAudioFormat
    private let send: (AVAudioPCMBuffer)->Void
    private var stopped = false
    private var generation = 0
    private var status = CaptureStatus()
    private var began = 0.0
    private var firstFrame: TimeInterval?
    private var lastFrame: TimeInterval?
    private var lastSignal: TimeInterval?
    private var problem: VoiceError?
    private var retries = 0
    private var retriedSilence = false

    init(format:AVAudioFormat, makeRoute:@escaping () -> AudioRoute = { SystemRoute() },
         clock:@escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         send:@escaping (AVAudioPCMBuffer)->Void) {
        self.format = format
        self.makeRoute = makeRoute
        self.clock = clock
        self.send = send
    }

    func start() {
        lock.withLock {
            guard !stopped, generation == 0 else { return }
            open(now:clock())
        }
    }

    // Called with lock held. A delayed open must not outlive the originating hold.
    private func open(now:TimeInterval) {
        generation += 1
        let token = generation
        began = now
        firstFrame = nil
        lastFrame = nil
        lastSignal = nil
        problem = nil
        status.level = 0
        status.phase = token == 1 ? .starting : .reconnecting
        // A Bluetooth route can disappear briefly before its replacement
        // becomes the default. Close promptly and let the new route settle.
        if token > 1 { closeRoute() }
        let delay:TimeInterval = retries == 0 ? 0 : (retries == 1 ? 0.18 : 0.45)
        Self.queue.asyncAfter(deadline:.now()+delay) { [self] in
            let current = { [weak self] in self?.accepts(token) == true }
            guard current() else { return }
            let device = makeRoute()
            route = device
            let changed: (VoiceError) -> Void = { [weak self] reason in
                guard let self else { return }
                self.lock.withLock {
                    if !self.stopped && self.generation == token { self.problem = reason }
                }
            }
            do {
                try device.open(target:format,current:current,receive:{ [weak self] buffer in
                    self?.accept(buffer,token:token)
                },changed:changed)
            } catch { changed(error as? VoiceError ?? .noInput) }
            if !current() { device.close(); route = nil }
        }
    }

    private func accepts(_ token:Int) -> Bool {
        lock.withLock { !stopped && token == generation && problem == nil }
    }

    private func accept(_ buffer:AVAudioPCMBuffer, token:Int) {
        guard buffer.frameLength > 0 else { return }
        let power = AudioSamples.rms(buffer)
        lock.withLock {
            guard !stopped, generation == token, problem == nil else { return }
            // Close and final clip extraction must never race an accepted frame.
            send(buffer)
            let now = clock()
            if firstFrame == nil { firstFrame = now }
            lastFrame = now
            status.frames += Int(buffer.frameLength)
            status.level = power
            if power > 0 {
                status.heardSignal = true
                lastSignal = now
            }
            status.phase = lastSignal.map { now - $0 < 1.5 } == true ? .listening : .waiting
            if now - began > 3, lastSignal != nil { retries = 0 }
        }
    }

    // Run from the existing UI clock, independent of a stalled prepare()/start().
    // Normal pauses never close the stream. Retry persistent digital zeros only
    // once before the first sound, and allow quiet audio through unfiltered.
    func poll() -> CaptureStatus {
        lock.withLock {
            guard !stopped else { return status }
            let now = clock()
            let gap = now - (lastFrame ?? began)
            let silent = retries == 0 && !status.heardSignal && !retriedSilence
                && firstFrame.map { now - $0 > 1.8 } == true
            if problem != nil || gap > (retries == 0 ? 1.8 : 3.0) || silent {
                let transient = problem == .interrupted || problem == .noInput
                if retries < (transient ? 2 : 1) && problem != .permission {
                    if silent { retriedSilence = true }
                    retries += 1
                    open(now:now)
                } else {
                    status.phase = .failed(problem ?? (status.frames == 0 ? .noInput : .interrupted))
                    stopped = true
                    closeRoute()
                }
            } else if gap > 0.65 && lastFrame != nil {
                status.phase = .reconnecting
            }
            return status
        }
    }

    private func closeRoute() {
        Self.queue.async { [self] in route?.close(); route = nil }
    }

    @discardableResult func stop() -> CaptureStatus {
        lock.withLock {
            if !stopped {
                if let problem { status.phase = .failed(problem) }
                stopped = true
                closeRoute()
            }
            return status
        }
    }
}
