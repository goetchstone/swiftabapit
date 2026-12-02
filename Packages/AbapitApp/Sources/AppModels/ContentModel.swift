import AppleBusiness
import AppleModels
import Foundation
import Observation
import Reports

/// Content's four lists (Appendix B: `/apps`, `/packages`, `/blueprints`, `/configurations`), in the order the screen
/// offers them.
public enum ContentKind: String, CaseIterable, Identifiable, Sendable {
    case apps, packages, blueprints, configurations

    public var id: Self { self }
    public var title: String { rawValue.capitalized }
    /// The list inside a sentence: "No apps in this organization."
    public var noun: String { rawValue }
}

/// One row of a Content table: the item with the text its columns sort and search on, made once per page so sorting
/// doesn't re-read attributes.
public protocol ContentRow: Identifiable, Sendable where ID == String {
    associatedtype Item: ResourceView
    static var kind: ContentKind { get }
    /// What the list's CSV holds: its documented attributes, never a profile or a package's location (invariant 11).
    static var columns: ExportPolicy.Columns { get }
    var item: Item { get }
    var name: String { get }
    /// The row's name when it has one, as a blueprint's member shows it: nil when Apple sent none (`name` is then the id).
    /// A package's is masked as its `name` is.
    var memberName: String? { get }
    /// What the search matches.
    var searched: [String] { get }
    /// The row as its CSV holds it: the item's attributes, a package's with its addresses masked.
    var exported: CSV.Item { get }
    init(_ item: Item)
}

extension ContentRow {
    public var id: String { item.id }
    public var exported: CSV.Item { CSV.Item(item.resource) }
}

public struct AppRow: ContentRow {
    public static let kind = ContentKind.apps
    public static var columns: ExportPolicy.Columns { ExportPolicy.apps }
    public let item: ContentApp
    public let name: String
    public let bundleID: String
    public let version: String
    public let platforms: String
    /// "Custom" (the organization's own) or "App Store".
    public let source: String
    public var searched: [String] { [name, bundleID, item.id] }
    public var memberName: String? { ContentWords.named(item.name) }

    public init(_ app: ContentApp) {
        item = app
        name = app.name ?? app.id
        bundleID = app.bundleID ?? ""
        version = app.version ?? ""
        platforms = ContentWords.list(app.supportedOS?.map { $0.known?.title ?? $0.rawValue }, misread: app.misreadLists.contains("supportedOS"))
        source = app.isCustomApp.map { $0 ? "Custom" : "App Store" } ?? "—"
    }
}

public struct PackageRow: ContentRow {
    public static let kind = ContentKind.packages
    public static var columns: ExportPolicy.Columns { ExportPolicy.packages }
    public let item: ContentPackage
    public let name: String
    public let version: String
    public let bundleIDs: String
    /// Sorts undated packages first, as a missing date reads oldest.
    public let updated: Date
    public var searched: [String] { [name, bundleIDs, item.id] }
    public var memberName: String? { ContentWords.named(ContentWords.shown(item.name)) }
    public var exported: CSV.Item { ContentWords.exported(item) }

    /// Each text with its addresses masked (`ContentWords.shown`), as the detail's attributes are.
    public init(_ package: ContentPackage) {
        item = package
        name = ContentWords.shown(package.name) ?? package.id
        version = ContentWords.shown(package.version) ?? ""
        bundleIDs = ContentWords.list(package.bundleIDs?.map(ContentWords.addresses(in:)), misread: package.misreadLists.contains("bundleIds"))
        updated = package.updated?.date ?? .distantPast
    }
}

public struct BlueprintRow: ContentRow {
    public static let kind = ContentKind.blueprints
    public static var columns: ExportPolicy.Columns { ExportPolicy.blueprints }
    public let item: Blueprint
    public let name: String
    public let status: String
    /// Apple's `appLicenseDeficient`: "Too few" when the blueprint's apps are short of licences.
    public let licences: String
    public let updated: Date
    public var searched: [String] { [name, item.summary ?? "", item.id] }
    public var memberName: String? { ContentWords.named(item.name) }

    public init(_ blueprint: Blueprint) {
        item = blueprint
        name = blueprint.name ?? blueprint.id
        status = blueprint.status.map { $0.known?.title ?? $0.rawValue } ?? "—"
        licences = blueprint.appLicenseDeficient.map { $0 ? "Too few" : "Enough" } ?? "—"
        updated = blueprint.updated?.date ?? .distantPast
    }
}

public struct ConfigurationRow: ContentRow {
    public static let kind = ContentKind.configurations
    public static var columns: ExportPolicy.Columns { ExportPolicy.configurations }
    /// The configuration as the list sends it: a custom setting's profile is null there, and withheld in any case.
    public let item: Configuration
    public let name: String
    public let type: String
    public let platforms: String
    public let updated: Date
    public var searched: [String] { [name, type, item.id] }
    public var memberName: String? { ContentWords.named(item.name) }

    public init(_ configuration: Configuration) {
        item = configuration
        name = configuration.name ?? configuration.id
        type = configuration.type.map { $0.known?.title ?? $0.rawValue } ?? "—"
        platforms = ContentWords.list(configuration.platforms?.map { $0.known?.title ?? $0.rawValue },
                                      misread: configuration.misreadLists.contains("configuredForPlatforms"))
        updated = configuration.updated?.date ?? .distantPast
    }
}

/// One of Content's lists, read page by page, with its own state: a role that can't read configurations still sees its
/// apps (SwiftGamGui failure-log 2026-10-13, "load each panel as its own Result"). Its read has a token: one that was
/// refreshed, superseded or cancelled writes nothing (failure-log 2026-10-16, "the screen models had no tests").
@MainActor
@Observable
public final class ContentList<Row: ContentRow> {
    public private(set) var rows: [Row] = []
    public private(set) var state: LoadState = .idle
    /// The page cap stopped the list with more to come: "showing N of ≥M".
    public private(set) var truncated = false
    public private(set) var total: Int?
    public var sortOrder: [KeyPathComparator<Row>] = [KeyPathComparator(\Row.name, comparator: String.StandardComparator.localizedStandard)]

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var token = 0
    /// Reads that have returned, superseded ones included: what tests wait on instead of the clock.
    @ObservationIgnored package private(set) var readsFinished = 0

    init() {}

