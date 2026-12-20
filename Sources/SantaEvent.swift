import Foundation

// Shared wire format. Deliberately no free-form tool arguments or conversation text.
struct SantaEvent: Codable, Sendable {
    let state: String
    let label: String?
    let event: String?
    let updatedAt: TimeInterval
    var session: String?
    var project: String?
    var turn: String?

    static func identifier(_ raw: String?) -> String? {
        guard let raw, (1...100).contains(raw.utf8.count),
              raw.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        return raw.lowercased()
    }

    static func projectName(_ path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let leaf = (path as NSString).lastPathComponent
        guard !["", "/", ".", ".."].contains(leaf), leaf.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return String(leaf.prefix(64))
    }
}
