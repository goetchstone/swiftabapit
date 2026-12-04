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
    /// holds it and forgets it when a save or a removal of its org ends (`TestResultTests`); the view keeps no copy of its
    /// own, and each Test takes its org's epoch before it reads, so an answer read with the old credentials is dropped.
    @Test func settingsTestResultsLiveInTheOrgsModel() throws {
        let code = try Self.code("App/Screens/SettingsView.swift")
        #expect(!code.contains("@Stateprivatevartest"), "a view-only copy of the Test result")
        #expect(code.components(separatedBy: "letepoch=orgs.testEpoch(for:profile.id)").count - 1 == 2)
        #expect(code.components(separatedBy: "orgs.record(test:").count - 1 == 4)
        #expect(code.components(separatedBy: "orgs.testResults[profile.id]").count - 1 == 2)
    }

    /// Commit baa84f9: clicking the Serial header sorts as text, so the column carries the lexical comparator. Without it
    /// the header sorts numerically-aware and disagrees with the list's default order.
    @Test func theSerialColumnSortsAsText() throws {
        let code = try Self.code("App/Screens/DevicesView.swift")
        #expect(code.contains(#"TableColumn("Serial",value:\.serial,comparator:String.StandardComparator.lexical)"#))
    }
}
