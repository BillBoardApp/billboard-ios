import Combine
import Foundation
import StoreKit

/// What reading without an account holds (Browse): the public bill list, whether the project has browsing switched on,
/// and what kept either from loading.
///
/// It asks only the public bills address (`PublicBillsService`), never the signed-in API, and knows no account, vote,
/// watch or place. Which bills someone reads is kept nowhere: not here, not on the phone, not in a log. (The one bill they
/// make an account for waits in `PendingAppDeepLink`.)
@MainActor
final class BrowseStore: ObservableObject {
    /// The bills of the last 4 weeks; nil until they load.
    @Published private(set) var recent: BrowseBills?
    /// When the server last checked the list, for "Bills as of".
    @Published private(set) var lastChecked: Date?
    /// Browsing is switched off.
    @Published private(set) var isClosed = false
    /// Why the last load failed. A list from before stays on the screen under it.
    @Published private(set) var problem: String?
    /// Every bill, as far as the Congresses' files have come. Only Search asks for them.
    @Published private(set) var everyBill: BrowseBills?
    @Published private(set) var coverage: BillsSearch.Coverage = .loading
    /// The lists of Where bills stand, for each Congress one of them was opened of.
    @Published private var stages: [Int: BrowseStages] = [:]

    /// How long an index is good for: the address itself gives the same one for 5 minutes.
    static let indexLasts: TimeInterval = 5 * 60
    /// "Bills as of" stands out from here on. The server checks the list every 10 minutes, so something is wrong by then.
    /// The website's list says so after the same time.
    static let listIsOldAfter: TimeInterval = 3 * 60 * 60

    private let service: PublicBillsService
    private let ignoresSwitch: @Sendable () async -> Bool
    private let now: () -> Date
    /// The index read last with browsing on. The list it names may not have come (`recentFile`).
    @Published private var index: PublicBillsService.Index?
    /// When a load last got its answer: the index and its list, or that browsing is switched off.
    private var indexReadAt: Date?
    /// The file `recent` was made from.
    private var recentFile: String?
    /// The files `everyBill` was made from.
    private var everyBillFiles: [String] = []

    init(
        service: PublicBillsService = PublicBillsService(),
        ignoresSwitch: @escaping @Sendable () async -> Bool = { await BrowseSwitch.isIgnoredByThisBuild() },
        now: @escaping () -> Date = Date.init
    ) {
        self.service = service
        self.ignoresSwitch = ignoresSwitch
        self.now = now
    }

    var isListOld: Bool {
        lastChecked.map { now().timeIntervalSince($0) > Self.listIsOldAfter } ?? false
    }

    // MARK: The list

    /// Loads the list, unless that was done a moment ago: the screen asks each time it shows.
    func loadIfNeeded() async {
        if let indexReadAt, (0..<Self.indexLasts).contains(now().timeIntervalSince(indexReadAt)) { return }
        await load()
    }

    /// Reads the index, and the recent file when its name has changed. Until they are in, the copy saved last shows.
    ///
    /// Two loads can run at once, such as when someone comes back to the app during the first. One that fails after the
    /// other got its answer says nothing.
    func load() async {
        problem = nil
        let lastAnswer = indexReadAt
        if index == nil, let saved = await service.savedIndex(), await isOpen(saved),
           let file = await service.savedRecentBills(in: saved) {
            let bills = await BrowseBills.make(from: [file])
            if index == nil { show(bills, of: saved) }
        }
        do {
            let index = try await service.index()
            guard await isOpen(index) else {
                close()
                return
            }
            // One bill can open from here on, also when the list doesn't come.
            self.index = index
            isClosed = false
            if let recent, index.recent.file == recentFile {
                show(recent, of: index)
            } else {
                let file = try await service.recentBills(in: index)
                show(await BrowseBills.make(from: [file]), of: index)
            }
            indexReadAt = now()
        } catch {
            guard !(error is CancellationError), indexReadAt == lastAnswer else { return }
            problem = BrowseCopy.message(for: error, loading: "the bills")
        }
    }

    private func isOpen(_ index: PublicBillsService.Index) async -> Bool {
        if index.browseEnabled { return true }
        return await ignoresSwitch()
    }

    private func show(_ bills: BrowseBills, of index: PublicBillsService.Index) {
        recent = bills
        recentFile = index.recent.file
        lastChecked = FlexibleISO8601.parse(index.lastCheckedAt)
        self.index = index
        isClosed = false
        problem = nil
    }