    /// The rows the table shows: those whose name, identifier or other searched text holds `search` as Finder matches
    /// (`localizedStandardContains`), sorted. A search only picks rows; it decides nothing that leaves the app but which
    /// rows a CSV holds, and its columns are the list's own.
    public func shown(matching search: String) -> [Row] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let found = query.isEmpty ? rows : rows.filter { row in row.searched.contains { $0.localizedStandardContains(query) } }
        return found.sorted(using: sortOrder)
    }

    /// This list as the names of a blueprint's members: each row's own text, so a package's is masked as its row masks it
    /// (invariant 11; `PackageRow.init`).
    package var memberNames: MemberNames.Source {
        MemberNames.source(state, truncated: truncated) { MemberNames.byID(rows.map { ($0.id, $0.memberName) }) }
    }

    /// Only where this list stands (not read, read, unreadable), which is cheap: what an open blueprint detail watches.
    package var memberPhase: MemberNames.Phase { MemberNames.phase(state, truncated: truncated) }

    /// The rows a walk read before it failed or was refused: shown, and said to be partial.
    public var partialCount: Int? {
        switch state {
        case .failed, .forbidden: rows.isEmpty ? nil : rows.count
        default: nil
        }
    }

    /// What stands in place of the table when there is no row to show, in words: none in the organization, the role
    /// can't read them, the read failed, the org can't be used, or its scope has no such list (never an empty table,
    /// invariant 8). Nil while it loads or once there are rows.
    public var emptyWords: String? {
        guard rows.isEmpty else { return nil }
        switch state {
        case .idle, .loading: return nil
        case .loaded: return "No \(Row.kind.noun) in this organization."
        case .forbidden: return "Your role can't read \(Row.kind.noun). An administrator can change the API account's role in Apple Business."
        case .failed(let why), .unusable(let why), .notInScope(let why): return why
        }
    }

    /// Why Export is off for the rows `search` shows, in words; nil when they are a whole read: every screen's rule
    /// (`ScreenWords.exportBlocked`). A partial list is never exported as if whole: the file couldn't say so. A list the
    /// page cap stopped exports, as the banner says "showing N of ≥M".
    public func exportBlocked(matching search: String) -> String? {
        ScreenWords.exportBlocked(state, read: partialCount ?? 0, shown: shown(matching: search).count, noun: Row.kind.noun)
    }

    /// The CSV of what the table shows, with the list's columns only (invariant 11).
    public func csv(matching search: String) -> String {
        CSV.text(shown(matching: search).map(\.exported), columns: Row.columns)
    }

    /// Cancels the running read, retires its token, drops what it read and stands at `state`.
    func reset(to state: LoadState) {
        task?.cancel()
        task = nil
        token += 1
        rows = []
        truncated = false
        total = nil
        self.state = state
    }

    /// Reads `pages` in place of whatever was read or reading.
    func read(_ pages: AsyncThrowingStream<Page<Row.Item>, any Error>) {
        reset(to: .loading(count: 0))
        let token = token
        task = Task { [weak self] in await self?.walk(pages, token: token) }
    }

    /// Whether the read holding `token` may still write: checked after every page and every await, because a cancelled
    /// `for try await` loop ends without throwing and can still be handed a page from its buffer.
    private func current(_ token: Int) -> Bool { token == self.token && !Task.isCancelled }

    private func walk(_ pages: AsyncThrowingStream<Page<Row.Item>, any Error>, token: Int) async {
        defer { readsFinished += 1 }
        do {
            for try await page in pages {
                guard current(token) else { return }
                rows += page.items.map(Row.init)
                truncated = page.truncated
                total = page.total
                state = .loading(count: rows.count)
            }
            guard current(token) else { return }
            state = .loaded(at: Date())
        } catch {
            guard current(token) else { return }
            state = LoadState(after: error)
        }
    }
}

/// Content (plan §8 Phase 2; Appendix B: `/apps`, `/packages`, `/blueprints`, `/configurations`): the four lists, read
/// side by side when the screen shows, and the detail of the row chosen in the list on screen. Business only: a School
/// org's lists each say not in scope, in words (`LoadState.notInScope`). An org switch empties every list and the
/// detail at once and reads again; Refresh reads the lists and the open detail again.
@MainActor
@Observable
public final class ContentModel {
    public let apps: ContentList<AppRow>
    public let packages: ContentList<PackageRow>
    public let blueprints: ContentList<BlueprintRow>
    public let configurations: ContentList<ConfigurationRow>
    /// The chosen row's detail, read on its own.
    public let detail: ContentDetailModel

    /// The list on screen. Choosing another clears the selection: an id is one list's.
    public var kind = ContentKind.apps {
        didSet { if kind != oldValue { selection = nil } }
    }

    /// The id of the row chosen in the list on screen; the detail reads it.
    public var selection: String? {
        didSet { if selection != oldValue { detail.show(selection.map { ContentSelection(kind: kind, id: $0) }) } }
    }

    /// The search field's text, for whichever list is on screen.
    public var search = ""

    private let orgs: OrgsModel
    @ObservationIgnored private var loadedGeneration = -1

    public convenience init(orgs: OrgsModel) {
        self.init(orgs: orgs, otherNames: { [:] }, otherPhases: { [:] })
    }

    /// `otherNames` is what the other screens have read, for the relationships Content has no list of: devices, users and
    /// user groups (`ScreenModels` wires them), and `otherPhases` where each stands (what the open detail watches). Asked
    /// when a blueprint's detail lands and when a list moves between not read, read and unreadable; no read is made for it.
    package init(orgs: OrgsModel, otherNames: @escaping @MainActor () -> [Blueprint.Relationship: MemberNames.Source],
                 otherPhases: @escaping @MainActor () -> [Blueprint.Relationship: MemberNames.Phase] = { [:] }) {
        self.orgs = orgs
        let apps = ContentList<AppRow>(), packages = ContentList<PackageRow>(), configurations = ContentList<ConfigurationRow>()
        self.apps = apps
        self.packages = packages
        blueprints = ContentList()
        self.configurations = configurations
        detail = ContentDetailModel(orgs: orgs, names: {
            var sources = otherNames()
            sources[.apps] = apps.memberNames
            sources[.packages] = packages.memberNames
            sources[.configurations] = configurations.memberNames
            return MemberNames(sources)
        }, phases: {
            var phases = otherPhases()
            phases[.apps] = apps.memberPhase
            phases[.packages] = packages.memberPhase
            phases[.configurations] = configurations.memberPhase
            return phases
        })
        orgs.onSwitch { [weak self] in self?.orgChanged() }
    }

    /// The four lists' reads that have returned, superseded ones too: what tests wait on.
    package var readsFinished: Int { apps.readsFinished + packages.readsFinished + blueprints.readsFinished + configurations.readsFinished }

    /// Loads unless the active org's lists are already here; `force` reads again (Refresh, ⌘R), cancelling a read still
    /// running, and reads the open detail again too.
    public func load(force: Bool = false) {
        let generation = orgs.generation
        guard force || loadedGeneration != generation || apps.state == .idle else { return }
        loadedGeneration = generation
        guard let client = orgs.appleClient else {
            resetAll(to: .unusable(ScreenWords.unusable(orgs)))
            return
        }
        apps.read(client.apps())
        packages.read(client.packages())
        blueprints.read(client.blueprints())
        configurations.read(client.configurations())
        if force, let selection { detail.show(ContentSelection(kind: kind, id: selection)) }
    }

    /// The CSV of what `kind`'s table shows, with that list's columns.
    public func csv(for kind: ContentKind) -> String {
        switch kind {
        case .apps: apps.csv(matching: search)
        case .packages: packages.csv(matching: search)
        case .blueprints: blueprints.csv(matching: search)
        case .configurations: configurations.csv(matching: search)
        }
    }

    /// Why `kind`'s Export is off, in words; nil when it may export.
    public func exportBlocked(for kind: ContentKind) -> String? {
        switch kind {
        case .apps: apps.exportBlocked(matching: search)
        case .packages: packages.exportBlocked(matching: search)
        case .blueprints: blueprints.exportBlocked(matching: search)
        case .configurations: configurations.exportBlocked(matching: search)
        }
    }

    /// The org changed: nothing of the old one stays, in a list, a CSV or the detail, and if anything was showing, the
    /// new org is read at once.
    private func orgChanged() {
        let wasShowing = apps.state != .idle
        // Its `didSet` retires the detail's read.
        selection = nil
        resetAll(to: .idle)
        loadedGeneration = -1
        if wasShowing { load() }
    }

