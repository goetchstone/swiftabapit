import AppModels
import Testing

/// What the key-import alert says about the original file: where it is, and that the Trash keeps it whole.
@Suite("Key file words")
struct KeyFileWordsTests {
    @Test func theAlertSaysTheTrashKeepsTheFile() {
        let said = ScreenWords.keyFileNote(path: "/Users/x/Downloads/key.pem")
        #expect(said.contains("still at /Users/x/Downloads/key.pem;") && said.contains("until you empty the Trash"))
        #expect(ScreenWords.keyFileNote(path: nil).contains("still at its place;"))
    }
}
