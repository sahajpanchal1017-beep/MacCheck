import AppKit
import Combine
import SwiftUI

enum AppearancePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case midnight = "Midnight"
    case glass = "Glass"
    case light = "Light"
    case custom = "Custom"

    var id: String { rawValue }
}

enum SurfaceStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case glass = "Glass"
    case solid = "Solid"

    var id: String { rawValue }
}

enum CardSpacing: String, CaseIterable, Identifiable, Codable, Sendable {
    case compact = "Compact"
    case comfortable = "Comfortable"

    var id: String { rawValue }

    var stack: CGFloat {
        switch self {
        case .compact: return 8
        case .comfortable: return 12
        }
    }

    var cardPadding: CGFloat {
        switch self {
        case .compact: return 10
        case .comfortable: return 12
        }
    }
}

enum MenuBarLabelStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case iconOnly = "Icon only"
    case iconAndCPU = "Icon with CPU %"

    var id: String { rawValue }
}

enum MenuBarStatsMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case onHover = "On hover"
    case always = "Always"
    case never = "Never"

    var id: String { rawValue }
}

enum OpenEffect: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "None"
    case dynamicSpring = "Dynamic Spring"
    case fluidBlur = "Fluid Blur"
    case elasticNotch = "Elastic Notch"

    var id: String { rawValue }
}

enum SwipeEffect: String, CaseIterable, Identifiable, Codable, Sendable {
    case slideScale = "Slide & Scale"
    case cardDeck = "Card Deck"
    case crossDissolve = "Cross Dissolve"

    var id: String { rawValue }
}

enum VitalsCardID: String, CaseIterable, Identifiable, Codable, Sendable {
    case health
    case cpu
    case memory
    case network
    case battery
    case topProcess

    var id: String { rawValue }

    var title: String {
        switch self {
        case .health: return "Health summary"
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .network: return "Network"
        case .battery: return "Battery"
        case .topProcess: return "Top process"
        }
    }
}

struct VitalsCardPreference: Codable, Equatable, Sendable, Identifiable {
    var id: VitalsCardID
    var isVisible: Bool
}

struct AppearanceSnapshot: Codable, Equatable, Sendable {
    var preset: AppearancePreset
    var accentHex: String
    var backgroundHex: String
    var backgroundOpacity: Double
    var cardHex: String
    var textHex: String
    var goodHex: String
    var warningHex: String
    var criticalHex: String
    var cardCornerRadius: Double
    var spacing: CardSpacing
    var surfaceStyle: SurfaceStyle
    var openEffect: OpenEffect
    var swipeEffect: SwipeEffect
    var menuBarLabel: MenuBarLabelStyle
    var menuBarStats: MenuBarStatsMode
    var vitalsCards: [VitalsCardPreference]

    static let midnight = AppearanceSnapshot(
        preset: .midnight,
        accentHex: "#4DA3FFFF",
        backgroundHex: "#07111FFF",
        backgroundOpacity: 1,
        cardHex: "#13233AFF",
        textHex: "#F4F7FFFF",
        goodHex: "#3DDC84FF",
        warningHex: "#FFC857FF",
        criticalHex: "#FF5A6AFF",
        cardCornerRadius: 18,
        spacing: .compact,
        surfaceStyle: .solid,
        openEffect: .dynamicSpring,
        swipeEffect: .slideScale,
        menuBarLabel: .iconOnly,
        menuBarStats: .onHover,
        vitalsCards: VitalsCardID.allCases.map { VitalsCardPreference(id: $0, isVisible: true) }
    )

    static let glass = AppearanceSnapshot(
        preset: .glass,
        accentHex: "#5EB0FFFF",
        backgroundHex: "#10182AFF",
        backgroundOpacity: 0.48,
        cardHex: "#1A2740FF",
        textHex: "#F7FAFFFF",
        goodHex: "#3DDC84FF",
        warningHex: "#FFC857FF",
        criticalHex: "#FF5A6AFF",
        cardCornerRadius: 18,
        spacing: .compact,
        surfaceStyle: .glass,
        openEffect: .dynamicSpring,
        swipeEffect: .slideScale,
        menuBarLabel: .iconOnly,
        menuBarStats: .onHover,
        vitalsCards: VitalsCardID.allCases.map { VitalsCardPreference(id: $0, isVisible: true) }
    )

