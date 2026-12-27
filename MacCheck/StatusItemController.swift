import AppKit
import Combine
import SwiftUI

extension Notification.Name {
    static let macCheckPopoverDidShow = Notification.Name("macCheckPopoverDidShow")
    static let macCheckPopoverDidClose = Notification.Name("macCheckPopoverDidClose")
    static let macCheckSendTestAlert = Notification.Name("macCheckSendTestAlert")
    static let macCheckShowWalkthrough = Notification.Name("macCheckShowWalkthrough")
}

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let coordinator: AppCoordinator
    private let theme: AppearanceTheme
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var trackingArea: NSTrackingArea?
    private var cancellables: Set<AnyCancellable> = []
    private var collapseWorkItem: DispatchWorkItem?
    private var isHovering = false
    private var lastPopoverClose = Date.distantPast
    private var settingsWindow: NSWindow?
    private var refreshScheduled = false
    private var lastRenderedTitle = ""
    private var lastRenderedAlert = false
    private var lastRenderedLength: CGFloat = 0
    private let normalIcon = NSImage(systemSymbolName: "checkmark.shield.fill", accessibilityDescription: "MacCheck")
    private let alertIcon = NSImage(systemSymbolName: "exclamationmark.shield.fill", accessibilityDescription: "MacCheck")
    private let popoverVisibility = PopoverVisibility()

    init(coordinator: AppCoordinator, theme: AppearanceTheme) {
        self.coordinator = coordinator
        self.theme = theme
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        normalIcon?.isTemplate = true
        alertIcon?.isTemplate = true
        configureStatusItem()
        observeModel()
        observeHotKey()
        PopoverHotKeyStore.shared.start()
        refreshStatusItem()
    }

    func shutdown() {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        if popover.isShown {
            popover.performClose(nil)
        }
        if let button = statusItem.button, let trackingArea {
            button.removeTrackingArea(trackingArea)
        }
        trackingArea = nil
        NSStatusBar.system.removeStatusItem(statusItem)
        settingsWindow?.close()
        settingsWindow = nil
        PopoverHotKeyStore.shared.stop()
    }

    func openSettings() {
        if settingsWindow == nil {
            let root = SettingsView()
                .environmentObject(theme)
                .padding(16)
                .frame(width: 380, height: 560)
                .background {
                    ZStack {
                        theme.backgroundColor.opacity(theme.backgroundOpacity)
                        RadialGradient(
                            colors: [theme.accentColor.opacity(0.18), .clear],
                            center: .topLeading,
                            startRadius: 8,
                            endRadius: 220
                        )
                    }
                }
                .foregroundStyle(theme.textColor)
                .tint(theme.accentColor)
            let hosting = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: hosting)
            window.title = "MacCheck Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.setContentSize(NSSize(width: 412, height: 592))
            window.isReleasedWhenClosed = false
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.center()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private func configurePopoverIfNeeded() {
        guard popover.contentViewController == nil else { return }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentSize = NSSize(width: 640, height: 400)
        let root = PopoverRootView(monitor: coordinator, theme: theme, visibility: popoverVisibility)
        let hosting = NSHostingController(rootView: root)
        hosting.view.frame = NSRect(x: 0, y: 0, width: 640, height: 400)
        popover.contentViewController = hosting
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp])
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        installTrackingArea(on: button)
    }

    private func installTrackingArea(on button: NSStatusBarButton) {
        if let trackingArea {
            button.removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: button.bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        button.addTrackingArea(area)
        trackingArea = area
    }

    private func observeModel() {
        Publishers.MergeMany(
            coordinator.$cpuUsage.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$usedMemoryGB.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$totalMemoryGB.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$hasActiveAlert.map { _ in () }.eraseToAnyPublisher(),
            theme.$menuBarStats.map { _ in () }.eraseToAnyPublisher(),
            theme.$menuBarLabel.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] _ in
            self?.scheduleRefresh()
        }
        .store(in: &cancellables)
    }

    private func observeHotKey() {
        NotificationCenter.default.publisher(for: .macCheckHotKeyTogglePopover)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.togglePopover(nil)
            }
            .store(in: &cancellables)
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshStatusItem()
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard Date().timeIntervalSince(lastPopoverClose) > 0.25 else { return }
        showPopover()
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        popoverVisibility.isVisible = true
        coordinator.isPopoverVisible = true
        configurePopoverIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        NotificationCenter.default.post(name: .macCheckPopoverDidShow, object: nil)
    }

    func popoverDidClose(_ notification: Notification) {
        lastPopoverClose = Date()
        popoverVisibility.isVisible = false
        coordinator.isPopoverVisible = false
        NotificationCenter.default.post(name: .macCheckPopoverDidClose, object: nil)
    }

    @objc func mouseEntered(with event: NSEvent) {
        collapseWorkItem?.cancel()
        collapseWorkItem = nil
        isHovering = true
        refreshStatusItem()
    }

    @objc func mouseExited(with event: NSEvent) {
        if mouseIsInsideStatusItem() {
            return
        }
        collapseWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.mouseIsInsideStatusItem() {
                self.isHovering = true
                self.refreshStatusItem()
                return
            }
            self.isHovering = false
            self.refreshStatusItem()
        }
        collapseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func mouseIsInsideStatusItem() -> Bool {
        guard let button = statusItem.button, let window = button.window else { return false }
        let mouse = NSEvent.mouseLocation
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return frame.contains(mouse)
    }

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        if mouseIsInsideStatusItem() {
            collapseWorkItem?.cancel()
            collapseWorkItem = nil
            isHovering = true
        }

        let showStats = shouldShowStats
        let title = statusTitle(showStats: showStats)
        let alert = coordinator.hasActiveAlert
        let length = title.isEmpty ? NSStatusItem.squareLength : expandedLength(for: button, showStats: showStats)
        let unchanged = title == lastRenderedTitle && alert == lastRenderedAlert && length == lastRenderedLength
        if unchanged {
            return
        }

        button.image = alert ? alertIcon : normalIcon
        button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        if title.isEmpty {
            button.title = ""
            button.imagePosition = .imageOnly
        } else {
            button.title = title
            button.imagePosition = .imageLeading
        }
        statusItem.length = length
        button.toolTip = tooltipText
        lastRenderedTitle = title
        lastRenderedAlert = alert
        lastRenderedLength = length
        if trackingArea == nil || button.trackingAreas.isEmpty {
            installTrackingArea(on: button)
        }
    }

    private func expandedLength(for button: NSStatusBarButton, showStats: Bool) -> CGFloat {
        let font = button.font ?? NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let sample = showStats ? "CPU 100%  RAM 100%" : "100%"
        let textWidth = (sample as NSString).size(withAttributes: [.font: font]).width
        return ceil(textWidth + 30)
    }

    private var shouldShowStats: Bool {
        switch theme.menuBarStats {
        case .always:
            return true
        case .never:
            return false
        case .onHover:
            return isHovering
        }
    }

    private func statusTitle(showStats: Bool) -> String {
        if showStats {
            return "CPU \(cpuPercent)%  RAM \(ramPercent)%"
        }
        if theme.menuBarLabel == .iconAndCPU {
            return "\(cpuPercent)%"
        }
        return ""
    }

    private var cpuPercent: Int {
        Int(coordinator.cpuUsage.rounded())
    }

    private var ramPercent: Int {
        guard coordinator.totalMemoryGB > 0 else { return 0 }
        return Int(((coordinator.usedMemoryGB / coordinator.totalMemoryGB) * 100).rounded())
    }

    private var tooltipText: String {
        "MacCheck, CPU \(cpuPercent)%, RAM \(ramPercent)%"
    }
}