    private func close() {
        isClosed = true
        index = nil
        recent = nil
        recentFile = nil
        lastChecked = nil
        everyBill = nil
        everyBillFiles = []
        stages = [:]
        indexReadAt = now()
    }

    // MARK: Search

    /// Loads every bill for Search: each Congress's file, the newest first, with the recent file over it. Results come from
    /// what is in so far. `isRetry` reads the index again first, whatever its age.
    func loadEveryBill(isRetry: Bool = false) async {
        // Before the index is read: an error from last time, with its button, would stay up until then.
        if coverage != .everyBill { coverage = .loading }
        if isRetry { await load() } else { await loadIfNeeded() }
        guard !Task.isCancelled, !isClosed else { return }
        guard let index else {
            coverage = .failed(message: problem ?? BrowseCopy.message(for: PublicBillsError.unreadable, loading: "every bill"))
            return
        }
        let names = [index.recent.file] + index.congresses.map(\.file)
        guard names != everyBillFiles else {
            coverage = .everyBill
            return
        }
        coverage = .loading
        do {
            let recent = try await service.recentBills(in: index)
            // Bills from last time stay until every new file is in, so none that was found goes missing meanwhile.
            let isFirstTime = everyBill == nil
            var files: [PublicBillsService.Bills] = []
            for congress in index.congresses {
                files.append(try await service.bills(of: congress, under: recent))
                guard isFirstTime || files.count == index.congresses.count else { continue }
                // The recent file last, for the Congresses whose own file isn't in yet.
                everyBill = await BrowseBills.make(from: files + [recent], isListed: false)
            }
            everyBillFiles = names
            coverage = .everyBill
        } catch {
            guard !(error is CancellationError) else { return }
            coverage = .failed(message: BrowseCopy.message(for: error, loading: "every bill"))
        }
    }

    // MARK: Where bills stand

    /// The Congresses of Where bills stand, the newest first, with how many bills each group has. The index says so, and
    /// whether each has ended, so they show at once. Once a list of a Congress is here its own counts stand on the rows, until
    /// the index names newer files: a row and the list it opens never say two numbers for the same bills.
    ///
    /// Empty while the public files carry no stages: the app then doesn't offer the screen.
    var stageCongresses: [BillStagesCongress] {
        (index?.congresses ?? []).compactMap { congress in
            let groups = Set(UserAPIContractsV1.billStageTable.groups(hasEnded: congress.ended).map(\.group))
            let counts = Dictionary(congress.groups.map { ($0.group, $0.count) }, uniquingKeysWith: { first, _ in first })
                .filter { groups.contains($0.key) }
            guard counts.values.contains(where: { $0 > 0 }) else { return nil }
            let listed = stages[congress.congress].flatMap { $0.source.hasEnded == congress.ended && isNewest($0) ? $0.counts : nil }
            return BillStagesCongress(number: congress.congress, hasEnded: congress.ended, counts: listed ?? counts)
        }
    }

    /// The House's weekly lists, as the index has them. None while browsing is switched off, or before there is an index.
    var houseLists: HouseLists { HouseLists(index?.houseLists) }

    /// How many bills one of the House's lists has: the ones that are in the files, once those are here. Until then the ones it
    /// names, as the index says that the files have each, with a pair that the recent file knows counted once.
    func count(of list: BrowseHouseList) -> Int {
        guard let stages = stages(for: list), isNewest(stages) else {
            return list.week.bills(companions: recent?.companions ?? CompanionGroupIndex(groups: [])) { $0 }.count
        }
        return stages.bills(of: list.week).count
    }

    /// The bills `list` is of, as they came last.
    func stages(for list: some BrowseStagesList) -> BrowseStages? {
        stages[list.congress].flatMap { $0.source.hasEnded == list.hasEnded ? $0 : nil }
    }

    /// `list`, or the group its bills are in by now when the index says that the Congress has ended since the list was opened.
    func current<List: BrowseStagesList>(_ list: List) -> List {
        indexed(list.congress)?.ended == true ? list.onceEnded ?? list : list
    }

    /// Whether `stages` were made from the files the index names now.
    func isNewest(_ stages: BrowseStages) -> Bool {
        stages.source == source(of: stages.source.congress, hasEnded: stages.source.hasEnded)
    }

