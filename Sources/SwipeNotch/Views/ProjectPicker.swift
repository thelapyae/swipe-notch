import AppKit

@MainActor
final class ProjectPicker: NSPopUpButton {
    var onSelect: ((URL?) -> Void)?
    var onSession: ((TerminalSessionKey) -> Void)?
    var onCloseSession: (() -> Void)?
    var onSettings: (() -> Void)?
    var onCodexAccount: ((String?) -> Void)?
    var onAddCodexAccount: (() -> Void)?
    var onRenameCodexAccount: (() -> Void)?

    init() {
        super.init(frame: .zero, pullsDown: false)
        bezelStyle = .recessed
        font = .systemFont(ofSize: 12, weight: .medium)
        setAccessibilityLabel("Project folder")
        update(folders: [], selected: nil)
    }

    required init?(coder: NSCoder) { nil }

    func update(folders: [URL], selected: URL?, sessions: [TerminalSessionKey] = [],
                current: TerminalSessionKey? = nil, codexAccounts: [String]? = nil,
                selectedCodexAccount: String? = nil, defaultCodexAccountName: String = "Default Account",
                accountName: ((String) -> String)? = nil) {
        let menu = NSMenu()
        let home = menu.addItem(withTitle: "Home", action: #selector(selectFolder(_:)), keyEquivalent: "")
        home.target = self
        home.image = NSImage(systemSymbolName: "house", accessibilityDescription: nil)
        for folder in folders {
            let item = menu.addItem(withTitle: folder.lastPathComponent, action: #selector(selectFolder(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = folder
            item.toolTip = folder.path
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        }
        if let codexAccounts {
            menu.addItem(.separator())
            let defaultAccount = menu.addItem(withTitle: "Codex: \(defaultCodexAccountName)", action: #selector(selectCodexAccount(_:)), keyEquivalent: "")
            defaultAccount.target = self
            defaultAccount.state = selectedCodexAccount == nil ? .on : .off
            for account in codexAccounts {
                let item = menu.addItem(withTitle: "Codex: \(accountName?(account) ?? account)", action: #selector(selectCodexAccount(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = account
                item.state = selectedCodexAccount == account ? .on : .off
            }
            let add = menu.addItem(withTitle: "Add Codex Account…", action: #selector(addCodexAccount), keyEquivalent: "")
            add.target = self
            let rename = menu.addItem(withTitle: "Rename Codex Account…", action: #selector(renameCodexAccount), keyEquivalent: "")
            rename.target = self
        }
        if sessions.count > 1 {
            menu.addItem(.separator())
            for (index, session) in sessions.enumerated() {
                let item = menu.addItem(withTitle: "Session \(index + 1)", action: #selector(selectSession(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = session
                item.state = session == current ? .on : .off
            }
        }
        menu.addItem(.separator())
        if current != nil {
            let close = menu.addItem(withTitle: "Close Session", action: #selector(closeSession), keyEquivalent: "w")
            close.keyEquivalentModifierMask = .command
            close.target = self
        }
        let settings = menu.addItem(withTitle: "Manage Projects…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        self.menu = menu
        let selectedItem = selected.flatMap { folder in menu.items.first { ($0.representedObject as? URL) == folder } } ?? home
        if codexAccounts != nil {
            let name = selectedCodexAccount.map { accountName?($0) ?? $0 } ?? defaultCodexAccountName
            selectedItem.title = "\(name) · \(selectedItem.title)"
            toolTip = "Codex: \(name) · \(selected?.path ?? ProjectStore.home.path)"
            setAccessibilityLabel("Codex account and project folder")
        } else {
            toolTip = selected?.path ?? "Choose a project folder"
            setAccessibilityLabel("Project folder")
        }
        select(selectedItem)
    }

    @objc private func selectFolder(_ item: NSMenuItem) {
        onSelect?(item.representedObject as? URL)
    }

    @objc private func selectSession(_ item: NSMenuItem) {
        if let session = item.representedObject as? TerminalSessionKey { onSession?(session) }
    }

    @objc private func closeSession() { onCloseSession?() }

    @objc private func selectCodexAccount(_ item: NSMenuItem) {
        onCodexAccount?(item.representedObject as? String)
    }

    @objc private func addCodexAccount() { onAddCodexAccount?() }

    @objc private func renameCodexAccount() { onRenameCodexAccount?() }

    @objc private func openSettings() { onSettings?() }
}
