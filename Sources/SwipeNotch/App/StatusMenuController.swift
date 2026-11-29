import AppKit

@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let projects: ProjectStore
    var onOpenAgent: ((TerminalAgent) -> Void)?
    var onTogglePanel: (() -> Void)?
    var onGuide: (() -> Void)?
    var onSettings: (() -> Void)?
    var onMenuOpen: (() -> Void)?
    var onToggleGestures: (() -> Void)?

    private var installed: [TerminalAgent] = []
    private var launcher: NSMenu?
    private lazy var usage = AgentUsage(projects: projects)
    private var usageItems: [NSMenuItem] = []
    private var refreshItem: NSMenuItem?
    private var agentSectionStart = 0
    private var statusItem: NSStatusItem?
    private var gestureItem: NSMenuItem?

    init(projects: ProjectStore) {
        self.projects = projects
        super.init()
    }

    func startUsageUpdates() {
        usage.onChange = { [weak self] in self?.updateUsageMenu() }
        usage.activate()
    }

    func stopUsageUpdates() { usage.deactivate() }

    func showHotKeyHint() {
        statusItem?.menu?.items.first?.title = "Show or Hide Swipe Notch (⌃⌥Space)"
    }

    func updateGestureState(requested: Bool, enabled: Bool) {
        gestureItem?.state = enabled ? .on : .off
        gestureItem?.title = requested && !enabled
            ? "Four-Finger Swipe Down (Unavailable)" : "Four-Finger Swipe Down"
    }

    @objc private func togglePanelFromMenu() { onTogglePanel?() }

    @objc private func toggleGesturesFromMenu() { onToggleGestures?() }

    @objc private func showSettings() { DispatchQueue.main.async { [weak self] in self?.onSettings?() } }

    @objc private func showGuide() { DispatchQueue.main.async { [weak self] in self?.onGuide?() } }

    func install() {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "Swipe Notch")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Show or Hide Swipe Notch", action: #selector(togglePanelFromMenu), keyEquivalent: "")
        menu.addItem(.separator())
        gestureItem = menu.addItem(withTitle: "Four-Finger Swipe Down", action: #selector(toggleGesturesFromMenu), keyEquivalent: "")
        menu.addItem(.separator())
        let openAgents = menu.addItem(withTitle: "Open Agent", action: nil, keyEquivalent: "")
        let launcher = NSMenu(title: openAgents.title)
        self.launcher = launcher
        menu.setSubmenu(launcher, for: openAgents)
        populateLauncher()
        let heading = menu.addItem(withTitle: "Agent Usage", action: nil, keyEquivalent: "")
        heading.isEnabled = false
        agentSectionStart = menu.items.count
        menu.addItem(.separator())
        refreshItem = menu.addItem(withTitle: "Refresh Usage", action: #selector(refreshUsage), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Gesture Guide…", action: #selector(showGuide), keyEquivalent: "")
        let quit = menu.addItem(withTitle: "Quit Swipe Notch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != nil { item.target = self }
        quit.target = NSApp
        status.menu = menu
        statusItem = status
        updateUsageMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        onMenuOpen?()
        usage.refreshIfNeeded()
        updateUsageMenu()
    }

    func setInstalledAgents(_ agents: [InstalledAgent]) {
        installed = agents.map(\.agent)
        populateLauncher()
        updateUsageMenu()
    }

    private func populateLauncher() {
        guard let launcher else { return }
        launcher.removeAllItems()
        for (index, agent) in installed.enumerated() {
            launcher.addItem(agentLauncher(agent, index: index))
        }
        launcher.supermenu?.items.first(where: { $0.submenu === launcher })?.isHidden = installed.isEmpty
    }

    private func updateUsageMenu() {
        guard let menu = statusItem?.menu else { return }
        usageItems.forEach { menu.removeItem($0) }
        usageItems.removeAll()
        for (index, agent) in installed.enumerated() {
            if agent == .codex {
                let accounts: [(String?, String)] = [(nil, projects.defaultCodexAccountName)] +
                    projects.codexAccounts.map { ($0, projects.displayName(for: $0)) }
                usageItems.append(agentLauncher(agent, index: index))
                for (id, name) in accounts {
                    usageItems.append(staticUsageRow(name, indentation: 1, heading: true))
                    let snapshot = id.flatMap { usage.codexSnapshot(for: $0) } ??
                        (id == nil ? usage.snapshot(for: .codex) : nil)
                    if let snapshot {
                        appendUsage(snapshot, agent: agent, indentation: 2)
                    }
                }
                continue
            }
            guard let snapshot = usage.snapshot(for: agent),
                  !snapshot.meters.isEmpty || snapshot.balance != nil else { continue }
            usageItems.append(agentLauncher(agent, index: index))
            if agent == .pi, let provider = usage.piProvider {
                usageItems.append(usageRow("Provider: \(provider.name) · CLI account shown", agent: agent, detail: true))
            }
            appendUsage(snapshot, agent: agent, indentation: 1)
        }
        if usageItems.isEmpty, !usage.refreshing {
            let empty = NSMenuItem(title: "No quota or credits reported", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            usageItems.append(empty)
        }
        for (offset, item) in usageItems.enumerated() {
            menu.insertItem(item, at: agentSectionStart + offset)
        }
        refreshItem?.isEnabled = !usage.refreshing
        refreshItem?.title = usage.refreshing ? "Checking Usage…" : "Refresh Usage"
        if let updatedAt = usage.updatedAt {
            let prefix = usage.isStale ? "Last successful refresh" : "Last updated"
            refreshItem?.toolTip = "\(prefix) \(updatedAt.formatted(date: .omitted, time: .shortened))"
        }
    }

    private func appendUsage(_ snapshot: UsageSnapshot, agent: TerminalAgent, indentation: Int) {
        for meter in snapshot.meters {
            let left = Int(meter.remaining.rounded())
            let reset = meter.reset.map { " · Resets " + $0.formatted(.dateTime.weekday(.abbreviated).hour().minute()) } ?? ""
            let blocks = min(5, max(0, Int((meter.remaining / 20).rounded())))
            let bar = String(repeating: "▰", count: blocks) + String(repeating: "▱", count: 5 - blocks)
            let title = "\(meter.label)  \(bar)  \(left)% left\(reset)"
            usageItems.append(indentation == 2 ? staticUsageRow(title, indentation: 2)
                                                : usageRow(title, agent: agent, detail: true))
        }
        if let balance = snapshot.balance {
            usageItems.append(indentation == 2 ? staticUsageRow(balance, indentation: 2)
                                                : usageRow(balance, agent: agent, detail: true))
        }
        if indentation == 2, snapshot.meters.isEmpty, snapshot.balance == nil, let note = snapshot.note {
            usageItems.append(staticUsageRow(note, indentation: 2))
        }
    }

    private func staticUsageRow(_ title: String, indentation: Int, heading: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = true
        item.indentationLevel = indentation
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: heading ? 12 : 11, weight: heading ? .semibold : .regular),
            .foregroundColor: heading ? NSColor.labelColor : NSColor.secondaryLabelColor
        ])
        return item
    }

    private func agentLauncher(_ agent: TerminalAgent, index: Int) -> NSMenuItem {
        let item = usageRow(agent.name, agent: agent)
        item.image = agent.icon
        if let key = AgentShortcuts.key(at: index) {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = [.command, .option]
        }
        item.toolTip = "Open \(agent.name) in the notch"
        return item
    }

    private func usageRow(_ title: String, agent: TerminalAgent, detail: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(openAgent(_:)), keyEquivalent: "")
        item.target = self
        item.isEnabled = true
        item.representedObject = agent.rawValue
        if detail {
            item.indentationLevel = 1
            item.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ])
        }
        return item
    }

    @objc private func openAgent(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String, let agent = TerminalAgent(rawValue: name) else { return }
        // Let AppKit end status-menu tracking before hiding the menu bar.
        DispatchQueue.main.async { [weak self] in self?.onOpenAgent?(agent) }
    }

    @objc private func refreshUsage() {
        usage.refresh()
    }
}
