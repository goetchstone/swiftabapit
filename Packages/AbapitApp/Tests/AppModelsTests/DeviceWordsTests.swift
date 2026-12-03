import AppleModels
import AppModels
import JSONAPI
import Testing

/// What the Device inspector says for a value Apple sends. Commit baa84f9 put these words in the view, where no test
/// reaches (failure-log 2026-12-03, "a commit said each fix had a test"); they are the screen model's now.
@Suite("Device inspector words")
struct DeviceWordsTests {
    @Test func theLockHolderIsSaidInWords() {
        #expect(DeviceDetailModel.lockHolder(.known(.mdm)) == "The organization (MDM)")
        #expect(DeviceDetailModel.lockHolder(.known(.user)) == "A person's Apple Account")
        #expect(DeviceDetailModel.lockHolder(.known(.none)) == "Nobody")
        #expect(DeviceDetailModel.lockHolder(.unknown("ESCROW")) == "ESCROW", "a value Apple adds later shows as sent")
        #expect(DeviceDetailModel.lockHolder(nil) == "—")
    }
}
