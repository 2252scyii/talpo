import Foundation

/// Offline second pass. The engine and its streams live on a single worker.
/// Keep the PCM in memory; a canceled or timed-out job cannot deliver results.
final class LocalASR {
    static let shared = LocalASR()
    private let queue = DispatchQueue(label:"local.talpo.sensevoice",qos:.userInitiated)
    private var handle:UnsafeRawPointer?
    private var activeLanguage = ""
    private let folder:URL?
    init(folder:URL? = Bundle.main.resourceURL?.appendingPathComponent("SenseVoice")) {
        self.folder = folder
    }
    deinit { talpo_close(handle) }
    private func prepare(_ language:String) -> Bool {
        if handle != nil && activeLanguage == language { return true }
        talpo_close(handle)
        handle = nil
        guard let folder else { return false }
        let model = folder.appendingPathComponent("model.int8.onnx").path
        let tokens = folder.appendingPathComponent("tokens.txt").path
        guard (try? FileManager.default.attributesOfItem(atPath:model)[.size] as? NSNumber)?.intValue == 239233841,
              FileManager.default.isReadableFile(atPath:tokens) else { return false }
        handle = talpo_open(model,tokens,language)
        activeLanguage = language
        return handle != nil
    }
    func warm(language:String = "auto", _ completion:@escaping (Bool)->Void) {
        queue.async {
            let available = self.prepare(language)
            DispatchQueue.main.async { completion(available) }
        }
    }
    final class Job {
        private let lock = NSLock()
        private var stopped = false
        func cancel() { lock.lock(); stopped = true; lock.unlock() }
        var canceled:Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    }
    @discardableResult
    func recognize(_ pcm:Data,language:String = "auto",terms:[String] = [],completion:@escaping (String?)->Void) -> Job {
        let job = Job()
        queue.async {
            guard !job.canceled else { return }
            let text = self.prepare(language) ? self.decode(pcm,job).map { LocalSpelling.apply($0,terms:terms) } : nil
            DispatchQueue.main.async {
                if !job.canceled { completion(text) }
            }
        }
        return job
    }

    // Prefer pauses between words when a recording needs several windows.
    static func windows(_ samples:UnsafeBufferPointer<Int16>) -> [Range<Int>] {
        var parts = [Range<Int>]()
        var cursor = 0
        while samples.count-cursor > 25*16000 {
            var best = cursor + 21*16000
            var least = Int64.max
            for center in stride(from:cursor+16*16000,through:cursor+23*16000,by:800) {
                var energy:Int64 = 0
                for i in stride(from:center-1600,to:center+1600,by:4) {
                    let v = Int64(samples[i])
                    energy += v*v
                }
                if energy <= least { least = energy; best = center }
            }
            parts.append(cursor..<best)
            cursor = best
        }
        if cursor < samples.count { parts.append(cursor..<samples.count) }
        return parts
    }

    static func choose(_ text:String,preview:String) -> String {
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return preview }
        // Avoid replacing a complete preview with a truncated decode.
        if preview.count >= 14 && text.count * 2 < preview.count { return preview }
        return text
    }

    private func decode(_ pcm:Data,_ job:Job) -> String? {
        guard let handle, pcm.count >= 6400, pcm.count <= 120*32000, pcm.count % 2 == 0 else { return nil }
        return pcm.withUnsafeBytes { raw -> String? in
            let samples = raw.bindMemory(to:Int16.self)
            guard let base = samples.baseAddress else { return nil }
            var output = ""
            for range in Self.windows(samples) {
                if job.canceled { return nil }
                guard samples[range].contains(where: { $0.magnitude > 60 }) else { continue }
                guard let ptr = talpo_decode(handle,base.advanced(by:range.lowerBound),Int32(range.count)) else { return nil }
                let text = String(cString:ptr).trimmingCharacters(in:.whitespacesAndNewlines)
                free(ptr)
                guard !text.isEmpty else { return nil }
                if let a = output.last,let b = text.first,a.isASCII && b.isASCII { output += " " }
                output += text
            }
            return output.isEmpty ? nil : output
        }
    }
}

// Only user-visible vocabulary can influence spelling. Keep number strings,
// links and identifiers intact. Never generate or paraphrase a sentence.
enum LocalSpelling {
    private static func han(_ ch:Character) -> Bool {
        guard let v = ch.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v)
    }
    static func apply(_ text:String, terms:[String]) -> String {
        var result = text
        let chinese = terms.filter { $0.count >= 3 && $0.allSatisfy(han) }.sorted { $0.count > $1.count }
        var pronunciation = [Character:String]()
        func sound(_ ch:Character)->String {
            if let found = pronunciation[ch] { return found }
            let p = String(ch).applyingTransform(.mandarinToLatin,reverse:false) ?? String(ch)
            pronunciation[ch] = p
            return p
        }
        var letters = Array(result)
        for word in chinese {
            let pattern = Array(word)
            guard letters.count >= pattern.count else { continue }
            for i in 0...(letters.count-pattern.count) where letters[i] == pattern[0] {
                var replacement:Int?
                for j in pattern.indices where letters[i+j] != pattern[j] {
                    if replacement != nil || !han(letters[i+j]) { replacement = nil; break }
                    replacement = j
                }
                guard let j = replacement else { continue }
                let a = sound(letters[i+j]), b = sound(pattern[j])
                let sameSound = a == b
                let nearSound = pattern.count >= 5 && a.count >= 4 && a.count == b.count &&
                    String(a.dropLast()).compare(String(b.dropLast()),options:.diacriticInsensitive) == .orderedSame
                if sameSound || nearSound { letters[i+j] = pattern[j] }
            }
        }
        result = String(letters)
        let latin = terms.filter { $0.count >= 2 && $0.allSatisfy { $0.isASCII && $0.isLetter } }
        guard let re = try? NSRegularExpression(pattern:"(?<![a-zA-Z0-9_@./-])[a-zA-Z]+(?![a-zA-Z0-9_@/-]|[.][a-zA-Z])") else { return result }
        let mutable = NSMutableString(string:result)
        for match in re.matches(in:result,range:NSRange(result.startIndex...,in:result)).reversed() {
            let token = mutable.substring(with:match.range).lowercased()
            var choices = latin.filter { $0.lowercased() == token }
            if choices.isEmpty && token.count >= 6 {
                // One stutter within a Latin name, e.g. a doubled vowel.
                var normalized = ""
                for c in token where c != normalized.last { normalized.append(c) }
                if normalized.count == token.count-1 {
                    choices = latin.filter { $0.lowercased() == normalized }
                }
            }
            if choices.count == 1 { mutable.replaceCharacters(in:match.range,with:choices[0]) }
        }
        return mutable as String
    }
}
