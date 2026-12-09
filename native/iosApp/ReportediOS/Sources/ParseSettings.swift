import Foundation

enum ParseSettings {
    private static let bundled: [String: String] = {
        guard let url = Bundle.main.url(forResource: "ParseConfig", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let values = try? PropertyListDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return values
    }()

    static func value(_ key: String) -> String {
        #if DEBUG
        if key == "REPORTED_PARSE_SERVER_URL" {
            let value = ProcessInfo.processInfo.environment["REPORTED_DEBUG_PARSE_SERVER_URL"]
                ?? bundled[key] ?? "https://testparse.rprtd.app/parse"
            precondition(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                         "Missing debug Parse server URL")
            return value
        }
        #endif
        let value = ProcessInfo.processInfo.environment[key] ?? bundled[key] ?? ""
        precondition(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                     "Missing Parse configuration: \(key). Configure it before building.")
        return value
    }
}
