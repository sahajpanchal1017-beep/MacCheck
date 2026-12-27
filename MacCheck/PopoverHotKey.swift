import AppKit
import Carbon
import Combine
import SwiftUI

extension Notification.Name {
    static let macCheckHotKeyTogglePopover = Notification.Name("macCheckHotKeyTogglePopover")
}

struct PopoverHotKey: Equatable, Sendable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    var displayName: String {
        "\(modifierSymbols)\(Self.keyName(for: keyCode))"
    }

    private var modifierSymbols: String {
        var symbols = ""
        if carbonModifiers & UInt32(controlKey) != 0 { symbols += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { symbols += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { symbols += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { symbols += "⌘" }
        return symbols
    }

    static func from(event: NSEvent) -> PopoverHotKey? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        guard modifiers != 0 else { return nil }
        guard !isModifierKey(event.keyCode) else { return nil }
        return PopoverHotKey(keyCode: UInt32(event.keyCode), carbonModifiers: modifiers)
    }

    private static func isModifierKey(_ keyCode: UInt16) -> Bool {
        switch Int(keyCode) {
        case kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift,
             kVK_Option, kVK_RightOption, kVK_Control, kVK_RightControl,
             kVK_Function, kVK_CapsLock:
            return true
        default:
            return false
        }
    }

    private static func keyName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Delete: return "Delete"
        case kVK_ForwardDelete: return "Forward Delete"
        case kVK_Escape: return "Escape"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "Home"
        case kVK_End: return "End"
        case kVK_PageUp: return "Page Up"
        case kVK_PageDown: return "Page Down"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default:
            return translatedCharacter(for: keyCode) ?? "Key \(keyCode)"
        }
    }

    private static func translatedCharacter(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawLayout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = unsafeBitCast(rawLayout, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let layout = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { $0 }

        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(
            layout,
            UInt16(keyCode),
            UInt16(kUCKeyActionDisplay),
            0,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeys,
            chars.count,
            &length,
            &chars
        )
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

@MainActor
final class PopoverHotKeyStore: ObservableObject {
    static let shared = PopoverHotKeyStore()

    @Published private(set) var shortcut: PopoverHotKey?
    @Published private(set) var registrationWarning: String?
    @Published var isRecording = false

    private let registrar = PopoverHotKeyRegistrar()
    private let keyCodeKey = "popoverHotKey.keyCode"
    private let modifiersKey = "popoverHotKey.carbonModifiers"

    private init() {
        shortcut = load()
    }

    func start() {
        applyRegistration()
    }

    func stop() {
        registrar.unregister()
    }

    func setShortcut(_ shortcut: PopoverHotKey?) {
        self.shortcut = shortcut
        persist(shortcut)
        isRecording = false
        applyRegistration()
    }

    func clear() {
        setShortcut(nil)
    }

    func beginRecording() {
        isRecording = true
        registrar.unregister()
        registrationWarning = nil
    }

    func cancelRecording() {
        isRecording = false
        applyRegistration()
    }

    private func applyRegistration() {
        registrar.unregister()
        guard let shortcut else {
            registrationWarning = nil
            return
        }
        if registrar.register(shortcut) {
            registrationWarning = nil
        } else {
            registrationWarning = "MacCheck could not register \(shortcut.displayName). Another app may already be using that shortcut."
        }
    }

    private func load() -> PopoverHotKey? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: keyCodeKey) != nil else { return nil }
        let keyCode = UInt32(defaults.integer(forKey: keyCodeKey))
        let modifiers = UInt32(defaults.integer(forKey: modifiersKey))
        guard modifiers != 0 else { return nil }
        return PopoverHotKey(keyCode: keyCode, carbonModifiers: modifiers)
    }

    private func persist(_ shortcut: PopoverHotKey?) {
        let defaults = UserDefaults.standard
        if let shortcut {
            defaults.set(Int(shortcut.keyCode), forKey: keyCodeKey)
            defaults.set(Int(shortcut.carbonModifiers), forKey: modifiersKey)
        } else {
            defaults.removeObject(forKey: keyCodeKey)
            defaults.removeObject(forKey: modifiersKey)
        }
    }
}

@MainActor
private final class PopoverHotKeyRegistrar {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func register(_ shortcut: PopoverHotKey) -> Bool {
        installHandlerIfNeeded()
        var registeredRef: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4D43484B), id: 1)
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &registeredRef
        )
        guard status == noErr, let registeredRef else {
            return false
        }
        hotKeyRef = registeredRef
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var installedHandler: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            macCheckHotKeyEventHandler,
            1,
            &eventType,
            nil,
            &installedHandler
        )
        if status == noErr {
            handlerRef = installedHandler
        }
    }
}

nonisolated func macCheckHotKeyEventHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    DispatchQueue.main.async {
        NotificationCenter.default.post(name: .macCheckHotKeyTogglePopover, object: nil)
    }
    return noErr
}

struct PopoverHotKeySettings: View {
    @EnvironmentObject private var theme: AppearanceTheme
    @ObservedObject private var store = PopoverHotKeyStore.shared
    @State private var recorderMonitor: Any?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Opens and closes the MacCheck popover. This uses a system hotkey and does not need Accessibility permission.")
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(recorderTitle) {
                    if store.isRecording {
                        store.cancelRecording()
                        stopRecorder()
                    } else {
                        store.beginRecording()
                        startRecorder()
                    }
                }
                .buttonStyle(IslandPillButtonStyle(role: store.isRecording ? .primary : .secondary))

                Button("Clear") {
                    stopRecorder()
                    store.clear()
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                .disabled(store.shortcut == nil && !store.isRecording)
            }

            if store.isRecording {
                Text("Press a shortcut with Control, Option, Shift, or Command. Escape cancels.")
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let warning = store.registrationWarning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(theme.warningColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear {
            if store.isRecording {
                store.cancelRecording()
            }
            stopRecorder()
        }
    }

    private var recorderTitle: String {
        if store.isRecording {
            return "Press shortcut…"
        }
        return store.shortcut?.displayName ?? "Record Shortcut"
    }

    private func startRecorder() {
        stopRecorder()
        recorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                Task { @MainActor in
                    store.cancelRecording()
                    stopRecorder()
                }
                return nil
            }
            guard let shortcut = PopoverHotKey.from(event: event) else {
                return nil
            }
            Task { @MainActor in
                store.setShortcut(shortcut)
                stopRecorder()
            }
            return nil
        }
    }

    private func stopRecorder() {
        if let recorderMonitor {
            NSEvent.removeMonitor(recorderMonitor)
        }
        recorderMonitor = nil
    }
}
