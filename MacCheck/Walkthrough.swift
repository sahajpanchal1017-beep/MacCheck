import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

enum WalkthroughStore {
    static let completedKey = "hasCompletedWalkthrough"

    static var hasCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    static func markCompleted() {
        UserDefaults.standard.set(true, forKey: completedKey)
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else if SMAppService.mainApp.status == .enabled {
            try SMAppService.mainApp.unregister()
        }
    }
}

@MainActor
final class WalkthroughWindowController: NSObject, NSWindowDelegate {
    private let theme: AppearanceTheme
    private var window: NSWindow?

    init(theme: AppearanceTheme) {
        self.theme = theme
    }

    func showIfNeeded() {
        guard !WalkthroughStore.hasCompleted else { return }
        show()
    }

    func show() {
        if window == nil {
            let root = WalkthroughView(
                onFinished: { [weak self] in
                    self?.finish()
                }
            )
            .environmentObject(theme)
            let hosting = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Welcome to MacCheck"
            window.styleMask = [.titled, .closable]
            window.setContentSize(NSSize(width: 560, height: 460))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        WalkthroughStore.markCompleted()
    }

    private func finish() {
        WalkthroughStore.markCompleted()
        window?.close()
    }
}

struct WalkthroughView: View {
    var onFinished: () -> Void

    @EnvironmentObject private var theme: AppearanceTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var notificationMessage: String?
    @State private var launchAtLoginEnabled = LaunchAtLogin.isEnabled
    @State private var launchAtLoginMessage: String?
    @FocusState private var focusedControl: WalkthroughFocus?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            pageContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(page)
                .transition(reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
            footer
        }
        .padding(24)
        .frame(width: 560, height: 460)
        .background(walkthroughBackground)
        .foregroundStyle(theme.textColor)
        .tint(theme.accentColor)
        .environment(\.colorScheme, theme.prefersDarkChrome ? .dark : .light)
        .focusable()
        .focused($focusedControl, equals: .page)
        .onAppear {
            focusedControl = .next
            refreshNotificationStatus()
            launchAtLoginEnabled = LaunchAtLogin.isEnabled
        }
        .onKeyPress(.rightArrow) {
            goForward()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            goBack()
            return .handled
        }
        .onKeyPress(.escape) {
            onFinished()
            return .handled
        }
        .onKeyPress(.return) {
            goForward()
            return .handled
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: page)
    }

    private var header: some View {
        HStack {
            Image(systemName: "checkmark.shield.fill")
                .font(.title2)
                .foregroundStyle(theme.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title2.weight(.semibold))
                Text("Step \(page + 1) of 3")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case 0:
            welcomePage
        case 1:
            watchesPage
        default:
            setupPage
        }
    }