    static let light = AppearanceSnapshot(
        preset: .light,
        accentHex: "#0A7CFFFF",
        backgroundHex: "#EEF3FFFF",
        backgroundOpacity: 1,
        cardHex: "#FFFFFFFF",
        textHex: "#142033FF",
        goodHex: "#1F9D55FF",
        warningHex: "#D97706FF",
        criticalHex: "#E11D48FF",
        cardCornerRadius: 16,
        spacing: .comfortable,
        surfaceStyle: .solid,
        openEffect: .dynamicSpring,
        swipeEffect: .slideScale,
        menuBarLabel: .iconOnly,
        menuBarStats: .onHover,
        vitalsCards: VitalsCardID.allCases.map { VitalsCardPreference(id: $0, isVisible: true) }
    )

    static let legacyMidnightColors = (
        accent: "#0A84FFFF",
        background: "#000000FF",
        card: "#242424FF",
        text: "#FFFFFFFF",
        good: "#30D158FF",
        warning: "#FFD60AFF",
        critical: "#FF453AFF"
    )

    static let legacyGlassColors = (
        accent: "#0A84FFFF",
        background: "#1C1C1EFF",
        card: "#2C2C2EFF",
        text: "#FFFFFFFF",
        good: "#30D158FF",
        warning: "#FFD60AFF",
        critical: "#FF453AFF"
    )

    static let legacyLightColors = (
        accent: "#007AFFFF",
        background: "#F2F2F7FF",
        card: "#FFFFFFFF",
        text: "#1C1C1EFF",
        good: "#248A3DFF",
        warning: "#B25000FF",
        critical: "#D70015FF"
    )

    static func snapshot(for preset: AppearancePreset) -> AppearanceSnapshot {
        switch preset {
        case .midnight: return .midnight
        case .glass: return .glass
        case .light: return .light
        case .custom: return .midnight
        }
    }

    enum CodingKeys: String, CodingKey {
        case preset, accentHex, backgroundHex, backgroundOpacity, cardHex, textHex
        case goodHex, warningHex, criticalHex, cardCornerRadius, spacing, surfaceStyle
        case openEffect, swipeEffect, menuBarLabel, menuBarStats, vitalsCards
    }

    init(
        preset: AppearancePreset,
        accentHex: String,
        backgroundHex: String,
        backgroundOpacity: Double,
        cardHex: String,
        textHex: String,
        goodHex: String,
        warningHex: String,
        criticalHex: String,
        cardCornerRadius: Double,
        spacing: CardSpacing,
        surfaceStyle: SurfaceStyle,
        openEffect: OpenEffect,
        swipeEffect: SwipeEffect,
        menuBarLabel: MenuBarLabelStyle,
        menuBarStats: MenuBarStatsMode,
        vitalsCards: [VitalsCardPreference]
    ) {
        self.preset = preset
        self.accentHex = accentHex
        self.backgroundHex = backgroundHex
        self.backgroundOpacity = backgroundOpacity
        self.cardHex = cardHex
        self.textHex = textHex
        self.goodHex = goodHex
        self.warningHex = warningHex
        self.criticalHex = criticalHex
        self.cardCornerRadius = cardCornerRadius
        self.spacing = spacing
        self.surfaceStyle = surfaceStyle
        self.openEffect = openEffect
        self.swipeEffect = swipeEffect
        self.menuBarLabel = menuBarLabel
        self.menuBarStats = menuBarStats
        self.vitalsCards = vitalsCards
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        preset = try container.decode(AppearancePreset.self, forKey: .preset)
        accentHex = try container.decode(String.self, forKey: .accentHex)
        backgroundHex = try container.decode(String.self, forKey: .backgroundHex)
        backgroundOpacity = try container.decode(Double.self, forKey: .backgroundOpacity)
        cardHex = try container.decode(String.self, forKey: .cardHex)
        textHex = try container.decode(String.self, forKey: .textHex)
        goodHex = try container.decode(String.self, forKey: .goodHex)
        warningHex = try container.decode(String.self, forKey: .warningHex)
        criticalHex = try container.decode(String.self, forKey: .criticalHex)
        cardCornerRadius = try container.decode(Double.self, forKey: .cardCornerRadius)
        spacing = try container.decode(CardSpacing.self, forKey: .spacing)
        surfaceStyle = try container.decode(SurfaceStyle.self, forKey: .surfaceStyle)
        openEffect = try container.decode(OpenEffect.self, forKey: .openEffect)
        swipeEffect = try container.decode(SwipeEffect.self, forKey: .swipeEffect)
        menuBarLabel = try container.decode(MenuBarLabelStyle.self, forKey: .menuBarLabel)
        menuBarStats = try container.decodeIfPresent(MenuBarStatsMode.self, forKey: .menuBarStats) ?? .onHover
        vitalsCards = try container.decode([VitalsCardPreference].self, forKey: .vitalsCards)
    }
}

