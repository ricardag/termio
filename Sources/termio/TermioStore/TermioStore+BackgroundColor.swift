import AppKit
import SwiftUI

/// A background color per tab or project, so panes can be told apart.
struct TerminalBackground: Equatable {
    /// Six hexadecimal digits without `#`.
    let hex: String
    private let red: Double
    private let green: Double
    private let blue: Double

    init?(hex: String) {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.hex = hex
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    /// Picks which theme's text colors stay readable on this background, whatever
    /// the system appearance is.
    var isDark: Bool { 0.2126 * red + 0.7152 * green + 0.0722 * blue < 0.5 }

    /// A vivid shade of the same hue, for the marks that name the color: the pane header
    /// and the sidebar. Dim enough on every hue that white text stays readable on it.
    var accent: NSColor {
        let base = NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        let gray = base.saturationComponent < 0.02
        return NSColor(
            colorSpace: .sRGB, hue: base.hueComponent, saturation: gray ? 0 : 0.75,
            brightness: 0.5, alpha: 1)
    }

    /// The preset's name, from either appearance's set, else nil for a custom color.
    static func presetName(hex: String) -> String? {
        (presets(dark: true) + presets(dark: false)).first { $0.hex == hex }?.name
    }

    func color(displayP3: Bool) -> NSColor {
        displayP3
            ? NSColor(displayP3Red: red, green: green, blue: blue, alpha: 1)
            : NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    static func presets(dark: Bool) -> [(name: String, hex: String)] {
        dark
            ? [("Blue", "0F1B2D"), ("Green", "0F2418"), ("Purple", "231433"),
               ("Red", "2D1115"), ("Brown", "2A1D0C"), ("Teal", "0C2628")]
            : [("Blue", "E8F0FB"), ("Green", "E9F5EC"), ("Purple", "F1EBF8"),
               ("Red", "FBECEC"), ("Brown", "FAF1E1"), ("Teal", "E6F4F4")]
    }
}

extension TermioStore {
    /// The tab's own color, else its project's.
    func terminalBackground(for sessionID: Session.ID?) -> TerminalBackground? {
        guard let sessionID, let slot = locate(sessionID) else { return nil }
        var hex = self[slot].backgroundColorHex
        if hex == nil, case .project(let index, _) = slot { hex = projects[index].backgroundColorHex }
        return hex.flatMap(TerminalBackground.init(hex:))
    }

    func setBackgroundColor(_ hex: String?, forSession id: Session.ID) {
        updateSession(id) { $0.backgroundColorHex = hex }
        applyAppearanceToOpenSurfaces()
    }

    func setBackgroundColor(_ hex: String?, forProject id: Project.ID) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[index].backgroundColorHex = hex
        applyAppearanceToOpenSurfaces()
    }

    func backgroundColorMenuItem(for session: Session) -> SidebarMenuItem {
        // A tab with no color of its own shows its project's, so the first row names that one.
        var inherited = localized("Default")
        if case .project(let index, _)? = locate(session.id), let hex = projects[index].backgroundColorHex {
            let name = TerminalBackground.presetName(hex: hex) ?? "#\(hex)"
            inherited = "\(localized("Project Color")) (\(name))"
        }
        return backgroundColorMenuItem(current: session.backgroundColorHex, unset: inherited) { [weak self] hex in
            self?.setBackgroundColor(hex, forSession: session.id)
        }
    }

    func backgroundColorMenuItem(for project: Project) -> SidebarMenuItem {
        backgroundColorMenuItem(current: project.backgroundColorHex, unset: localized("Default")) { [weak self] hex in
            self?.setBackgroundColor(hex, forProject: project.id)
        }
    }

    private func backgroundColorMenuItem(
        current: String?, unset: String, apply: @escaping @MainActor (String?) -> Void
    ) -> SidebarMenuItem {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let presets = TerminalBackground.presets(dark: dark)
        var items: [SidebarMenuItem] = [.checked(unset, isOn: current == nil) { apply(nil) }, .separator]
        items += presets.map { preset in
            .checked(preset.name, isOn: current == preset.hex) { apply(preset.hex) }
        }
        items.append(.separator)
        let isCustom = current != nil && !presets.contains { $0.hex == current }
        items.append(.checked(localized("Custom…"), isOn: isCustom) {
            BackgroundColorPanel.shared.present(current: current, apply: apply)
        })
        return .submenu(localized("Background Color"), items)
    }
}

/// `NSColorPanel` reports through target and action, which needs an object to hold the choice.
@MainActor
private final class BackgroundColorPanel: NSObject {
    static let shared = BackgroundColorPanel()
    private var apply: (@MainActor (String?) -> Void)?

    func present(current: String?, apply: @escaping @MainActor (String?) -> Void) {
        let panel = NSColorPanel.shared
        // Detached first: assigning the starting color must not write to the previous choice.
        panel.setTarget(nil)
        panel.showsAlpha = false
        panel.isContinuous = false
        if let background = current.flatMap(TerminalBackground.init(hex:)) {
            panel.color = background.color(displayP3: false)
        }
        self.apply = apply
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func colorChanged(_ panel: NSColorPanel) {
        guard let color = panel.color.usingColorSpace(.sRGB) else { return }
        let channels = [color.redComponent, color.greenComponent, color.blueComponent]
        apply?(channels.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined())
    }
}