    private var welcomePage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("MacCheck is a menu bar app that shows how your Mac is doing and calls out the problems worth noticing.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Look for the shield icon in the menu bar, near the clock. Click it to open Home, Apps, Alerts, and More. Hover the icon to see CPU and memory. MacCheck does not appear in the Dock.")
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var watchesPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                labeledBlock(
                    title: "Performance",
                    text: "MacCheck reads CPU, memory, temperature, battery or storage, network speed, and which apps are using the Mac."
                )
                labeledBlock(
                    title: "Security",
                    text: "It checks FileVault, Gatekeeper, system protection, and the firewall. It also notices new login items, unsigned or quarantined installers and scripts in Downloads or the temporary folder, and USB devices or disks that connect."
                )
                labeledBlock(
                    title: "Privacy",
                    text: "MacCheck watches the system log for camera and microphone activity. It does not turn the camera or microphone on, and it names an app only when it can do that reliably."
                )
                labeledBlock(
                    title: "Saved on this Mac",
                    text: "Settings stay in MacCheck’s preferences. Camera and microphone history, and compact weekly summaries kept for 30 days, are saved in Application Support. Downloads is read only to list large items. MacCheck never deletes files. Bluetooth battery levels come from system reports, so macOS does not ask for Bluetooth permission."
                )
            }
        }
    }

    private var setupPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("These two options are optional. MacCheck keeps watching either way.")
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)

            setupCard(
                title: "Notifications",
                explanation: "MacCheck uses notifications for important alerts, such as a new login item, a risky download, or critical heat. macOS will ask after you choose Allow."
            ) {
                Button(notificationButtonTitle) {
                    requestNotifications()
                }
                .buttonStyle(IslandPillButtonStyle(role: .primary))
                .focused($focusedControl, equals: .notifications)
                .disabled(notificationStatus == .authorized || notificationStatus == .provisional)

                if let notificationMessage {
                    Text(notificationMessage)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            setupCard(
                title: "Launch at Login",
                explanation: "This starts MacCheck when you sign in, so the menu bar icon is there without opening the app yourself."
            ) {
                Button(launchAtLoginEnabled ? "Launch at Login is on" : "Turn on Launch at Login") {
                    enableLaunchAtLogin()
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                .focused($focusedControl, equals: .launchAtLogin)
                .disabled(launchAtLoginEnabled)

                if let launchAtLoginMessage {
                    Text(launchAtLoginMessage)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Skip") {
                onFinished()
            }
            .buttonStyle(IslandPillButtonStyle(role: .secondary))
            .focused($focusedControl, equals: .skip)
            .keyboardShortcut(.cancelAction)

            Spacer()

            Button("Back") {
                goBack()
            }
            .buttonStyle(IslandPillButtonStyle(role: .secondary))
            .focused($focusedControl, equals: .back)
            .disabled(page == 0)

            Button(page == 2 ? "Done" : "Next") {
                goForward()
            }
            .buttonStyle(IslandPillButtonStyle(role: .primary))
            .focused($focusedControl, equals: .next)
            .keyboardShortcut(.defaultAction)
        }
    }

    private var title: String {
        switch page {
        case 0: return "Welcome"
        case 1: return "What MacCheck watches"
        default: return "Setup"
        }
    }

    private var notificationButtonTitle: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral:
            return "Notifications are allowed"
        case .denied:
            return "Notifications are off"
        default:
            return "Allow notifications"
        }
    }

    private var walkthroughBackground: some View {
        ZStack {
            theme.backgroundColor.opacity(theme.backgroundOpacity)
            RadialGradient(
                colors: [theme.accentColor.opacity(0.18), .clear],
                center: .topLeading,
                startRadius: 8,
                endRadius: 260
            )
        }
    }

    private func labeledBlock(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(text)
                .font(.callout)
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private func setupCard<Content: View>(title: String, explanation: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(explanation)
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private func goForward() {
        if page < 2 {
            page += 1
            focusedControl = .next
        } else {
            onFinished()
        }
    }

    private func goBack() {
        guard page > 0 else { return }
        page -= 1
        focusedControl = .next
    }

    private func refreshNotificationStatus() {
        Task { @MainActor in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationStatus = settings.authorizationStatus
            if notificationStatus == .denied {
                notificationMessage = "Notifications are off. MacCheck still works, and alerts stay in the Alerts tab. You can allow them later in System Settings."
            }
        }
    }

    private func requestNotifications() {
        Task { @MainActor in
            do {
                let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                notificationStatus = settings.authorizationStatus
                if granted || notificationStatus == .authorized || notificationStatus == .provisional {
                    notificationMessage = "Notifications are allowed. You can change which alerts notify you in Settings."
                } else {
                    notificationMessage = "Notifications were not allowed. MacCheck still works, and alerts stay in the Alerts tab. You can allow them later in System Settings."
                }
            } catch {
                notificationMessage = "MacCheck could not ask for notifications. The rest of the app still works."
            }
        }
    }

    private func enableLaunchAtLogin() {
        do {
            try LaunchAtLogin.setEnabled(true)
            launchAtLoginEnabled = LaunchAtLogin.isEnabled
            if launchAtLoginEnabled {
                launchAtLoginMessage = "MacCheck will open when you sign in."
            } else {
                launchAtLoginMessage = "Launch at Login could not be turned on. You can try again later in System Settings › General › Login Items."
            }
        } catch {
            launchAtLoginEnabled = LaunchAtLogin.isEnabled
            launchAtLoginMessage = "Launch at Login could not be turned on. MacCheck still works without it."
        }
    }
}

private enum WalkthroughFocus: Hashable {
    case page
    case skip
    case back
    case next
    case notifications
    case launchAtLogin
}
