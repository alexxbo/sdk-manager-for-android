import CryptoKit
import Foundation

public struct SDKLicense: Identifiable, Equatable, Sendable {
    public let id: String
    /// The text as it is hashed: wrapped lines joined into paragraphs.
    public let text: String
    /// Only packages already in the SDK need it, so nothing else in the dialog explains why it is listed.
    public let installedOnly: Bool
}

/// The license of every package in the repository, read from the Android CLI's own copy of the index in `<sdk>/.sdk`.
///
/// The CLI accepts a license without asking when it installs, so the app has to show the text first. The index is
/// protocol buffers with no published schema: field numbers below are read from CLI 1.1's file, and anything that does
/// not decode gives nil rather than a guess.
public struct LicenseIndex: Sendable {
    struct Package: Sendable {
        let path: String, title: String, version: String, license: String
        /// Download size in bytes by the archive's SHA-1, one archive for each operating system and processor.
        let archives: [String: Int64]
        /// The size of the archive this Mac downloads.
        var hostSize: Int64? = nil

        /// The least of a package.xml that makes the CLI take the package for installed at this version.
        var installedXML: String {
            let n = version.split(separator: "-")[0].split(separator: ".")
            return """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <ns2:repository xmlns:ns2="http://schemas.android.com/repository/android/common/02" xmlns:ns5="http://schemas.android.com/repository/android/generic/02" \
            xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><localPackage path="\(path.replacingOccurrences(of: "/", with: ";"))">\
            <type-details xsi:type="ns5:genericDetailsType"/><revision><major>\(n[0])</major><minor>\(n[1])</minor><micro>\(n[2])</micro></revision>\
            <display-name>\(path)</display-name></localPackage></ns2:repository>
            """
        }
    }
    let packages: [Package]
    let texts: [String: String]