    private func resetAll(to state: LoadState) {
        apps.reset(to: state)
        packages.reset(to: state)
        blueprints.reset(to: state)
        configurations.reset(to: state)
    }
}

/// A row chosen in one of Content's lists.
public struct ContentSelection: Hashable, Sendable {
    public let kind: ContentKind
    public let id: String

    public init(kind: ContentKind, id: String) {
        self.kind = kind
        self.id = id
    }
}

/// The detail of the row chosen (plan Phase 2: app, package, blueprint and configuration detail): the item read alone,
/// for a blueprint with each relationship's members read on their own, for a configuration the only read that carries a custom setting's
/// profile. A choice made after it, or an org switch, retires its read.
@MainActor
@Observable
public final class ContentDetailModel {
    public private(set) var shown: ContentSelection?
    public private(set) var item: Panel<ContentDetail> = .loading

    private let orgs: OrgsModel
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The current read's token: a read for a row shown before, even the same one, never lands.
    @ObservationIgnored private var token = 0
    /// Detail reads that have returned, superseded ones included: what tests wait on.
    @ObservationIgnored package private(set) var readsFinished = 0

    /// What the app has read to name a blueprint's members (the active org's lists as they are now). Asked when the
    /// blueprint's read lands and again whenever a list it reads moves between not read, read and unreadable (`track`): the open blueprint's members are named,
    /// and its words kept true, as lists arrive, from the held read and no new Apple read.
    private let names: @MainActor () -> MemberNames
    /// Where each list stands, cheap to ask: the open detail watches this alone, and builds the names (`names`) only when a
    /// list moves between not read, read and unreadable, not on each page it reads.
    private let phases: @MainActor () -> [Blueprint.Relationship: MemberNames.Phase]
    @ObservationIgnored private var heldPhases: [Blueprint.Relationship: MemberNames.Phase] = [:]
    @ObservationIgnored private var tracked = false
    /// The open blueprint's read, with the token of the `show` that made it: a rebuild uses it only while that is still the
    /// current one, so a switch or another choice retires it (a list finishing in the old org rebuilds nothing).
    @ObservationIgnored private var held: (read: BlueprintRead, token: Int)?

    init(orgs: OrgsModel, names: @escaping @MainActor () -> MemberNames = { MemberNames() },
         phases: @escaping @MainActor () -> [Blueprint.Relationship: MemberNames.Phase] = { [:] }) {
        self.orgs = orgs
        self.names = names
        self.phases = phases
    }

    func show(_ selection: ContentSelection?) {
        task?.cancel()
        task = nil
        token += 1
        // Nothing of the last row's read stays in memory past its show: a switch (which clears the selection), another choice
        // or a close drops it (the clients rule).
        held = nil
        heldPhases = [:]
        tracked = false
        shown = selection
        item = .loading
        guard let selection else { return }
        guard let client = orgs.appleClient else {
            // Never a spinner that can't end: why, in words (invariant 8).
            item = .failed(ScreenWords.unusable(orgs))
            return
        }
        // An id that can't go in a path is never sent: the client would call it "no such item", which isn't so of an item
        // Apple has just listed (Phase 2b review L1).
        guard AppleRead.isPathSafe(selection.id) else {
            item = .failed(ScreenWords.unsendableID)
            return
        }
        let token = token, names = names
        task = Task { [weak self] in
            defer { self?.readsFinished += 1 }
            let result: Panel<ContentDetail>
            var blueprint: BlueprintRead?
            do {
                let read = try await Self.read(selection, from: client, names: names)
                result = .loaded(read.detail)
                blueprint = read.blueprint
            } catch is CancellationError {
                return
            } catch {
                // Through the shared mapping, as every screen model's errors are (Phase 2b review L10).
                result = Panel(after: error)
            }
            guard let self, self.token == token, !Task.isCancelled else { return }
            self.item = result
            if let blueprint {
                held = (blueprint, token)
                track(token)
            }
        }
    }

    /// Rebuilds the open blueprint's detail from its held read and the lists as they are now, and watches those lists: when
    /// one changes, once more. Only while `token` is the current show's.
    private func track(_ token: Int) {
        guard let held, held.token == token, self.token == token else { return }
        let now = withObservationTracking { self.phases() } onChange: { [weak self] in
            Task { @MainActor in self?.track(token) }
        }
        // A page of a list changes its state without changing where it stands: nothing to rebuild.
        guard now != heldPhases || !tracked else { return }
        heldPhases = now
        tracked = true
        let names = self.names()
        let rebuilt = ContentDetail(blueprint: held.read, names: names)
        if case .loaded(let now) = item, now.members == rebuilt.members, now.membersListNote == rebuilt.membersListNote { return }
        item = .loaded(rebuilt)
    }

    private static func read(_ selection: ContentSelection, from client: AppleClient, names: @MainActor () -> MemberNames) async throws -> (detail: ContentDetail, blueprint: BlueprintRead?) {
        switch selection.kind {
        case .apps: return (ContentDetail(app: try await client.app(selection.id)), nil)
        case .packages: return (ContentDetail(package: try await client.package(selection.id)), nil)
        case .blueprints:
            let read = try await client.blueprintWithMembers(selection.id)
            return (ContentDetail(blueprint: read, names: names()), read)
        case .configurations: return (ContentDetail(configuration: try await client.configuration(selection.id)), nil)
        }
    }
}

/// A label and its text, as the inspector lists it.
public struct ContentField: Sendable, Equatable, CustomStringConvertible {
    public let label: String
    public let value: String

    public init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    public var description: String { "\(label): \(value)" }
}

/// One member of a blueprint relationship: its id, and its name when a list the app already read has it (`MemberNames`);
/// a package's is masked as its row masks it.
public struct ContentMember: Sendable, Equatable {
    public let id: String
    public let name: String?

    public init(id: String, name: String?) {
        self.id = id
        self.name = name
    }
}

/// One of a blueprint's relationships as its own list said it: its members, how many, and that in words.
public struct ContentMemberGroup: Identifiable, Sendable, Equatable {
    public let relationship: Blueprint.Relationship
    public let title: String
    public let members: [ContentMember]
    /// How many members Apple listed; nil when it didn't list them, never a zero nobody counted.
    public let count: Int?
    /// The page cap cut the list: there are more than `count`.
    public let isTruncated: Bool
    public let summary: String

    public var id: String { relationship.rawValue }
}

/// What the inspector shows of one row: every word decided here, so the view only lays it out. Package, App Store and
/// website addresses are text, never opened or fetched (invariant 4); a package's location has what could be a
/// credential masked (`ContentWords.location`); a custom setting's profile is only ever `profileText`, masked
/// (invariant 11), and the configuration's attributes are its withheld copy.
public struct ContentDetail: Sendable {
    public let title: String
    public let fields: [ContentField]
    /// Sentences under the fields: a masked location, a configuration's type.
    public let notes: [String]
    /// A blueprint's relationships, in `Blueprint.Relationship` order; empty when a relationship's list was refused.
    public let members: [ContentMemberGroup]
    /// Why a blueprint's members aren't shown: Apple refused a relationship's list (Phase 2a review L5: never "no members").
    public let membersNote: String?
    /// Said where a blueprint's members are shown: which are named, from which lists, and which are listed by ID and why
    /// (`ContentWords.naming`); nil when every member shown is named, or none is shown.
    public let membersListNote: String?
    /// A custom setting's profile, pretty-printed, with the values `ProfileText` reads as secrets, and the credentials
    /// inside URLs, masked (a denylist: a secret it doesn't recognise shows).
    public let profile: String?
    /// What was masked in it, or why it isn't shown.
    public let profileNote: String?
    /// Every attribute Apple sent, as text, in Apple's order: what this version doesn't read is shown raw (invariant 10).
    public let attributes: [ContentField]

