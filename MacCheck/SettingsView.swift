import AppKit
import SwiftUI

struct SettingsView: View {
    var showsBackButton = false
    var onBack: (() -> Void)? = nil
    var onPreviewOpen: (() -> Void)? = nil

    @EnvironmentObject private var theme: AppearanceTheme
    @AppStorage("cpuThreshold") private var cpuThreshold: Double = 85.0
    @AppStorage("ramThreshold") private var ramThreshold: Double = 85.0
    @AppStorage("lowDiskThresholdGB") private var lowDiskThresholdGB: Double = 10
    @State private var ignoredItems: [IgnoredAlertItem] = AlertIgnoreStore.items()
    @State private var alertToggleRefresh = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spacing.stack) {
                if showsBackButton {
                    Button {
                        onBack?()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                }

                appearanceSection

                settingsCard(title: "Swipe Effect") {
                    Picker("Swipe Effect", selection: swipeEffectBinding) {
                        ForEach(SwipeEffect.allCases) { effect in
                            Text(effect.rawValue).tag(effect)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }

                settingsCard(title: "Popover Shortcut") {
                    PopoverHotKeySettings()
                }

                settingsCard(title: "Walkthrough") {
                    Button("Show walkthrough again") {
                        NotificationCenter.default.post(name: .macCheckShowWalkthrough, object: nil)
                    }
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                    Text("Replays the short introduction, including optional notification and Launch at Login setup.")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }

                settingsCard(title: "Test Alert") {
                    Button("Send Test Alert") {
                        NotificationCenter.default.post(name: .macCheckSendTestAlert, object: nil)
                    }
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                    Text("Sends a sample notification so you can confirm alerts are working.")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }

                settingsCard(title: "Alert Notifications") {
                    Text("Notify me about")
                        .font(.caption.weight(.semibold))
                    ForEach(AlertKind.notifyDefaults) { kind in
                        alertToggle(kind)
                    }
                    Text("Quiet by default")
                        .font(.caption.weight(.semibold))
                        .padding(.top, 6)
                    ForEach(AlertKind.quietDefaults) { kind in
                        alertToggle(kind)
                    }
                }
                .id(alertToggleRefresh)

                settingsCard(title: "Ignored Alerts") {
                    if ignoredItems.isEmpty {
                        Text("No apps or items are ignored.")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryTextColor)
                    } else {
                        ForEach(ignoredItems) { item in
                            HStack {
                                Text(item.label)
                                    .font(.caption)
                                    .lineLimit(1)
                                Spacer()
                                Button("Undo") {
                                    AlertIgnoreStore.restore(key: item.key)
                                    ignoredItems = AlertIgnoreStore.items()
                                }
                                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                            }
                        }
                    }
                }

                settingsCard(title: "Alert Thresholds") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("CPU Alert Threshold: \(Int(cpuThreshold))%")
                            .font(.caption)
                        Slider(value: $cpuThreshold, in: 50...99, step: 5)

                        Text("RAM Alert Threshold: \(Int(ramThreshold))%")
                            .font(.caption)
                        Slider(value: $ramThreshold, in: 50...99, step: 5)

                        Text("Low Disk Alert: below \(Int(lowDiskThresholdGB)) GB free")
                            .font(.caption)
                        Slider(value: $lowDiskThresholdGB, in: 1...100, step: 1)
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .defaultScrollAnchor(.top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(theme.textColor)
        .onAppear {
            ignoredItems = AlertIgnoreStore.items()
        }
        .onReceive(NotificationCenter.default.publisher(for: .macCheckAlertPreferencesDidChange)) { _ in
            ignoredItems = AlertIgnoreStore.items()
            alertToggleRefresh += 1
        }
    }

    private func alertToggle(_ kind: AlertKind) -> some View {
        Toggle(kind.title, isOn: Binding(
            get: { AlertPreferences.notificationsEnabled(for: kind) },
            set: { AlertPreferences.setNotificationsEnabled($0, for: kind) }
        ))
        .toggleStyle(.switch)
        .font(.caption)
    }

    private var appearanceSection: some View {
        settingsCard(title: "Appearance") {
            AppearancePreview()

            Picker("Preset", selection: presetBinding) {
                ForEach(AppearancePreset.allCases) { preset in
                    Text(preset.rawValue).tag(preset)
                }
            }
            .pickerStyle(.menu)

            ColorPicker("Accent", selection: accentBinding, supportsOpacity: false)
            ColorPicker("Background", selection: backgroundBinding, supportsOpacity: false)
            HStack {
                Text("Background opacity")
                    .font(.caption)
                Slider(value: opacityBinding, in: 0.15...1)
                Text("\(Int((theme.backgroundOpacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 36, alignment: .trailing)
            }
            ColorPicker("Cards", selection: cardBinding, supportsOpacity: false)
            ColorPicker("Text", selection: textBinding, supportsOpacity: false)
            ColorPicker("Good", selection: goodBinding, supportsOpacity: false)
            ColorPicker("Warning", selection: warningBinding, supportsOpacity: false)
            ColorPicker("Critical", selection: criticalBinding, supportsOpacity: false)

            HStack {
                Text("Card corners")
                    .font(.caption)
                Slider(value: radiusBinding, in: 8...28, step: 1)
                Text("\(Int(theme.cardCornerRadius.rounded()))")
                    .font(.caption.monospacedDigit())
                    .frame(width: 24, alignment: .trailing)
            }

            Picker("Spacing", selection: spacingBinding) {
                ForEach(CardSpacing.allCases) { spacing in
                    Text(spacing.rawValue).tag(spacing)
                }
            }
            .pickerStyle(.segmented)

            Picker("Style", selection: styleBinding) {
                ForEach(SurfaceStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.segmented)

            Picker("Opening Animation", selection: openEffectBinding) {
                ForEach(OpenEffect.allCases) { effect in
                    Text(effect.rawValue).tag(effect)
                }
            }
            .pickerStyle(.menu)

            Button("Preview Effect") {
                onPreviewOpen?()
            }
            .buttonStyle(IslandPillButtonStyle(role: .secondary))
            .disabled(onPreviewOpen == nil)

            Picker("Menu Bar Label", selection: menuBarBinding) {
                ForEach(MenuBarLabelStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            .pickerStyle(.menu)

            Picker("Menu bar stats", selection: menuBarStatsBinding) {
                ForEach(MenuBarStatsMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.menu)

            VStack(alignment: .leading, spacing: 6) {
                Text("Vitals cards")
                    .font(.caption.weight(.semibold))
                ForEach(theme.vitalsCards) { card in
                    HStack {
                        Toggle(card.id.title, isOn: visibilityBinding(for: card.id))
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Spacer()
                        Button {
                            theme.moveVitalsCard(card.id, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.plain)
                        .disabled(theme.vitalsCards.first?.id == card.id)
                        Button {
                            theme.moveVitalsCard(card.id, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.plain)
                        .disabled(theme.vitalsCards.last?.id == card.id)
                    }
                }
            }

            if let warning = theme.contrastWarning {
                Text(warning)
                    .font(.caption)
                    .foregroundStyle(theme.warningColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button("Reset to Defaults") {
                theme.resetToDefaults()
            }
            .buttonStyle(IslandPillButtonStyle(role: .primary))
        }
    }

    private var presetBinding: Binding<AppearancePreset> {
        Binding(
            get: { theme.preset },
            set: { theme.applyPreset($0) }
        )
    }

    private var accentBinding: Binding<Color> {
        Binding(get: { theme.accentColor }, set: { theme.setAccent($0) })
    }

    private var backgroundBinding: Binding<Color> {
        Binding(get: { theme.backgroundColor }, set: { theme.setBackground($0) })
    }

    private var opacityBinding: Binding<Double> {
        Binding(
            get: { theme.backgroundOpacity },
            set: {
                theme.backgroundOpacity = $0
                theme.markCustom()
            }
        )
    }

    private var cardBinding: Binding<Color> {
        Binding(get: { theme.cardColor }, set: { theme.setCard($0) })
    }

    private var textBinding: Binding<Color> {
        Binding(get: { theme.textColor }, set: { theme.setText($0) })
    }

    private var goodBinding: Binding<Color> {
        Binding(get: { theme.goodColor }, set: { theme.setGood($0) })
    }

    private var warningBinding: Binding<Color> {
        Binding(get: { theme.warningColor }, set: { theme.setWarning($0) })
    }

    private var criticalBinding: Binding<Color> {
        Binding(get: { theme.criticalColor }, set: { theme.setCritical($0) })
    }

    private var radiusBinding: Binding<Double> {
        Binding(
            get: { theme.cardCornerRadius },
            set: {
                theme.cardCornerRadius = $0
                theme.markCustom()
            }
        )
    }

    private var spacingBinding: Binding<CardSpacing> {
        Binding(
            get: { theme.spacing },
            set: {
                theme.spacing = $0
                theme.markCustom()
            }
        )
    }

    private var styleBinding: Binding<SurfaceStyle> {
        Binding(
            get: { theme.surfaceStyle },
            set: {
                theme.surfaceStyle = $0
                theme.markCustom()
            }
        )
    }

    private var openEffectBinding: Binding<OpenEffect> {
        Binding(
            get: { theme.openEffect },
            set: {
                theme.openEffect = $0
                theme.markCustom()
            }
        )
    }

    private var swipeEffectBinding: Binding<SwipeEffect> {
        Binding(
            get: { theme.swipeEffect },
            set: { theme.swipeEffect = $0 }
        )
    }

    private var menuBarBinding: Binding<MenuBarLabelStyle> {
        Binding(
            get: { theme.menuBarLabel },
            set: { theme.menuBarLabel = $0 }
        )
    }

    private var menuBarStatsBinding: Binding<MenuBarStatsMode> {
        Binding(
            get: { theme.menuBarStats },
            set: { theme.menuBarStats = $0 }
        )
    }

    private func visibilityBinding(for id: VitalsCardID) -> Binding<Bool> {
        Binding(
            get: { theme.vitalsCards.first(where: { $0.id == id })?.isVisible ?? true },
            set: { theme.setVisible(id, isVisible: $0) }
        )
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
            content()
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }
}

private struct AppearancePreview: View {
    @EnvironmentObject private var theme: AppearanceTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Preview")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("Live")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.contrastingLabel(on: theme.accentColor))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(theme.accentColor, in: Capsule())
            }
            HStack(spacing: 6) {
                previewTab("Home", selected: true)
                previewTab("Apps", selected: false)
                previewTab("Alerts", selected: false)
            }
            HStack(spacing: 8) {
                Circle().fill(theme.goodColor).frame(width: 8, height: 8)
                Circle().fill(theme.warningColor).frame(width: 8, height: 8)
                Circle().fill(theme.criticalColor).frame(width: 8, height: 8)
                Spacer()
                Text("CPU 24%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(theme.accentColor)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [theme.cardColor, theme.accentColor.opacity(0.16)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            )
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                if theme.surfaceStyle == .glass {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(theme.backgroundColor.opacity(theme.backgroundOpacity))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [theme.accentColor.opacity(0.22), .clear],
                            center: .topLeading,
                            startRadius: 4,
                            endRadius: 140
                        )
                    )
            }
        }
        .foregroundStyle(theme.textColor)
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.textColor.opacity(0.12), lineWidth: 1)
        }
    }

    private func previewTab(_ title: String, selected: Bool) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(selected ? theme.contrastingLabel(on: theme.accentColor) : theme.secondaryTextColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(selected ? theme.accentColor : theme.textColor.opacity(0.08), in: Capsule())
    }
}
