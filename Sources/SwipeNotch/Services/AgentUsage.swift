import Foundation

struct UsageMeter: Decodable {
    let label: String
    let remaining: Double
    let reset: Date?

    enum CodingKeys: String, CodingKey {
        case label, remaining, reset
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        label = try values.decode(String.self, forKey: .label)
        remaining = try values.decode(Double.self, forKey: .remaining)
        if let seconds = try? values.decode(Double.self, forKey: .reset), seconds > 0 {
            reset = Date(timeIntervalSince1970: seconds)
        } else if let timestamp = try? values.decode(String.self, forKey: .reset) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions.insert(.withFractionalSeconds)
            let fractional = formatter.date(from: timestamp)
            formatter.formatOptions.remove(.withFractionalSeconds)
            reset = fractional ?? formatter.date(from: timestamp)
        } else {
            reset = nil
        }
    }
}

struct UsageSnapshot: Decodable {
    let meters: [UsageMeter]
    let note: String?
    let balance: String?
}

struct UsageReport: Decodable {
    let codex: UsageSnapshot
    let codexAccounts: [String: UsageSnapshot]?
    let claude: UsageSnapshot
    let opencode: UsageSnapshot
    let piProvider: String?
}

@MainActor
final class AgentUsage {
    private let projects: ProjectStore
    var onChange: (() -> Void)?
    private(set) var refreshing = false
    private(set) var updatedAt: Date?
    private(set) var isStale = false
    private var report: UsageReport?
    private var probedAccounts: [String] = []
    private var timer: Timer?

    init(projects: ProjectStore) { self.projects = projects }

    func activate() {
        refreshIfNeeded()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshIfNeeded() }
        }
    }

    func deactivate() {
        timer?.invalidate()
        timer = nil
    }

    func refreshIfNeeded() {
        if probedAccounts != projects.codexAccounts || updatedAt.map({ Date().timeIntervalSince($0) >= 900 }) ?? true {
            refresh()
        }
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        onChange?()
        let accounts = projects.codexAccounts
        let homes = Dictionary(uniqueKeysWithValues: accounts.map { ($0, ProjectStore.codexHome(for: $0).path) })
        Task {
            let latest = await Task.detached(priority: .utility) { Self.probe(homes: homes) }.value
            if let latest {
                report = latest
                probedAccounts = accounts
                updatedAt = Date()
            }
            isStale = latest == nil
            refreshing = false
            onChange?()
        }
    }

    func snapshot(for agent: TerminalAgent) -> UsageSnapshot? {
        switch agent {
        case .codex: return report?.codex
        case .claude: return report?.claude
        case .opencode: return report?.opencode
        case .pi:
            if let provider = piProvider {
                return snapshot(for: provider)
            }
            return nil
        default:
            return nil
        }
    }

    func codexSnapshot(for account: String) -> UsageSnapshot? { report?.codexAccounts?[account] }

    var piProvider: TerminalAgent? {
        switch report?.piProvider {
        case "openai-codex": .codex
        case "anthropic": .claude
        case "opencode-go", "opencode": .opencode
        default: nil
        }
    }

    nonisolated private static func probe(homes: [String: String]) -> UsageReport? {
        guard let script = Bundle.main.url(forResource: "agent_usage", withExtension: "py") else { return nil }
        guard let accounts = try? JSONSerialization.data(withJSONObject: homes, options: [.sortedKeys]),
              let argument = String(data: accounts, encoding: .utf8) else { return nil }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lic", "exec /usr/bin/python3 \"$1\" \"$2\"", "notch-usage", script.path, argument]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = TerminalAgent.searchPath(environment["PATH"])
        process.environment = environment
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            // Login profiles may print banners before the collector report.
            guard let line = data.split(separator: 10).last else { return nil }
            return try JSONDecoder().decode(UsageReport.self, from: Data(line))
        } catch {
            return nil
        }
    }
}
