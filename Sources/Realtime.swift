import Foundation

struct CloudSetup {
    let host:String
    let terms:[String]
    static func host(_ value:String) -> String? {
        let text = value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        var host = text
        if text.hasPrefix("https://") || text.hasPrefix("wss://") {
            guard let url = URLComponents(string:text),url.user == nil,url.password == nil,url.port == nil,
                  let domain = url.host else { return nil }
            host = domain
        }
        if !host.contains(".") { host += ".cn-beijing.maas.aliyuncs.com" }
        let rule = #"^[a-z0-9][a-z0-9-]{0,61}[a-z0-9]\.(cn-beijing|ap-southeast-1)\.maas\.aliyuncs\.com$"#
        guard host.range(of:rule,options:.regularExpression) != nil else { return nil }
        return host
    }
    static func vocabulary(_ text:String) -> [String] {
        var words = [String]()
        for raw in text.components(separatedBy:CharacterSet(charactersIn:",，\n")) {
            let term = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if !term.isEmpty && term.count <= 32 && !words.contains(term) { words.append(term) }
        }
        return Array(words.prefix(60))
    }
    func command(id:String,finish:Bool = false) throws -> String {
        let header = ["action":finish ? "finish-task" : "run-task","task_id":id,"streaming":"duplex"]
        var payload:[String:Any] = ["input":[String:String]()]
        if !finish {
            var params:[String:Any] = ["sample_rate":16000,"format":"pcm","intermediate_result_enabled":true,
                "disfluency_removal_enabled":false,"vad_model":"near_meeting_16k","max_sentence_silence":650]
            if !terms.isEmpty { params["vocabulary"] = Dictionary(uniqueKeysWithValues:Set(terms).map{($0,3)}) }
            payload["task_group"] = "audio"
            payload["task"] = "asr"
            payload["function"] = "recognition"
            payload["model"] = "qwen-audio-3.1-asr-flash-message"
            payload["parameters"] = params
        }
        let data = try JSONSerialization.data(withJSONObject:["header":header,"payload":payload])
        return String(decoding:data,as:UTF8.self)
    }
}

struct LiveWords {
    enum Change:Equatable { case started, partial(String), done(String), none }
    private var sentences = [Int:String]()
    private var committed = Set<Int>()
    var text:String {
        var result = ""
        for index in sentences.keys.sorted() {
            guard let s = sentences[index], !s.isEmpty else { continue }
            if result.last?.isASCII == true && result.last?.isWhitespace == false &&
                s.first?.isASCII == true && (s.first?.isLetter == true || s.first?.isNumber == true) { result += " " }
            result += s
        }
        return result
    }
    mutating func event(_ data:Data, id:String) throws -> Change {
        guard let obj = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let h = obj["header"] as? [String:Any],h["task_id"] as? String == id else { return .none }
        switch h["event"] as? String {
        case "task-started": return .started
        case "task-failed": throw SpeechService.Failure(message:"Check Qwen access and workspace")
        case "task-finished":
            guard !text.isEmpty,Set(sentences.keys)==committed,
                  committed.count == committed.max() else { throw SpeechService.Failure(message:"Incomplete Qwen result") }
            return .done(text)
        case "result-generated":
            guard let payload = obj["payload"] as? [String:Any],let out = payload["output"] as? [String:Any],
                  let s = out["sentence"] as? [String:Any],s["heartbeat"] as? Bool != true,
                  let index = s["sentence_id"] as? Int,index > 0,
                  let raw = s["text"] as? String else { return .none }
            let final = s["sentence_end"] as? Bool == true
            if committed.contains(index) && !final { return .none }
            let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
            if value.isEmpty && !final { return .none }
            sentences[index] = value
            if final { committed.insert(index) }
            return .partial(text)
        default: return .none
        }
    }
}

final class Realtime {
    private let config:CloudSetup
    private let socket: URLSessionWebSocketTask
    private let net:URLSession
    private let id = UUID().uuidString.lowercased()
    private var reader:Task<Void,Never>?
    private var writer:Task<Void,Never>?
    private let frames:AsyncStream<Data>
    private let input:AsyncStream<Data>.Continuation
    private var finished = false
    private var ending = false
    private var started = false
    var partial:(String)->Void = {_ in}
    var result:(String?,String?)->Void = {_,_ in}
    init?(host:String,key:String,terms:[String]) {
        guard let domain = CloudSetup.host(host),!key.isEmpty,
              let url = URL(string:"wss://"+domain+"/api-ws/v1/inference") else { return nil }
        config = CloudSetup(host:domain,terms:terms)
        var request = URLRequest(url:url)
        request.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        request.timeoutInterval = 10
        let policy = URLSessionConfiguration.ephemeral
        policy.urlCache = nil; policy.httpCookieStorage = nil; policy.urlCredentialStorage = nil
        net = URLSession(configuration:policy,delegate:SpeechService.NoRedirect(),delegateQueue:nil)
        socket = net.webSocketTask(with:request)
        (frames,input) = AsyncStream.makeStream(of:Data.self,bufferingPolicy:.bufferingOldest(160))
    }
    func append(_ bytes:Data) {
        if case .dropped = input.yield(bytes) {
            DispatchQueue.main.async { [weak self] in self?.complete(nil,"Qwen connection stalled") }
        }
    }
    func start() {
        socket.resume()
        reader = Task { @MainActor [weak self] in
            guard let self else { return }
            var words = LiveWords()
            do {
                try await self.socket.send(.string(self.config.command(id:self.id)))
                while !Task.isCancelled && !self.finished {
                    let bytes:Data
                    switch try await self.socket.receive() {
                    case .data(let d): bytes = d
                    case .string(let s): bytes = Data(s.utf8)
                    @unknown default: continue
                    }
                    switch try words.event(bytes,id:self.id) {
                    case .started:
                        if !self.started { self.started = true; self.transmit() }
                    case .partial(let s):
                        if !s.isEmpty { self.partial(s) }
                    case .done(let s):
                        if self.ending { self.complete(s,nil) } else { self.complete(nil,"Qwen session ended early") }
                        return
                    case .none: continue
                    }
                }
            } catch {
                let status = (self.socket.response as? HTTPURLResponse)?.statusCode
                let reason = (status == 401 || status == 403) ? "Check Qwen API key" : "Qwen unavailable"
                self.complete(nil,(error as? SpeechService.Failure)?.message ?? reason)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self] in
            if self?.started == false { self?.complete(nil,"Qwen connection timeout") }
        }
    }
    private func transmit() {
        writer = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                var pending = Data()
                for await frame in self.frames {
                    guard !Task.isCancelled else { return }
                    pending.append(frame)
                    while pending.count >= 3200 {
                        try await self.socket.send(.data(Data(pending.prefix(3200))))
                        pending.removeFirst(3200)
                    }
                }
                guard !Task.isCancelled else { return }
                if !pending.isEmpty { try await self.socket.send(.data(pending)) }
                try await self.socket.send(.string(self.config.command(id:self.id,finish:true)))
            } catch { self.complete(nil,"Qwen upload failed") }
        }
    }
    func finish() {
        guard !ending, !finished else { return }
        ending = true
        input.finish()
        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { [weak self] in
            self?.complete(nil,"Qwen timed out")
        }
    }
    private func complete(_ text:String?, _ issue:String?) {
        guard !finished else { return }
        cancel()
        result(text,issue)
    }
    func cancel() {
        finished = true
        input.finish()
        reader?.cancel(); writer?.cancel()
        socket.cancel(with:.goingAway,reason:nil)
        net.invalidateAndCancel()
    }
}
