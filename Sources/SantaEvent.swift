import Foundation

enum PetClient: String, Codable, Sendable {
    case desktop, cli

    static func antigravity(session: String?, root: URL) -> Self? {
        guard let id = SantaEvent.identifier(session) else { return nil }
        // Shared plugin, separate stores. Only test existence; never open the databases.
        func exists(_ name: String) -> Bool {
            let base = root.appendingPathComponent(name)
            return ["conversations/\(id).db", "brain/\(id)"].contains {
                FileManager.default.fileExists(atPath: base.appendingPathComponent($0).path)
            }
        }
        let cli = exists("antigravity-cli"), desktop = exists("antigravity") || exists("antigravity-ide")
        guard cli != desktop else { return nil }
        return cli ? .cli : .desktop
    }

    static func codex(source: String?, originator: String?) -> Self? {
        if originator?.lowercased() == "codex desktop" { return .desktop }
        if ["cli", "exec"].contains(source?.lowercased()) || originator?.lowercased() == "codex_cli_rs" { return .cli }
        return nil
    }
}

// Shared wire format. Deliberately no free-form tool arguments or conversation text.
struct SantaEvent: Codable, Sendable {
    let state: String
    let label: String?
    let event: String?
    let updatedAt: TimeInterval
    var session: String?
    var project: String?
    var turn: String?
    var client: PetClient?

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
