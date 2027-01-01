import Foundation

// SemVer precedence ignores build metadata. Compare digit strings directly so
// a large component cannot overflow an Int or lose precision.
struct SemanticVersion: Comparable {
    private let core: [Substring]
    private let prerelease: [Substring]

    init?(_ text: String) {
        guard text.utf8.count <= 128 else { return nil }
        let tag = text.dropFirst(text.first == "v" || text.first == "V" ? 1 : 0)
        func number(_ s: Substring) -> Bool {
            !s.isEmpty && (s.count == 1 || s.first != "0") && s.utf8.allSatisfy { (48...57).contains($0) }
        }
        func identifiers(_ value: Substring, numericRule: Bool) -> [Substring]? {
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            for part in parts {
                guard !part.isEmpty, part.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                      !numericRule || !part.allSatisfy(\.isNumber) || number(part) else { return nil }
            }
            return parts
        }
        let build = tag.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        if build.count == 2 && identifiers(build[1], numericRule: false) == nil { return nil }
        let version = build[0].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        core = version[0].split(separator: ".", omittingEmptySubsequences: false)
        guard core.count == 3, core.allSatisfy(number) else { return nil }
        if version.count == 2 {
            guard let ids = identifiers(version[1], numericRule: true) else { return nil }
            prerelease = ids
        } else {
            prerelease = []
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        for (a,b) in zip(lhs.core, rhs.core) where a != b {
            return a.count == b.count ? a < b : a.count < b.count
        }
        let left = lhs.prerelease, right = rhs.prerelease
        if left.isEmpty || right.isEmpty { return !left.isEmpty && right.isEmpty }
        for (a,b) in zip(left, right) where a != b {
            let numeric = a.allSatisfy(\.isNumber)
            if numeric != b.allSatisfy(\.isNumber) { return numeric }
            if numeric && a.count != b.count { return a.count < b.count }
            return a < b
        }
        return left.count < right.count
    }

    var stable: Bool { prerelease.isEmpty }
}

struct GitHubRelease {
    let tag: String
    let version: SemanticVersion
    var label: String { "v" + tag.dropFirst(tag.first == "v" || tag.first == "V" ? 1 : 0) }

    // Never open arbitrary URLs from a response or preferences.
    var page: URL {
        URL(string: "https://github.com/2252scyii/talpo/releases/tag/")!.appendingPathComponent(tag)
    }

    init?(_ tag: String) {
        guard let version = SemanticVersion(tag), version.stable else { return nil }
        self.tag = tag
        self.version = version
    }

    private struct Payload: Decodable {
        let tag_name: String
        let draft, prerelease: Bool
    }

    static func decode(_ data: Data, status: Int) throws -> Self {
        guard status == 200 else { throw URLError(.badServerResponse) }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard !payload.draft, !payload.prerelease, let release = Self(payload.tag_name) else {
            throw URLError(.cannotParseResponse)
        }
        return release
    }

    static var request: URLRequest {
        let endpoint = URL(string: "https://api.github.com/repos/2252scyii/talpo/releases/latest")!
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("talpo", forHTTPHeaderField: "User-Agent")
        return request
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func latest() async throws -> Self {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 18
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        return try decode(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

@MainActor final class UpdateChecker {
    enum Outcome { case available(GitHubRelease), current, failed }
    private static let lastKey = "updates.lastAttempt"
    private static let tagKey = "updates.availableTag"
    private static let day: TimeInterval = 24 * 60 * 60
    private let defaults: UserDefaults
    private let installed: SemanticVersion?
    private let fetch: @MainActor () async throws -> GitHubRelease
    private var timer: Timer?
    private var manualReply: (@MainActor (Outcome) -> Void)?
    private var checking = false
    private(set) var available: GitHubRelease?

    init(defaults: UserDefaults = .standard,
         version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         fetch: @escaping @MainActor () async throws -> GitHubRelease = GitHubRelease.latest) {
        self.defaults = defaults
        self.installed = SemanticVersion(version)
        self.fetch = fetch
        if let installed, let tag = defaults.string(forKey: Self.tagKey),
           let release = GitHubRelease(tag), release.version > installed {
            available = release
        }
    }

    static func delay(since last: Date?, now: Date) -> TimeInterval {
        guard let last, last <= now else { return 0 }
        return max(0, day - now.timeIntervalSince(last))
    }

    // A manual action always gets an answer, even if it joins the startup request.
    // Only that action can present UI. Silent failures keep a previously found update.
    func check(now: Date = Date(), reply: (@MainActor (Outcome) -> Void)? = nil) async {
        if let reply { manualReply = reply }
        guard !checking else { return }
        let last = defaults.object(forKey: Self.lastKey) as? Date
        let wait = Self.delay(since: last, now: now)
        let due = wait == 0 || reply != nil
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: due ? Self.day : wait, repeats: false) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
        guard due else { return }
        checking = true
        defaults.set(now, forKey: Self.lastKey)
        let result: Outcome
        do {
            guard let installed else { throw URLError(.unknown) }
            let release = try await fetch()
            available = release.version > installed ? release : nil
            defaults.set(available?.tag, forKey: Self.tagKey)
            result = available.map(Outcome.available) ?? .current
        } catch {
            result = .failed
        }
        checking = false
        let notify = manualReply
        manualReply = nil
        notify?(result)
    }

    deinit { timer?.invalidate() }
}
