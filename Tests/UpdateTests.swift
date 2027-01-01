import Foundation

@main struct UpdateTests {
    @MainActor static func main() async throws {
        func version(_ tag: String) -> SemanticVersion {
            guard let parsed = SemanticVersion(tag) else { fatalError("Rejected valid version \(tag)") }
            return parsed
        }

        let ordered = [
            "0.0.0", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta",
            "1.0.0-beta", "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1",
            "1.0.0", "v1.9.6", "1.9.7", "1.9.10", "V1.10.0", "2.0.0"
        ]
        for (a, b) in zip(ordered, ordered.dropFirst()) {
            let lower = version(a), higher = version(b)
            precondition(lower < higher && !(higher < lower), "Expected \(a) before \(b)")
        }
        precondition(version("v1.9.7+build.022") == version("1.9.7"))
        precondition(version("V1.2.3-rc-a.1+mac") == version("1.2.3-rc-a.1+intel"))
        precondition(version("1.0.0-Beta") < version("1.0.0-alpha"))
        let long = String(repeating: "9", count: 40)
        precondition(version("1.2.\(long)") < version("1.2.1\(long)"))
        precondition(version("1.2.3-\(long)") < version("1.2.3-alpha"))
        for bad in ["", "v", "vv1.2.3", "1.2", "1..2.3", "1.2.3.4", "01.2.3", "1.02.3",
                    "1.2.03", "1.2.-3", "1.2.３", "1.2.3-", "1.2.3-beta.01", "1.2.3-a..b",
                    "1.2.3+", "1.2.3+abc.", "1.2.3+x+y", "1.2.3/path", "1.2.3?download"] {
            precondition(SemanticVersion(bad) == nil, "Accepted invalid version \(bad)")
        }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        precondition(UpdateChecker.delay(since: nil, now: now) == 0)
        for (age, remaining): (TimeInterval, TimeInterval) in [
            (-1, 0), (0, 86_400), (3_600, 82_800), (86_399.5, 0.5), (86_400, 0), (172_800, 0)
        ] {
            let last = now.addingTimeInterval(-age)
            precondition(UpdateChecker.delay(since: last, now: now) == remaining, "Last check age \(age)")
        }
        print("Semantic version ordering, validation and 24-hour update intervals passed")
        let request = GitHubRelease.request
        precondition(request.url?.absoluteString == "https://api.github.com/repos/2252scyii/talpo/releases/latest")
        precondition(request.httpMethod == "GET" && request.httpBody == nil)
        precondition(request.value(forHTTPHeaderField: "User-Agent") == "talpo")
        precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        let json = #"{"tag_name":"v1.10.0","draft":false,"prerelease":false,"html_url":"https://example.org/"}"#
        let release = try GitHubRelease.decode(Data(json.utf8), status: 200)
        precondition(release.label == "v1.10.0" && GitHubRelease("1.10.0")?.label == "v1.10.0")
        precondition(release.page.absoluteString == "https://github.com/2252scyii/talpo/releases/tag/v1.10.0")
        for status in [302, 403, 404, 429, 500] {
            precondition((try? GitHubRelease.decode(Data(json.utf8), status: status)) == nil)
        }
        for bad in ["{}", "bad data", json.replacingOccurrences(of: "false", with: "true"),
                    json.replacingOccurrences(of: "v1.10.0", with: "2.0.0-beta"),
                    json.replacingOccurrences(of: "v1.10.0", with: "../malformed")] {
            precondition((try? GitHubRelease.decode(Data(bad.utf8), status: 200)) == nil)
        }

        let suite = "talpo.tests.updates." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        defer { prefs.removePersistentDomain(forName: suite) }
        var attempts = 0
        let checker = UpdateChecker(defaults: prefs, version: "1.9.7") {
            attempts += 1
            switch attempts {
            case 1: return release
            case 2, 3: throw URLError(.notConnectedToInternet)
            case 4: return GitHubRelease("v1.9.7")!
            default: return GitHubRelease("v1.9.6")!
            }
        }
        await checker.check(now: now)
        precondition(attempts == 1 && checker.available?.tag == release.tag)
        let restart = UpdateChecker(defaults: prefs, version: "1.9.7") { fatalError("Early retry on relaunch") }
        await restart.check(now: now.addingTimeInterval(86_399))
        precondition(restart.available?.tag == release.tag)
        precondition(UpdateChecker(defaults: prefs, version: "1.10.0").available == nil)
        let tomorrow = now.addingTimeInterval(86_400)
        await checker.check(now: tomorrow)
        await checker.check(now: tomorrow.addingTimeInterval(1))
        precondition(attempts == 2 && checker.available?.tag == release.tag)
        var replies = 0
        await checker.check(now: tomorrow.addingTimeInterval(2)) {
            guard case .failed = $0 else { fatalError("Expected a manual error") }
            replies += 1
        }
        for second in [3.0, 4.0] {
            await checker.check(now: tomorrow.addingTimeInterval(second)) {
                guard case .current = $0 else { fatalError("Offered an equal or older build") }
                replies += 1
            }
        }
        precondition(attempts == 5 && replies == 3 && checker.available == nil)
        precondition(UpdateChecker(defaults: prefs, version: "1.9.7").available == nil)

        // Manual and wake checks that arrive during launch share one response.
        var pending: CheckedContinuation<GitHubRelease, Never>?
        let shared = UpdateChecker(defaults: prefs, version: "1.9.7") {
            attempts += 1
            return await withCheckedContinuation { pending = $0 }
        }
        let later = tomorrow.addingTimeInterval(86_404)
        let background = Task { await shared.check(now: later) }
        let deadline = DispatchTime.now() + 3
        while pending == nil {
            precondition(DispatchTime.now() < deadline, "Scheduled check never started")
            await Task.yield()
        }
        await shared.check(now: later)
        await shared.check(now: later) {
            guard case .available(let found) = $0, found.tag == release.tag else { fatalError("Missing release") }
            replies += 1
        }
        pending?.resume(returning: release)
        await background.value
        precondition(attempts == 6 && replies == 4 && shared.available?.label == release.label)
        print("Release parsing, destinations, relaunch, silent failures, manual checks and coalescing passed")
    }
}
