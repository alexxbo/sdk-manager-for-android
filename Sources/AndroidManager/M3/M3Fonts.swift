import AppKit
import CoreText
import SwiftUI

/// Roboto, Roboto Flex, Roboto Mono and Material Symbols Rounded ship inside the app (see README for licences).
/// They are registered for this process only, so nothing is installed on the Mac. When a file cannot be found
/// the lookups fall back to the system font, so the app stays usable.
enum M3Fonts {
    private static let files = ["Roboto-Variable", "RobotoFlex-Variable", "RobotoMono-Variable", "MaterialSymbolsRounded-Subset"]

    /// The .app holds the fonts in Contents/Resources/Fonts; a `swift run` build keeps them in the SwiftPM resource bundle
    /// beside the executable. Bundle.module is not used: for an executable it looks in the app's root, which codesign rejects.
    private static var directories: [URL] {
        var out: [URL] = []
        if let r = Bundle.main.resourceURL { out.append(r.appendingPathComponent("Fonts")) }
        if let exe = Bundle.main.executableURL?.deletingLastPathComponent(),
           let kids = try? FileManager.default.contentsOfDirectory(atPath: exe.path) {
            // SwiftPM names the bundle "<package>_<target>.bundle", and the package name has changed before.
            // Newer toolchains write a macOS-style bundle (Contents/Resources), older ones a flat one.
            for k in kids where k.hasSuffix("_AndroidManager.bundle") {
                out.append(exe.appendingPathComponent(k + "/Contents/Resources/Fonts"))
                out.append(exe.appendingPathComponent(k + "/Fonts"))
            }
        }
        return out
    }

    @discardableResult static func register() -> Int {
        var count = 0
        for name in files {
            for dir in directories {
                let url = dir.appendingPathComponent(name + ".ttf")
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                var err: Unmanaged<CFError>?
                if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &err) { count += 1 }
                break
            }
        }
        return count
    }

    private static func tag(_ s: String) -> Int { s.utf8.reduce(0) { $0 << 8 | Int($1) } }

    private static var cache: [String: Font] = [:]
    private static let cacheLock = NSLock()

    /// Fonts are looked up on every view evaluation, so each family, size and axis set builds its CTFont once.
    static func font(family: String, size: CGFloat, axes: [String: Double] = [:]) -> Font {
        let key = "\(family)|\(size)|" + axes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let hit = cache[key] { return hit }
        let made = makeFont(family: family, size: size, axes: axes)
        cache[key] = made
        return made
    }

    private static func makeFont(family: String, size: CGFloat, axes: [String: Double]) -> Font {
        var attrs: [CFString: Any] = [kCTFontFamilyNameAttribute: family]
        if !axes.isEmpty {
            attrs[kCTFontVariationAttribute] = Dictionary(uniqueKeysWithValues: axes.map { (tag($0.key), $0.value) })
        }
        let ct = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attrs as CFDictionary), size, nil)
        guard (CTFontCopyFamilyName(ct) as String) == family else { return .system(size: size) }
        return Font(ct)
    }
}

/// The M3 type scale (m3-tokens.json) in Roboto, and Roboto Flex for the expressive headlines and numbers.
enum M3Type {
    static func roboto(_ size: CGFloat, _ weight: Double = 400) -> Font { M3Fonts.font(family: "Roboto", size: size, axes: ["wght": weight]) }
    /// Roboto Flex: width 25...151 and weight 100...1000. The Balanced headlines are heavy and condensed.
    static func flex(_ size: CGFloat, weight: Double = 850, width: Double = 70) -> Font {
        M3Fonts.font(family: "Roboto Flex", size: size, axes: ["wght": weight, "wdth": width, "opsz": min(144, max(8, Double(size)))])
    }
    static func mono(_ size: CGFloat) -> Font { M3Fonts.font(family: "Roboto Mono", size: size) }
    static func symbols(_ size: CGFloat, fill: Bool = false) -> Font {
        M3Fonts.font(family: "Material Symbols Rounded", size: size, axes: ["FILL": fill ? 1 : 0, "wght": 400, "GRAD": 0, "opsz": min(48, max(20, Double(size)))])
    }

    static let displayNumber = flex(56)
    static let headline = flex(44)
    static let titleLarge = roboto(22)
    static let titleMedium = roboto(16, 500)
    static let titleSmall = roboto(14, 500)
    static let labelLarge = roboto(14, 500)
    static let labelMedium = roboto(12, 500)
    static let bodyLarge = roboto(16)
    static let bodyMedium = roboto(14)
    static let bodySmall = roboto(12)
}

/// The subset of Material Symbols Rounded bundled with the app. Raw values are the codepoints.
enum M3Symbol: UInt32 {
    case android = 0xE859, layers = 0xE53B, build = 0xE869, cloud = 0xE2BD, phone = 0xE0D4, tablet = 0xE330
    case hardDrive = 0xF80E, refresh = 0xE5D5, moreVert = 0xE5D4, expandMore = 0xE5CF, check = 0xE5CA, close = 0xE14C
    case folderOpen = 0xE2C8, folder = 0xE2C7, searchOff = 0xEA76, search = 0xE8B6, warning = 0xE002, info = 0xE88E
    case download = 0xE171, deleteSweep = 0xE16C, delete = 0xE872, science = 0xEA4B, verified = 0xE031
    case inventory = 0xE1A1, terminal = 0xEB8E, cleaning = 0xF0FF, edit = 0xE150, play = 0xE037, stop = 0xE047
    case schedule = 0xE192, checkCircle = 0xE86C, chevronRight = 0xE409, upgrade = 0xF0FB, tune = 0xE429, devices = 0xE1B1
    case filterList = 0xE152, launch = 0xE895, doneAll = 0xE877, add = 0xE145, contentCopy = 0xE14D

    var character: String { String(UnicodeScalar(rawValue).map(Character.init) ?? "?") }
}

struct M3Icon: View {
    let symbol: M3Symbol
    var size: CGFloat = 24
    var fill = false
    init(_ symbol: M3Symbol, size: CGFloat = 24, fill: Bool = false) { self.symbol = symbol; self.size = size; self.fill = fill }

    var body: some View {
        Text(symbol.character)
            .font(M3Type.symbols(size, fill: fill))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