    init(title: String, fields: [ContentField], notes: [String] = [], members: [ContentMemberGroup] = [],
         membersNote: String? = nil, membersListNote: String? = nil, profile: String? = nil, profileNote: String? = nil, attributes: [ContentField]) {
        self.title = title
        self.fields = fields
        self.notes = notes
        self.members = members
        self.membersNote = membersNote
        self.membersListNote = membersListNote
        self.profile = profile
        self.profileNote = profileNote
        self.attributes = attributes
    }

    init(app: ContentApp) {
        self.init(title: app.name ?? app.id, fields: [
            ContentField("Name", app.name ?? "—"), ContentField("Bundle ID", app.bundleID ?? "—"), ContentField("Version", app.version ?? "—"),
            ContentField("Platforms", AppRow(app).platforms),
            ContentField("Kind", app.isCustomApp.map { $0 ? "Custom app" : "App Store app" } ?? "—"),
            ContentField("App Store", app.appStoreURL ?? "—"), ContentField("Website", app.websiteURL ?? "—"), ContentField("Adam ID", app.id),
        ], attributes: ContentWords.attributes(of: app))
    }

    /// A package's location is masked as `ContentWords.location` says, and every other place an address could be shown with
    /// a credential in it, the title, the name, version, bundle ids, hash and description fields and every string of every
    /// attribute, through `ContentWords.addresses(in:)` (Phase 2b verifier round 1: the Description field showed in clear
    /// what its attribute masked; round 2: so did the other four and the title). A url Apple sent in a shape this version
    /// can't read is said, never a dash that reads as no location; a url Apple sent as null is none, a dash.
    init(package: ContentPackage) {
        let location = package.url.map(ContentWords.location)
        let misread = location == nil && package.attributes["url"].map { $0.jsonText != "null" } == true
        var notes: [String] = []
        if location?.masked == true { notes.append(ContentWords.maskedLocation) }
        if misread { notes.append(ContentWords.misreadLocation) }
        let name = ContentWords.shown(package.name)
        self.init(title: name ?? package.id, fields: [
            ContentField("Name", name ?? "—"), ContentField("Version", ContentWords.shown(package.version) ?? "—"),
            ContentField("Bundle IDs", PackageRow(package).bundleIDs),
            ContentField("Location", location?.text ?? (misread ? "Not readable" : "—")),
            ContentField("Hash", ContentWords.shown(package.hash) ?? "—"), ContentField("Description", ContentWords.shown(package.summary) ?? "—"),
            ContentField("Created", ScreenWords.day(package.created?.date)), ContentField("Updated", ScreenWords.day(package.updated?.date)),
        ], notes: notes, attributes: ContentWords.packageAttributes(package))
    }

    init(blueprint read: BlueprintRead, names: MemberNames = MemberNames()) {
        let blueprint = read.blueprint
        var groups: [ContentMemberGroup] = [], refusal: String?
        var coverage: [ContentWords.Coverage] = []
        switch read.members {
        case .refused(let error):
            refusal = ContentWords.refusal(error)
        case .read(let related):
            // Every relationship was read on its own, so each has a list (possibly empty: "None"). Apple gives a member as its
            // id; its name is the text its own list's row shows, from a list the app already read (`MemberNames`). A package's
            // is `PackageRow.name`, masked, so an address in it never reaches here raw (invariant 11).
            groups = Blueprint.Relationship.allCases.compactMap { relationship in
                related[relationship].map { listed in
                    let source = names[relationship]
                    var named = 0, nameless = 0
                    let members = listed.linkages.map { linkage -> ContentMember in
                        guard case .read(let list, _) = source, let entry = list[linkage.id] else { return ContentMember(id: linkage.id, name: nil) }
                        // One rule for every kind: a row with no name leaves its member an ID, counted and said.
                        guard let name = entry else {
                            nameless += 1
                            return ContentMember(id: linkage.id, name: nil)
                        }
                        named += 1
                        return ContentMember(id: linkage.id, name: name)
                    }
                    coverage.append(ContentWords.Coverage(relationship, total: members.count, named: named, nameless: nameless, source: source))
                    return ContentMemberGroup(relationship: relationship, title: relationship.title, members: members, count: members.count,
                                              isTruncated: listed.isTruncated, summary: ContentWords.members(members.count, relationship, truncated: listed.isTruncated))
                }
            }
        }
        self.init(title: blueprint.name ?? blueprint.id, fields: [
            ContentField("Name", blueprint.name ?? "—"), ContentField("Description", blueprint.summary ?? "—"),
            ContentField("Status", BlueprintRow(blueprint).status),
            ContentField("Licences", blueprint.appLicenseDeficient.map { $0 ? "Too few for its apps" : "Enough for its apps" } ?? "—"),
            ContentField("Created", ScreenWords.day(blueprint.created?.date)), ContentField("Updated", ScreenWords.day(blueprint.updated?.date)),
        ], members: groups, membersNote: refusal, membersListNote: ContentWords.naming(coverage), attributes: ContentWords.attributes(of: blueprint))
    }

    init(configuration: Configuration) {
        let row = ConfigurationRow(configuration)
        let settings = configuration.customSettings
        var fields = [ContentField("Name", configuration.name ?? "—"), ContentField("Type", row.type), ContentField("Platforms", row.platforms),
                      ContentField("Created", ScreenWords.day(configuration.created?.date)),
                      ContentField("Updated", ScreenWords.day(configuration.updated?.date))]
        if let filename = settings?.filename { fields.append(ContentField("Profile file", filename)) }
        var notes: [String] = []
        switch configuration.type {
        case .known(.customSetting)?: break
        case .known?: notes.append("A built-in configuration: Apple's API gives its name, type and platforms, not its settings.")
        case .unknown?: notes.append("A type this version doesn't know, shown as Apple sent it.")
        case nil: break
        }
        let (profile, profileNote) = ContentWords.profile(configuration)
        self.init(title: configuration.name ?? configuration.id, fields: fields, notes: notes,
                  profile: profile, profileNote: profileNote, attributes: ContentWords.attributes(of: configuration))
    }
}