    public static func load(sdk: URL) -> LicenseIndex? {
        let store = sdk.appendingPathComponent(".sdk")
        guard let ref = try? String(contentsOf: store.appendingPathComponent("refs/remote"), encoding: .utf8),
              let data = try? Data(contentsOf: store.appendingPathComponent("objects/" + ref.trimmingCharacters(in: .whitespacesAndNewlines)))
        else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> LicenseIndex? {
        var packages: [Package] = []
        var texts: [String: String] = [:]
        for repository in Wire.fields([UInt8](data)[...]) ?? [] {
            for entry in Wire.fields(repository.bytes) ?? [] {
                guard let f = Wire.fields(entry.bytes) else { return nil }
                if entry.number == 1, let path = f.string(2), let license = f.string(5) {
                    packages.append(Package(path: path, title: f.string(4) ?? path, version: version(f.first { $0.number == 3 }?.bytes),
                                            license: license, archives: archives(f), hostSize: hostSize(f)))
                } else if entry.number == 2, let id = f.string(1), let text = f.string(2) {
                    texts[id] = normalized(text)
                }
            }
        }
        return texts.isEmpty ? nil : LicenseIndex(packages: packages, texts: texts)
    }

    /// What an install of these packages downloads, and the licenses it accepts. Nil when the index does not know one of
    /// them, so that no install runs with a license unseen.
    public func downloads(installing wanted: [ListedPackage], installed: [InstalledPackage], sdk: URL) -> DeviceDownloads? {
        var found: [DeviceDownloads.Package] = [], ids = Set<String>()
        for w in wanted {
            guard let p = packages.first(where: { $0.path == w.path && VersionOrder.compare($0.version, w.version) == .orderedSame }) else { return nil }
            found.append(DeviceDownloads.Package(path: w.path, title: w.description, version: w.version, sizeBytes: p.hostSize))
            ids.insert(p.license)
        }
        return DeviceDownloads(packages: found, licenses: unaccepted(ids, installed: installed, sdk: sdk))
    }

    private static func archives(_ package: [Wire]) -> [String: Int64] {
        var out: [String: Int64] = [:]
        for a in package where a.number == 8 {
            guard let file = Wire.fields(a.bytes)?.first(where: { $0.number == 1 }).flatMap({ Wire.fields($0.bytes) }),
                  let sha1 = file.string(2) else { continue }
            out[sha1] = file.first { $0.number == 1 }.map { Int64(clamping: $0.value) }
        }
        return out
    }

    /// An archive names its operating system (field 2, 2 is macOS) and processor (field 3, 2 is x86-64, 3 is arm64),
    /// and leaves out what it does not depend on: a system image has neither.
    private static func hostSize(_ package: [Wire]) -> Int64? {
        #if arch(arm64)
        let processor: UInt64 = 3
        #else
        let processor: UInt64 = 2
        #endif
        for a in package where a.number == 8 {
            guard let fields = Wire.fields(a.bytes),
                  fields.first(where: { $0.number == 2 }).map({ $0.value == 2 }) ?? true,
                  fields.first(where: { $0.number == 3 }).map({ $0.value == processor }) ?? true,
                  let file = fields.first(where: { $0.number == 1 }).flatMap({ Wire.fields($0.bytes) }) else { continue }
            return file.first { $0.number == 1 }.map { Int64(clamping: $0.value) }
        }
        return nil
    }

    private static func version(_ revision: ArraySlice<UInt8>?) -> String {
        let f = revision.flatMap { Wire.fields($0) } ?? []
        func n(_ i: Int) -> UInt64 { f.first { $0.number == i }?.value ?? 0 }
        return "\(n(1)).\(n(2)).\(n(3))" + (f.contains { $0.number == 4 } ? "-rc.\(n(4))" : "")
    }

    /// Joins lines inside a paragraph and collapses runs of spaces. The SHA-1 of this form is what the SDK's
    /// licenses/<id> file holds.
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "(?<!\n)\n(?!\n)", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[ \t]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func package(archive sha1: String) -> Package? { packages.first { $0.archives[sha1] != nil } }

    /// The licenses that applying these changes accepts and the SDK has not recorded, each once. A revised text has a
    /// new hash, so it is shown again. The SDK is read here and not taken from the caller: its list can be out of date.
    public func unaccepted(for changes: [PlannedChange], sdk: URL) -> [SDKLicense] {
        let adding = changes.filter { $0.kind != .remove }
        // `sdk remove` accepts nothing.
        guard !adding.isEmpty else { return [] }
        var ids = Set<String>()
        for e in adding.map(\.entry) {
            let samePath = packages.filter { $0.path == e.path }
            // One path can carry a stable and a preview revision under different licenses.
            let sameVersion = samePath.filter { VersionOrder.compare($0.version, e.updateTo ?? e.version) == .orderedSame }
            ids.formUnion((sameVersion.isEmpty ? samePath : sameVersion).map(\.license))
        }
        // Removals run first, so the installs after them no longer find those packages.
        let removed = Set(changes.filter { $0.kind == .remove }.map(\.entry.path))
        return unaccepted(ids, installed: SDKScanner.installed(sdk: sdk, withSizes: false).filter { !removed.contains($0.path) }, sdk: sdk)
    }

    /// An install or update also accepts the license of each package already in the SDK, if the index lists its exact
    /// revision.
    func unaccepted(_ ids: Set<String>, installed: [InstalledPackage], sdk: URL) -> [SDKLicense] {
        let have = Set(installed.map { $0.path + "@" + $0.version })
        let others = Set(packages.filter { have.contains($0.path + "@" + $0.version) }.map(\.license)).subtracting(ids)
        return ids.union(others).sorted().compactMap { id in
            guard let text = texts[id] else { return nil }
            let hash = Insecure.SHA1.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
            let recorded = (try? String(contentsOf: sdk.appendingPathComponent("licenses/" + id), encoding: .utf8)) ?? ""
            return recorded.split(whereSeparator: \.isWhitespace).contains(Substring(hash)) ? nil
                : SDKLicense(id: id, text: text, installedOnly: others.contains(id))
        }
    }
}

private struct Wire {
    let number: Int
    let value: UInt64
    let bytes: ArraySlice<UInt8>

    static func fields(_ b: ArraySlice<UInt8>) -> [Wire]? {
        var i = b.startIndex
        var out: [Wire] = []
        func varint() -> UInt64? {
            var n: UInt64 = 0, shift: UInt64 = 0
            while i < b.endIndex, shift < 64 {
                let c = b[i]; i += 1
                n |= UInt64(c & 0x7f) << shift
                if c < 0x80 { return n }
                shift += 7
            }
            return nil
        }
        while i < b.endIndex {
            guard let key = varint() else { return nil }
            var value: UInt64 = 0, length = 0
            switch key & 7 {
            case 0: guard let v = varint() else { return nil }; value = v
            case 1: length = 8
            case 2: guard let n = varint(), n <= UInt64(b.endIndex - i) else { return nil }; length = Int(n)
            case 5: length = 4
            default: return nil
            }
            guard length <= b.endIndex - i else { return nil }
            out.append(Wire(number: Int(key >> 3), value: value, bytes: b[i..<i + length]))
            i += length
        }
        return out
    }
}

private extension [Wire] {
    func string(_ number: Int) -> String? { first { $0.number == number }.flatMap { String(bytes: $0.bytes, encoding: .utf8) } }
}