@MainActor
final class AppearanceTheme: ObservableObject {
    static let shared = AppearanceTheme()
    static let storageKey = "appearanceTheme.v1"

    @Published var preset: AppearancePreset = .midnight { didSet { persistIfReady() } }
    @Published var accentHex: String = AppearanceSnapshot.midnight.accentHex { didSet { persistIfReady() } }
    @Published var backgroundHex: String = AppearanceSnapshot.midnight.backgroundHex { didSet { persistIfReady() } }
    @Published var backgroundOpacity: Double = AppearanceSnapshot.midnight.backgroundOpacity { didSet { persistIfReady() } }
    @Published var cardHex: String = AppearanceSnapshot.midnight.cardHex { didSet { persistIfReady() } }
    @Published var textHex: String = AppearanceSnapshot.midnight.textHex { didSet { persistIfReady() } }
    @Published var goodHex: String = AppearanceSnapshot.midnight.goodHex { didSet { persistIfReady() } }
    @Published var warningHex: String = AppearanceSnapshot.midnight.warningHex { didSet { persistIfReady() } }
    @Published var criticalHex: String = AppearanceSnapshot.midnight.criticalHex { didSet { persistIfReady() } }
    @Published var cardCornerRadius: Double = AppearanceSnapshot.midnight.cardCornerRadius { didSet { persistIfReady() } }
    @Published var spacing: CardSpacing = .compact { didSet { persistIfReady() } }
    @Published var surfaceStyle: SurfaceStyle = .solid { didSet { persistIfReady() } }
    @Published var openEffect: OpenEffect = .dynamicSpring { didSet { persistIfReady() } }
    @Published var swipeEffect: SwipeEffect = .slideScale { didSet { persistIfReady() } }
    @Published var menuBarLabel: MenuBarLabelStyle = .iconOnly { didSet { persistIfReady() } }
    @Published var menuBarStats: MenuBarStatsMode = .onHover { didSet { persistIfReady() } }
    @Published var vitalsCards: [VitalsCardPreference] = AppearanceSnapshot.midnight.vitalsCards { didSet { persistIfReady() } }

    private var isReady = false
    private var isApplyingPreset = false

