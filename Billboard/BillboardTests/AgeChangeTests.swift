import XCTest
@testable import Billboard

/// What someone hears about the app's latest significant change (project decision, 2026-12-23): only where Apple says that a
/// law asks for it, and only who had the app before. An adult is told once, in Apple's sheet; for someone under 18 the app
/// closes until a parent or guardian agrees. `AgeCheckScreensTests` has the screen.
@MainActor
final class AgeChangeTests: XCTestCase {
    private var folder: URL!
    private var store: PhoneAgeMarkStore!
    private var apple: FakeAgeRange!
    private var logged: [String] = []

    private static let allDuties: AgeDuties = [.ageRange, .changeNotice, .parentConsent]

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("age-change-\(UUID().uuidString)", isDirectory: true)
        store = PhoneAgeMarkStore(directory: folder)
        logged = []
    }

    override func tearDown() async throws {
        apple?.holdsNotice?.open()
        await settle()
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    /// A launch over the same file, on a phone that had an earlier version unless told otherwise.
    private func launch(isUpdate: Bool = true) -> AgeCheckModel {
        AgeCheckModel(apple: apple, store: store, followsEarlierVersion: isUpdate, log: { [unowned self] in self.logged.append($0) })
    }

    private func launched(isUpdate: Bool = true) async -> AgeCheckModel {
        let model = launch(isUpdate: isUpdate)
        model.appBecameActive()
        await settle()
        return model
    }

    private func settle() async {
        for _ in 0..<40 { await Task.yield() }
    }

    // MARK: - The words

    /// The approved words, for Apple's sheet and for the parent alike. They say nothing about signing in with Apple, which
    /// the app does not have.
    func testTheWords() {
        XCTAssertEqual(
            ChangeNotice.text,
            "Anyone can now read bills without an account. People 13 and older can now have an account. Votes from accounts for ages 13 to 17 are never counted in results. Our privacy policy explains this."
        )
    }

    // MARK: - Who hears about it

    /// Apple's set can name what a law asks for people of any age, so the check's result decides whom each part is about.
    func testWhoHearsWhat() {
        let cases: [(AgeDuties, PhoneAgeLimit?, ChangeStep?)] = [
            (Self.allDuties, nil, .tell),
            (Self.allDuties, .votesNotCounted, .askParent),
            (Self.allDuties, .readingOnly, .askParent),
            ([.ageRange, .changeNotice], nil, .tell),
            ([.ageRange, .changeNotice], .votesNotCounted, nil),
            ([.ageRange, .parentConsent], nil, nil),
            ([.ageRange, .parentConsent], .votesNotCounted, .askParent),
            ([.ageRange], nil, nil),
            ([.ageRange], .readingOnly, nil),
            ([.changeNotice], nil, .tell),
            ([], nil, nil)
        ]
        for (duties, limit, step) in cases {
            XCTAssertEqual(AgeCheckRules.changeStep(duties: duties, limit: limit), step, "\(duties) \(String(describing: limit))")
        }
    }

    /// Someone who first installed the app with the change in it hears nothing, at that launch or a later one.
    func testANewInstallHearsNothing() async {
        for lowest in [18, 16, nil] as [Int?] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: lowest))
            for isUpdate in [false, true] {
                let model = await launched(isUpdate: isUpdate)
                XCTAssertNil(model.parentConsent)
                XCTAssertEqual(apple.notices, [])
            }
            XCTAssertEqual(apple.dutiesAsked, 1, "nothing is left to ask")
        }
    }

    /// A refusal, a failure or an Apple that says nothing keeps nobody out and tells nobody anything: the next launch asks.
    func testWithoutAnAnswerTheAppIsOpen() async {
        for (duties, range) in [(Self.allDuties, .noAnswer), (nil, .range(lowest: 13)), ([.parentConsent], .range(lowest: 13))] as [(AgeDuties?, AgeRangeAnswer)] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(duties: duties, range: range)
            for launches in 1...2 {
                let model = await launched()
                XCTAssertNil(model.parentConsent)
                XCTAssertNil(model.limit)
                XCTAssertEqual(apple.notices, [])
                XCTAssertEqual(apple.dutiesAsked, launches)
                XCTAssertEqual(store.load(), PhoneAgeMark())
            }
        }
    }

    /// A backup brings the app's settings to a new phone and leaves the file out. Who has heard of the change, or first
    /// installed the app with it, hears nothing there. Someone who still waits for a parent waits there too.
    func testAMoveToANewPhoneAsksNobodyAgain() async throws {
        let cases: [(isUpdate: Bool, lowest: Int?, parentAgrees: Bool, consentThere: ParentConsent?)] = [
            (false, 18, false, nil), (false, 16, false, nil), (true, 18, false, nil), (true, 16, true, nil), (true, 16, false, .notAsked)
        ]
        for (index, phone) in cases.enumerated() {
            let settings = try temporarySettings()
            if phone.isUpdate { settings.set(true, forKey: EarlierVersion.amplifySetting) }
            apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: phone.lowest))
            let old = await started(folder: "\(index)-old", settings: settings)
            let isTold = phone.isUpdate && phone.lowest == 18
            XCTAssertEqual(apple.notices.count, isTold ? 1 : 0, "\(phone)")
            if phone.parentAgrees {
                _ = await old.askParent()
                apple.answerAsParent(true)
                XCTAssertNil(old.parentConsent)
            }

            for launches in 1...2 {
                let new = await started(folder: "\(index)-new", settings: settings)
                XCTAssertEqual(new.parentConsent, phone.consentThere, "\(phone), launch \(launches)")
            }
            XCTAssertEqual(apple.notices.count, isTold ? 1 : 0, "\(phone): once")
        }
    }

    /// Someone who first installed the app while the check was off had the change from the start as well. A later version with
    /// the check on finds what Amplify left and must not take that for an update.
    func testANewInstallWithTheCheckOffHearsNothingLater() async throws {
        let settings = try temporarySettings()
        apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: 16))
        _ = await started(folder: "phone", settings: settings, isOn: false)
        XCTAssertEqual(apple.dutiesAsked, 0, "precondition: off")
        let later = await started(folder: "phone", settings: settings)
        XCTAssertNil(later.parentConsent)
        XCTAssertEqual(apple.notices, [])
    }

    /// Until the phone has been unlocked once, neither the settings nor the file can be read, and an update looks like a new
    /// install. The file can't be written then either, so nothing is kept of it.
    func testNothingIsSettledWhereTheFileCantBeWritten() async throws {
        let settings = try temporarySettings()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let blocked = folder.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        PhoneAgeMarkStore(directory: blocked, settings: settings).settle(change: 1)
        XCTAssertNil(PhoneAgeMarkStore(directory: folder.appendingPathComponent("phone"), settings: settings).load().settledChange)
    }

    /// The app's own start over these settings: the look for an earlier version, the check, then Amplify, which leaves its sign.
    private func started(folder name: String, settings: UserDefaults, isOn: Bool = true) async -> AgeCheckModel {
        let model = AgeCheckModel.forThisLaunch(
            apple: apple,
            followsEarlierVersion: EarlierVersion.wasHere(defaults: settings),
            isOn: isOn,
            store: PhoneAgeMarkStore(directory: folder.appendingPathComponent(name), settings: settings),
            arguments: ["Billboard"],
            environment: [:]
        )
        settings.set(true, forKey: EarlierVersion.amplifySetting)
        model.appBecameActive()
        await settle()
        return model
    }

    private func temporarySettings() throws -> UserDefaults {
        let suite = "age-change-tests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    // MARK: - Telling an adult

    /// Once, in Apple's sheet and with the app open behind it. It counts as told when the sheet is closed, not before.
    func testAnAdultIsToldOnce() async {
        apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: 18))
        apple.holdsNotice = CancellableGate()
        let model = await launched()
        XCTAssertEqual(apple.notices, [ChangeNotice.text])
        XCTAssertNil(model.parentConsent)
        XCTAssertNil(model.limit)
        XCTAssertEqual(store.load(), PhoneAgeMark(checkedChange: 1), "not told yet")

        apple.holdsNotice?.open()
        await settle()
        XCTAssertEqual(store.load(), PhoneAgeMark(checkedChange: 1, settledChange: 1))
        _ = await launched()
        XCTAssertEqual(apple.notices.count, 1)
        XCTAssertEqual(apple.dutiesAsked, 1)
        XCTAssertEqual(apple.rangesAsked, 1)
    }

    /// Where Apple can't show its sheet the app stays open, and the next launch tries again without asking for the age again.
    func testASheetAppleCantShowIsTriedAgain() async {
        apple = FakeAgeRange(duties: [.ageRange, .changeNotice], range: .range(lowest: 18))
        apple.showsNotice = false
        for launches in 1...2 {
            let model = await launched()
            XCTAssertNil(model.parentConsent)
            XCTAssertEqual(apple.notices.count, launches)
        }
        apple.showsNotice = true
        _ = await launched()
        _ = await launched()
        XCTAssertEqual(apple.notices.count, 3)
        XCTAssertEqual(apple.rangesAsked, 1)
    }

    /// A law can start after the phone was checked. The launch that hears of it tells the person, without the age again.
    func testALawThatStartsLater() async {
        apple = FakeAgeRange(duties: [.ageRange], range: .range(lowest: 18))
        _ = await launched()
        XCTAssertEqual(apple.notices, [])
        apple.dutiesAnswer = Self.allDuties
        _ = await launched()
        XCTAssertEqual(apple.notices.count, 1)
        XCTAssertEqual(apple.rangesAsked, 1)
    }

    /// Apple's sheet waits for the app's own question, and nobody who taps a button waits for the sheet.
    func testTheNoticeWaitsForTheAppsOwnQuestion() async {
        apple = FakeAgeRange(duties: [.changeNotice])
        apple.holdsNotice = CancellableGate()
        let model = launch()
        let question = UUID()
        model.setOwnQuestion(question, isUp: true)
        model.appBecameActive()
        await settle()
        XCTAssertEqual(apple.dutiesAsked, 1)
        XCTAssertEqual(apple.notices, [])
        model.setOwnQuestion(question, isUp: false)
        await settle()
        XCTAssertEqual(apple.notices.count, 1)

        var isAllowed: Bool?
        let tap = Task { isAllowed = await model.allows(.adult, isNewAccount: true) }
        await settle()
        XCTAssertEqual(isAllowed, true, "with the sheet still up")
        await tap.value
    }

    // MARK: - Waiting for a parent

    /// Under 18, with an earlier version here: the app closes until a parent says yes. The phone remembers that it asked, and
    /// starts closed, before Apple has said anything and whether or not it does.
    func testTheAppWaitsForAParent() async {
        for (lowest, limit) in [(16, .votesNotCounted), (nil, .readingOnly)] as [(Int?, PhoneAgeLimit)] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: lowest))
            let model = await launched()
            XCTAssertEqual(model.parentConsent, .notAsked)
            XCTAssertEqual(apple.notices, [], "that sheet is for adults")
            XCTAssertEqual(apple.parentRequests, [], "the person asks, not the app")
            XCTAssertEqual(launch().parentConsent, .notAsked)

            let isMade = await model.askParent()
            XCTAssertTrue(isMade)
            XCTAssertEqual(apple.parentRequests, [ChangeNotice.text])
            XCTAssertEqual(model.parentConsent, .asked)

            apple.dutiesAnswer = nil
            let next = launch()
            XCTAssertEqual(next.parentConsent, .asked)
            next.appBecameActive()
            await settle()
            XCTAssertEqual(next.parentConsent, .asked, "no answer from Apple is no yes from a parent")

            apple.answerAsParent(true)
            XCTAssertNil(next.parentConsent)
            XCTAssertEqual(next.limit, limit, "agreeing changes nothing about the age")
            XCTAssertEqual(store.load(), PhoneAgeMark(limit: limit, checkedChange: 1, settledChange: 1))

            apple.dutiesAnswer = Self.allDuties
            let later = await launched()
            XCTAssertNil(later.parentConsent)
            XCTAssertEqual(apple.rangesAsked, 1)
        }
    }

    /// iOS can start the app only to bring the answer, so it listens before the app is in front.
    func testAnAnswerCountsBeforeTheAppIsInFront() async {
        store.rememberCheck(limit: .votesNotCounted, change: 1, askedAgainAt: nil)
        store.rememberParentConsent(.asked)
        apple = FakeAgeRange(duties: Self.allDuties)
        let model = launch()
        await settle()
        XCTAssertTrue(apple.isListening)
        apple.answerAsParent(true)
        XCTAssertNil(model.parentConsent)
        XCTAssertNil(launch().parentConsent)
        XCTAssertEqual(apple.dutiesAsked, 0)
    }

    func testANoCanBeFollowedByAYes() async {
        apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: 13))
        let model = await launched()
        _ = await model.askParent()
        apple.answerAsParent(false)
        XCTAssertEqual(model.parentConsent, .declined)
        XCTAssertEqual(launch().parentConsent, .declined, "also at the next launch")
        _ = await model.askParent()
        XCTAssertEqual(model.parentConsent, .asked)
        apple.answerAsParent(true)
        XCTAssertNil(model.parentConsent)
        apple.answerAsParent(false)
        XCTAssertNil(model.parentConsent, "one that comes late closes nothing")
        XCTAssertNil(launch().parentConsent)
    }

    /// What each outcome of Apple's request does. Only a yes opens the app, also one given on this phone.
    func testWhatARequestLeadsTo() async {
        let outcomes: [(ParentRequest, ParentConsent?, Bool)] = [
            (.sent, .asked, true), (.agreed, nil, true), (.notSent, .notAsked, true), (.failed, .notAsked, false),
            (.notForThisPerson, .notAsked, false)
        ]
        for (request, consent, isMade) in outcomes {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: 16))
            apple.parentRequest = request
            let model = await launched()
            let answer = await model.askParent()
            XCTAssertEqual(answer, isMade, "\(request)")
            XCTAssertEqual(model.parentConsent, consent, "\(request)")
            XCTAssertEqual(store.load().parentConsent, consent, "\(request)")
            XCTAssertEqual(store.load().settledChange, request == .agreed ? 1 : nil, "\(request)")
        }
    }

    /// Someone who turned 18 while the app waited has no parent for Apple to ask. Apple then says again who this is, and the
    /// app opens.
    func testNobodyWaitsForAParentTheyDontNeed() async {
        apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: 16))
        let model = await launched()
        apple.parentRequest = .notForThisPerson
        apple.rangeAnswer = .range(lowest: 18)
        let isSettled = await model.askParent()
        XCTAssertTrue(isSettled)
        XCTAssertNil(model.parentConsent)
        XCTAssertNil(model.limit)
        await settle()
        XCTAssertEqual(apple.notices, [ChangeNotice.text], "an adult who had the app before is told")
        XCTAssertEqual(store.load(), PhoneAgeMark(checkedChange: 1, settledChange: 1))
    }

    /// The app opens where Apple no longer says that a parent has to agree.
    func testTheAppOpensWhereNoParentIsNeededAnyMore() async {
        for (duties, limit) in [([], nil), ([.ageRange], .votesNotCounted)] as [(AgeDuties, PhoneAgeLimit?)] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: 16))
            let first = await launched()
            XCTAssertEqual(first.parentConsent, .notAsked, "precondition")
            apple.dutiesAnswer = duties
            let next = await launched()
            XCTAssertNil(next.parentConsent)
            XCTAssertEqual(next.limit, limit)
            XCTAssertNil(launch().parentConsent)
        }
    }

    // MARK: - A limit in the way

    /// Until the change is settled each launch asks Apple for the duties alone, which say nothing about a limit an earlier
    /// launch left. So the question about that limit comes after them. An Apple that is silent is not asked twice.
    func testTheQuestionAboutALimitFollowsTheDuties() async {
        let cases: [(duties: AgeDuties?, dutiesAsked: Int, rangesAsked: Int, limit: PhoneAgeLimit?)] = [
            ([.ageRange], 2, 1, nil), ([], 1, 0, nil), (nil, 1, 0, .votesNotCounted)
        ]
        for phone in cases {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            store.rememberCheck(limit: .votesNotCounted, change: AgeCheckRules.currentChange, askedAgainAt: nil)
            apple = FakeAgeRange(duties: phone.duties, range: .range(lowest: 18))
            let hold = CancellableGate()
            apple.holdsDuties = hold
            let model = launch()
            model.appBecameActive()
            let asked = Task { await model.askAboutLimit() }
            await settle()
            XCTAssertEqual(apple.dutiesAsked, 1, "one question at a time")
            XCTAssertTrue(model.limitMayBeOver)
            hold.open()
            await asked.value
            XCTAssertEqual(apple.dutiesAsked, phone.dutiesAsked, "\(phone)")
            XCTAssertEqual(apple.rangesAsked, phone.rangesAsked, "\(phone)")
            XCTAssertEqual(model.limit, phone.limit, "\(phone)")
            XCTAssertFalse(model.limitMayBeOver, "\(phone)")
            XCTAssertEqual(model.askAgainAfter != nil, phone.rangesAsked == 1, "\(phone): only an answer uses the year's question up")
        }
    }

    /// While the app waits for a parent no screen speaks of the limit, so Apple is not asked about it behind that one. It is
    /// once the parent has agreed and the person is back in the app, because the answer can come while they are not.
    func testNoQuestionAboutALimitWhileTheAppWaitsForAParent() async {
        store.rememberCheck(limit: .votesNotCounted, change: AgeCheckRules.currentChange, askedAgainAt: nil)
        apple = FakeAgeRange(duties: [.ageRange, .parentConsent], range: .range(lowest: 16))
        let model = launch()
        model.appBecameActive()
        await model.askAboutLimit()
        XCTAssertEqual(model.parentConsent, .notAsked)
        await model.askAboutLimit()
        XCTAssertEqual(apple.rangesAsked, 0)
        XCTAssertTrue(model.limitMayBeOver)

        await settle()
        model.appResignedActive()
        apple.answerAsParent(true)
        XCTAssertNil(model.parentConsent)
        let asked = Task { await model.askAboutLimit() }
        await settle()
        XCTAssertEqual(apple.rangesAsked, 0, "in the background")
        model.appBecameActive()
        await asked.value
        XCTAssertEqual(apple.rangesAsked, 1)
        XCTAssertEqual(model.limit, .votesNotCounted)
        XCTAssertFalse(model.limitMayBeOver)
    }

    // MARK: - What is kept, and the log

    /// That a parent was asked and which change is settled, and nothing of who was asked, why or how old anyone is.
    func testTheFileAndTheLog() async throws {
        apple = FakeAgeRange(duties: Self.allDuties, range: .range(lowest: 16))
        let model = await launched()
        _ = await model.askParent()
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        func saved() throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        }
        XCTAssertEqual(try saved() as NSDictionary, ["limit": "votesNotCounted", "checkedChange": 1, "parentConsent": "asked"])
        apple.answerAsParent(true)
        XCTAssertEqual(try saved() as NSDictionary, ["limit": "votesNotCounted", "checkedChange": 1, "settledChange": 1])
        XCTAssertEqual(logged, ["Age check finished"])
    }

    // MARK: - An earlier version

    func testAnEarlierVersionIsKnownByWhatAmplifyLeft() throws {
        let suite = "age-change-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertFalse(EarlierVersion.wasHere(defaults: defaults))
        // A link that opened a new install is kept before the check has run.
        PendingAppDeepLink.saveBillGuid("BILLS-119hr1234", defaults: defaults)
        XCTAssertFalse(EarlierVersion.wasHere(defaults: defaults))
        defaults.set(true, forKey: EarlierVersion.amplifySetting)
        XCTAssertTrue(EarlierVersion.wasHere(defaults: defaults))
    }

    /// Amplify really leaves the setting: the app that hosts these tests has configured it. If this fails after an update of
    /// Amplify, its name has changed, and the next version has to look for the new one too.
    func testAmplifyLeavesTheSetting() async {
        for _ in 0..<100 where !EarlierVersion.wasHere() {
            try? await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(EarlierVersion.wasHere())
    }
}
