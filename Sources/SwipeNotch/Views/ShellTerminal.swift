import AppKit
import SwiftTerm

final class ShellTerminal: LocalProcessTerminalView {
    var onExit: (() -> Void)?
    var onActivity: ((TerminalActivity) -> Void)?
    private var agent: TerminalAgent?
    private var parser = CodexActivityParser()
    private var activityDirectory: URL?
    private var activityTimer: Timer?
    private var lastActivity = TerminalActivity.idle

    func startShell(with installed: InstalledAgent?, directory: URL, codexAccount: String? = nil) {
        var environment = ProcessInfo.processInfo.environment
        let account = getpwuid(getuid())?.pointee
        let shell = account?.pw_shell.map { String(cString: $0) } ?? "/bin/zsh"
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        environment["SHELL"] = shell
        environment["HOME"] = home
        environment["SWIPE_NOTCH_WORKSPACE"] = directory.path
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["PATH"] = TerminalAgent.searchPath(environment["PATH"])
        if installed?.agent == .codex, let codexAccount {
            let profile = ProjectStore.codexHome(for: codexAccount)
            do {
                try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                environment["CODEX_HOME"] = profile.path
            } catch {
                onExit?()
                return
            }
        }
        agent = installed?.agent
        let command = installed.map { [$0.executable] + activityArguments(for: $0.agent, environment: &environment) } ?? []

        // Launch the selected agent in a login environment, then leave a shell available
        // when the user exits the agent or the command cannot start.
        let launch = """
            if ! cd -- "$SWIPE_NOTCH_WORKSPACE"; then
                print -u2 'Swipe Notch could not open the project folder.'
                cd -- "$HOME"
                exec "$SHELL" -l
            fi
            unset SWIPE_NOTCH_WORKSPACE
            if (( $# )); then
                "$@"
            fi
            if [[ -n "$NOTCH_ACTIVITY_FILE" ]]; then
                printf '%s' idle >| "$NOTCH_ACTIVITY_FILE"
                unset NOTCH_ACTIVITY_FILE
            fi
            exec "$SHELL" -l
            """
        startProcess(
            executable: "/bin/zsh",
            args: ["-lic", launch, "swipe-notch"] + command,
            environment: environment.map { "\($0.key)=\($0.value)" },
            currentDirectory: directory.path
        )
    }

    private func activityArguments(for agent: TerminalAgent, environment: inout [String: String]) -> [String] {
        guard [.claude, .pi, .opencode].contains(agent) else { return [] }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("notch-activity-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                     attributes: [.posixPermissions: 0o700])
        } catch {
            return []
        }
        let file = directory.appendingPathComponent("state")
        activityDirectory = directory
        environment["NOTCH_ACTIVITY_FILE"] = file.path
        activityTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                  let status = TerminalActivity(rawValue: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }
            DispatchQueue.main.async { [weak self] in self?.report(status) }
        }

        switch agent {
        case .claude:
            let phases = ["UserPromptSubmit": "working", "PreToolUse": "working", "PostToolUse": "working",
                          "PermissionRequest": "blocked", "Stop": "done", "SessionEnd": "idle"]
            let hooks = phases.mapValues { state in
                let command = """
                    if [ -n "$NOTCH_ACTIVITY_FILE" ]; then
                        printf '%s' '\(state)' > "$NOTCH_ACTIVITY_FILE.$$" &&
                            /bin/mv -f "$NOTCH_ACTIVITY_FILE.$$" "$NOTCH_ACTIVITY_FILE"
                    fi
                    """
                return [["hooks": [["type": "command", "command": command]]]]
            }
            guard let data = try? JSONSerialization.data(withJSONObject: ["hooks": hooks]) else { return [] }
            return ["--settings", String(decoding: data, as: UTF8.self)]
        case .pi:
            guard let path = Bundle.main.path(forResource: "pi_activity", ofType: "ts") else { return [] }
            return ["-e", path]
        case .opencode:
            guard let url = Bundle.main.url(forResource: "opencode_activity", withExtension: "mjs") else { return [] }
            var config: [String: Any] = [:]
            if let existing = environment["OPENCODE_CONFIG_CONTENT"], !existing.isEmpty {
                guard let parsed = (try? JSONSerialization.jsonObject(with: Data(existing.utf8))) as? [String: Any] else {
                    return []
                }
                config = parsed
            }
            var plugins = (config["plugin"] as? [Any]) ?? []
            plugins.append(url.absoluteString)
            config["plugin"] = plugins
            if let data = try? JSONSerialization.data(withJSONObject: config) {
                environment["OPENCODE_CONFIG_CONTENT"] = String(decoding: data, as: UTF8.self)
            }
            return []
        default:
            return []
        }
    }

    override func dataReceived(slice: ArraySlice<UInt8>) {
        if agent == .codex {
            for status in parser.consume(slice) { report(status) }
        }
        super.dataReceived(slice: slice)
    }

    private func report(_ status: TerminalActivity) {
        guard status != lastActivity else { return }
        lastActivity = status
        onActivity?(status)
    }

    func stopShell() {
        cleanupActivity()
        terminate()
    }

    private func cleanupActivity() {
        activityTimer?.invalidate()
        activityTimer = nil
        if let activityDirectory {
            try? FileManager.default.removeItem(at: activityDirectory)
            self.activityDirectory = nil
        }
    }

    override func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        super.processTerminated(source, exitCode: exitCode)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.cleanupActivity()
            self.report(.idle)
            self.onExit?()
        }
    }
}