    var accentColor: Color { Color(hex: accentHex) ?? Color(hex: AppearanceSnapshot.midnight.accentHex) ?? .blue }
    var backgroundColor: Color { Color(hex: backgroundHex) ?? .black }
    var cardColor: Color { Color(hex: cardHex) ?? Color(white: 0.14) }
    var textColor: Color { Color(hex: textHex) ?? .white }
    var secondaryTextColor: Color { textColor.opacity(0.68) }
    var goodColor: Color { Color(hex: goodHex) ?? .green }
    var warningColor: Color { Color(hex: warningHex) ?? .yellow }
    var criticalColor: Color { Color(hex: criticalHex) ?? .red }
    var chartSecondaryColor: Color { accentColor.opacity(0.62) }
    var prefersDarkChrome: Bool { textColor.relativeLuminance > 0.55 }
    var visibleVitalsCards: [VitalsCardID] { vitalsCards.filter(\.isVisible).map(\.id) }

    var contrastWarning: String? {
        let background = backgroundColor.composited(over: prefersDarkChrome ? .black : .white, opacity: backgroundOpacity)
        let textOnBackground = textColor.contrastRatio(against: background)
        let textOnCard = textColor.contrastRatio(against: cardColor)
        if textOnBackground < 4.5 || textOnCard < 4.5 {
            return "Text contrast is too low. Choose a text color that stands out more against the background and cards."
        }
        return nil
    }

    private init() {
        load()
        isReady = true
        save()
    }

    func applyPreset(_ newPreset: AppearancePreset) {
        guard newPreset != .custom else {
            preset = .custom
            return
        }
        apply(AppearanceSnapshot.snapshot(for: newPreset), preservingLayout: true)
    }

    func resetToDefaults() {
        apply(.midnight, preservingLayout: false)
    }

    func markCustom() {
        guard !isApplyingPreset, preset != .custom else { return }
        preset = .custom
    }

    func setAccent(_ color: Color) {
        accentHex = color.hexRGBA
        markCustom()
    }

    func setBackground(_ color: Color) {
        backgroundHex = color.hexRGBA
        markCustom()
    }

    func setCard(_ color: Color) {
        cardHex = color.hexRGBA
        markCustom()
    }

    func setText(_ color: Color) {
        textHex = color.hexRGBA
        markCustom()
    }

    func setGood(_ color: Color) {
        goodHex = color.hexRGBA
        markCustom()
    }

    func setWarning(_ color: Color) {
        warningHex = color.hexRGBA
        markCustom()
    }

    func setCritical(_ color: Color) {
        criticalHex = color.hexRGBA
        markCustom()
    }

    func setVisible(_ id: VitalsCardID, isVisible: Bool) {
        guard let index = vitalsCards.firstIndex(where: { $0.id == id }) else { return }
        vitalsCards[index].isVisible = isVisible
        if vitalsCards.allSatisfy({ !$0.isVisible }) {
            vitalsCards[index].isVisible = true
        }
    }

    func moveVitalsCard(_ id: VitalsCardID, by offset: Int) {
        guard let index = vitalsCards.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + offset
        guard vitalsCards.indices.contains(destination) else { return }
        vitalsCards.swapAt(index, destination)
    }

    func contrastingLabel(on fill: Color) -> Color {
        fill.relativeLuminance > 0.55 ? Color(hex: "#1C1C1EFF") ?? .black : Color(hex: "#FFFFFFFF") ?? .white
    }

    private func apply(_ snapshot: AppearanceSnapshot, preservingLayout: Bool) {
        isApplyingPreset = true
        let keptCards = vitalsCards
        let keptMenuBar = menuBarLabel
        let keptMenuBarStats = menuBarStats
        let keptSwipe = swipeEffect
        preset = snapshot.preset
        accentHex = snapshot.accentHex
        backgroundHex = snapshot.backgroundHex
        backgroundOpacity = snapshot.backgroundOpacity
        cardHex = snapshot.cardHex
        textHex = snapshot.textHex
        goodHex = snapshot.goodHex
        warningHex = snapshot.warningHex
        criticalHex = snapshot.criticalHex
        cardCornerRadius = snapshot.cardCornerRadius
        spacing = snapshot.spacing
        surfaceStyle = snapshot.surfaceStyle
        openEffect = snapshot.openEffect
        swipeEffect = preservingLayout ? keptSwipe : snapshot.swipeEffect
        menuBarLabel = preservingLayout ? keptMenuBar : snapshot.menuBarLabel
        menuBarStats = preservingLayout ? keptMenuBarStats : snapshot.menuBarStats
        vitalsCards = preservingLayout ? keptCards : snapshot.vitalsCards
        isApplyingPreset = false
        persistIfReady()
    }

