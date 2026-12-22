import CryptoKit
import Foundation

public struct SDKLicense: Identifiable, Equatable, Sendable {
    public let id: String
    /// The text as it is hashed: wrapped lines joined into paragraphs.
    public let text: String
}

/// The license of every package in the repository, read from the Android CLI's own copy of the index in `<sdk>/.sdk`.
///
/// The CLI accepts a license without asking when it installs, so the app has to show the text first. The index is
/// protocol buffers with no published schema: field numbers below are read from CLI 1.1's file, and anything that does
/// not decode gives nil rather than a guess.
public struct LicenseIndex: Sendable {
    struct Package: Sendable { let path: String, version: String, license: String }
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
                    packages.append(Package(path: path, version: version(f.first { $0.number == 3 }?.bytes), license: license))
                } else if entry.number == 2, let id = f.string(1), let text = f.string(2) {
                    texts[id] = normalized(text)
                }
            }
        }
        return texts.isEmpty ? nil : LicenseIndex(packages: packages, texts: texts)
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

    /// The licenses these packages need and the SDK has not recorded, each once. A revised text has a new hash,
    /// so it is shown again.
    public func unaccepted(for wanted: [(path: String, version: String)], sdk: URL) -> [SDKLicense] {
        var ids = Set<String>()
        for w in wanted {
            let samePath = packages.filter { $0.path == w.path }
            // One path can carry a stable and a preview revision under different licenses.
            let sameVersion = samePath.filter { VersionOrder.compare($0.version, w.version) == .orderedSame }
            ids.formUnion((sameVersion.isEmpty ? samePath : sameVersion).map(\.license))
        }
        return ids.sorted().compactMap { id in
            guard let text = texts[id] else { return nil }
            let hash = Insecure.SHA1.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
            let recorded = (try? String(contentsOf: sdk.appendingPathComponent("licenses/" + id), encoding: .utf8)) ?? ""
            return recorded.split(whereSeparator: \.isWhitespace).contains(Substring(hash)) ? nil : SDKLicense(id: id, text: text)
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
