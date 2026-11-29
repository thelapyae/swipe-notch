import AppKit

@MainActor
final class ProjectSettings: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    private let store: ProjectStore
    var onClose: (() -> Void)?
    var isVisible: Bool { window?.isVisible == true }
    private let table = NSTableView()
    private lazy var removeButton = NSButton(title: "Remove", target: self, action: #selector(removeFolder))

    init(store: ProjectStore) {
        self.store = store
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 300),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Swipe Notch Settings"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 400, height: 230)
        super.init(window: window)
        window.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.title = "Project Folder"
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.delegate = self
        table.dataSource = self
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = table

        let add = NSButton(title: "Add Folder…", target: self, action: #selector(addFolders))
        let renameAccount = NSButton(title: "Rename Codex Account…", target: self, action: #selector(renameSelectedCodexAccount))
        let buttons = NSStackView(views: [add, removeButton, renameAccount])
        buttons.spacing = 8
        let layout = NSStackView(views: [scroll, buttons])
        layout.orientation = .vertical
        layout.alignment = .leading
        layout.spacing = 12
        layout.translatesAutoresizingMaskIntoConstraints = false
        if let content = window.contentView {
            content.addSubview(layout)
            NSLayoutConstraint.activate([
                layout.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
                layout.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
                layout.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
                layout.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
                scroll.widthAnchor.constraint(equalTo: layout.widthAnchor)
            ])
        }
        removeButton.isEnabled = false
        window.center()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        table.reloadData()
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func promptRenameCodexAccount() {
        guard let window else { return }
        let account = store.selectedCodexAccount
        let alert = NSAlert()
        alert.messageText = "Rename Codex Account"
        alert.informativeText = "This changes the name shown in Swipe Notch."
        let field = NSTextField(string: account.map(store.displayName(for:)) ?? store.defaultCodexAccountName)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            if let account { _ = self.store.renameCodexAccount(account, to: field.stringValue) }
            else { _ = self.store.renameDefaultCodexAccount(to: field.stringValue) }
        }
    }

    @objc private func renameSelectedCodexAccount() { promptRenameCodexAccount() }

    func windowWillClose(_ notification: Notification) { onClose?() }

    func numberOfRows(in tableView: NSTableView) -> Int { store.folders.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard store.folders.indices.contains(row) else { return nil }
        let folder = store.folders[row]
        let label = NSTextField(labelWithString: (folder.path as NSString).abbreviatingWithTildeInPath)
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = folder.path
        if !ProjectStore.isAvailable(folder) { label.textColor = .secondaryLabelColor }
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        removeButton.isEnabled = table.selectedRow >= 0
    }

    @objc private func addFolders() {
        guard let window else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = true
        picker.prompt = "Add Projects"
        picker.beginSheetModal(for: window) { [weak self] result in
            guard let self, result == .OK else { return }
            picker.urls.forEach(self.store.add)
            self.table.reloadData()
        }
    }

    @objc private func removeFolder() {
        let index = table.selectedRow
        guard store.folders.indices.contains(index) else { return }
        store.remove(store.folders[index])
        table.reloadData()
        removeButton.isEnabled = table.selectedRow >= 0
    }
}
