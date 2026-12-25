import Foundation
import AVFoundation

@main struct OfflineCheck {
    @MainActor static func main() async throws {
        let folder = URL(fileURLWithPath:CommandLine.arguments[1])
        let model = LocalASR(folder:folder)
        let loaded = await withCheckedContinuation { c in model.warm { c.resume(returning:$0) } }
        precondition(loaded)
        let vocabulary = ["talpo","Figma","GitHub","DeepSeek","Codex","ChatGPT","UI","API","飞书","交互动效","原型图","语音转文字","需求评审"]
        precondition(LocalSpelling.apply("原形图和github",terms:vocabulary) == "原型图和GitHub")
        precondition(LocalSpelling.apply("原形图",terms:[]) == "原形图")
        precondition(LocalSpelling.apply("abc_codex 123 github.com",terms:vocabulary) == "abc_codex 123 github.com")
        precondition(LocalASR.choose("。",preview:"实际文字") == "实际文字")
        precondition(LocalSpelling.apply("语音拽文字",terms:vocabulary) == "语音转文字")
        precondition(LocalSpelling.apply("原形图和原型图",terms:["语音转文字"]) == "原形图和原型图")
        let long = Array(repeating:Int16(1024),count:16000*76)
        let parts = long.withUnsafeBufferPointer { LocalASR.windows($0) }
        precondition(parts.first?.lowerBound == 0 && parts.last?.upperBound == long.count)
        precondition(parts.allSatisfy { $0.count <= 16000*25 } && parts.reduce(0) { $0+$1.count } == long.count)
        for path in CommandLine.arguments.dropFirst(2) {
            let file = try AVAudioFile(forReading:URL(fileURLWithPath:path),commonFormat:.pcmFormatInt16,interleaved:false)
            precondition(file.processingFormat.sampleRate == 16000 && file.processingFormat.channelCount == 1)
            let b = AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:AVAudioFrameCount(file.length))!
            try file.read(into:b)
            let pcm = Data(bytes:b.int16ChannelData![0],count:Int(b.frameLength)*2)
            let begin = ProcessInfo.processInfo.systemUptime
            let result:String? = await withCheckedContinuation { c in
                model.recognize(pcm,terms:vocabulary) { c.resume(returning:$0) }
            }
            guard let result, !result.isEmpty else { fatalError("Empty decode") }
            print((path as NSString).lastPathComponent,String(format:"%.3fs",ProcessInfo.processInfo.systemUptime-begin),result)
        }
        let cancel = model.recognize(Data(count:32000)) { _ in fatalError("Canceled job delivered text") }
        cancel.cancel()
        let silent:String? = await withCheckedContinuation { c in
            model.recognize(Data(count:32000)) { c.resume(returning:$0) }
        }
        precondition(silent == nil)
        print("Local model, vocabulary, segmentation, cancellation and silence passed")
    }
}
