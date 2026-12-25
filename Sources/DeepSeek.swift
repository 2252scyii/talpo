import Foundation
import Security
import AVFoundation

enum Vault {
    private static func query(_ provider:String)-> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.talpo.mac.asr",
         kSecAttrAccount as String:provider]
    }
    static func save(_ key:String,provider:String = "DeepSeek")->Bool {
        let query = query(provider)
        var item = query
        let fields = [kSecValueData as String:Data(key.utf8)]
        let result = SecItemUpdate(query as CFDictionary,fields as CFDictionary)
        if result != errSecItemNotFound { return result == errSecSuccess }
        item[kSecValueData as String] = Data(key.utf8)
        item[kSecAttrLabel as String] = "talpo · " + provider + " API Key"
        return SecItemAdd(item as CFDictionary,nil) == errSecSuccess
    }
    static func read(_ provider:String = "DeepSeek")->String? {
        var item = query(provider)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var raw: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary,&raw) == errSecSuccess,
              let bytes = raw as? Data else { return nil }
        return String(data:bytes,encoding:.utf8)
    }
    static func remove(_ provider:String = "DeepSeek")->Bool {
        let status = SecItemDelete(query(provider) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

final class Clip {
    private let mutex = NSLock()
    private var pcm = Data()
    private var valid = true
    private var sealed = false
    func append(_ b: AVAudioPCMBuffer) {
        mutex.lock(); defer { mutex.unlock() }
        guard valid && !sealed else { return }
        let n = Int(b.frameLength) * 2
        guard let samples = b.int16ChannelData?[0], b.format.sampleRate == 16000,
              b.format.channelCount == 1, pcm.count+n <= 120*32000 else {
            pcm = Data()
            valid = false
            return
        }
        pcm.append(Data(bytes:samples,count:n))
    }
    func take() -> Data? { takePCM().map(Self.wav) }
    func takePCM() -> Data? {
        mutex.lock(); defer { mutex.unlock() }
        sealed = true
        defer { pcm = Data() }
        guard valid, !pcm.isEmpty else { return nil }
        return pcm
    }
    static func wav(_ pcm:Data)->Data {
        var data = Data()
        func word<T: FixedWidthInteger>(_ v:T) {
            withUnsafeBytes(of:v.littleEndian) { data.append(contentsOf:$0) }
        }
        data.append(contentsOf:"RIFF".utf8)
        word(UInt32(36+pcm.count))
        data.append(contentsOf:"WAVEfmt ".utf8)
        word(UInt32(16)); word(UInt16(1)); word(UInt16(1))
        word(UInt32(16000)); word(UInt32(32000)); word(UInt16(2)); word(UInt16(16))
        data.append(contentsOf:"data".utf8)
        word(UInt32(pcm.count)); data.append(pcm)
        return data
    }
}

enum SpeechService {
    static func request(_ audio:Data, key:String) -> URLRequest {
        let boundary = "talpo" + UUID().uuidString
        var req = URLRequest(url:URL(string:"https://api.deepseek.com/v1/tools/asr")!)
        req.httpMethod = "POST"
        req.setValue("Bearer " + key,forHTTPHeaderField:"Authorization")
        req.setValue("multipart/form-data; boundary=" + boundary,forHTTPHeaderField:"Content-Type")
        var bytes = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"speech.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
        bytes.append(audio)
        bytes.append(contentsOf:"\r\n--\(boundary)--\r\n".utf8)
        req.httpBody = bytes
        req.timeoutInterval = 5
        return req
    }
    struct Response: Decodable { let text:String }
    struct Failure:Error { let message:String }
    static func parse(_ data:Data,status:Int) throws -> String {
        switch status {
        case 401,403: throw Failure(message:"Check your API key")
        case 402: throw Failure(message:"Insufficient DeepSeek balance")
        case 429: throw Failure(message:"Too many requests")
        case 200: break
        default: throw Failure(message:"DeepSeek unavailable")
        }
        guard let parsed = try? JSONDecoder().decode(Response.self,from:data),
              !parsed.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw Failure(message:"No text from DeepSeek")
        }
        return parsed.text.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    final class NoRedirect:NSObject,URLSessionTaskDelegate {
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
            completionHandler(nil)
        }
    }
    static func recognize(_ audio:Data, key:String) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 6
        let net = URLSession(configuration:config,delegate:NoRedirect(),delegateQueue:nil)
        defer { net.invalidateAndCancel() }
        try Task.checkCancellation()
        let (data,response) = try await net.data(for:request(audio,key:key))
        try Task.checkCancellation()
        return try parse(data,status:(response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