    /// What the index says of a Congress now.
    private func indexed(_ congress: Int) -> UserAPIContractsV1.PublicBillsCongress? {
        index?.congresses.first { $0.congress == congress }
    }

    private func source(of congress: Int, hasEnded: Bool) -> BrowseStages.Source? {
        guard let index, let file = indexed(congress)?.file else { return nil }
        return BrowseStages.Source(congress: congress, hasEnded: hasEnded, files: [index.recent.file, file])
    }

    /// Loads the bills of the Congress of `list`: its own file, which is large, with the recent file over it. The ones from
    /// last time stay until then. `isRetry` reads the index again first, whatever its age. `isBack` is for a list that was
    /// open before: it goes by what the index says now (`current(_:)`), and not by what its row said.
    ///
    /// Nil when there is nothing to say: browsing is switched off, or the list was left.
    func loadStages(for tapped: some BrowseStagesList, isRetry: Bool = false, isBack: Bool = false) async -> BillsSearch.Coverage? {
        if isRetry { await load() } else { await loadIfNeeded() }
        guard !Task.isCancelled, !isClosed else { return nil }
        let list = isBack ? current(tapped) : tapped
        guard let index, let congress = indexed(list.congress),
              let source = source(of: list.congress, hasEnded: list.hasEnded) else {
            return .failed(message: problem ?? BrowseCopy.message(for: PublicBillsError.unreadable, loading: "every bill"))
        }
        guard stages[list.congress]?.source != source else { return .everyBill }
        do {
            let recent = try await service.recentBills(in: index)
            let file = try await service.bills(of: congress, under: recent)
            guard let sorted = await BrowseStages.make(from: file, under: recent, source: source) else { throw PublicBillsError.unreadable }
            guard !isClosed else { return nil }
            // Two loads can run at once, such as when someone comes back to the app during the first. A slow one from before
            // the index moved on doesn't replace the bills of the newer one.
            if let other = stages[list.congress], let newest = indexed(list.congress),
               other.source == self.source(of: list.congress, hasEnded: newest.ended) { return .everyBill }
            stages[list.congress] = sorted
            return .everyBill
        } catch {
            return error is CancellationError ? nil : .failed(message: BrowseCopy.message(for: error, loading: "every bill"))
        }
    }

    // MARK: One bill

    enum BillLoad {
        case ready(BrowseBill)
        case notFound
        case failed(message: String)
        /// Browsing is switched off, for a bill opened from a link too.
        case closed
        case cancelled
    }

    /// One bill, read now. In a pair of identical bills the other one is read too, because a vote in Congress on either
    /// is a vote on the same text.
    func bill(_ guid: String) async -> BillLoad {
        if index == nil { await loadIfNeeded() }
        if isClosed { return .closed }
        do {
            // Without the index nothing says whether browsing is on.
            guard index != nil else {
                return Task.isCancelled ? .cancelled : .failed(message: problem ?? BrowseCopy.message(for: PublicBillsError.unreadable, loading: "this bill"))
            }
            let answer = try await service.bill(guid)
            let bill = withListFacts(answer.bill)
            guard let group = answer.companionGroup else { return .ready(BrowseBill(bill: bill)) }

            var others: [BillOfficialVotesSection.Companion] = []
            for member in group.memberGuids where member != bill.guid.flatMap(CompanionGroupIndex.plainGuid) {
                let other = try? await service.bill(member)
                others.append(.init(guid: member, bill: other.map { withListFacts($0.bill) }))
            }
            return Task.isCancelled ? .cancelled : .ready(BrowseBill(bill: bill, group: group, others: others))
        } catch PublicBillsError.notFound {
            return .notFound
        } catch {
            return error is CancellationError ? .cancelled : .failed(message: BrowseCopy.message(for: error, loading: "this bill"))
        }
    }