    private func persistIfReady() {
        guard isReady, !isApplyingPreset else { return }
        save()
    }

    private func save() {
        let snapshot = currentSnapshot()
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    private func currentSnapshot() -> AppearanceSnapshot {
        AppearanceSnapshot(
            preset: preset,
            accentHex: accentHex,
            backgroundHex: backgroundHex,
            backgroundOpacity: backgroundOpacity,
            cardHex: cardHex,
            textHex: textHex,
            goodHex: goodHex,
            warningHex: warningHex,
            criticalHex: criticalHex,
            cardCornerRadius: cardCornerRadius,
            spacing: spacing,
            surfaceStyle: surfaceStyle,
            openEffect: openEffect,
            swipeEffect: swipeEffect,
            menuBarLabel: menuBarLabel,
            menuBarStats: menuBarStats,
            vitalsCards: normalizedCards(vitalsCards)
        )
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let snapshot = try? JSONDecoder().decode(AppearanceSnapshot.self, from: data) {
            apply(normalized(upgradedIfFactoryDefault(snapshot)), preservingLayout: false)
            return
        }
        apply(migratedSnapshot(), preservingLayout: false)
    }

    private func upgradedIfFactoryDefault(_ snapshot: AppearanceSnapshot) -> AppearanceSnapshot {
        let upgraded: AppearanceSnapshot?
        switch snapshot.preset {
        case .midnight:
            upgraded = matchesLegacy(snapshot, AppearanceSnapshot.legacyMidnightColors) ? .midnight : nil
        case .glass:
            upgraded = matchesLegacy(snapshot, AppearanceSnapshot.legacyGlassColors) ? .glass : nil
        case .light:
            upgraded = matchesLegacy(snapshot, AppearanceSnapshot.legacyLightColors) ? .light : nil
        case .custom:
            upgraded = nil
        }
        guard var next = upgraded else { return snapshot }
        next.spacing = snapshot.spacing
        next.cardCornerRadius = snapshot.cardCornerRadius
        next.openEffect = snapshot.openEffect
        next.swipeEffect = snapshot.swipeEffect
        next.menuBarLabel = snapshot.menuBarLabel
        next.menuBarStats = snapshot.menuBarStats
        next.vitalsCards = snapshot.vitalsCards
        next.surfaceStyle = snapshot.surfaceStyle
        next.backgroundOpacity = snapshot.preset == .glass ? AppearanceSnapshot.glass.backgroundOpacity : snapshot.backgroundOpacity
        return next
    }

    private func matchesLegacy(
        _ snapshot: AppearanceSnapshot,
        _ legacy: (accent: String, background: String, card: String, text: String, good: String, warning: String, critical: String)
    ) -> Bool {
        snapshot.accentHex.uppercased() == legacy.accent
            && snapshot.backgroundHex.uppercased() == legacy.background
            && snapshot.cardHex.uppercased() == legacy.card
            && snapshot.textHex.uppercased() == legacy.text
            && snapshot.goodHex.uppercased() == legacy.good
            && snapshot.warningHex.uppercased() == legacy.warning
            && snapshot.criticalHex.uppercased() == legacy.critical
    }

    private func migratedSnapshot() -> AppearanceSnapshot {
        var snapshot = AppearanceSnapshot.midnight
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "openEffect"), let effect = OpenEffect(rawValue: raw) {
            snapshot.openEffect = effect
        }
        if let raw = defaults.string(forKey: "swipeEffect"), let effect = SwipeEffect(rawValue: raw) {
            snapshot.swipeEffect = effect
        }
        guard let theme = defaults.string(forKey: "bgTheme") else {
            return snapshot
        }
        switch theme {
        case "System Glass":
            snapshot = .glass
        case "Midnight Blue":
            snapshot.preset = .custom
            snapshot.backgroundHex = "#121F3DFF"
            snapshot.cardHex = "#1B2A4AFF"
        case "Cyber Emerald":
            snapshot.preset = .custom
            snapshot.backgroundHex = "#0A2E24FF"
            snapshot.cardHex = "#12382CFF"
        case "Charcoal":
            snapshot.preset = .custom
            snapshot.backgroundHex = "#242426FF"
            snapshot.cardHex = "#2E2E30FF"
        case "Custom":
            snapshot.preset = .custom
            if let hex = defaults.string(forKey: "customBgColor") {
                snapshot.backgroundHex = hex
            }
        default:
            break
        }
        if let raw = defaults.string(forKey: "openEffect"), let effect = OpenEffect(rawValue: raw) {
            snapshot.openEffect = effect
        }
        if let raw = defaults.string(forKey: "swipeEffect"), let effect = SwipeEffect(rawValue: raw) {
            snapshot.swipeEffect = effect
        }
        return snapshot
    }

