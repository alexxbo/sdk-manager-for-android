import Foundation
import XCTest
@testable import AndroidManagerCore

func fixture(_ path: String) throws -> String {
    let url = Bundle.module.resourceURL!.appendingPathComponent("Fixtures/\(path)")
    return try String(contentsOf: url, encoding: .utf8)
}

func fixtureData(_ path: String) throws -> Data {
    try Data(contentsOf: Bundle.module.resourceURL!.appendingPathComponent("Fixtures/\(path)"))
}

/// A scratch home in the temp folder, with the AVD home created.
func makeScratchEnv() throws -> AMEnvironment {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("am-test-\(UUID().uuidString)")
    let home = root.appendingPathComponent("home")
    try FileManager.default.createDirectory(at: home.appendingPathComponent(".android/avd"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: root.appendingPathComponent("sdk"), withIntermediateDirectories: true)
    return AMEnvironment(home: home.path, sdk: root.appendingPathComponent("sdk"), androidBinary: AMEnvironment.findAndroidBinary(),
                         projectsRoot: root.appendingPathComponent("projects"), supportDir: root.appendingPathComponent("support"))
}

func addAVD(_ env: AMEnvironment, name: String, files: [String], config: String = "Pixel_10.config.ini") throws -> AVD {
    let dir = env.avdHome.appendingPathComponent(name + ".avd")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try "avd.ini.encoding=UTF-8\npath=\(dir.path)\ntarget=android-37.2\n".write(to: env.avdHome.appendingPathComponent(name + ".ini"), atomically: true, encoding: .utf8)
    try fixture(config).write(to: dir.appendingPathComponent("config.ini"), atomically: true, encoding: .utf8)
    for f in files where f != "config.ini" {
        let u = dir.appendingPathComponent(f)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if f.hasSuffix("/") { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true) }
        else { try Data("x".utf8).write(to: u) }
    }
    return AVDScanner.list(env: env, running: []).first { $0.name == name }!
}
