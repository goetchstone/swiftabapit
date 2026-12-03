import Foundation
import JSONAPI
import Testing
import TestSupport
@testable import Reports

/// abapit's `item_label`, held to its cases in `Tests/Fixtures/parity/reports.json` (invariant 6): the label the
/// Changes screen shows for an item, byte for byte.
@Suite("Item label parity")
struct ItemLabelParityTests {
    @Test func everyCaseMatchesTheGolden() throws {
        let cases = try ReportsParityTests.cases("reports", "item_label")
        #expect(cases.count == 10)
        for (index, item) in cases.enumerated() {
            let attributes = try #require(item["input"]?["attributes"]?.object, "case \(index)")
            let expected = try #require(item["expected"]?["ok"]?.string, "case \(index)")
            #expect(SnapshotDiff.label(attributes) == expected, "case \(index): \(attributes)")
        }
    }
}