    private func normalized(_ snapshot: AppearanceSnapshot) -> AppearanceSnapshot {
        var copy = snapshot
        copy.backgroundOpacity = min(1, max(0.15, snapshot.backgroundOpacity))
        copy.cardCornerRadius = min(28, max(8, snapshot.cardCornerRadius))
        copy.vitalsCards = normalizedCards(snapshot.vitalsCards)
        return copy
    }

    private func normalizedCards(_ cards: [VitalsCardPreference]) -> [VitalsCardPreference] {
        var seen = Set<VitalsCardID>()
        var result: [VitalsCardPreference] = []
        for card in cards where seen.insert(card.id).inserted {
            result.append(card)
        }
        for id in VitalsCardID.allCases where !seen.contains(id) {
            result.append(VitalsCardPreference(id: id, isVisible: true))
        }
        if result.allSatisfy({ !$0.isVisible }), let first = result.indices.first {
            result[first].isVisible = true
        }
        return result
    }
}

extension Color {
    init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6 || value.count == 8, let parsed = UInt64(value, radix: 16) else {
            return nil
        }

        let hasAlpha = value.count == 8
        let red = Double((parsed >> (hasAlpha ? 24 : 16)) & 0xFF) / 255
        let green = Double((parsed >> (hasAlpha ? 16 : 8)) & 0xFF) / 255
        let blue = Double((parsed >> (hasAlpha ? 8 : 0)) & 0xFF) / 255
        let alpha = hasAlpha ? Double(parsed & 0xFF) / 255 : 1
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    var hexRGBA: String {
        let nsColor = NSColor(self)
        guard let rgb = nsColor.usingColorSpace(.sRGB) else { return "#1C1C1EFF" }
        let red = Int((rgb.redComponent * 255).rounded())
        let green = Int((rgb.greenComponent * 255).rounded())
        let blue = Int((rgb.blueComponent * 255).rounded())
        let alpha = Int((rgb.alphaComponent * 255).rounded())
        return String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)
    }

    var relativeLuminance: Double {
        let nsColor = NSColor(self)
        guard let rgb = nsColor.usingColorSpace(.sRGB) else { return 0.5 }
        func channel(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent) + 0.0722 * channel(rgb.blueComponent)
    }

    func contrastRatio(against other: Color) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    func composited(over base: Color, opacity: Double) -> Color {
        let top = NSColor(self).usingColorSpace(.sRGB)
        let bottom = NSColor(base).usingColorSpace(.sRGB)
        guard let top, let bottom else { return self }
        let alpha = min(1, max(0, opacity))
        let red = top.redComponent * alpha + bottom.redComponent * (1 - alpha)
        let green = top.greenComponent * alpha + bottom.greenComponent * (1 - alpha)
        let blue = top.blueComponent * alpha + bottom.blueComponent * (1 - alpha)
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }
}
