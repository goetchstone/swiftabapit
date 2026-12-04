import Foundation
import Testing
import TestSupport

/// Fixes that live in a view's wiring, where no screen model's test reaches (App/ has no test target). Each test holds
/// one reviewed fix as the code it is, so undoing the fix fails here. It is a pin, not a test of behaviour: change a
/// line only together with the fix it holds (failure-log 2026-12-03, "a commit said each fix had a test").
@Suite("View wiring")
struct ViewWiringTests {
    /// `path`'s code as the scans read it: comments gone, strings kept, whitespace removed.
    static func code(_ path: String) throws -> String {
        let directory = (path as NSString).deletingLastPathComponent
        let file = try #require(try SourceScan.swiftFiles(in: directory).first { $0.path == path }, "\(path) isn't where the scan looks")
        return String(SourceScan.code(file.text, strings: true).filter { !$0.isWhitespace })
    }

    /// PR 17's credential review: a save's outcome, a failure included, is said in the sheet, never after it is gone. So
    /// Cancel is off from the moment a save starts until it ends.
    @Test func cancelIsOffWhileAMosyleSaveRuns() throws {
        let code = try Self.code("App/Screens/MosyleOrgEditor.swift")
        #expect(code.contains(#"Button("Cancel"){forget();dismiss()}.disabled(saving)"#))
        // One run, so `saving` is set and cleared by `save()` itself, not by another function in the file.
        #expect(code.contains("privatefuncsave(){saving=trueproblem=nilletdraft=draftletchoice=clientChoiceTask{defer{saving=false}"))
    }

    /// PR 17's credential review, and failure-log 2026-12-04: a Test's result belongs to the credentials it read. `OrgsModel`
    /// runs the Test, holds its result and forgets it when a save or a removal of its org ends (`TestResultTests`). The view
    /// only starts it and shows what the model holds: no result kept in the view's own state, whatever its name, and no
    /// result written from here.
    @Test func settingsTestResultsLiveInTheOrgsModel() throws {
        let code = try Self.code("App/Screens/SettingsView.swift")
        #expect(code.range(of: #"@State(private)?var\w+:\[String:String\]"#, options: .regularExpression) == nil,
                "a view-only dictionary of results")
        #expect(!code.contains("orgs.record(test:") && !code.contains("testEpoch("), "a result written from the view")
        #expect(code.components(separatedBy: "awaitorgs.test(profile)").count - 1 == 1)
        #expect(code.components(separatedBy: "orgs.testResults[profile.id]").count - 1 == 2)
        #expect(code.components(separatedBy: #"Button("Test"){test(profile)}"#).count - 1 == 2)
    }

    /// Commit baa84f9: clicking the Serial header sorts as text, so the column carries the lexical comparator. Without it
    /// the header sorts numerically-aware and disagrees with the list's default order.
    @Test func theSerialColumnSortsAsText() throws {
        let code = try Self.code("App/Screens/DevicesView.swift")
        #expect(code.contains(#"TableColumn("Serial",value:\.serial,comparator:String.StandardComparator.lexical)"#))
    }
}
