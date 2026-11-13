import SwiftUI
import AppKit

/// VS Code "Dark Modern"-inspired palette.
enum Theme {
    static let editorBG = Color(hex: 0x1F1F1F)
    static let sidebarBG = Color(hex: 0x181818)
    static let activityBG = Color(hex: 0x181818)
    static let tabBG = Color(hex: 0x181818)
    static let tabActiveBG = Color(hex: 0x1F1F1F)
    static let border = Color(hex: 0x2B2B2B)
    static let text = Color(hex: 0xCCCCCC)
    static let dim = Color(hex: 0x8B8B8B)
    static let accent = Color(hex: 0x0078D4)
    static let statusBG = Color(hex: 0x0078D4)
    static let hover = Color(hex: 0x2A2D2E)
    static let selection = Color(hex: 0x37373D)
    static let strike = Color(hex: 0xF14C4C)
    static let note = Color(hex: 0xE2C08D)
    static let similar = Color(hex: 0xD18616)
    static let rule = Color(hex: 0x4FC1FF)
    static let learned = Color(hex: 0xC586C0)
    static let good = Color(hex: 0x89D185)

    // AppKit equivalents for the text view
    static let nsEditorBG = NSColor(hex: 0x1F1F1F)
    static let nsText = NSColor(hex: 0xD4D4D4)
    static let nsDim = NSColor(hex: 0x8B8B8B)
    static let nsHeading = NSColor(hex: 0xE8E8E8)
    static let nsCodex = NSColor(hex: 0x4EC9B0)
    static let nsStrike = NSColor(hex: 0xF14C4C)
    static let nsNote = NSColor(hex: 0xE2C08D)
    static let nsSimilar = NSColor(hex: 0xD18616)
    static let nsRule = NSColor(hex: 0x4FC1FF)
    static let nsLearned = NSColor(hex: 0xC586C0)
    static let nsSelection = NSColor(hex: 0x264F78)

    static func readerFont(size: CGFloat = 18) -> NSFont {
        let name = EditorPrefs.fontName
        if name == "SF Pro Text" || name == "New York" {
            let base = NSFont.systemFont(ofSize: size)
            if name == "New York", let d = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { return f }
            return base
        }
        return NSFont(name: name, size: size) ?? NSFont(name: "Iowan Old Style", size: size) ?? NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
    }
    static func sourceFont(size: CGFloat = 14) -> NSFont {
        NSFont(name: "SF Mono", size: size) ?? NSFont(name: "Menlo", size: size) ?? .monospacedSystemFont(ofSize: size, weight: .regular)
    }
    static let ui = Font.system(size: 13)
    static let uiSmall = Font.system(size: 11)
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
