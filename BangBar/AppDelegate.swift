import AppKit
import OSLog
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "BangBar", category: "PanelLifecycle")
    var statusItem: NSStatusItem?
    var hoverPanel: HoverPanel?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    /// Empty until needed again after a display change.
    private var screenFrames: [NSRect] = []
    /// Well past the notch or menu bar plus the largest activation area Settings allows, 40 pt.
    private static let hoverStripHeight: CGFloat = 160
    private static let hoverStripMargin: CGFloat = 60
    private var hoverPollTimer: Timer?
    private var hoverPollDeadline: TimeInterval = 0
    private var nextHoverOpenAttempt: TimeInterval = 0
    private var workspaceObservers: [NSObjectProtocol] = []
    private var applicationObservers: [NSObjectProtocol] = []
    private var settingsWindow: NSWindow?
    private let calendarAlerts = CalendarAlertService()
    private let healthMonitor = AppHealthMonitor()
    private let keyboardSwitcher = KeyboardSwitcherService()
    // Lazy: notices wear the panel's theme, so the center is built after the panel.
    private lazy var notchNotices = NotchNoticeCenter(themeService: hoverPanel!.themeService)
    private lazy var keyboardSwitchNotice = KeyboardSwitchNoticeController(center: notchNotices)
    private lazy var liveActivities = LiveActivityController(center: notchNotices)
    private var compactExpansionGraceUntil: Date = .distantPast
    private let fileDrag = FileDragDetector()
    private var terminalHotKey: GlobalHotKey?
    private var terminalShortcutObservations: [NSKeyValueObservation] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        BangBarSettings.registerDefaults()
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.accessory)
        setupStatusBar()
        setupHoverPanel()
        startMouseTracking()
        startWorkspaceTracking()
        calendarAlerts.start()
        notchNotices.isSuppressed = { [weak self] in self?.hoverPanel?.isExpandedMode == true }
        hoverPanel?.agentStatus.onAttention = { [weak self] in self?.notchNotices.present(.activity(.agent($0))) }
        notchNotices.compactPanelFrame = { [weak self] in self?.hoverPanel?.compactPanelFrame }
        notchNotices.setCompactStripCovered = { [weak self] in self?.hoverPanel?.setCompactContentCovered($0) }
        keyboardSwitcher.onAutoSwitch = { [weak self] original, replacement in
            guard let self, UserDefaults.standard.bool(forKey: BangBarSettings.Key.keyboardSwitcherShowsNotice) else { return }
            keyboardSwitchNotice.show(original: original, replacement: replacement)
        }
        keyboardSwitcher.onAutoSwitchUndo = { [weak self] in
            self?.keyboardSwitchNotice.dismiss()
        }
        keyboardSwitcher.ignoresTyping = { [weak self] in
            self?.hoverPanel?.isTerminalFocused == true
        }
        keyboardSwitcher.start()
        registerTerminalHotKey()
        // KVO on just these keys: UserDefaults.didChangeNotification fires for every write in the app.
        terminalShortcutObservations = [\UserDefaults.terminalShortcutKeyCode, \UserDefaults.terminalShortcutModifiers].map {
            UserDefaults.standard.observe($0) { [weak self] _, _ in
                DispatchQueue.main.async { self?.registerTerminalHotKey() }
            }
        }
        liveActivities.start()
        healthMonitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopMouseTracking()
        hoverPanel?.terminateTerminal()
        terminalHotKey?.invalidate()
        terminalShortcutObservations.removeAll()
        keyboardSwitcher.stop()
        liveActivities.stop()
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceObservers.removeAll()
        applicationObservers.forEach(NotificationCenter.default.removeObserver)
        applicationObservers.removeAll()
        healthMonitor.markCleanShutdown()
    }

    // MARK: - Status Bar

    func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem?.button {
            let image = NSImage(named: "statusbar")
                ?? NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: "BangBar")
            image?.size = NSSize(width: 18, height: 18)
            image?.isTemplate = true

            button.image = image
            button.action = #selector(statusBarClicked)
            button.target = self
        }
    }

    @objc func statusBarClicked() {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Показать панель", action: #selector(showPanel), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Настройки...", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Выйти", action: #selector(quit), keyEquivalent: "q"))
        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    // MARK: - Panel Setup

    func setupHoverPanel() {
        hoverPanel = HoverPanel()
        hoverPanel?.onHoverEvent = { [weak self] event in
            self?.handleMouseMove(event)
        }
        hoverPanel?.onAwaitsHoverExit = { [weak self] in
            self?.pollHoverForAWhile()
        }
        hoverPanel?.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
    }

    // MARK: - Mouse Tracking

    func startMouseTracking() {
        stopMouseTracking()
        // Drags send no mouse-moved events: mouse-up catches a drag released over the notch, and dragged events
        // let a file drag open the file shelf.
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .mouseEntered, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.handleMouseMove(event)
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown]) { [weak self] event in
            if event.type == .leftMouseDown {
                self?.fileDrag.ownMouseDown()
            } else {
                self?.handleMouseMove(event)
            }
            return event
        }
        logger.info("Mouse tracking started")
        pollHoverForAWhile()
    }

    /// Reevaluates a stationary pointer, whose last move an animation or a busy main run loop may have missed.
    /// Only needed for a moment after a move and while the open panel waits for the pointer to leave, so an idle
    /// pointer does not wake the app twice a second.
    private func pollHoverForAWhile() {
        hoverPollDeadline = ProcessInfo.processInfo.systemUptime + 2
        guard hoverPollTimer == nil else { return }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.pollHover()
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        hoverPollTimer = timer
    }

    private func pollHover() {
        if NSEvent.pressedMouseButtons == 0 {
            evaluateHover()
        }
        guard hoverPanel?.awaitsHoverExit != true, ProcessInfo.processInfo.systemUptime >= hoverPollDeadline else { return }
        hoverPollTimer?.invalidate()
        hoverPollTimer = nil
    }

    private func stopMouseTracking() {
        hoverPollTimer?.invalidate()
        hoverPollTimer = nil
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func startWorkspaceTracking() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.recoverPanel(reason: "wake")
        })
        workspaceObservers.append(center.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.recoverPanel(reason: "active-space-changed", isSpaceChange: true)
        })
        applicationObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.screenFrames = []
            self?.recoverPanel(reason: "screen-parameters-changed")
        })
    }

    private func recoverPanel(reason: String, isSpaceChange: Bool = false) {
        logger.notice("Recovering panel after \(reason, privacy: .public)")
        healthMonitor.checkpoint("panel-recovery-\(reason)")
        nextHoverOpenAttempt = 0
        compactExpansionGraceUntil = .distantPast
        startMouseTracking()
        if isSpaceChange {
            hoverPanel?.handleActiveSpaceChange(on: recoveryScreen())
        } else {
            hoverPanel?.recoverAfterSystemTransition(on: recoveryScreen())
        }
    }

    /// A panel on screen comes back where it is: an open panel sits on the display that was hovered, which with
    /// Active window need not be the frontmost window's. A hidden one follows the setting, with Pointer from where
    /// the panel last was.
    private func recoveryScreen() -> NSScreen? {
        if let panel = hoverPanel, panel.isVisible, let screen = panel.screen {
            return screen
        }
        return .forPanel(panelFrame: hoverPanel?.frame)
    }

    func handleMouseMove(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDragged:
            guard fileDrag.update(isNearPanel: isPointerNearPanel()) else { return }
            // A classified drag stays one after it leaves; only at the notch may it reopen the shelf.
            if isPointerNearPanel() {
                hoverPanel?.beginFileDrop()
            }
        case .leftMouseUp:
            fileDrag.mouseUp()
            hoverPanel?.endFileDrop()
        case .mouseMoved:
            fileDrag.mouseMoved()
        default:
            break
        }
        evaluateHover()
        pollHoverForAWhile()
    }

    private func isPointerNearPanel() -> Bool {
        guard let screen = screenContainingMouse(), screen.allowsPanelHover else { return false }
        return fileDropZone(on: screen).contains(NSEvent.mouseLocation)
    }

    /// Where a file drag opens the shelf: the whole area the open panel covers, not only the notch. macOS opens
    /// Mission Control when a drag reaches the top edge, so the shelf has to be open before the pointer gets there.
    private func fileDropZone(on screen: NSScreen) -> NSRect {
        let panelArea = PanelLayout.topCenteredFrame(
            width: max(hoverPanel?.frame.width ?? 0, PanelLayout.compactMinimumWidth),
            height: PanelLayout.expandedHeight(on: screen),
            on: screen
        )
        return panelArea.union(activationZone(around: triggerZone(on: screen), on: screen))
    }

    private func triggerZone(on screen: NSScreen) -> NSRect {
        PanelLayout.notchRect(on: screen) ?? PanelLayout.topCenteredFrame(
            width: hoverPanel?.hoverTriggerWidth ?? 560,
            height: NSStatusBar.system.thickness,
            on: screen
        )
    }

    private func activationZone(around triggerZone: NSRect, on screen: NSScreen) -> NSRect {
        PanelActivationGeometry.zone(
            around: triggerZone,
            threshold: BangBarSettings.panelActivationThreshold,
            screenFrame: screen.frame
        )
    }

    /// Every pointer move in the system lands here, and nearly all are far below anything that can open the panel.
    private func isFarFromPanel(_ point: NSPoint) -> Bool {
        guard !fileDrag.isDraggingFiles, hoverPanel?.awaitsHoverExit != true else { return false }
        if screenFrames.isEmpty { screenFrames = NSScreen.screens.map(\.frame) }
        guard let frame = screenFrames.first(where: { NSMouseInRect(point, $0, false) }) else { return false }
        // The panel's own frame matters too: a strip still shrinking into compact mode is as tall as the open panel.
        let panelBottom = hoverPanel.map { $0.isVisible ? $0.frame.minY : .infinity } ?? .infinity
        return point.y < min(frame.maxY - Self.hoverStripHeight, panelBottom - Self.hoverStripMargin)
    }

    private func evaluateHover() {
        let mouseLocation = NSEvent.mouseLocation
        if isFarFromPanel(mouseLocation) { return }
        guard let screen = screenContainingMouse() else { return }
        let screenFrame = screen.frame
        let triggerZone = triggerZone(on: screen)

        let activationThreshold = BangBarSettings.panelActivationThreshold
        let activationZone = activationZone(around: triggerZone, on: screen)
        let stableTriggerZone = triggerZone.insetBy(dx: -10, dy: -6)
        let isCompactMode = hoverPanel?.isCompactMode == true
        let panelIsOnMouseScreen = hoverPanel?.frame.intersects(screenFrame) == true
        let shouldOpenPanel = if !screen.allowsPanelHover {
            false
        } else if fileDrag.isDraggingFiles && fileDropZone(on: screen).contains(mouseLocation) {
            true
        } else if isCompactMode && panelIsOnMouseScreen {
            hoverPanel?.containsCompactHoverPoint(
                mouseLocation,
                activationThreshold: activationThreshold
            ) == true
        } else {
            activationZone.contains(mouseLocation)
        }

        if shouldOpenPanel {
            if let panel = hoverPanel,
               (!panel.isVisible || panel.isHiding || panel.isCompactMode || !panel.isOnActiveSpace || !panelIsOnMouseScreen),
               ProcessInfo.processInfo.systemUptime >= nextHoverOpenAttempt {
                // Give WindowServer time to apply Space membership before retrying.
                nextHoverOpenAttempt = ProcessInfo.processInfo.systemUptime + 0.75
                if panel.isCompactMode {
                    compactExpansionGraceUntil = Date().addingTimeInterval(0.85)
                }
                logger.debug("Opening panel from hover; visible=\(panel.isVisible) hiding=\(panel.isHiding) compact=\(panel.isCompactMode)")
                healthMonitor.checkpoint("panel-open-hover")
                panel.slideIn(on: screen)
            }
        } else {
            if let panel = hoverPanel, panel.isVisible, !panel.isHiding {
                guard Date() >= compactExpansionGraceUntil else { return }

                let panelFrame = panel.frame
                let hoverFrame = panelFrame.insetBy(dx: -10, dy: -8)

                if !panel.isCompactMode,
                   panel.dismissesOnHoverExit,
                   !hoverFrame.contains(mouseLocation),
                   !stableTriggerZone.contains(mouseLocation) {
                    panel.slideOut()
                }
            }
        }
    }

    // MARK: - Terminal Shortcut

    private func registerTerminalHotKey() {
        let defaults = UserDefaults.standard
        let keyCode = defaults.terminalShortcutKeyCode
        terminalHotKey?.invalidate()
        terminalHotKey = GlobalHotKey(
            keyCode: keyCode,
            modifiers: NSEvent.ModifierFlags(rawValue: UInt(max(defaults.terminalShortcutModifiers, 0)))
        ) { [weak self] in
            guard let self, let panel = self.hoverPanel else { return }
            self.healthMonitor.checkpoint("terminal-hotkey")
            // An open panel switches to the terminal where it is, rather than jumping to the Display setting's display.
            panel.toggleTerminal(on: panel.isExpandedMode ? nil : .forPanel())
        }
        if terminalHotKey == nil, keyCode >= 0 {
            logger.error("Terminal shortcut could not be registered")
        }
    }

    // MARK: - Actions

    @objc func showPanel() {
        logger.info("Opening panel from status menu")
        healthMonitor.checkpoint("panel-open-menu")
        hoverPanel?.slideIn(on: .forPanel())
        pollHoverForAWhile()
    }

    private func screenContainingMouse() -> NSScreen? {
        NSScreen.containing(NSEvent.mouseLocation)
    }

    @objc func openSettings() {
        healthMonitor.checkpoint("settings-open")
        var isNewSettingsWindow = false

        if settingsWindow == nil {
            let initialContentSize = NSSize(width: 1180, height: 700)
            let window = NSWindow(
                contentRect: centeredSettingsContentRect(size: initialContentSize),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Настройки BangBar"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = .black
            window.isMovableByWindowBackground = false
            window.animationBehavior = .none
            window.minSize = NSSize(width: 960, height: 600)
            let clipboardHistory = hoverPanel?.clipboardHistory ?? ClipboardHistoryService()
            let hostingController = NSHostingController(
                rootView: SettingsView(clipboardHistory: clipboardHistory)
            )
            hostingController.view.wantsLayer = true
            hostingController.view.layer?.backgroundColor = NSColor.black.cgColor
            window.contentViewController = hostingController
            applyBlackTitlebarBackground(to: window)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            centerSettingsWindow(window)
            isNewSettingsWindow = true
            settingsWindow = window
        }

        if let settingsWindow {
            NotificationCenter.default.post(name: .bangBarSettingsWillOpen, object: nil)
            NSApp.activate(ignoringOtherApps: true)
            centerSettingsWindow(settingsWindow)
            settingsWindow.makeKeyAndOrderFront(nil)

            if isNewSettingsWindow {
                DispatchQueue.main.async { [weak self, weak settingsWindow] in
                    guard let settingsWindow else { return }
                    self?.centerSettingsWindow(settingsWindow)
                    settingsWindow.alphaValue = 1
                }
            } else {
                settingsWindow.alphaValue = 1
            }
        }
    }

    @objc func quit() {
        NSApp.terminate(nil)
    }

    private func applyBlackTitlebarBackground(to window: NSWindow) {
        guard let frameView = window.contentView?.superview else { return }

        frameView.wantsLayer = true
        frameView.layer?.backgroundColor = NSColor.black.cgColor
        updateVisualEffectViews(in: frameView)
    }

    private func centerSettingsWindow(_ window: NSWindow) {
        guard let screen = settingsWindowScreen(for: window) else {
            window.center()
            return
        }

        let screenFrame = screen.visibleFrame
        var frame = window.frame
        frame.origin.x = screenFrame.midX - frame.width / 2
        frame.origin.y = screenFrame.midY - frame.height / 2
        frame.origin.x = min(max(frame.origin.x, screenFrame.minX), screenFrame.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, screenFrame.minY), screenFrame.maxY - frame.height)
        window.setFrame(frame, display: false)
    }

    private func centeredSettingsContentRect(size: NSSize) -> NSRect {
        guard let screen = settingsTargetScreen() else {
            return NSRect(origin: .zero, size: size)
        }

        let screenFrame = screen.visibleFrame
        let origin = NSPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.midY - size.height / 2
        )
        return NSRect(origin: origin, size: size)
    }

    private func settingsWindowScreen(for window: NSWindow) -> NSScreen? {
        settingsTargetScreen() ?? window.screen ?? NSScreen.main
    }

    private func settingsTargetScreen() -> NSScreen? {
        statusItem?.button?.window?.screen ?? primarySettingsScreen()
    }

    private func primarySettingsScreen() -> NSScreen? {
        NSScreen.screens.first { $0.displayID == CGMainDisplayID() }
    }

    private func updateVisualEffectViews(in view: NSView) {
        if let visualEffectView = view as? NSVisualEffectView {
            visualEffectView.material = .windowBackground
            visualEffectView.blendingMode = .withinWindow
            visualEffectView.state = .inactive
            visualEffectView.wantsLayer = true
            visualEffectView.layer?.backgroundColor = NSColor.black.cgColor
        }

        for subview in view.subviews {
            updateVisualEffectViews(in: subview)
        }
    }
}