@MainActor
final class PopoverVisibility: ObservableObject {
    @Published var isVisible = false
}

private struct PopoverRootView: View {
    @ObservedObject var monitor: AppCoordinator
    @ObservedObject var theme: AppearanceTheme
    @ObservedObject var visibility: PopoverVisibility

    var body: some View {
        MenuBarPopoverView(monitor: monitor)
            .environmentObject(theme)
            .environment(\.popoverVisible, visibility.isVisible)
            .frame(width: 640, height: 400)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let coordinator = AppCoordinator()
    let theme = AppearanceTheme.shared
    private var statusItemController: StatusItemController?
    private var walkthroughController: WalkthroughWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        terminateOtherInstances()
        installMainMenu()
        guard statusItemController == nil else { return }
        statusItemController = StatusItemController(coordinator: coordinator, theme: theme)
        let walkthrough = WalkthroughWindowController(theme: theme)
        walkthroughController = walkthrough
        NotificationCenter.default.addObserver(forName: .macCheckShowWalkthrough, object: nil, queue: .main) { [weak self] _ in
            let weakSelf = self
            Task { @MainActor in
                weakSelf?.walkthroughController?.show()
            }
        }
        walkthrough.showIfNeeded()
    }

    private func terminateOtherInstances() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let bundleID = Bundle.main.bundleIdentifier
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != ownPID {
            guard app.bundleIdentifier == bundleID else { continue }
            app.terminate()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusItemController?.shutdown()
        statusItemController = nil
        walkthroughController = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func openSettings(_ sender: Any?) {
        statusItemController?.openSettings()
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings(_:)), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit MacCheck", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        NSApp.mainMenu = mainMenu
    }
}

@main
enum MacCheckMain {
    static func main() {
        MainActor.assumeIsolated {
            let application = NSApplication.shared
            let delegate = AppDelegate()
            application.delegate = delegate
            withExtendedLifetime(delegate) {
                application.run()
            }
        }
    }
}
