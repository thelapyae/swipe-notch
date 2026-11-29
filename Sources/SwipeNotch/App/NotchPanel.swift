import AppKit
import Carbon.HIToolbox
import QuartzCore

@MainActor
final class NotchPanel: NSPanel {
    private static let surface = NSColor.black
    private let container = NSView()
    private let silhouette = CAShapeLayer()
    var onReveal: (() -> Void)?
    private var installed: [InstalledAgent] = []
    private var selected: TerminalAgent?
    private let switcher = AgentSwitcher()
    private let projects: ProjectStore
    private let projectPicker = ProjectPicker()
    var onProjectSettings: (() -> Void)?
    var onRenameCodexAccount: (() -> Void)?
    private lazy var activityBadge = ActivityBadge { [weak self] session in
        guard let self else { return }
        let folder = session.directory == ProjectStore.home ? nil : session.directory
        guard folder.map({ self.projects.folders.contains($0) && ProjectStore.isAvailable($0) }) ?? true else { return }
        self.projects.select(folder, for: session.agent)
        self.reveal(agent: session.agent)
        self.activateSession(session)
    }
    private var terminals: [TerminalSessionKey: ShellTerminal] = [:]
    private var sessionOrder: [TerminalSessionKey] = []
    private var activeSession: TerminalSessionKey?
    private var terminal: ShellTerminal? { activeSession.flatMap { terminals[$0] } }
    private var previousApp: NSRunningApplication?
    private var savedPresentation: (options: NSApplication.PresentationOptions, policy: NSApplication.ActivationPolicy)?
    private var geometry: NotchGeometry?
    private var transition = 0
    private var pulling = false
    private var pullTimer: Timer?
    private var lastPullUpdate: CFTimeInterval = 0
    private var activationFallbackTransition: Int?
    private(set) var isPresented = false

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func becomeKey() {
        super.becomeKey()
        makeFirstResponder(terminal)
    }

    @discardableResult
    func focusTerminal() -> Bool {
        guard isPresented, let terminal else { return false }
        if NSApp.isActive {
            NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        }
        makeKeyAndOrderFront(nil)
        return makeFirstResponder(terminal) && isKeyWindow && firstResponder === terminal
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // The neck extends into the menu-bar strip above the visible desktop.
        frameRect
    }

    init(projects: ProjectStore) {
        self.projects = projects
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)

