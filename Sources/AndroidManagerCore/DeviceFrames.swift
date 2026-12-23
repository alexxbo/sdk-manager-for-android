import CryptoKit
import Foundation

/// The frames Google draws for its devices. Android Studio puts them into <sdk>/skins; the Android CLI and avdmanager
/// bring none, so for a person without Studio the app downloads the one a new device needs.
public enum DeviceFrames {
    public static let source = URL(string: "https://android.googlesource.com/platform/tools/adt/idea/+archive/\(commit)/artwork/resources/device-art-resources/")!
}

extension DeviceActions {
    /// The model's frame in <sdk>/skins, when the emulator can read it.
    public func frame(for model: DeviceModel) -> URL? {
        guard let skin = model.skin else { return nil }
        let dir = env.sdk.appendingPathComponent("skins/\(skin)")
        // A foldable's frame has no layout of its own: the emulator reads default/layout inside it.
        return ["layout", "default/layout"].contains { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) } ? dir : nil
    }

    /// Downloads the model's frame into <sdk>/skins, unless it is already there. Only files whose checksum matches the
    /// table get there, all at once, and a folder that exists is never written into.
    public func downloadFrame(_ model: DeviceModel, from source: URL = DeviceFrames.source) async throws {
        guard let skin = model.skin, frame(for: model) == nil else { return }
        let fm = FileManager.default
        let skins = env.sdk.appendingPathComponent("skins")
        let target = skins.appendingPathComponent(skin)
        guard !fm.fileExists(atPath: target.path) else {
            throw DeviceError.failed("The folder skins/\(skin) in the SDK holds no frame and was left as it is.")
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: URLRequest(url: source.appendingPathComponent("\(skin).tar.gz"), timeoutInterval: 30))
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw DeviceError.failed("The server answered \(status).")
        }
        // Inside skins, so that the finished folder moves into place in one step.
        let work = skins.appendingPathComponent(".download-\(UUID().uuidString)")
        let unpacked = work.appendingPathComponent(skin)
        try fm.createDirectory(at: unpacked, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let archive = work.appendingPathComponent("frame.tar.gz")
        try data.write(to: archive)
        // Only the files the table names are unpacked, so nothing else in an archive reaches the disk.
        let tar = await Runner.run("/usr/bin/tar", ["-xzf", archive.path, "-C", unpacked.path] + model.frameFiles.keys.sorted())
        try Task.checkCancellation()
        for (path, sha) in model.frameFiles {
            let file = unpacked.appendingPathComponent(path)
            // attributesOfItem does not follow a link, which could point anywhere on the disk.
            guard tar.exitCode == 0, (try? fm.attributesOfItem(atPath: file.path))?[.type] as? FileAttributeType == .typeRegular,
                  SHA256.hash(data: try Data(contentsOf: file)).map({ String(format: "%02x", $0) }).joined() == sha else {
                throw DeviceError.failed("The downloaded files are not the expected ones.")
            }
        }
        try fm.moveItem(at: unpacked, to: target)
    }
}
