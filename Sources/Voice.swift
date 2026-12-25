import Foundation
import AVFoundation
import Speech

enum VoiceError: LocalizedError {
    case missing, noInput, convert
    var errorDescription: String? {
        switch self {
        case .missing: return "Speech model unavailable."
        case .noInput: return "Check your microphone in Sound settings."
        case .convert: return "Audio conversion failed. Try again."
        }
    }
}

final class PCMBridge {
    private let converter: AVAudioConverter
    private let target: AVAudioFormat
    private let ratio: Double
    init(from:AVAudioFormat, to:AVAudioFormat) throws {
        guard let c = AVAudioConverter(from:from, to:to) else { throw VoiceError.convert }
        converter = c
        converter.primeMethod = .none
        target = to
        ratio = to.sampleRate / from.sampleRate
    }
    func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat:target, frameCapacity:cap) else { throw VoiceError.convert }
        var given = false
        var error: NSError?
        let result = converter.convert(to:out,error:&error) { _,flag in
            if given { flag.pointee = .noDataNow; return nil }
            flag.pointee = .haveData
            given = true
            return buffer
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

    private let engine = AVAudioEngine()
    private let stream: AsyncStream<AnalyzerInput>
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let module: any SpeechModule
    private var worker: Task<Void,Never>?
    private var tapped = false
    private var ended = false
    private let format: AVAudioFormat
    var clip: Clip?
    var realtime:Realtime?
    var vocabulary:[String] = []
    var onText: (String)->Void = { _ in }
    var onLevel: (Double)->Void = { _ in }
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
            let mic = engine.inputNode
            let source = mic.outputFormat(forBus:0)
            guard source.sampleRate > 0, source.channelCount > 0 else { throw VoiceError.noInput }
            let c = try PCMBridge(from:source,to:format)
            mic.installTap(onBus:0,bufferSize:2048,format:source) { [weak self, input, clip, realtime] b,_ in
                guard b.frameLength > 0 else { return }
                var level = 0.0
                if let samples = b.floatChannelData?[0] {
                    var sum: Float = 0
                    for i in 0..<Int(b.frameLength) { sum += samples[i]*samples[i] }
                    level = Double(sqrt(sum / Float(b.frameLength)))
                }
                do {
                    if let converted = try c.convert(b) {
                        clip?.append(converted)
                        if let realtime,let pcm = converted.int16ChannelData?[0] {
                            realtime.append(Data(bytes:pcm,count:Int(converted.frameLength)*2))
                        }
                        input.yield(AnalyzerInput(buffer:converted))
                    }
                    let measured = level
                    DispatchQueue.main.async { [weak self] in self?.onLevel(measured) }
                } catch {
                    DispatchQueue.main.async { [weak self] in self?.complete(error) }
                }
            }
            tapped = true
            engine.prepare()
            do { try engine.start() } catch { stopInput(); throw error }
        }
        worker = Task { @MainActor [weak self, analyzer, module, stream] in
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
        if tapped {
            tapped = false
            engine.stop()
            engine.inputNode.removeTap(onBus:0)
        }
        input.finish()
    }
    func cancel() {
        ended = true
        stopInput()
        worker?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
