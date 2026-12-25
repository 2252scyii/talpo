import AppKit
import Speech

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
        let lang: Language = english ? .english : .mandarin
        let format = try await Voice.prepare(lang)
        print("Testing",lang.rawValue, format)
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
        precondition(n > 2 && (english ? text.lowercased().contains("please put this text") : text.contains("你好") && text.contains("输入框")))
    }
}