        container.wantsLayer = true
        container.layer?.backgroundColor = Self.surface.cgColor
        container.layer?.mask = silhouette
        contentView = container
        container.addSubview(switcher)
        container.addSubview(projectPicker)
        projectPicker.onSelect = { [weak self] folder in
            DispatchQueue.main.async {
                guard let self else { return }
                self.projects.select(folder, for: self.selected)
                self.focusTerminal()
            }
        }
        projectPicker.onSession = { [weak self] session in
            DispatchQueue.main.async { self?.activateSession(session) }
        }
        projectPicker.onCloseSession = { [weak self] in
            DispatchQueue.main.async { self?.closeActiveSession() }
        }
        projectPicker.onSettings = { [weak self] in
            DispatchQueue.main.async { self?.onProjectSettings?() }
        }
        projectPicker.onCodexAccount = { [weak self] account in
            guard let self else { return }
            self.projects.selectCodexAccount(account)
        }
        projectPicker.onAddCodexAccount = { [weak self] in
            guard let self else { return }
            _ = self.projects.addCodexAccount()
        }
        projectPicker.onRenameCodexAccount = { [weak self] in
            self?.onRenameCodexAccount?()
        }
        updateProjects()
        switcher.onSelect = { [weak self] agent in self?.reveal(agent: agent) }
    }

    func updateAgents(_ installed: [InstalledAgent]) {
        guard installed != self.installed else { return }
        self.installed = installed
        switcher.setAgents(installed.map(\.agent))
        switcher.setSelected(selected)
        layoutContents()
        if isPresented, selected == nil, let first = installed.first {
            select(first)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            switch event.charactersIgnoringModifiers {
            case ",":
                onProjectSettings?()
                return
            case "w":
                if !event.isARepeat { closeActiveSession() }
                return
            case "d":
                if !event.isARepeat, let agent = installed.first(where: { $0.agent == selected }) {
                    select(agent, duplicate: true)
                }
                return
            case "v":
                terminal?.paste(self)
                return
            default:
                break
            }
        }
        guard event.type == .keyDown, isPresented,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == [.command, .option] else {
            super.sendEvent(event)
            return
        }
        if let key = event.charactersIgnoringModifiers,
           let index = AgentShortcuts.index(for: key, count: installed.count) {
            if selected != installed[index].agent { select(installed[index]) }
            return
        }
        if installed.count > 1, event.keyCode == kVK_LeftArrow || event.keyCode == kVK_RightArrow {
            cycleAgent(event.keyCode == kVK_RightArrow ? .next : .previous)
            return
        }
        super.sendEvent(event)
    }

    private func cycleAgent(_ direction: AgentDirection) {
        guard isPresented, installed.count > 1 else { return }
        let current = installed.firstIndex { $0.agent == selected } ?? (direction == .next ? -1 : 0)
        let index = (current + direction.offset + installed.count) % installed.count
        select(installed[index])
    }

    func reveal(agent: TerminalAgent? = nil) {
        let requested = installed.first { $0.agent == (agent ?? selected) }
        if isPresented {
            if let requested, requested.agent != selected { select(requested) }
            requestKeyboardFocus()
            return
        }
        onReveal?()
        updateProjects()
        guard let next = prepareGeometry() else { return }
        let start = currentPath ?? next.path(progress: 0)
        stopTrackingPull()
        isPresented = true
        activityBadge.setTerminalVisible(true)
        animate(from: start, to: next.path(progress: 1)) { [weak self] in
            guard let self, self.isPresented else { return }
            self.hasShadow = true
            self.invalidateShadow()
        }
        beginFocusMode()
        select(requested ?? installed.first)
        requestKeyboardFocus()
    }

    private func select(_ installedAgent: InstalledAgent?, duplicate: Bool = false) {
        guard let geometry else { return }
        let agent = installedAgent?.agent
        let directory = projects.folder(for: agent) ?? ProjectStore.home
        let account = agent == .codex ? projects.selectedCodexAccount : nil
        let existing = sessionOrder.last { $0.agent == agent && $0.directory == directory && $0.codexAccount == account }
        let currentMatches = activeSession?.agent == agent && activeSession?.directory == directory && activeSession?.codexAccount == account
        let resume = currentMatches ? activeSession : existing
        let session = (!duplicate ? resume.flatMap { terminals[$0] == nil ? nil : $0 } : nil)
            ?? TerminalSessionKey(agent: agent, directory: directory, codexAccount: account)
        terminal?.isHidden = true
        activeSession = session
        selected = session.agent
        switcher.setSelected(session.agent)

        let frame = geometry.terminalFrame(agentCount: installed.count, hasProjectPicker: true)
        if let terminal {
            terminal.frame = frame
            terminal.isHidden = false
        } else {
            let view = ShellTerminal(frame: frame)
            view.font = NSFont(name: "MesloLGSNFM-Regular", size: 13)
                ?? .monospacedSystemFont(ofSize: 13, weight: .regular)
            view.nativeBackgroundColor = Self.surface
            view.nativeForegroundColor = NSColor(srgbRed: 0.87, green: 0.89, blue: 0.93, alpha: 1)
            if session.agent != nil {
                view.onActivity = { [weak self] activity in self?.activityBadge.record(activity, for: session) }
            }
            terminals[session] = view
            sessionOrder.append(session)
            view.onExit = { [weak self] in self?.removeSession(session, stopProcess: false) }
            container.addSubview(view, positioned: .below, relativeTo: switcher)
            view.startShell(with: installedAgent, directory: directory, codexAccount: account)
        }
        refreshProjectPicker()
        focusTerminal()
    }

    private func closeActiveSession() {
        guard isPresented, let activeSession else { return }
        removeSession(activeSession, stopProcess: true)
    }

    private func removeSession(_ session: TerminalSessionKey, stopProcess: Bool) {
        guard let view = terminals.removeValue(forKey: session) else { return }
        sessionOrder.removeAll { $0 == session }
        activityBadge.record(.idle, for: session)
        if stopProcess { view.stopShell() }
        view.removeFromSuperview()
        if activeSession == session {
            activeSession = nil
            if let next = sessionOrder.last(where: { $0.agent == session.agent && $0.directory == session.directory && $0.codexAccount == session.codexAccount }) {
                activateSession(next)
            } else {
                dismiss()
                refreshProjectPicker()
            }
        } else {
            refreshProjectPicker()
        }
    }

    private func activateSession(_ session: TerminalSessionKey) {
        guard let view = terminals[session], let geometry else { return }
        terminal?.isHidden = true
        activeSession = session
        selected = session.agent
        if session.agent == .codex, projects.selectedCodexAccount != session.codexAccount {
            projects.selectCodexAccount(session.codexAccount)
        }
        switcher.setSelected(selected)
        view.frame = geometry.terminalFrame(agentCount: installed.count, hasProjectPicker: true)
        view.isHidden = false
        refreshProjectPicker()
        focusTerminal()
    }

    private func refreshProjectPicker() {
        let folder = projects.folder(for: selected)
        let directory = folder ?? ProjectStore.home
        let sessions = sessionOrder.filter {
            $0.agent == selected && $0.directory == directory &&
            (selected != .codex || $0.codexAccount == projects.selectedCodexAccount)
        }
        projectPicker.update(folders: projects.folders.filter(ProjectStore.isAvailable), selected: folder,
                             sessions: sessions, current: activeSession,
                             codexAccounts: selected == .codex ? projects.codexAccounts : nil,
                             selectedCodexAccount: projects.selectedCodexAccount,
                             defaultCodexAccountName: projects.defaultCodexAccountName,
                             accountName: { [weak self] account in self?.projects.displayName(for: account) ?? account })
    }

    func updateProjects() {
        refreshProjectPicker()
        let directory = projects.folder(for: selected) ?? ProjectStore.home
        guard isPresented, activeSession?.directory != directory ||
              (selected == .codex && activeSession?.codexAccount != projects.selectedCodexAccount) else { return }
        let agent = installed.first { $0.agent == selected } ?? installed.first
        select(agent)
    }

    private func layoutContents() {
        guard let geometry else { return }
        switcher.frame = geometry.agentSwitcherFrame(count: installed.count, hasProjectPicker: true)
        projectPicker.frame = geometry.projectPickerFrame()
        terminal?.frame = geometry.terminalFrame(agentCount: installed.count, hasProjectPicker: true)
    }

    private var currentPath: CGPath? {
        guard isVisible else { return nil }
        return silhouette.presentation()?.path ?? silhouette.path
    }

    private func prepareGeometry() -> NotchGeometry? {
        if isVisible { return geometry }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main else { return nil }

        let next = NotchGeometry(screen: screen)
        geometry = next
        previousApp = NSWorkspace.shared.frontmostApplication
        setFrame(next.frame, display: true)
        silhouette.frame = container.bounds
        layoutContents()
        return next
    }

    func handleGesture(_ event: NotchGesture) {
        switch event {
        case .switchAgent(let direction):
            cycleAgent(direction)
        case .changed(let distance):
            lastPullUpdate = CACurrentMediaTime()
            if !pulling {
                guard isPresented || !isVisible, prepareGeometry() != nil else { return }
                pulling = true
                startPullWatchdog()
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    hasShadow = false
                    transition += 1
                }
            }
            guard let geometry, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let progress = isPresented
                ? 1 + min(distance * 0.22, 0.045)
                : min(distance * 3.1, 1.045)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            silhouette.removeAnimation(forKey: "notchTransition")
            silhouette.path = geometry.path(progress: progress)
            CATransaction.commit()
            if !isVisible {
                activityBadge.setTerminalVisible(true)
                orderFrontRegardless()
            }

        case .ended(let commit):
            guard pulling else { return }
            stopTrackingPull()
            if commit {
                if isPresented { dismiss() } else { reveal() }
            } else if let geometry, let start = currentPath {
                let expanded = isPresented
                animate(from: start, to: geometry.path(progress: expanded ? 1 : 0), closing: !expanded) { [weak self] in
                    guard let self else { return }
                    if self.isPresented {
                        self.hasShadow = true
                        self.invalidateShadow()
                    } else {
                        self.finishCollapse(restoreFocus: false)
                    }
                }
            }
        }
    }

    private func startPullWatchdog() {
        // A system gesture can interrupt contact delivery before the release frame.
        let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, CACurrentMediaTime() - self.lastPullUpdate > 0.40 else { return }
                self.handleGesture(.ended(commit: false))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pullTimer = timer
    }

    private func stopTrackingPull() {
        pulling = false
        pullTimer?.invalidate()
        pullTimer = nil
    }

    private func requestKeyboardFocus() {
        focusTerminal()
        guard !NSApp.isActive else { return }
        NSApp.activate()
        let currentTransition = transition
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.isPresented, self.transition == currentTransition else { return }
            if NSApp.isActive {
                self.focusTerminal()
                return
            }
            // Launch Services can foreground the existing app after a global
            // gesture arrives while another application owns activation.
            guard self.activationFallbackTransition != currentTransition else { return }
            self.activationFallbackTransition = currentTransition
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
        }
    }

    func dismiss(restoringFocus: Bool = true, completion: (() -> Void)? = nil) {
        guard isPresented, let geometry else {
            handleGesture(.ended(commit: false))
            completion?()
            return
        }
        stopTrackingPull()
        isPresented = false
        let restoreFocus = restoringFocus && isKeyWindow && NSApp.isActive
        let start = currentPath ?? geometry.path(progress: 1)
        hasShadow = false
        animate(from: start, to: geometry.path(progress: 0), closing: true) { [weak self] in
            self?.finishCollapse(restoreFocus: restoreFocus)
            completion?()
        }
    }

    private func finishCollapse(restoreFocus: Bool) {
        let appToRestore = restoreFocus && NSApp.isActive ? previousApp : nil
        orderOut(nil)
        activityBadge.setTerminalVisible(false)
        endFocusMode()
        previousApp = nil
        if let appToRestore, appToRestore != NSRunningApplication.current {
            appToRestore.activate()
        }
    }

    func stopShell() {
        stopTrackingPull()
        endFocusMode()
        terminals.values.forEach { $0.stopShell() }
    }

    private func beginFocusMode() {
        guard savedPresentation == nil else { return }
        savedPresentation = (NSApp.presentationOptions, NSApp.activationPolicy())
        NSApp.setActivationPolicy(.regular)
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
    }

    private func endFocusMode() {
        guard let savedPresentation else { return }
        NSApp.presentationOptions = savedPresentation.options
        self.savedPresentation = nil
        NSApp.setActivationPolicy(savedPresentation.policy)
    }

    private func animate(from start: CGPath, to end: CGPath, closing: Bool = false,
                         completion: (() -> Void)? = nil) {
        transition += 1
        let currentTransition = transition
        let animation: CABasicAnimation
        if closing {
            let collapse = CABasicAnimation(keyPath: "path")
            collapse.duration = 0.18
            collapse.timingFunction = CAMediaTimingFunction(controlPoints: 0.31, 0.07, 0.46, 1)
            animation = collapse
        } else {
            let spring = CASpringAnimation(keyPath: "path")
            spring.mass = 0.78
            spring.stiffness = 525
            spring.damping = 34
            spring.duration = min(0.30, spring.settlingDuration)
            animation = spring
        }
        animation.fromValue = start
        animation.toValue = end
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : animation.duration

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        silhouette.removeAnimation(forKey: "notchTransition")
        silhouette.path = end
        if duration > 0 { silhouette.add(animation, forKey: "notchTransition") }
        CATransaction.commit()

        guard duration > 0 else {
            completion?()
            return
        }
        // Complete even when WindowServer stops rendering an offscreen panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard self?.transition == currentTransition else { return }
            completion?()
        }
    }
}
