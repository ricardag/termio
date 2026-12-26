import XCTest
@testable import termio

final class TerminalBackgroundTests: XCTestCase {
    func testAcceptsOnlySixHexadecimalDigits() {
        XCTAssertNotNil(TerminalBackground(hex: "0F1B2D"))
        for invalid in ["", "FFF", "#0F1B2D", "0F1B2D00", "GGGGGG"] {
            XCTAssertNil(TerminalBackground(hex: invalid), invalid)
        }
    }

    func testEveryPresetPicksTheTextColorsOfItsBrightness() throws {
        for dark in [true, false] {
            for preset in TerminalBackground.presets(dark: dark) {
                XCTAssertEqual(try XCTUnwrap(TerminalBackground(hex: preset.hex)).isDark, dark, preset.hex)
            }
        }
    }

    func testColorSurvivesTheStateFile() throws {
        var project = Project(workspaceID: UUID(), name: "a", path: "/a", branch: "main", sessions: [])
        project.backgroundColorHex = "0F1B2D"
        let restored = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(restored.backgroundColorHex, "0F1B2D")
    }

    func testTabColorSurvivesTheStateFile() throws {
        var session = Session(title: "a")
        session.backgroundColorHex = "2D1115"
        let restored = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session))
        XCTAssertEqual(restored.backgroundColorHex, "2D1115")
    }

    func testAccentKeepsWhiteTextReadableOnEveryPreset() throws {
        for preset in TerminalBackground.presets(dark: true) + TerminalBackground.presets(dark: false) {
            let accent = try XCTUnwrap(TerminalBackground(hex: preset.hex)).accent
            let luminance = 0.2126 * accent.redComponent + 0.7152 * accent.greenComponent
                + 0.0722 * accent.blueComponent
            XCTAssertLessThan(luminance, 0.5, preset.name)
        }
    }
}
