import Foundation
import Testing
import TestSupport

/// Invariant 6's tripwire for the goldens themselves. Every file in `Tests/Fixtures/parity` says
/// it came from `scripts/gen_fixtures.py` at abapit's pinned commit, and is either read by a test or listed here with
/// the phase that will read it, never both and never neither. The same holds for each function `reports.json` covers.
/// A phase that ports a behaviour takes its golden off the list by adding the test that reads it.
///
/// What this can't see: a golden's cases edited by hand under an unchanged header. Only regenerating from abapit at the
/// pin shows that (the `pre-commit` skill's item 8); CI has no abapit checkout.
@Suite("Goldens")
struct GoldenTests {
    /// Goldens no test reads yet, with the phase that ports what they hold (plan §8).
    static let goldensAwaiting: [String: String] = ["assign_plan": "Phase 4", "blueprint_relationship": "Phase 5"]
    /// Functions in `reports.json` no test reads yet.
    static let functionsAwaiting: [String: String] = ["item_label": "Phase 3"]

    @Test func everyGoldenIsFromThePinAndHasATestOrAPhase() throws {
        let pin = "3890091ddc4e57372f45eb6b479ebf5fbcbbfa2f"
        let generator = try String(contentsOf: Fixtures.repoRoot.appending(path: "scripts/gen_fixtures.py"), encoding: .utf8)
        #expect(generator.contains("ABAPIT_PIN = \"\(pin)\""), "the generator's pin moved: regenerate every golden and change this test with it")
        let names = try FileManager.default.contentsOfDirectory(atPath: Fixtures.parity.path).filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }.sorted()
        #expect(names.count == 11, "\(names)")
        // Every test file but this one, whose lists name the goldens that have no reader.
        let tests = try ["Packages/AbapitKit/Tests", "Packages/AbapitApp/Tests"].flatMap { try SourceScan.swiftFiles(in: $0) }
            .filter { !$0.path.hasSuffix("/GoldenTests.swift") }.map(\.text).joined(separator: "\n")
        #expect(tests.contains("(\"serials\""), "the scan doesn't see the tests that read a golden")
        for name in names {
            let head = String(decoding: try Fixtures.parity(name).prefix(400), as: UTF8.self)
            #expect(head.contains("\"generator\": \"scripts/gen_fixtures.py\"") && head.contains("\"abapit\": \"\(pin)\""), "\(name)'s header")
            let read = tests.contains("(\"\(name)\"")
            #expect(read != (Self.goldensAwaiting[name] != nil), "\(name): read by a test, or awaiting a phase: one of the two")
        }
        #expect(Set(Self.goldensAwaiting.keys).isSubset(of: names), "goldensAwaiting lists a golden that isn't there")
        let functions = Set((try Fixtures.parityValue("reports")["cases"]?.array ?? []).compactMap { $0["function"]?.string })
        #expect(functions.count == 11, "\(functions.sorted())")
        for function in functions.sorted() {
            let read = tests.contains("\"\(function)\"")
            #expect(read != (Self.functionsAwaiting[function] != nil), "reports.json \(function): read by a test, or awaiting a phase")
        }
        #expect(Set(Self.functionsAwaiting.keys).isSubset(of: functions), "functionsAwaiting lists a function reports.json doesn't hold")
    }
}