/// The words Content decides, as pure functions the tests hold.
package enum ContentWords {
    /// What stands where a value is masked: `ProfileText`'s mask, so the screen masks one way.
    static let mask = ProfileText.mask

    /// How well one of a blueprint's relationships was named from the lists the app has read.
    package struct Coverage: Equatable {
        package enum How: Equatable {
            /// Every member has a name.
            case named
            /// The list wasn't read (idle or loading).
            case notRead
            /// The list couldn't be read: refused, failed, or not in this org's scope.
            case unreadable
            /// The list was read but `missing` of the members aren't in it; `whole` is false when the page cap cut it.
            case missing(Int, whole: Bool)
            /// Every member is in the list, but some rows have no name (they show their id).
            case nameless
        }

        package let relationship: Blueprint.Relationship
        package let total: Int
        package let how: How
        /// How many members are in the list but have no name there.
        package let nameless: Int

        package init(_ relationship: Blueprint.Relationship, total: Int, named: Int, nameless: Int = 0, source: MemberNames.Source) {
            self.relationship = relationship
            self.total = total
            self.nameless = nameless
            switch source {
            case .notRead: how = total == 0 ? .named : .notRead
            case .unreadable: how = total == 0 ? .named : .unreadable
            case .read(_, let whole):
                let missing = total - named - nameless
                how = missing > 0 ? .missing(missing, whole: whole) : nameless > 0 ? .nameless : .named
            }
        }
    }

    /// Said under a blueprint's members (invariant 8: never silent): which relationships are named and which are listed by
    /// ID, and why. Apple's blueprint reads give members as IDs only, so a name comes from a list the app has already read.
    /// Nil when every member shown is named (a member whose row has no name is not); none shown is nil too; a relationship with no members is left out.
    package static func naming(_ coverage: [Coverage]) -> String? {
        let relevant = coverage.filter { $0.total > 0 }
        func titles(_ how: (Coverage.How) -> Bool) -> [Coverage] { relevant.filter { how($0.how) } }
        let named = titles { $0 == .named }, notRead = titles { $0 == .notRead }, unreadable = titles { $0 == .unreadable }
        let missing = relevant.filter { if case .missing = $0.how { true } else { false } }
        let nameless = relevant.filter { $0.nameless > 0 }
        guard missing.count + notRead.count + unreadable.count + nameless.count > 0 else { return nil }
        var parts: [String] = []
        if !named.isEmpty { parts.append("\(joined(named.map { $0.relationship.noun(2) })) are named") }
        if !notRead.isEmpty {
            let lists = joined(notRead.map { $0.relationship.title })
            parts.append("\(joined(notRead.map { $0.relationship.noun(2) })) are listed by ID until the \(lists) "
                         + (notRead.count == 1 ? "list is read" : "lists are read"))
        }
        if !unreadable.isEmpty {
            let lists = joined(unreadable.map { $0.relationship.title })
            parts.append("\(joined(unreadable.map { $0.relationship.noun(2) })) are listed by ID because the \(lists) "
                         + (unreadable.count == 1 ? "list couldn't be read" : "lists couldn't be read"))
        }
        for group in missing {
            guard case .missing(let count, let whole) = group.how else { continue }
            let noun = group.relationship.noun(2)
            let list = whole ? "the \(noun) list read" : "the part of the \(noun) list read (it stopped at its page cap)"
            parts.append("\(count.formatted()) of \(group.total.formatted()) \(noun) \(count == 1 ? "isn't" : "aren't") in \(list), so \(count == 1 ? "is" : "are") listed by ID")
        }
        for group in nameless {
            let noun = group.relationship.noun(2), count = group.nameless
            parts.append("\(count.formatted()) of \(group.total.formatted()) \(noun) \(count == 1 ? "has" : "have") no name in the \(noun) list, so \(count == 1 ? "is" : "are") listed by ID")
        }
        let sentence = parts.joined(separator: "; ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst() + "."
    }

    /// "a", "a and b", "a, b and c".
    private static func joined(_ items: [String]) -> String {
        switch items.count {
        case 0, 1: items.first ?? ""
        default: items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }

    static let maskedLocation = "The location's user, password, query, path parameters and fragment are masked: they can carry credentials. "
        + "It is shown here, never opened."

    static let misreadLocation = "Apple sent the location in a shape this version can't read: its url attribute below is shown with every "
        + "address in it masked."

    /// A list's items, joined: "Not readable" when Apple sent it in a shape this version can't read (never shown as
    /// none), a dash when it sent none, "None" for an empty list.
    static func list(_ items: [String]?, misread: Bool) -> String {
        if misread { return "Not readable" }
        guard let items else { return "—" }
        return items.isEmpty ? "None" : items.joined(separator: ", ")
    }

    /// A package's location as the detail shows it: the user and password (everything before the authority's last `@`),
    /// every query value, every path parameter's value (`;jsessionid=`) and the fragment masked, since a signed address or a
    /// basic-auth one carries its credential there; the scheme, host and path kept. A scheme is only a leading
    /// `[A-Za-z][A-Za-z0-9+.-]*:`, an authority follows `//` (`//user:pw@host` too), and with no `//` an `@` ahead of the path
    /// still ends a user and password (`user:pw@host`, whose `user:` reads as a scheme): Phase 2b review L2, where the first
    /// `://` anywhere was taken for the scheme's, so one only in the query copied the query before it raw. After a scheme,
    /// any run of slashes starts an authority (`https:/host`, which a browser reads as `https://host`); text or an outer
    /// scheme glued before an address's `://` (`url=https://…`, `jar:https://…`, `Mirror:https://…`) is kept as it came and
    /// the address masked from its own scheme on (Phase 2b verifier round 1: a leading `jar:` was read as the scheme, and the
    /// address after it copied as a path, its user and password in clear); and so is an address inside the path, a proxy's
    /// or an archive's (`https://proxy/fetch/https://user:pw@origin/…`) or one joined by `,` or `;` (Phase 2b verifier round
    /// 2: the outer path was copied as it came, the inner user and password with it). An inner scheme counts with one slash,
    /// a backslash or two (`jar:https:/…`, `…/fetch/https:\\…`, which a browser reads as `://`), and a path segment's user
    /// and password are masked before its last `@` whatever comes before them (`…/fetch/https:deploy:pw@origin/…`,
    /// `…/fetch/deploy:pw@origin/…`): Phase 2b verifier round 3, each copied raw. A `://` after a digit-led prefix
    /// (`1://user:pw@host`) starts an authority too, which no address has, but its user and password are masked. A blank
    /// doesn't end an address inside its user and password, a path parameter, its query or its fragment, in each address of
    /// the Location: a client sends such a value whole (a browser encodes a space and drops a tab or a newline), so its
    /// authority or user part runs past blanks to the last `@` ahead of the path (`https://deploy:my pw@host`, whose
    /// `deploy:my` showed as a host, verifier round 2; a second address's too, round 3), a parameter's value to its next
    /// `/`, `;`, `?` or `#`, and a query or a fragment to the end (verifier round 3: `?file=My App.pkg&token=…` showed `token`'s value under the
    /// note that the query was masked). Elsewhere a blank ends an address, so one after an unencoded space in the path is
    /// masked as its own. Read as UTF-8 bytes, so a combining mark can't join a delimiter into another character. Never
    /// opened or fetched (invariant 4). Not caught: an unencoded `/`, `?` or `#` inside a password, which isn't a valid
    /// address: what comes before it shows as the host, and after it as the path, or masked as the query or the fragment; a
    /// parameter's value glued to an inner scheme (`;sid=S3https://…`), whose value reads as the scheme; and an address
    /// percent-encoded inside a path segment (`/https%3A%2F%2Fuser%3Apw%40origin%2Fa.pkg`), which is a segment's text until
    /// the server it names decodes it, and would take a decoder for each layer of encoding (`%253A` too).
    package static func location(_ url: String) -> (text: String, masked: Bool) {
        masking(url, oneAddress: true) { _ in true }
    }

    /// `text` with every address in it masked as `location` masks one, the rest as it came: a package's description and the
    /// strings of its other attributes, where Apple could add an address. A run of text between blanks is an address when it
    /// starts with a scheme and goes on, starts with `//`, holds a `://` or a scheme's `:` before a slash or a backslash
    /// (`url=https:/…`), has a user before an `@` ahead of a path, or a user and password before a path segment's `@`
    /// (`host/fetch/deploy:pw@origin/…`); a word, a version, a bundle id, a hash or an email address (`it@example.com`, no
    /// path) is none of these and shows unchanged. Masking errs toward hiding: `Requires:macOS;iOS` reads as a scheme and a
    /// path parameter and loses its tail, a `16:9@60` reads as a user and password, and an email address after a scheme or
    /// a label (`mailto:it@example.com`, `Contact:it@example.com`) or before a path (`Team@HQ/West`) reads as a user and
    /// password and loses its name. Not caught, since in other text a blank ends a word: an address with no scheme, no `//`
    /// and no user (`host/a.pkg?sig=…`), so the second half of one an unencoded space split shows its query; and what
    /// follows a blank inside an address's password, query, fragment or path parameter (`?sig=AAAA BBBB`), which the
    /// Location joins (`location`) and a description can't tell from its next word. Nor a user with no password, with no
    /// path (`token@host`, an email address's shape) or in a path segment (`/fetch/token@origin/`, an `img@2x` folder's);
    /// the package's own `url` is always read as one (`packageAttributes`).
    package static func addresses(in text: String) -> String {
        masking(text, isAddress).text
    }

    /// A package's name, version, bundle ids, hash and description, its row's and its detail's and its CSV's, and its name in
    /// a blueprint's member list, each through `addresses(in:)` as its attribute is among the detail's attributes (Phase 2b
    /// verifier round 2: the detail masked an address in the description attribute, then showed the same address raw in the
    /// Name, Version, Bundle IDs and Hash fields and the title, and the CSV wrote all five raw: a file that leaves the app was
    /// less careful than the screen, invariant 11; round 3: so did the member list). Nil when Apple sent none.
    /// `text` as a name: nil when there is none (Apple sent none, or an empty string).
    static func named(_ text: String?) -> String? { text.flatMap { $0.isEmpty ? nil : $0 } }

    static func shown(_ text: String?) -> String? { text.map(addresses(in:)) }

    /// A package as its CSV holds it: every string of every attribute through `addresses(in:)`, at any depth. The `url`
    /// isn't on the column list at all (`ExportPolicy.packages`).
    static func exported(_ package: ContentPackage) -> CSV.Item {
        var attributes = package.attributes
        for key in attributes.keys { attributes[key] = attributes[key]?.mappingStrings(addresses(in:)) }
        return CSV.Item(id: package.id, attributes: attributes)
    }

    /// Every attribute of a package, an attribute Apple adds included: each string at any depth through `addresses(in:)`,
    /// and every string of its `url` as the Location (`location`), whatever its shape (Phase 2b verifier round 1: a url that
    /// wasn't a string, an object holding `host/a.pkg?sig=…`, had its strings read only as other text, and its query shown).
    static func packageAttributes(_ package: ContentPackage) -> [ContentField] {
        let asLocation = attributes(of: package) { location($0).text }
        return zip(attributes(of: package, addresses(in:)), asLocation).map { other, location in
            other.label.utf8.elementsEqual("url".utf8) ? location : other
        }
    }

    private static let slash = UInt8(ascii: "/"), backslash = UInt8(ascii: "\\"), question = UInt8(ascii: "?"), hash = UInt8(ascii: "#")
    private static let at = UInt8(ascii: "@"), colon = UInt8(ascii: ":")
    private static let semicolon = UInt8(ascii: ";"), equals = UInt8(ascii: "="), ampersand = UInt8(ascii: "&")
    private static let slashes = Array("//".utf8), schemeSlashes = Array("://".utf8)
    /// ASCII blanks: an address holds none, so they split `text` into runs, and are kept as they came.
    private static let blanks: Set<UInt8> = [0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x20]

    private static func isLetter(_ byte: UInt8) -> Bool { (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) }
    private static func isSchemeByte(_ byte: UInt8) -> Bool {
        isLetter(byte) || (0x30...0x39).contains(byte) || byte == UInt8(ascii: "+") || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ".")
    }

    /// Where a leading scheme's `:` ends (RFC 3986: a letter, then letters, digits, `+`, `-` or `.`); nil when `run` has none.
    /// A digit, `+`, `-` or `.` may lead it when `//` follows (`1://user:pw@host`): no address has one, but what follows is
    /// read as an authority and its user and password masked (Phase 2b verifier round 3, mutant R3-schemeFirstDigit: they
    /// showed in clear, and the mutant only masked more).
    private static func schemeEnd(_ run: ArraySlice<UInt8>) -> Int? {
        guard let first = run.first, isSchemeByte(first) else { return nil }
        guard let colon = run.dropFirst().firstIndex(where: { !isSchemeByte($0) }), run[colon] == UInt8(ascii: ":") else { return nil }
        return isLetter(first) || run[(colon + 1)...].starts(with: slashes) ? colon + 1 : nil
    }

    /// The end of the authority or of the user part: the first `/`, `?` or `#` from `start`, else the run's end.
    private static func pathStart(_ run: ArraySlice<UInt8>, from start: Int) -> Int {
        run[start...].firstIndex { $0 == slash || $0 == question || $0 == hash } ?? run.endIndex
    }

    /// The first `:` in `run[range]` after a scheme's byte and before a `/` or a `\`: `://`, and the `:/` and `:\` a browser
    /// reads as one (Phase 2b verifier round 3: `jar:https:/deploy:pw@…` and `…/fetch/https:\\deploy:pw@…` were copied raw,
    /// only `://` being looked for). Where an address glued to text, or inside a path, may have its scheme.
    private static func slashedColon(_ run: ArraySlice<UInt8>, in range: Range<Int>) -> Int? {
        run[range].indices.first { index in
            run[index] == colon && index > range.lowerBound && isSchemeByte(run[index - 1])
                && index + 1 < range.upperBound && (run[index + 1] == slash || run[index + 1] == backslash)
        }
    }

    /// Whether a segment of `run` between slashes has a user and password before its last `@` (`deploy:pw@origin`).
    private static func hasSegmentUserinfo(_ run: ArraySlice<UInt8>) -> Bool {
        run.split(separator: slash).contains { segment in segment.lastIndex(of: at).map { segment[..<$0].contains(colon) } ?? false }
    }

    private static func isAddress(_ run: ArraySlice<UInt8>) -> Bool {
        if let end = schemeEnd(run), end < run.endIndex { return true }
        if run.starts(with: slashes) || run.firstRange(of: schemeSlashes) != nil { return true }
        if slashedColon(run, in: run.startIndex..<run.endIndex) != nil || hasSegmentUserinfo(run) { return true }
        // A user before an `@` ahead of a path (`deploy@host/a.pkg`; a password's `:` is a scheme above). With nothing after
        // the host it is an email address (`it@example.com`, `ask it@example.com?`), shown as it came (Phase 2b verifier
        // round 1: an email in a description lost its name).
        let path = pathStart(run, from: run.startIndex)
        guard let user = run[..<path].firstIndex(of: at), user > run.startIndex else { return false }
        return path + 1 < run.endIndex
    }

    /// Where a run ended inside an address, so that in a Location what follows a blank there may still be that address's.
    private enum Open {
        /// In its authority, its user part with no `//`, or a path segment with a `:`: a user and password up to an `@`
        /// across blanks (`userinfoEnd`).
        case userinfo
        /// In a `;name=value` path parameter: what follows, to its next `/`, `;`, `?` or `#`, is its value's still.
        case parameter
        /// In its query or its fragment: so is everything after it.
        case rest
    }

    /// `text` with each run between blanks that `isAddress` passes masked as an address (`address`); blanks as they came.
    /// `oneAddress` (a Location): a run an address is still open at (`Open`) goes on past the blank and is read again, as
    /// `location` says, in each address of it (Phase 2b verifier round 3: only the first address's user and password were
    /// joined).
    private static func masking(_ text: String, oneAddress: Bool = false,
                                _ isAddress: (ArraySlice<UInt8>) -> Bool) -> (text: String, masked: Bool) {
        let bytes = Array(text.utf8)
        // The end of the last run: blanks after it are kept as they came, a query's or a fragment's too.
        let last = (bytes.lastIndex { !blanks.contains($0) } ?? -1) + 1
        var out: [UInt8] = [], masked = false, start = 0
        while start < bytes.endIndex {
            guard !blanks.contains(bytes[start]) else {
                out.append(bytes[start])
                start += 1
                continue
            }
            var end = bytes[start...].firstIndex(where: blanks.contains) ?? bytes.endIndex
            if isAddress(bytes[start..<end]) {
                var shown = address(bytes[start..<end])
                while oneAddress, end < last, let open = shown.open, let stretched = Self.further(bytes, from: end, open, last: last) {
                    end = stretched
                    shown = address(bytes[start..<end])
                }
                out += shown.bytes
                masked = masked || shown.masked
            } else {
                out += bytes[start..<end]
            }
            start = end
        }
        return (String(decoding: out, as: UTF8.self), masked)
    }

    /// Where a Location's address that a blank cut at `end` while `open` ends: its user and password's last `@` across blanks
    /// (`userinfoEnd`); for a parameter, the end of the run holding the next `/`, where its segment ends (a `;` before it
    /// starts another parameter, a `?` or a `#` the query or the fragment, each open as far; one run at a time, a long value
    /// would be read again at every blank); the last run's for a query or a fragment; nil when the blank ends it. Always past
    /// `end`, so `masking` ends.
    private static func further(_ bytes: [UInt8], from end: Int, _ open: Open, last: Int) -> Int? {
        switch open {
        case .userinfo:
            return userinfoEnd(bytes, from: end)
        case .parameter:
            let stop = bytes[end..<last].firstIndex(of: slash) ?? last
            return bytes[stop..<last].firstIndex(where: blanks.contains) ?? last
        case .rest:
            return last
        }
    }

    /// Where a run that a blank cut at `end` inside its user and password really ends: when an `@` follows across blanks
    /// before any `/`, `?` or `#`, the blank after the last such `@`. Nil when none follows. (`masking` reads the run again
    /// and is still open there, so it would reach the last `@` from the first too, a step at a time.)
    private static func userinfoEnd(_ bytes: [UInt8], from end: Int) -> Int? {
        let ahead = bytes[end...].firstIndex { $0 == slash || $0 == question || $0 == hash } ?? bytes.endIndex
        guard let last = bytes[end..<ahead].lastIndex(of: at) else { return nil }
        return bytes[last...].firstIndex(where: blanks.contains) ?? bytes.endIndex
    }

    /// One address, its credentials masked (`location` says which parts), and where it was still open at the run's end.
    private static func address(_ run: ArraySlice<UInt8>) -> (bytes: [UInt8], masked: Bool, open: Open?) {
        let mask = Array(Self.mask.utf8)
        // An address glued to the text before it (`url=https://…`), or to a label or an outer scheme (`Mirror:https://…`,
        // `jar:https://…`, `jar:https:/…`): that text as it came, from the address's own scheme on an address. Only when the
        // text before the scheme's `:` holds no `/`, `?`, `#`, `@`, `;` or blank, so one in a path, a query, a fragment, a user
        // part or a parameter stays theirs and what came before it is masked as theirs (review L2; Phase 2b verifier round 3:
        // with no scheme ahead, `host/a.pkg?sig=…&next=https://…` was split at `https` and its signature copied raw, and so was
        // `a;sid=…,https://…`'s parameter). The address starts after the text (`start > run.startIndex`), so this ends.
        if !run.starts(with: slashes), let found = slashedColon(run, in: run.startIndex..<run.endIndex),
           !run[..<found].contains(where: { $0 == slash || $0 == question || $0 == hash || $0 == at || $0 == semicolon || blanks.contains($0) }) {
            var start = found
            while start > run.startIndex, isSchemeByte(run[start - 1]) { start -= 1 }
            while start < found, !isLetter(run[start]) { start += 1 }
            if start > run.startIndex, start < found {
                let rest = address(run[start...])
                return (Array(run[..<start]) + rest.bytes, rest.masked, rest.open)
            }
        }
        var out: [UInt8] = [], masked = false, open: Open?
        let afterScheme = schemeEnd(run) ?? run.startIndex
        let leadingSlashes = run[afterScheme...].prefix { $0 == slash || $0 == backslash }.count
        var index: Int
        if leadingSlashes >= 2 || (leadingSlashes == 1 && afterScheme > run.startIndex) {
            // An authority, after `//` or a scheme's slashes (backslashes too, as a browser reads them): everything before its
            // last `@` is a user and password.
            let authority = afterScheme + leadingSlashes
            out += run[..<authority]
            if let last = run[authority..<pathStart(run, from: authority)].lastIndex(of: at) {
                out += mask
                masked = true
                index = last
            } else {
                index = authority
            }
        } else if let last = run[..<pathStart(run, from: run.startIndex)].lastIndex(of: at) {
            // No authority, and an `@` ahead of the path: what comes before it is a user and password, a `user:` read as a
            // scheme included.
            out += mask
            masked = true
            index = last
        } else {
            out += run[..<afterScheme]
            index = afterScheme
        }
        // The authority or the user part reaches the run's end: an `@` after a blank would end a user and password.
        if pathStart(run, from: index) == run.endIndex { open = .userinfo }
        let queryStart = run[index...].firstIndex(of: question) ?? run.endIndex
        let fragmentStart = run[index...].firstIndex(of: hash) ?? run.endIndex
        let restStart = min(queryStart, fragmentStart)
        var pathEnd = restStart
        // An address inside the path, a proxy's or an archive's (`https://proxy/fetch/https://user:pw@origin/…`, one slash or
        // a backslash too) or one joined by `,` or `;`: the path up to its scheme, then that address masked as one from its
        // scheme on, its own user and password, query and fragment included (Phase 2b verifier round 2: the outer path was
        // copied as it came, the inner user and password with it). It starts after the run's start, so this ends; a digit,
        // `-`, `+` or `.` it starts with is its own glued split's text before a scheme.
        var inner: Int?
        if let found = slashedColon(run, in: index..<pathEnd) {
            var start = found
            while start > index, isSchemeByte(run[start - 1]) { start -= 1 }
            if start > run.startIndex, start < found {
                inner = start
                pathEnd = start
            }
        }
        // The path, segment by segment: a user and password before a segment's last `@` masked, whatever comes before them
        // in the segment (`…/fetch/deploy:pw@origin/…`, and `…/fetch/https:deploy:pw@origin/…`, which a browser reads as
        // `https://deploy:pw@origin/…`; Phase 2b verifier round 3: both copied raw), then each `;name=value` parameter's value.
        var position = index
        while position < pathEnd {
            var from = position
            if run[from] == slash {
                out.append(slash)
                from += 1
            }
            let end = run[from..<pathEnd].firstIndex(of: slash) ?? pathEnd
            if let last = run[from..<end].lastIndex(of: at), run[from..<last].contains(colon) {
                out += mask
                masked = true
                from = last
            }
            var parameter = run[from..<end].firstIndex(of: semicolon) ?? end
            out += run[from..<parameter]
            while parameter < end {
                out.append(semicolon)
                let next = run[(parameter + 1)..<end].firstIndex(of: semicolon) ?? end
                let part = run[(parameter + 1)..<next]
                if let sign = part.firstIndex(of: equals) {
                    out += part[...sign]
                    if sign + 1 < next {
                        out += mask
                        masked = true
                    }
                } else if !part.isEmpty {
                    out += mask
                    masked = true
                }
                parameter = next
            }
            // The last segment reaches the run's end: a user and password in it may run on past a blank, and a parameter's
            // value does.
            if end == run.endIndex, run[from..<end].contains(colon) { open = .userinfo }
            if end == run.endIndex, run[from..<end].contains(semicolon) { open = .parameter }
            position = end
        }
        if let inner {
            let rest = address(run[inner...])
            return (out + rest.bytes, masked || rest.masked, rest.open)
        }
        if queryStart < fragmentStart {
            out.append(question)
            let query = run[(queryStart + 1)..<fragmentStart].split(separator: ampersand, omittingEmptySubsequences: false)
            for (number, part) in query.enumerated() {
                if number > 0 { out.append(ampersand) }
                if let sign = part.firstIndex(of: equals) {
                    out += part[...sign]
                    if sign + 1 < part.endIndex {
                        out += mask
                        masked = true
                    }
                } else if !part.isEmpty {
                    out += mask
                    masked = true
                }
            }
        }
        if fragmentStart < run.endIndex {
            out.append(hash)
            if fragmentStart + 1 < run.endIndex {
                out += mask
                masked = true
            }
        }
        if restStart < run.endIndex { open = .rest }
        return (out, masked, open)
    }

    /// A relationship's count in words: "5 apps", "1 user group", "None", or "showing N of more than N" when the
    /// page cap cut its list (invariant 8).
    static func members(_ count: Int, _ relationship: Blueprint.Relationship, truncated: Bool) -> String {
        if truncated {
            return "Showing \(count.formatted()) of more than \(count.formatted()) \(relationship.noun(2)): "
                + "the read stopped at its page cap."
        }
        return count == 0 ? "None" : "\(count.formatted()) \(relationship.noun(count))"
    }

    /// Why a blueprint's members aren't shown: Apple refused one relationship's list, and none are shown or counted.
    static func refusal(_ error: AppleAPIError) -> String {
        let said = "Apple refused to list the blueprint's members, so none are shown or counted"
        if case .forbidden = error { return "Your role can't read this: \(said)." }
        return "\(said): \(error.message)"
    }

    /// A custom setting's profile and what to say under it: masked text and how much was masked, or why it isn't shown.
    /// Only `profileText` is read: the raw profile is AbapitKit's alone (invariant 11). A shape this version can't read is
    /// said (`profileProblems`), never shown as no profile.
    static func profile(_ configuration: Configuration) -> (text: String?, note: String?) {
        if let problem = configuration.profileProblems.first {
            return (nil, "The profile isn't shown: Apple sent it in a shape this version can't read (\(problem.rawValue)).")
        }
        // Read once: masking a profile costs its length, and the detail is built on the main actor.
        let shown = configuration.customSettings?.profileText
        switch shown {
        case .plist(let text, _, _)?:
            return (text, shown?.note ?? "No value in it looked secret, so nothing is masked.")
        case .signed(let bytes)?:
            return (nil, sentence(ProfileText.signed(bytes: bytes).text) + ": its content holds its secrets in the clear.")
        case .notShown(let why)?:
            return (nil, sentence(why) + ".")
        case nil:
            return (nil, configuration.type?.known == .customSetting ? "Apple sent no profile with this custom setting." : nil)
        }
    }

    /// `text` with its first letter capitalized: the profile's reasons are written to follow a colon.
    static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// Every attribute of `view` as text, in Apple's order, each string first through `shown` (a package's addresses)
    /// wherever it sits: in a list, an object, a list of objects (Phase 2b review L2: only a top-level string and a list's
    /// strings went through it, so an address in an object showed raw).
    static func attributes<View: ResourceView>(of view: View, _ shown: (String) -> String = { $0 }) -> [ContentField] {
        view.attributes.keys.map { key in
            let value = view.attributes[key]
            let text: String
            if let string = value?.string {
                text = string.isEmpty ? "—" : shown(string)
            } else if let flag = value?.bool {
                text = flag ? "Yes" : "No"
            } else if let items = value?.array {
                text = items.map { $0.string.map(shown) ?? $0.mappingStrings(shown).jsonText }.joined(separator: ", ")
            } else if let value, value.jsonText != "null" {
                text = value.mappingStrings(shown).jsonText
            } else {
                text = "—"
            }
            return ContentField(key, text)
        }
    }
}

// MARK: Apple's values in words

extension Blueprint.Relationship {
    fileprivate var title: String {
        switch self {
        case .apps: "Apps"
        case .packages: "Packages"
        case .configurations: "Configurations"
        case .orgDevices: "Devices"
        case .users: "Users"
        case .userGroups: "User groups"
        }
    }

    /// The members' noun for `count` of them.
    fileprivate func noun(_ count: Int) -> String {
        let one: String = switch self {
        case .apps: "app"
        case .packages: "package"
        case .configurations: "configuration"
        case .orgDevices: "device"
        case .users: "user"
        case .userGroups: "user group"
        }
        return count == 1 ? one : one + "s"
    }
}

extension SupportedOS {
    fileprivate var title: String {
        switch self {
        case .unspecified: "Unspecified"
        case .iPadOS: "iPadOS"
        case .iOS: "iOS"
        case .macOS: "macOS"
        case .tvOS: "tvOS"
        case .watchOS: "watchOS"
        case .visionOS: "visionOS"
        }
    }
}

extension ConfigurationPlatform {
    /// `PLATFORM_IOS` covers iPadOS too (Apple's contract).
    fileprivate var title: String {
        switch self {
        case .macOS: "macOS"
        case .iOS: "iOS and iPadOS"
        case .tvOS: "tvOS"
        case .visionOS: "visionOS"
        }
    }
}

extension BlueprintStatus {
    fileprivate var title: String {
        switch self {
        case .active: "Active"
        case .toBeDeleted: "To be deleted"
        }
    }
}

extension ConfigurationType {
    fileprivate var title: String {
        switch self {
        case .airDrop: "AirDrop"
        case .airPrint: "AirPrint"
        case .appAccess: "App access"
        case .appleIntelligenceSiri: "Apple Intelligence and Siri"
        case .applicationLayerFirewall: "Application firewall"
        case .authenticationScreenLock: "Authentication and screen lock"
        case .certificate: "Certificate"
        case .conferenceRoomDisplay: "Conference room display"
        case .contentCaching: "Content caching"
        case .customProfile: "Custom profile"
        case .customSetting: "Custom setting"
        case .dataManagement: "Data management"
        case .energySaver: "Energy saver"
        case .fileVault: "FileVault"
        case .gateKeeper: "Gatekeeper"
        case .iCloud: "iCloud"
        case .loginWindow: "Login window"
        case .mediaManagement: "Media management"
        case .softwareUpdate: "Software update"
        case .vpn: "VPN"
        case .webClip: "Web clip"
        case .webFilter: "Web filter"
        case .wifi: "Wi-Fi"
        }
    }
}