    /// `bill` with what decides its stamp: the day it was introduced, which only its row in the list says, and the days a
    /// chamber passed it. Those are its own earliest passage actions, as the server works them out for the row, so a bill
    /// with no row here, opened from a link, reads PASSED HOUSE too, and the stamp agrees with How Congress voted. A day
    /// that is only on the row counts as well.
    private func withListFacts(_ bill: Bill) -> Bill {
        // The recent file's row first: the others can be from an older one.
        let row = bill.guid.flatMap { guid in
            recent?.bill(guid) ?? everyBill?.bill(guid) ?? stages.values.lazy.compactMap { $0.bills.bill(guid) }.first
        }
        var bill = row.map { BillsStore.mergedBillPreservingExistingContext(incoming: bill, existing: $0) } ?? bill
        let actions = bill.actions
        func passageDay(_ code: String) -> String? {
            actions.filter { $0.actionCode?.trimmedNonEmpty == code }.compactMap { $0.actionDate?.trimmedNonEmpty }.min()
        }
        let facts = bill.manifestFacts ?? .empty
        bill.manifestFacts = BillsManifestItem.Facts(
            isCommemorative: facts.isCommemorative,
            introducedDate: facts.introducedDate,
            passedHouseOn: passageDay(EndedCongress.housePassageCode) ?? facts.passedHouseOn,
            passedSenateOn: passageDay(EndedCongress.senatePassageCode) ?? facts.passedSenateOn,
            latestAction: facts.latestAction
        )
        return bill
    }
}

/// One bill for the read-only page, with the identical bill of the other chamber.
struct BrowseBill {
    let bill: Bill
    /// The pair's numbers and status; nil for a bill in no pair, and when the other bill could not be read, since its
    /// status isn't known then.
    private(set) var companion: BillCompanionDisplay?
    private(set) var others: [BillOfficialVotesSection.Companion] = []
    /// The guid Share sends: a pair's is its House bill's, as on the signed-in page.
    private(set) var shareGuid: String?
    /// When something last happened to the bill, or to either of the pair, as on the card that opens the page.
    private(set) var changedOn: Date?

    init(bill: Bill) {
        self.bill = bill
        shareGuid = bill.guid
        changedOn = FlexibleISO8601.parse(bill.storedAt)
    }

    init(bill: Bill, group: BillCompanionGroup, others: [BillOfficialVotesSection.Companion]) {
        self.init(bill: bill)
        self.others = others
        shareGuid = group.primaryGuid
        let read = others.compactMap(\.bill)
        guard read.count == others.count else { return }
        companion = BillCompanionDisplay(
            group: group,
            statusLead: CompanionGroupIndex(groups: [group]).statusLead(for: group, memberBills: [bill] + read)
        )
        changedOn = ([bill] + read).compactMap { FlexibleISO8601.parse($0.storedAt) }.max()
    }
}

/// The project can switch browsing off for everyone with one line of the public index (`browseEnabled`). Builds that are
/// still being tested ignore it, so Browse can be tried while it is off for everyone else.
nonisolated enum BrowseSwitch {
    /// True in a debug build and in a TestFlight install, false in an App Store one.
    ///
    /// TestFlight and the App Store hand out the same build, so only Apple can tell them apart: its signed record of how
    /// the app was installed says sandbox for TestFlight (App Review's phones too) and production for the App Store. A
    /// record that can't be had, or isn't signed by Apple, counts as the App Store's, so the switch then works. Asked only
    /// while browsing is switched off.
    @concurrent
    static func isIgnoredByThisBuild() async -> Bool {
        #if DEBUG
        return true
        #else
        guard case .verified(let install)? = try? await AppTransaction.shared else { return false }
        return install.environment == .sandbox
        #endif
    }
}

/// The words of Browse, approved word for word (project decisions, 2026-12-23 and 2026-12-24): a change needs a new
/// approval.
enum BrowseCopy {
    static let title = "Browse bills"
    /// Under the title.
    static let aiNote = "Headlines and summaries are written with AI from the official text."
    /// Where Results are on the signed-in bill page.
    static let resultsClosed = "Results open after you vote. You need a free account to vote."
    static let closed = "Browsing is off right now. Please try again later."
    /// The sheet for what needs an account.
    static let accountTitle = "Create a free account to vote"
    static let accountText = "You can read every bill without an account. To vote, see results and follow bills, create a free account."
    static let tooManyRequests = "A lot of people are reading right now. Try again in a minute."

    /// "Bills as of Nov 20, 2026 at 11:40 AM".
    static func listDate(_ date: Date) -> String {
        "Bills as of \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    /// The same with the month written out, for VoiceOver.
    static func spokenListDate(_ date: Date) -> String {
        "Bills as of \(date.formatted(date: .long, time: .shortened))"
    }

    static func message(for error: any Error, loading subject: String) -> String {
        if error as? PublicBillsError == .tooManyRequests { return tooManyRequests }
        return UserFacingLoadError.message(for: error, loading: subject)
    }
}
