import XCTest

/// Runs the step of `.github/workflows/rerun.yml` with a stand-in `gh`.
final class RerunWorkflowTests: XCTestCase {
    // Bug: GitHub refused the rerun, reading the run's status failed too, and the step passed. The run then stayed red
    // behind a green rerun job.
    func testARefusedRerunPassesOnlyWhenTheRunIsSeenRunningAgain() throws {
        XCTAssertEqual(try stepStatus(whenReadingTheRun: "echo queued"), 0, "a person reran it first")
        XCTAssertEqual(try stepStatus(whenReadingTheRun: "echo completed"), 1, "nobody reran it")
        XCTAssertEqual(try stepStatus(whenReadingTheRun: "echo 'HTTP 503' >&2; exit 1"), 1, "nobody knows")
    }

    /// The step's exit status for a run in which no job got a machine and whose rerun GitHub refuses.
    private func stepStatus(whenReadingTheRun read: String) throws -> Int32 {
        let workflow = URL(fileURLWithPath: #filePath)
            .appendingPathComponent("../../../.github/workflows/rerun.yml").standardizedFileURL
        let parts = try String(contentsOf: workflow, encoding: .utf8).components(separatedBy: "        run: |\n")
        let step = try XCTUnwrap(parts.count == 2 ? parts[1] : nil, "expected one step, at the end of the workflow")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("am-rerun-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let gh = dir.appendingPathComponent("gh")
        try """
        #!/bin/sh
        case "$1 $2" in
          "api "*) echo true ;;
          "run rerun") echo 'cannot be rerun' >&2; exit 1 ;;
          "run view") \(read) ;;
          *) exit 64 ;;
        esac
        """.write(to: gh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: gh.path)

        let bash = Process()
        bash.executableURL = URL(fileURLWithPath: "/bin/bash")
        // GitHub runs a step with -e and without pipefail when the workflow names no shell.
        bash.arguments = ["-e", "-c", step]
        bash.environment = ["PATH": "\(dir.path):/usr/bin:/bin", "GH_REPO": "o/r", "RUN": "7", "ATTEMPT": "1"]
        bash.standardError = FileHandle.nullDevice
        try bash.run()
        bash.waitUntilExit()
        return bash.terminationStatus
    }
}
