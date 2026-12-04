import Foundation
import Testing
import TestSupport

/// The weekly drift job's own shape (failure-log 2026-12-04). On 2026-11-09 the crawl found Business 2.8 (the webhooks:
/// five new writes) while the issue for 2.7 was still open; the job said "not opening another", exited 0, and wrote
/// nothing about 2.8 anywhere. A drift the open issue hasn't reported is added to it; the issue names what moved.
@Suite("Contracts drift workflow")
struct DriftWorkflowTests {
    static func text(_ path: String) throws -> String {
        try String(contentsOf: Fixtures.repoRoot.appending(path: path), encoding: .utf8)
    }

    /// The report step is `scripts/drift_report.sh`, and the workflow runs that file. Its behaviour is run, not read:
    /// the self-test runs the step in a temporary repository with a stand-in `gh` (a drift the open issue hasn't
    /// reported is commented, one it has isn't, the fingerprint is the diff's sha256, a stranger's text doesn't silence
    /// it, a large report is cut under GitHub's limit), and runs `contract_summary.py` and the generator's scrub.
    @Test func theReportStepDoesWhatItSaysWhenRun() throws {
        let workflow = try Self.text(".github/workflows/contracts-drift.yml")
        #expect(workflow.contains("run: bash scripts/drift_report.sh"))
        // The branch that swallowed 2.8.
        #expect(!workflow.contains("not opening another"))
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["python3", "-I", "-B", "scripts/drift_report_selftest.py"]
        process.currentDirectoryURL = Fixtures.repoRoot
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "\(text.split(separator: "\n").filter { $0.hasPrefix("FAIL") }.joined(separator: "\n"))")
    }

    @Test func theIssueNamesWhatMovedAndTheRunKeepsTheWholeDiff() throws {
        let script = try Self.text("scripts/drift_report.sh")
        #expect(script.contains("contract_summary.py"))
        #expect(script.contains("$GITHUB_STEP_SUMMARY"))
        // The first 400 lines of the diff said almost nothing: 84 `introducedAt` lines and five of the first change (issue #11).
        #expect(!script.contains("head -400"))
        // Only the job's own issues and comments count as a report, and the body stays under GitHub's limit.
        #expect(script.contains("--author app/github-actions"))
        #expect(script.contains("BODY_LIMIT=60000"))
        #expect(FileManager.default.fileExists(atPath: Fixtures.repoRoot.appending(path: "scripts/contract_summary.py").path))
    }

    /// The profile schemas' pin is watched too: the job reads the pin from the generator, never a second copy of it.
    @Test func theProfileSchemaPinIsWatched() throws {
        let workflow = try Self.text(".github/workflows/contracts-drift.yml")
        #expect(workflow.contains("scripts/device_management_schemas.py"))
        #expect(workflow.contains("repos/apple/device-management/commits/release"))
        let generator = try Self.text("scripts/device_management_schemas.py")
        #expect(generator.split(separator: "\n").contains { $0.wholeMatch(of: #/COMMIT = "[0-9a-f]{40}".*/#) != nil })
    }

    /// The crawler keeps Apple's words for what it only says in words, and the three guides the code is written from.
    @Test func theCrawlerKeepsWhatAppleOnlySaysInWords() throws {
        let manifest = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Fixtures.contracts.appending(path: "apple/business-2.8.json"))) as? [String: Any])
        let objects = try #require(manifest["objects"] as? [String: Any])
        let activity = try #require(objects["OrgDeviceActivity.Attributes"] as? [String: Any])
        let status = try #require((activity["properties"] as? [[String: Any]])?.first { $0["name"] as? String == "status" })
        #expect((status["description"] as? String)?.contains("Possible values: COMPLETED, IN_PROGRESS, STOPPED, FAILED") == true)
        let endpoints = try #require(manifest["endpoints"] as? [[String: Any]])
        let delete = try #require(endpoints.first { $0["method"] as? String == "DELETE" && $0["path"] as? String == "/v1/mdmServers/{id}" })
        #expect((delete["discussion"] as? String)?.contains("can\u{2019}t be deleted") == true)
        let guides = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: Fixtures.contracts.appending(path: "apple/guides.json"))) as? [String: Any])
        let pages = try #require(guides["guides"] as? [String: Any])
        #expect(Set(pages.keys) == ["apple-school-manager-and-apple-business-api-changelog",
                                    "implementing-oauth-for-the-apple-school-manager-and-apple-business-api",
                                    "understanding-apple-business-api-webhook-events"])
        let oauth = try #require((pages["implementing-oauth-for-the-apple-school-manager-and-apple-business-api"] as? [String: Any])?["text"] as? [String])
        // What ClientAssertion and TokenBroker are written from.
        #expect(oauth.contains { $0.contains("https://account.apple.com/auth/oauth2/v2/token") })
        #expect(oauth.contains { $0.contains("less than 180 days") })
        #expect(oauth.contains { $0.contains("business.api") && $0.contains("school.api") })
    }
}
