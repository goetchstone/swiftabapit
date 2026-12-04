import Foundation
import Testing
import TestSupport

/// The CI workflow's own shape.
@Suite("CI workflow")
struct WorkflowTests {
    /// Failure-log 2026-12-04, "the key check read names, not contents": the hygiene job matched file names only, so a
    /// private key pasted into a fixture, a test or a doc had no check at all. The step must be live, not a comment.
    @Test func hygieneRunsThePrivateKeyCheck() throws {
        let workflow = Fixtures.repoRoot.appending(path: ".github/workflows/ci.yml")
        let text = try String(contentsOf: workflow, encoding: .utf8)
        let live = text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
            .joined(separator: "\n")
        #expect(live.contains("run: bash scripts/check_keys.sh"), "the hygiene job must run scripts/check_keys.sh")
        let script = Fixtures.repoRoot.appending(path: "scripts/check_keys.sh")
        #expect(FileManager.default.fileExists(atPath: script.path), "scripts/check_keys.sh is missing")
    }
}
