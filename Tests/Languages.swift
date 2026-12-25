import Foundation
import Speech

@main struct LanguageTests {
    static func main() async {
        let name = "talpo.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        precondition(Language.preferred(in: defaults) == .english)
        defaults.set("Unknown", forKey: "dictation")
        precondition(Language.preferred(in: defaults) == .english)
        let all = Language.allCases
        precondition(all.first == .english && Set(all.map { $0.locale.identifier }).count >= 8)
        var pinned = [Locale]()
        for language in all {
            defaults.set(language.rawValue, forKey: "dictation")
            precondition(Language.preferred(in: defaults) == language)
            let module = language.makeModule()
            let status = await AssetInventory.status(forModules: [module])
            print(language.rawValue, language.locale.identifier, status)
            precondition(status != .unsupported)
            if let victim = language.reservationToRelease(pinned, limit: 5) {
                precondition(victim != .init(identifier: "en_US") && victim != .init(identifier: "zh_CN"))
                pinned.removeAll { $0 == victim }
            }
            pinned.append(language.locale)
            precondition(pinned.count <= 5 && language.reservationToRelease(pinned, limit: 5) == nil)
        }
    }
}
