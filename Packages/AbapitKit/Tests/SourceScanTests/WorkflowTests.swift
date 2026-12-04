import Foundation
import Testing
import TestSupport

/// The CI workflow's own shape.
@Suite("CI workflow")
struct WorkflowTests {
    /// The lines of one step of the `hygiene` job, comments removed: the step's own lines from its `- name:` line to
    /// the next step or the end of the job. A step in a comment, another job or a different place is not found.
    static func hygieneStep(named name: String) throws -> [String] {
        let workflow = Fixtures.repoRoot.appending(path: ".github/workflows/ci.yml")
        let text = try String(contentsOf: workflow, encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        guard let start = lines.firstIndex(of: "  hygiene:") else { return [] }
        let rest = lines[(start + 1)...]
        let job = rest.prefix { $0.isEmpty || $0.hasPrefix("   ") }
        // A job-level `if:` or `continue-on-error:` (four spaces) would disable every step.
        let jobLevel = job.filter { $0.hasPrefix("    ") && !$0.hasPrefix("     ") }
        if jobLevel.contains(where: { $0.hasPrefix("    if:") || $0.hasPrefix("    continue-on-error:") }) { return ["job-level if or continue-on-error"] }
        guard let at = job.firstIndex(of: "      - name: \(name)") else { return [] }
        return Array(job[at...].prefix { $0 == "      - name: \(name)" || !$0.hasPrefix("      - ") }).filter { !$0.isEmpty }
    }

    /// Failure-log 2026-12-04, "the key check read names, not contents": the hygiene job matched file names only, so a
    /// private key pasted into a fixture, a test or a doc had no check at all. The step must be live: the exact name
    /// and command, nothing after the command (`|| true`), no `if:` and no `continue-on-error` on the step or the job.
    @Test func hygieneRunsThePrivateKeyCheck() throws {
        #expect(try Self.hygieneStep(named: "No private key outside the throwaway test keys")
            == ["      - name: No private key outside the throwaway test keys", "        run: bash scripts/check_keys.sh"],
            "the hygiene job must run scripts/check_keys.sh, with nothing that disables it")
        #expect(try Self.hygieneStep(named: "The private-key check refuses what it must")
            == ["      - name: The private-key check refuses what it must", "        run: python3 -I scripts/check_keys_selftest.py"],
            "the hygiene job must run the key check's self-test, with nothing that disables it")
        let script = Fixtures.repoRoot.appending(path: "scripts/check_keys.sh")
        #expect(FileManager.default.fileExists(atPath: script.path), "scripts/check_keys.sh is missing")
    }

    /// Failure-log 2026-12-04, "a merge cancelled the run of the merge before it": every push to main shared one
    /// concurrency group with `cancel-in-progress: true`. Only a pull request may share a group; a push gets its run id.
    @Test func pushesToMainDoNotShareAConcurrencyGroup() throws {
        let workflow = Fixtures.repoRoot.appending(path: ".github/workflows/ci.yml")
        let text = try String(contentsOf: workflow, encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        guard let start = lines.firstIndex(of: "concurrency:") else {
            Issue.record("ci.yml has no top-level concurrency block")
            return
        }
        let block = lines[(start + 1)...].prefix { $0.hasPrefix(" ") }
        #expect(Array(block) == [
            "  group: ci-${{ github.event_name == 'pull_request' && github.ref || github.run_id }}",
            "  cancel-in-progress: true",
        ], "a push to main must get its own group, so no merge's run is cancelled by the next")
    }
}
