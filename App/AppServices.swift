import AppIntents
import AppleBusiness
import AppModels
import Assist
import Foundation
import History
import Mosyle
import Orgs
import Vault
#if DEBUG
import TestSupport
#endif

/// The app's long-lived services, built once at launch (adapted from SwiftGamGui App/AppServices.swift
/// @ bfdb494): the Keychain and `orgs.json` for real use; memory and the strict stub for the demo.
final class AppServices {
    let orgs: OrgsModel
    /// Every screen model over the one `orgs`, so an org switch reaches each (`OrgsModel.onSwitch`), and each section's
    /// Refresh (`ScreenModels.refresh`). The tests' `World` builds the same `ScreenModels`.
    let screens: ScreenModels
    let isDemo: Bool

    var devices: DevicesModel { screens.devices }
    var detail: DeviceDetailModel { screens.detail }
    var people: PeopleModel { screens.people }
    var content: ContentModel { screens.content }
    var appleMDM: AppleMDMModel { screens.appleMDM }
    var activity: ActivityModel { screens.activity }
    /// Counts `devices`: one device read for the Devices screen and the Dashboard.
    var dashboard: DashboardModel { screens.dashboard }
    /// The Reports screen's Ask: a question in words, drafted onto a report through `Answers` with the on-device model (or, in a
    /// debug build, the model `ABAPIT_MODEL` asks for; the demo's answers nothing). The Needs-attention explanations use the same
    /// debug model (`NeedsAttentionModel.explainer`); otherwise their own on-device model (`Explain.OnDevice`).
    let ask: AskModel

    private init(orgs: OrgsModel, isDemo: Bool) {
        self.orgs = orgs
        screens = ScreenModels(orgs: orgs)
        self.isDemo = isDemo
        #if DEBUG
        if let model = DemoModel.requested(demo: isDemo) {
            ask = AskModel(answers: screens.answers, model: model)
            screens.attention.explainer = model
            return
        }
        #endif
        ask = AskModel(answers: screens.answers, model: ModelPicker.OnDevice())
    }

    /// What the App Intents reach (`App/Intents/`): `Answers` alone, never the screen models whole, so an intent can't reach the
    /// snapshot collector, the history transfer, Dismiss and Snooze, or a switch of client (the review of PR 52); `Answers` holds the
    /// models it reads privately. Nothing an intent reaches writes (SourceScanTests' `IntentTests`). As SwiftGamGui's
    /// `SiriIntents.register`; once, at launch, before an intent can run.
    func registerIntents() {
        let answers = screens.answers
        AppDependencyManager.shared.add(dependency: answers)
    }

    /// The folder the app keeps its files in: inside the sandbox container. Injected everywhere, never read
    /// from a global by the package (SwiftGamGui failure-log 2026-09-25).
    static var storageRoot: URL { URL.applicationSupportDirectory.appending(path: "abapit") }

    /// The snapshot history: `history.sqlite` beside `orgs.json` (plan §3.7), or in memory for the demo, which never touches
    /// the real files. Opened at launch, and again at an Add or a snapshot while it fails; a file that can't be opened is said,
    /// never replaced (docs/domains/history.md).
    static func history(in folder: URL?) -> Result<SnapshotStore, SnapshotStore.Failure> {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return Result { () throws(SnapshotStore.Failure) in
            try SnapshotStore(storage: folder.map { .folder($0) } ?? .memory, appVersion: version)
        }
    }

    static func make() -> AppServices {
        #if DEBUG
        // `1`: the demo, one client; `clients`: the same with a second client, for the snapshots of the client switcher;
        // `apple`: the Apple org alone, so adding a Mosyle org asks which customer it is for.
        switch ProcessInfo.processInfo.environment["ABAPIT_DEMO"] {
        case "1": return demo()
        case "clients": return demo(clients: true)
        case "apple": return demo(mosyle: false)
        default: break
        }
        #endif
        let vault = Vault(store: KeychainStore())
        let orgs = OrgsModel(storage: .folder(storageRoot), vault: vault, history: { history(in: storageRoot) }) { account, rate in
            AppleClient(account: account, vault: vault, readsPerMinute: rate)
        } makeMosyleClient: { org in
            MosyleClient(org: org, vault: vault)
        }
        return AppServices(orgs: orgs, isDemo: false)
    }

    #if DEBUG
    /// Debug builds only: one Apple Business org whose key lives in memory and whose "Apple" is the strict
    /// `AppleStub` serving the demo org's data (`DemoOrg`), paired with a Mosyle Business org whose "Mosyle" is the strict
    /// `MosyleStub` serving its devices (`DemoMosyle`). Nothing is read from or written to the Keychain, `orgs.json` or the
    /// network. `mosyle` false leaves the Mosyle org out.
    static func demo(clients: Bool = false, mosyle: Bool = true) -> AppServices {
        let (store, stub) = DemoOrg.make()
        if mosyle { DemoMosyle.storeSecrets(in: store) }
        if clients { DemoMosyle.storeSecrets(in: store, org: DemoMosyle.secondOrgID) }
        let mosyleStub = DemoMosyle.make()
        let vault = Vault(store: store)
        var profile = OrgProfile(id: DemoOrg.orgID, name: DemoOrg.name, provider: .apple)
        profile.scope = .known(.business)
        profile.clientID = DemoOrg.clientID
        profile.keyID = DemoOrg.keyID
        profile.role = "Administrator"
        var orgs = OrgStore()
        try? orgs.add(profile)
        // In the Apple org's client, as the add sheet's "the same customer" puts it: one client, so nothing says "client".
        if mosyle { try? orgs.add(OrgProfile(id: DemoMosyle.orgID, name: DemoMosyle.name, provider: .mosyle), to: orgs.client(of: DemoOrg.orgID)?.id) }
        // A second client: a Mosyle org with no Apple org (the active client has one), read from the same stub.
        if clients { try? orgs.add(OrgProfile(id: DemoMosyle.secondOrgID, name: DemoMosyle.secondName, provider: .mosyle)) }
        orgs.activeID = DemoOrg.orgID
        let model = OrgsModel(storage: .memory, vault: vault, store: orgs, history: { history(in: nil) }) { account, _ in
            AppleClient(account: account, vault: vault, transport: stub)
        } makeMosyleClient: { org in
            MosyleClient(org: org, vault: vault, transport: mosyleStub)
        }
        let services = AppServices(orgs: model, isDemo: true)
        // A few fake snapshots, so Activity › Changes draws a real-looking diff; its first read waits for them. Needs attention's
        // first-seen dates and a snooze go into the same store, in memory: the real history is never touched.
        if case .success(let history) = model.history {
            let seeding = Task {
                await DemoHistory.seed(history, org: profile)
                await DemoHistory.seedAttention(history, org: profile)
            }
            services.screens.changes.beforeFirstLoad = { await seeding.value }
            services.screens.reports.beforeFirstLoad = { await seeding.value }
            services.screens.attention.beforeFirstLoad = { await seeding.value }
        }
        // The demo's Mosyle service is set (in memory), so "missing from Mosyle" is judged in the picture.
        if mosyle { services.screens.attention.setMosyleService(DemoMosyle.service) }
        return services
    }
    #endif
}
