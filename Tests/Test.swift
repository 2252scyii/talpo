import AppKit
import AVFoundation

@main struct Test {
    @MainActor static func main() async throws {
        let domain = "ws-demo.cn-beijing.maas.aliyuncs.com"
        precondition(CloudSetup.host("ws-demo") == domain)
        precondition(CloudSetup.host("https://"+domain+"/compatible-mode/v1") == domain)
        precondition(CloudSetup.host("https://"+domain+".other.org/") == nil)
        precondition(CloudSetup.host("wss://name@"+domain) == nil)
        var live = LiveWords()
        func response(_ index:Int,_ text:String,_ end:Bool) throws -> LiveWords.Change {
            let item:[String:Any] = ["sentence_id":index,"text":text,"sentence_end":end]
            let obj:[String:Any] = ["header":["task_id":"test","event":"result-generated"],"payload":["output":["sentence":item]]]
            return try live.event(JSONSerialization.data(withJSONObject:obj),id:"test")
        }
        let last = Data(#"{"header":{"task_id":"test","event":"task-finished"}}"#.utf8)
        _ = try response(1,"Open the",false)
        _ = try response(1,"Open Figma.",true)
        _ = try response(1,"Open Sigma.",false)
        _ = try response(0,"ignore",false)
        _ = try response(2,"Then drop",false)
        precondition(live.text == "Open Figma. Then drop")
        do { _ = try live.event(last,id:"test"); fatalError("Accepted stale partial") }
        catch is SpeechService.Failure {}
        _ = try response(2,"Then drop it.",true)
        let final = try live.event(last,id:"test")
        precondition(final == .done("Open Figma. Then drop it."))
        print("Streaming host, revision and finalization checks passed")
        var h = Hold()
        h.down(.zero,at:1)
        precondition(h.progress(1.1) == nil && h.progress(1.75) == 0.5)
        precondition(h.progress(2.5) == 1 && h.remaining(2.25) == 0.25)
        h.moved(CGPoint(x:5,y:3))
        precondition(!h.due(2.499) && h.due(2.5))
        h.moved(CGPoint(x:25,y:0))
        precondition(!h.due(5) && h.progress(5) == nil)
        var t = Transcript()
        t.accept(start:0,end:1,value:"你",final:false)
        t.accept(start:0,end:2,value:"你好 ，",final:true)
        t.accept(start:2,end:3,value:"天气",final:false)
        t.accept(start:2,end:4,value:"世界 ！",final:true)
        precondition(t.text == "你好，世界！")
        var click = PasteClick()
        precondition(click.up(.zero) == nil)
        click.down(.zero)
        click.move(CGPoint(x:12,y:0))
        precondition(click.up(.zero) == nil)
        click.down(.zero)
        precondition(click.up(CGPoint(x:2,y:2)) == .zero)
        precondition(click.up(.zero) == nil)
        print("1.5-second hold, independent paste click, drag and text checks passed")
        let english = CommandLine.arguments.count > 2
        if !english { try checkCapture() }
        let lang: Language = english ? .english : .mandarin
        let format = try await Voice.prepare(lang)
        print("Testing",lang.rawValue,Voice.usesAppleSpeech ? "Apple" : "SenseVoice",format)
        if !Voice.usesAppleSpeech {
            let cancelled = Voice(format:format,language:lang)
            cancelled.onText = { _ in fatalError("Late preview after cancellation") }
            cancelled.onEnd = { _ in fatalError("Late completion after cancellation") }
            try cancelled.start(testFile:URL(fileURLWithPath:CommandLine.arguments[1]))
            cancelled.cancel()
        }
        let voice = Voice(format:format,language:lang)
        // Exercise both the warm hold and a cold fallback.
        if !english { voice.prewarm() }
        let clip = Clip()
        voice.clip = clip
        var text = ""
        var n = 0
        voice.onText = { text = $0; n += 1 }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void,Error>) in
            voice.onEnd = { error in
                if let error { c.resume(throwing:error) } else { c.resume() }
            }
            do { try voice.start(testFile: URL(fileURLWithPath:CommandLine.arguments[1])) } catch { c.resume(throwing:error) }
        }
        print(n,"updates",text)
        guard let wav = clip.take() else { fatalError("No audio") }
        precondition(wav.prefix(4) == Data("RIFF".utf8) && wav[8..<12] == Data("WAVE".utf8))
        precondition(wav[24] == 0x80 && wav[25] == 0x3e && wav[34] == 16)
        let request = SpeechService.request(wav,key:"TEST-ONLY")
        precondition(request.url?.absoluteString == "https://api.deepseek.com/v1/tools/asr")
        precondition(request.httpMethod == "POST" && request.httpBody?.range(of:wav) != nil)
        precondition(request.httpBody?.range(of:Data("name=\"file\"".utf8)) != nil)
        let response = try SpeechService.parse(Data(#"{"text":" 你好 ","duration_ms":1200}"#.utf8),status:200)
        precondition(response == "你好")
        for code in [200,400,401,402,403,408,413,429,503,504] {
            do {
                _ = try SpeechService.parse(Data(#"{"text":""}"#.utf8),status:code)
                fatalError("accepted failure")
            } catch is SpeechService.Failure {}
        }
        let overflow = Clip()
        let buffer = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:16000)!
        buffer.frameLength = 16000
        memset(buffer.int16ChannelData![0],0,32000)
        for _ in 0...120 { overflow.append(buffer) }
        precondition(overflow.take() == nil)
        print("DeepSeek ASR WAV/HTTP, fixture responses, failure and overflow checks passed")
        // The compatibility decoder batches audio into partial and final passes.
        precondition(n >= (Voice.usesAppleSpeech ? 3 : 1))
        precondition(english ? text.lowercased().contains("please put this text") : text.contains("你好") && text.contains("输入框"))
    }
}

// Exercise the real capture coordinator with deterministic audio, never a physical device.
private final class TestRoute: AudioRoute {
    let opened = DispatchSemaphore(value:0), closed = DispatchSemaphore(value:0)
    var gate: DispatchSemaphore?
    var error: VoiceError?
    var started = false
    var receive: ((AVAudioPCMBuffer)->Void)!
    var changed: ((VoiceError)->Void)!

    func open(target:AVAudioFormat, current:@escaping ()->Bool,
              receive:@escaping (AVAudioPCMBuffer)->Void, changed:@escaping (VoiceError)->Void) throws {
        self.receive = receive
        self.changed = changed
        opened.signal()
        if let error { throw error }
        if let gate { wait(gate) }
        started = current()
    }
    func close() { closed.signal() }
    func wait(_ signal:DispatchSemaphore) {
        precondition(signal.wait(timeout:.now()+5) == .success, "Audio route timed out")
    }
}

private func checkCapture() throws {
    let target = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:false)!
    // Fill the actual memory layout independently of the converter's channel stride.
    let cases: [(AVAudioCommonFormat,Int,Bool,Int)] = [
        (.pcmFormatFloat32,2,false,0), (.pcmFormatFloat32,2,false,1),
        (.pcmFormatFloat32,4,true,3), (.pcmFormatInt16,4,true,2), (.pcmFormatInt32,2,true,1)
    ]
    for (kind,count,packed,channel) in cases {
        let layout = AVAudioChannelLayout(layoutTag:count == 2 ? kAudioChannelLayoutTag_Stereo : kAudioChannelLayoutTag_Quadraphonic)!
        let source = AVAudioFormat(commonFormat:kind,sampleRate:48000,interleaved:packed,channelLayout:layout)
        let b = AVAudioPCMBuffer(pcmFormat:source,frameCapacity:4800)!
        b.frameLength = b.frameCapacity
        let buffers = UnsafeMutableAudioBufferListPointer(b.mutableAudioBufferList)
        for item in buffers { memset(item.mData!,0,Int(item.mDataByteSize)) }
        let data = buffers[packed ? 0 : channel].mData!
        for i in 0..<Int(b.frameLength) {
            let j = packed ? i * count + channel : i
            let x = sin(Double(i) * .pi / 48) * 0.5
            switch kind {
            case .pcmFormatFloat32: data.assumingMemoryBound(to:Float.self)[j] = Float(x)
            case .pcmFormatInt16: data.assumingMemoryBound(to:Int16.self)[j] = Int16(x * 32768)
            default: data.assumingMemoryBound(to:Int32.self)[j] = Int32(x * 2147483648)
            }
        }
        let bridge = try PCMBridge(from:source,to:target)
        let output = try bridge.convert(b)!
        precondition(output.format == target && AudioSamples.rms(output) > 0.30)
        do { _ = try bridge.convert(output); fatalError("Accepted a stale format") }
        catch VoiceError.convert {}
    }
    print("Left, right and interleaved multichannel capture converted to mono")

    func samples(_ value:Int16) -> AVAudioPCMBuffer {
        let b = AVAudioPCMBuffer(pcmFormat:target,frameCapacity:1600)!
        b.frameLength = b.frameCapacity
        b.int16ChannelData![0].update(repeating:value,count:Int(b.frameLength))
        return b
    }
    let silent = samples(0), quiet = samples(1)
    var now = 0.0, sent = 0
    func start(_ routes:TestRoute...) -> Microphone {
        now = 0
        sent = 0
        var next = routes.makeIterator()
        let mic = Microphone(format:target,makeRoute:{ next.next()! },clock:{ now }) { _ in sent += 1 }
        mic.start()
        routes[0].wait(routes[0].opened)
        return mic
    }
    do {
        let denied = TestRoute()
        denied.error = .permission
        let mic = start(denied)
        denied.wait(denied.closed)
        precondition(mic.poll().phase == .failed(.permission) && sent == 0)
    }
    do {
        let a = TestRoute(), b = TestRoute()
        let mic = start(a,b)
        a.receive(AVAudioPCMBuffer(pcmFormat:target,frameCapacity:1600)!)
        precondition(mic.poll().phase == .starting && sent == 0)
        now = 2
        precondition(mic.poll().phase == .reconnecting)
        b.wait(b.opened)
        now = 6
        precondition(mic.poll().phase == .failed(.noInput))
        b.receive(quiet)
        precondition(sent == 0)
    }
    do {
        let a = TestRoute(), b = TestRoute()
        let mic = start(a,b)
        for i in 1...20 { now = Double(i)/10; a.receive(silent) }
        precondition(mic.poll().phase == .reconnecting)
        b.wait(b.opened)
        for i in 21...60 { now = Double(i)/10; b.receive(silent) }
        precondition(mic.poll().phase == .waiting && !mic.poll().heardSignal)
        b.receive(quiet)
        let heard = mic.poll()
        precondition(heard.phase == .listening && heard.level > 0 && sent == 61)
        precondition(heard.emptyMessage() != heard.emptyMessage(timedOut:true))
        for i in 61...90 { now = Double(i)/10; b.receive(silent) }
        precondition(mic.poll().phase == .waiting)
        b.receive(quiet)
        precondition(mic.stop().heardSignal && sent == 92)
    }
    do {
        let a = TestRoute(), b = TestRoute()
        let mic = start(a,b)
        now = 2
        precondition(mic.poll().phase == .reconnecting)
        b.wait(b.opened)
        // A slow device can start producing silence after an initial timeout.
        for i in 21...50 { now = Double(i)/10; b.receive(silent); _ = mic.poll() }
        precondition(mic.poll().phase == .waiting)
        b.receive(quiet)
        precondition(mic.stop().phase == .listening && sent == 31)
    }
    for switchDevice in [false,true] {
        let a = TestRoute(), b = TestRoute()
        let mic = start(a,b)
        a.receive(quiet)
        if switchDevice { a.changed(.interrupted) } else { now = 2 }
        precondition(mic.poll().phase == .reconnecting)
        b.wait(b.opened)
        a.changed(.interrupted)
        a.receive(quiet)
        b.receive(quiet)
        precondition(mic.poll().phase == .listening && sent == 2)
        precondition(mic.stop().frames == 3200)

        let c = TestRoute()
        let next = start(c)
        b.receive(quiet)
        precondition(sent == 0 && next.poll().phase == .starting)
        c.receive(quiet)
        precondition(next.stop().frames == 1600 && sent == 1)
    }
    do {
        let a = TestRoute(), b = TestRoute(), c = TestRoute()
        b.error = .noInput // The replacement device is not ready yet.
        let mic = start(a,b,c)
        a.changed(.interrupted)
        precondition(mic.poll().phase == .reconnecting)
        b.wait(b.closed)
        precondition(mic.poll().phase == .reconnecting)
        c.wait(c.opened)
        c.receive(quiet)
        precondition(mic.stop().phase == .listening && sent == 1)
    }
    // Release during a blocked first open or during the replacement open.
    for reconnect in [false,true] {
        let a = TestRoute(), b = TestRoute()
        let delayed = reconnect ? b : a
        delayed.gate = DispatchSemaphore(value:0)
        let mic = start(a,b)
        if reconnect {
            a.changed(.interrupted)
            precondition(mic.poll().phase == .reconnecting)
            b.wait(b.opened)
        }
        precondition(mic.stop().frames == 0)
        delayed.gate!.signal()
        delayed.wait(delayed.closed)
        delayed.receive(quiet)
        mic.start()
        precondition(!delayed.started && sent == 0 && mic.poll().frames == 0)
    }
    print("Permission, missing frames, silence, quiet input, recovery, generation and release checks passed")
}
