import Foundation

struct TerminalSessionKey: Hashable {
    let id = UUID()
    let agent: TerminalAgent?
    let directory: URL
    var codexAccount: String? = nil
}

@MainActor
final class ProjectStore {
    static let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL

    private let defaults: UserDefaults
    private(set) var folders: [URL]
    private var selections: [String: String]
    private(set) var codexAccounts: [String]
    private(set) var selectedCodexAccount: String?
    private var codexAccountNames: [String: String]
    private(set) var defaultCodexAccountName: String
    var onChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folders = (defaults.stringArray(forKey: "projectFolders") ?? []).map {
            URL(fileURLWithPath: $0, isDirectory: true).standardizedFileURL
        }
        selections = defaults.dictionary(forKey: "projectsByAgent") as? [String: String] ?? [:]
        codexAccounts = defaults.stringArray(forKey: "codexAccounts") ?? []
        selectedCodexAccount = defaults.string(forKey: "selectedCodexAccount")
        codexAccountNames = defaults.dictionary(forKey: "codexAccountNames") as? [String: String] ?? [:]
        defaultCodexAccountName = defaults.string(forKey: "defaultCodexAccountName") ?? "Default Account"
        if selections.isEmpty, let legacy = defaults.string(forKey: "selectedProject") {
            selections[TerminalAgent.codex.rawValue] = legacy
            defaults.set(selections, forKey: "projectsByAgent")
        }
    }

    func addCodexAccount() -> String {
        let next = (1...).first { !codexAccounts.contains("Account \($0)") }!
        let name = "Account \(next)"
        codexAccounts.append(name)
        selectCodexAccount(name)
        return name
    }

    func selectCodexAccount(_ name: String?) {
        guard name.map(codexAccounts.contains) ?? true else { return }
        selectedCodexAccount = name
        defaults.set(codexAccounts, forKey: "codexAccounts")
        defaults.set(name, forKey: "selectedCodexAccount")
        onChange?()
    }

    func displayName(for account: String) -> String { codexAccountNames[account] ?? account }

    func renameCodexAccount(_ account: String, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard codexAccounts.contains(account), !trimmed.isEmpty,
              !codexAccounts.contains(where: { $0 != account && displayName(for: $0).localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) else { return false }
        codexAccountNames[account] = trimmed
        defaults.set(codexAccountNames, forKey: "codexAccountNames")
        onChange?()
        return true
    }

    func renameDefaultCodexAccount(to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        defaultCodexAccountName = trimmed
        defaults.set(trimmed, forKey: "defaultCodexAccountName")
        onChange?()
        return true
    }

    static func codexHome(for name: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Swipe Notch/Codex Accounts", isDirectory: true)
        return base.appendingPathComponent(name, isDirectory: true)
    }

    func add(_ folder: URL) {
        let normalized = folder.resolvingSymlinksInPath().standardizedFileURL
        guard normalized != Self.home.resolvingSymlinksInPath(),
              !folders.contains(normalized), Self.isAvailable(normalized) else { return }
        folders.append(normalized)
        save()
    }

    func remove(_ folder: URL) {
        folders.removeAll { $0 == folder }
        selections = selections.filter { $0.value != folder.path }
        save()
    }

    func folder(for agent: TerminalAgent?) -> URL? {
        guard let path = selections[agent?.rawValue ?? "shell"],
              let folder = folders.first(where: { $0.path == path }),
              Self.isAvailable(folder) else { return nil }
        return folder
    }

    func select(_ folder: URL?, for agent: TerminalAgent?) {
        let key = agent?.rawValue ?? "shell"
        guard folder.map({ folders.contains($0) && Self.isAvailable($0) }) ?? true,
              selections[key] != folder?.path else { return }
        selections[key] = folder?.path
        save()
    }

    static func isAvailable(_ folder: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &directory) && directory.boolValue
    }

    private func save() {
        defaults.set(folders.map(\.path), forKey: "projectFolders")
        defaults.set(selections, forKey: "projectsByAgent")
        defaults.removeObject(forKey: "selectedProject")
        onChange?()
    }
}
