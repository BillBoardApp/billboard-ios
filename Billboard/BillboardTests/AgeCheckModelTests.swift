import XCTest
@testable import Billboard

/// Apple's age check without its screens (`AgeCheckScreensTests` has those): what follows from each answer, when Apple is
/// asked, and what the phone keeps. A stand-in answers for Apple, and a test can hold its answers back. Every phone here is a
/// new install, which hears nothing about what changed; `AgeChangeTests` has the others.
@MainActor
final class AgeCheckModelTests: XCTestCase {
    private var folder: URL!
    private var store: PhoneAgeMarkStore!
    private var apple: FakeAgeRange!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var logged: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("age-check-\(UUID().uuidString)", isDirectory: true)
        store = PhoneAgeMarkStore(directory: folder)
        apple = FakeAgeRange()
        now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    override func tearDown() async throws {
        apple.holdsDuties?.open()
        apple.holdsRange?.open()
        await settle()
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    /// A launch of the app: a new check over the same file.
    private func launch(change: Int = AgeCheckRules.currentChange) -> AgeCheckModel {
        AgeCheckModel(
            apple: apple,
            store: store,
            change: change,
            now: { [unowned self] in self.now },
            log: { [unowned self] in self.logged.append($0) }
        )
    }

    /// A launch whose question to Apple has ended.
    private func launched(change: Int = AgeCheckRules.currentChange) async -> AgeCheckModel {
        let model = launch(change: change)
        model.appBecameActive()
        await settle()
        return model
    }

    // MARK: - The rules

    /// Only the lowest age counts, whatever age groups a law uses. No lowest age is under 13.
    func testWhatAnAgeRangeLeadsTo() {
        for lowest in [nil, 0, 5, 12] {
            XCTAssertEqual(AgeCheckRules.limit(lowestAge: lowest), .readingOnly, "\(String(describing: lowest))")
        }
        for lowest in [13, 15, 16, 17] {
            XCTAssertEqual(AgeCheckRules.limit(lowestAge: lowest), .votesNotCounted, "\(lowest)")
        }
        for lowest in [18, 21] {
            XCTAssertNil(AgeCheckRules.limit(lowestAge: lowest), "\(lowest)")
        }
    }

    func testWhatALimitStandsAgainst() {
        let stops: [(PhoneAgeLimit?, [AgeGroup])] = [(nil, []), (.votesNotCounted, [.adult]), (.readingOnly, [.ages13To17, .adult])]
        for (limit, groups) in stops {
            for group in [AgeGroup.ages13To17, .adult] {
                XCTAssertEqual(AgeCheckRules.limit(limit, stops: group), groups.contains(group), "\(String(describing: limit)) \(group)")
            }
        }
    }

    // MARK: - When Apple is asked

    /// Apple is asked for a range only when it says that one is required, whatever else a law asks of the app.
    func testTheRangeIsAskedForOnlyWhereItIsRequired() async {
        for duties: AgeDuties? in [nil, [], [.changeNotice], [.parentConsent], [.changeNotice, .parentConsent]] {
            apple = FakeAgeRange(duties: duties, range: .range(lowest: nil))
            let model = await launched()
            XCTAssertEqual(apple.dutiesAsked, 1, "\(String(describing: duties))")
            XCTAssertEqual(apple.rangesAsked, 0, "\(String(describing: duties))")
            XCTAssertNil(model.limit)
            XCTAssertEqual(store.load(now: now), PhoneAgeMark(settledChange: 1))
        }
        apple = FakeAgeRange(duties: [.ageRange, .parentConsent], range: .range(lowest: 18))
        _ = await launched()
        XCTAssertEqual(apple.rangesAsked, 1)
    }

    /// What each answer leaves on the phone. No answer leaves nothing, and the next launch asks again.
    func testWhatThePhoneKeepsOfEachAnswer() async {
        for (range, limit) in [(18, nil), (16, .votesNotCounted), (13, .votesNotCounted), (nil, .readingOnly)] as [(Int?, PhoneAgeLimit?)] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(range: .range(lowest: range))
            let model = await launched()
            XCTAssertEqual(model.limit, limit)
            XCTAssertEqual(store.load(now: now), PhoneAgeMark(limit: limit, checkedChange: 1, settledChange: 1))

            let next = await launched()
            XCTAssertEqual(next.limit, limit, "kept for the next launch")
            XCTAssertEqual(apple.dutiesAsked, 1, "a checked phone is not checked again")
        }

        store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
        apple = FakeAgeRange(range: .noAnswer)
        for launches in 1...3 {
            let model = await launched()
            XCTAssertNil(model.limit)
            XCTAssertEqual(store.load(now: now), PhoneAgeMark(settledChange: 1))
            XCTAssertEqual(apple.rangesAsked, launches)
        }
    }

    /// Nothing is asked before the app is in front, and then once a launch, however often it comes back.
    func testAppleIsAskedOnceALaunch() async {
        apple.rangeAnswer = .noAnswer
        let model = launch()
        await settle()
        XCTAssertEqual(apple.dutiesAsked, 0)
        for _ in 1...3 {
            model.appBecameActive()
            await settle()
        }
        XCTAssertEqual(apple.dutiesAsked, 1)
        XCTAssertEqual(apple.rangesAsked, 1)
    }

    /// A later significant change checks the phone once more. The limit holds until Apple has answered.
    func testALaterChangeChecksThePhoneAgain() async {
        apple.rangeAnswer = .range(lowest: 13)
        _ = await launched()
        apple.holdsRange = CancellableGate()
        apple.rangeAnswer = .range(lowest: 18)
        let model = await launched(change: 2)
        XCTAssertEqual(model.limit, .votesNotCounted)
        apple.holdsRange?.open()
        await settle()
        XCTAssertNil(model.limit)
        XCTAssertEqual(store.load(now: now), PhoneAgeMark(checkedChange: 2, settledChange: 2))
    }

    /// One question at a time: Apple's waits for the app's own, and only Apple's silent one goes ahead meanwhile.
    func testApplesQuestionWaitsForTheAppsOwn() async {
        let model = launch()
        let (first, second) = (UUID(), UUID())
        model.setOwnQuestion(first, isUp: true)
        model.appBecameActive()
        await settle()
        XCTAssertEqual(apple.dutiesAsked, 1)
        XCTAssertEqual(apple.rangesAsked, 0)
        model.setOwnQuestion(second, isUp: true)
        model.setOwnQuestion(first, isUp: false)
        await settle()
        XCTAssertEqual(apple.rangesAsked, 0)
        // One question gives way to the next, the old one first.
        model.setOwnQuestion(second, isUp: false)
        model.setOwnQuestion(first, isUp: true)
        await settle()
        XCTAssertEqual(apple.rangesAsked, 0, "the next one is up")
        model.setOwnQuestion(first, isUp: false)
        await settle()
        XCTAssertEqual(apple.rangesAsked, 1)
        XCTAssertEqual(apple.awaited, [false], "nobody waits for it")
    }

    /// A button tapped while the launch's question is out waits for that one, and asks nothing of its own.
    func testATapWaitsForTheQuestionThatIsOut() async {
        apple.holdsRange = CancellableGate()
        apple.rangeAnswer = .range(lowest: 13)
        let model = await launched()
        let tap = Task { await model.allows(.adult, isNewAccount: true) }
        await settle()
        XCTAssertEqual(apple.rangesAsked, 1)
        apple.holdsRange?.open()
        let isAllowed = await tap.value
        XCTAssertFalse(isAllowed)
        XCTAssertEqual(apple.dutiesAsked, 1)
        XCTAssertEqual(apple.rangesAsked, 1)
    }

    /// Without a limit in the way nobody waits for Apple, also after Apple gave no answer: the person's own word holds.
    func testNoLimitMeansNoQuestion() async {
        apple.rangeAnswer = .noAnswer
        let model = await launched()
        for group in [AgeGroup.ages13To17, .adult] {
            for isNewAccount in [true, false] {
                let isAllowed = await model.allows(group, isNewAccount: isNewAccount)
                XCTAssertTrue(isAllowed)
            }
        }
        XCTAssertEqual(apple.rangesAsked, 1, "the launch's own")
    }

    // MARK: - Asking again

    /// Teenagers turn 18, and children turn 13: each new account asks Apple again, and a limit goes once its answer changes.
    func testANewAccountAsksAgain() async {
        for (before, group, after) in [(13, AgeGroup.adult, 18), (nil, .ages13To17, 13)] as [(Int?, AgeGroup, Int?)] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(range: .range(lowest: before))
            let model = await launched()
            for tries in 2...3 {
                let isAllowed = await model.allows(group, isNewAccount: true)
                XCTAssertFalse(isAllowed)
                XCTAssertEqual(apple.rangesAsked, tries)
            }
            XCTAssertEqual(apple.awaited, [false, true, true], "someone waits for these")
            XCTAssertNil(model.askAgainAfter, "a new account does not use up the year's question")

            apple.rangeAnswer = .noAnswer
            let withoutAnAnswer = await model.allows(group, isNewAccount: true)
            XCTAssertFalse(withoutAnAnswer, "the limit stays")

            apple.rangeAnswer = .range(lowest: after)
            let isAllowed = await model.allows(group, isNewAccount: true)
            XCTAssertTrue(isAllowed)
            XCTAssertEqual(store.load(now: now).limit, AgeCheckRules.limit(lowestAge: after))
        }
    }

    /// For a change to 18 or older Apple is asked again once in 12 months, and the kept limit decides in between. Only an
    /// answer uses the question up.
    func testAChangeToAdultAsksAgainOnceIn12Months() async throws {
        apple.rangeAnswer = .range(lowest: 13)
        let model = await launched()
        apple.rangeAnswer = .noAnswer
        let withoutAnAnswer = await model.allows(.adult, isNewAccount: false)
        XCTAssertFalse(withoutAnAnswer)
        XCTAssertNil(model.askAgainAfter, "it can be asked again at once")

        apple.rangeAnswer = .range(lowest: 16)
        let asked = now
        let still = await model.allows(.adult, isNewAccount: false)
        XCTAssertFalse(still)
        XCTAssertEqual(apple.rangesAsked, 3)
        let day = try XCTUnwrap(Calendar(identifier: .gregorian).date(byAdding: .year, value: 1, to: asked))
        XCTAssertEqual(model.askAgainAfter, day)

        apple.rangeAnswer = .range(lowest: 18)
        now = day.addingTimeInterval(-1)
        let early = await model.allows(.adult, isNewAccount: false)
        XCTAssertFalse(early)
        XCTAssertEqual(apple.rangesAsked, 3, "not asked")

        now = day
        XCTAssertNil(model.askAgainAfter)
        let later = await model.allows(.adult, isNewAccount: false)
        XCTAssertTrue(later)
        XCTAssertEqual(apple.rangesAsked, 4)
        XCTAssertNil(store.load(now: now).limit)
    }

    /// Where no law applies any more there is nothing to ask for, so the limit goes, and the next launch starts afresh.
    func testALimitGoesWhereNoLawApplies() async {
        apple.rangeAnswer = .range(lowest: nil)
        let model = await launched()
        apple.dutiesAnswer = []
        let isAllowed = await model.allows(.adult, isNewAccount: true)
        XCTAssertTrue(isAllowed)
        XCTAssertEqual(apple.rangesAsked, 1)
        XCTAssertEqual(store.load(now: now), PhoneAgeMark(settledChange: 1))
    }

    // MARK: - A launch that finds a limit

    /// Children turn 13 and teenagers turn 18: where the limit of an earlier launch stands against the account that is
    /// signed in, Apple is asked again, though this phone was checked for the latest change. A launch alone does not ask,
    /// because the limit may be in nobody's way. The answer counts at once, and uses up the year's question.
    func testALimitInTheWayIsAskedAboutAgain() async {
        let answers: [(before: Int?, now: Int?, limit: PhoneAgeLimit?)] = [
            (13, 18, nil), (nil, 18, nil), (nil, 13, .votesNotCounted), (13, 16, .votesNotCounted), (nil, nil, .readingOnly)
        ]
        for answer in answers {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(range: .range(lowest: answer.before))
            let first = await launched()
            XCTAssertFalse(first.limitMayBeOver, "Apple has just said so")
            await first.askAboutLimit()
            XCTAssertEqual(apple.rangesAsked, 1)

            apple.rangeAnswer = .range(lowest: answer.now)
            let next = await launched()
            XCTAssertTrue(next.limitMayBeOver)
            XCTAssertEqual(apple.dutiesAsked, 1)
            await next.askAboutLimit()
            XCTAssertEqual(next.limit, answer.limit, "\(answer)")
            XCTAssertFalse(next.limitMayBeOver)
            XCTAssertEqual(store.load(now: now), PhoneAgeMark(limit: answer.limit, checkedChange: 1, askedAgainAt: now, settledChange: 1))
            XCTAssertEqual(apple.awaited, [false, false], "nobody's button waits, so no sheet of the app's is covered")
        }
    }

    /// It shares one question in 12 months with a change to 18 or older, whichever of the two comes first.
    func testALaunchAndAChangeToAdultShareTheYearsQuestion() async throws {
        apple.rangeAnswer = .range(lowest: 13)
        _ = await launched()
        let atLaunch = await launched()
        await atLaunch.askAboutLimit()
        XCTAssertEqual(apple.rangesAsked, 2)
        let day = try XCTUnwrap(Calendar(identifier: .gregorian).date(byAdding: .year, value: 1, to: now))
        XCTAssertEqual(atLaunch.askAgainAfter, day)
        let inSettings = await atLaunch.allows(.adult, isNewAccount: false)
        XCTAssertFalse(inSettings)
        XCTAssertEqual(apple.rangesAsked, 2, "the launch's counts")

        now = day.addingTimeInterval(-1)
        let early = await launched()
        XCTAssertFalse(early.limitMayBeOver)
        await early.askAboutLimit()
        XCTAssertEqual(apple.rangesAsked, 2)
        XCTAssertEqual(early.limit, .votesNotCounted)

        now = day
        let later = await launched()
        XCTAssertTrue(later.limitMayBeOver)
        _ = await later.allows(.adult, isNewAccount: false)
        XCTAssertEqual(apple.rangesAsked, 3)
        XCTAssertFalse(later.limitMayBeOver, "the change's counts")
        await later.askAboutLimit()
        XCTAssertEqual(apple.rangesAsked, 3)
        let next = await launched()
        XCTAssertFalse(next.limitMayBeOver)
    }

    /// No answer leaves the limit as it was and the year's question unused. This launch does not try again, and the next one
    /// does.
    func testALimitStaysWithoutAnAnswer() async {
        for duties: AgeDuties? in [nil, [.ageRange]] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(range: .range(lowest: 13))
            _ = await launched()
            apple.dutiesAnswer = duties
            apple.rangeAnswer = .noAnswer
            for launches in 1...2 {
                let model = await launched()
                XCTAssertTrue(model.limitMayBeOver)
                for _ in 1...2 { await model.askAboutLimit() }
                XCTAssertEqual(apple.dutiesAsked, 1 + launches)
                XCTAssertFalse(model.limitMayBeOver)
                XCTAssertNil(model.askAgainAfter)
                XCTAssertEqual(store.load(now: now), PhoneAgeMark(limit: .votesNotCounted, checkedChange: 1, settledChange: 1))
            }
        }
    }

    /// Where no law applies any more the limit goes, and no range is asked for.
    func testALimitInTheWayGoesWhereNoLawApplies() async {
        apple.rangeAnswer = .range(lowest: nil)
        _ = await launched()
        apple.dutiesAnswer = []
        let model = await launched()
        await model.askAboutLimit()
        XCTAssertNil(model.limit)
        XCTAssertEqual(apple.rangesAsked, 1)
        XCTAssertEqual(store.load(now: now), PhoneAgeMark(settledChange: 1))
    }

    /// One question at a time, and none before the app is in front: this one waits for the app's own, a tap waits for this
    /// one, and being told twice asks once.
    func testTheQuestionAboutALimitTakesItsTurn() async {
        apple.rangeAnswer = .range(lowest: 13)
        _ = await launched()
        apple.rangeAnswer = .range(lowest: 18)
        let model = launch()
        let early = Task { await model.askAboutLimit() }
        await settle()
        XCTAssertEqual(apple.dutiesAsked, 1, "not in front yet")
        XCTAssertTrue(model.limitMayBeOver)

        let (own, hold) = (UUID(), CancellableGate())
        apple.holdsRange = hold
        model.setOwnQuestion(own, isUp: true)
        model.appBecameActive()
        let asked = [early, Task { await model.askAboutLimit() }]
        await settle()
        XCTAssertEqual(apple.dutiesAsked, 2)
        XCTAssertEqual(apple.rangesAsked, 1, "the app's own question is up")
        model.setOwnQuestion(own, isUp: false)
        await settle()
        XCTAssertEqual(apple.rangesAsked, 2)
        let tap = Task { await model.allows(.adult, isNewAccount: true) }
        await settle()
        XCTAssertTrue(model.limitMayBeOver, "until there is an answer")
        hold.open()
        for question in asked { await question.value }
        let isAllowed = await tap.value
        XCTAssertTrue(isAllowed)
        XCTAssertEqual(apple.dutiesAsked, 2)
        XCTAssertEqual(apple.rangesAsked, 2)
    }

    /// Someone can leave the app before its launch steps have come to the limit. Apple is asked once they are back, so that
    /// this launch's question is not lost in the background; if the account has gone by then, not at all.
    func testALimitIsAskedAboutOnlyInFront() async {
        for isGone in [false, true] {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(range: .range(lowest: 13))
            _ = await launched()
            apple.rangeAnswer = .range(lowest: 18)
            let model = await launched()
            model.appResignedActive()
            let asked = Task { await model.askAboutLimit() }
            await settle()
            XCTAssertEqual(apple.dutiesAsked, 1, "in the background")
            XCTAssertTrue(model.limitMayBeOver, "nor does the closed screen come up there")

            if isGone { asked.cancel() }
            await settle()
            model.appBecameActive()
            await asked.value
            await settle()
            XCTAssertEqual(apple.rangesAsked, isGone ? 1 : 2)
            XCTAssertEqual(model.limit, isGone ? .votesNotCounted : nil)
        }
    }

    /// A later significant change checks the phone again anyway. That one question does for both, and leaves the year's.
    func testALaterChangesQuestionDoesForBoth() async {
        apple.rangeAnswer = .range(lowest: nil)
        _ = await launched()
        let hold = CancellableGate()
        apple.holdsRange = hold
        apple.rangeAnswer = .range(lowest: 13)
        let model = launch(change: 2)
        model.appBecameActive()
        let asked = Task { await model.askAboutLimit() }
        await settle()
        hold.open()
        await asked.value
        XCTAssertEqual(apple.rangesAsked, 2)
        XCTAssertEqual(store.load(now: now), PhoneAgeMark(limit: .votesNotCounted, checkedChange: 2, settledChange: 2))
        XCTAssertFalse(model.limitMayBeOver)
    }

    /// A date ahead of the phone's clock comes from a clock that was wrong and does not count, so the next launch asks once
    /// more, and counts from then. A clock put back during a launch asks nothing there.
    func testAClockThatWasChanged() async {
        apple.rangeAnswer = .range(lowest: 13)
        _ = await launched()
        let right = now
        now = right.addingTimeInterval(400 * 24 * 60 * 60)
        let ahead = await launched()
        await ahead.askAboutLimit()
        XCTAssertEqual(apple.rangesAsked, 2)

        now = right
        XCTAssertFalse(ahead.limitMayBeOver)
        await ahead.askAboutLimit()
        XCTAssertEqual(apple.rangesAsked, 2)
        let next = await launched()
        XCTAssertTrue(next.limitMayBeOver)
        await next.askAboutLimit()
        XCTAssertEqual(apple.rangesAsked, 3)
        XCTAssertEqual(store.load(now: now).askedAgainAt, right)
        let last = await launched()
        XCTAssertFalse(last.limitMayBeOver)
    }

    // MARK: - The file

    /// What follows from the range and nothing else: no age, no range, no reason and nobody's name.
    func testTheFileHoldsOnlyWhatFollows() async throws {
        apple.rangeAnswer = .range(lowest: 16)
        let model = await launched()
        _ = await model.allows(.adult, isNewAccount: false)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(Set(saved.keys), ["limit", "checkedChange", "askedAgainAt", "settledChange"])
        XCTAssertEqual(saved["limit"] as? String, "votesNotCounted")
        XCTAssertEqual(saved["checkedChange"] as? Int, 1)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    /// The person's own Under 13 and Apple's limit share the file, and neither takes the other away.
    func testTheTwoMarksKeepApart() async {
        let start = now
        store.rememberUnderThirteen(now: now)
        apple.rangeAnswer = .range(lowest: 13)
        _ = await launched()
        XCTAssertEqual(store.load(now: now), PhoneAgeMark(underThirteenAt: start, limit: .votesNotCounted, checkedChange: 1, settledChange: 1))
        now = start.addingTimeInterval(PhoneAgeMark.underThirteenLasts)
        XCTAssertEqual(store.load(now: now), PhoneAgeMark(limit: .votesNotCounted, checkedChange: 1, settledChange: 1))
    }

    func testADamagedFileIsNoLimit() async throws {
        apple.rangeAnswer = .range(lowest: nil)
        _ = await launched()
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        try Data(#"{"limit":"somethingElse"}"#.utf8).write(to: file)
        apple.rangeAnswer = .noAnswer
        let model = await launched()
        XCTAssertNil(model.limit)
        XCTAssertEqual(apple.rangesAsked, 2, "asked again")
    }

    // MARK: - The log

    /// The log says that a check ended, and never what came of it: the same line for every answer.
    func testTheLogNeverHoldsTheAnswer() async {
        let answers: [(AgeDuties?, AgeRangeAnswer, String)] = [
            ([.ageRange], .range(lowest: 18), "Age check finished"),
            ([.ageRange], .range(lowest: 16), "Age check finished"),
            ([.ageRange], .range(lowest: nil), "Age check finished"),
            ([], .noAnswer, "Age check finished"),
            ([.ageRange], .noAnswer, "Age check failed"),
            (nil, .noAnswer, "Age check failed")
        ]
        for (duties, range, line) in answers {
            store = PhoneAgeMarkStore(directory: folder.appendingPathComponent(UUID().uuidString))
            apple = FakeAgeRange(duties: duties, range: range)
            logged = []
            _ = await launched()
            XCTAssertEqual(logged, [line])
        }
    }

    // MARK: - The build switch and debug launches

    /// Off, the check is not there: Apple is never asked, and a limit kept earlier does not count.
    func testTheBuildSwitch() async {
        store.rememberCheck(limit: .readingOnly, change: 1, askedAgainAt: nil, now: now)
        store.rememberParentConsent(.asked, now: now)
        let off = AgeCheckModel.forThisLaunch(
            apple: apple, followsEarlierVersion: true, isOn: false, store: store, arguments: ["Billboard"], environment: [:]
        )
        off.appBecameActive()
        await settle()
        XCTAssertNil(off.limit)
        XCTAssertFalse(off.limitMayBeOver, "so nothing waits for Apple")
        XCTAssertNil(off.parentConsent, "the app is open")
        let isAllowed = await off.allows(.adult, isNewAccount: true)
        XCTAssertTrue(isAllowed)
        XCTAssertEqual(apple.dutiesAsked, 0)

        let on = AgeCheckModel.forThisLaunch(
            apple: apple, followsEarlierVersion: true, store: store, arguments: ["Billboard"], environment: [:]
        )
        XCTAssertEqual(on.limit, .readingOnly, "the shipped build has it")
        XCTAssertEqual(on.parentConsent, .asked)
    }

    func testTestsAndPreviewsGoWithoutTheCheck() async {
        let launches: [([String], [String: String])] = [
            ([], ProcessInfo.processInfo.environment),
            (["-bbUITesting"], [:]),
            ([], ["XCODE_RUNNING_FOR_PREVIEWS": "1"])
        ]
        for (arguments, environment) in launches {
            let model = AgeCheckModel.forThisLaunch(
                apple: apple, followsEarlierVersion: true, isOn: true, store: store, arguments: arguments, environment: environment
            )
            model.appBecameActive()
        }
        await settle()
        XCTAssertEqual(apple.dutiesAsked, 0)
    }

    func testALaunchArgumentPicksTheStandIn() async {
        let limits: [(String, PhoneAgeLimit?)] = [
            ("noLaw", nil), ("adult", nil), ("ages13To17", .votesNotCounted), ("under13", .readingOnly), ("noAnswer", nil),
            ("askParent", .votesNotCounted), ("parentAgrees", .votesNotCounted), ("parentSaysNo", .votesNotCounted)
        ]
        for (name, limit) in limits {
            guard let standIn = AppLaunchOptions.ageCheckStandIn(arguments: ["Billboard", "-bbAgeCheck", name]) else {
                XCTFail(name)
                continue
            }
            let model = AgeCheckModel(apple: standIn, store: PhoneAgeMarkStore(directory: nil), followsEarlierVersion: true)
            model.appBecameActive()
            await settle()
            XCTAssertEqual(model.limit, limit, name)
            XCTAssertEqual(model.parentConsent, name.contains("arent") ? .notAsked : nil, name)
        }
        for arguments in [["Billboard"], ["Billboard", "-bbAgeCheck"], ["Billboard", "-bbAgeCheck", "nobody"]] {
            XCTAssertNil(AppLaunchOptions.ageCheckStandIn(arguments: arguments))
        }
    }

    /// Lets the check's own tasks run on.
    private func settle() async {
        for _ in 0..<40 { await Task.yield() }
    }
}

/// Answers in place of Apple, counts what it is asked, and can hold its answers back.
@MainActor
final class FakeAgeRange: AgeRangeAsking {
    var dutiesAnswer: AgeDuties?
    var rangeAnswer: AgeRangeAnswer
    var holdsDuties: CancellableGate?
    var holdsRange: CancellableGate?
    private(set) var dutiesAsked = 0
    private(set) var rangesAsked = 0
    /// Whether someone waited for each range.
    private(set) var awaited: [Bool] = []
    /// False: Apple can't show its sheet about a change.
    var showsNotice = true
    var holdsNotice: CancellableGate?
    /// The words of each sheet about a change.
    private(set) var notices: [String] = []
    var parentRequest = ParentRequest.sent
    /// What each request to a parent was about.
    private(set) var parentRequests: [String] = []
    private var parentListeners: [(Bool) -> Void] = []
    /// Whether the app listens for a parent's answers.
    var isListening: Bool { !parentListeners.isEmpty }

    init(duties: AgeDuties? = [.ageRange], range: AgeRangeAnswer = .noAnswer) {
        dutiesAnswer = duties
        rangeAnswer = range
    }

    func duties() async -> AgeDuties? {
        dutiesAsked += 1
        try? await holdsDuties?.wait()
        return dutiesAnswer
    }

    func ageRange(isAwaited: @escaping @MainActor () -> Bool) async -> AgeRangeAnswer {
        rangesAsked += 1
        awaited.append(isAwaited())
        try? await holdsRange?.wait()
        return rangeAnswer
    }

    func showChangeNotice(_ words: String) async -> Bool {
        notices.append(words)
        try? await holdsNotice?.wait()
        return showsNotice
    }

    func askParent(about words: String) async -> ParentRequest {
        parentRequests.append(words)
        return parentRequest
    }

    func parentAnswers(_ answer: @escaping @MainActor (_ isYes: Bool) -> Void) async {
        parentListeners.append(answer)
    }

    func answerAsParent(_ isYes: Bool) {
        parentListeners.forEach { $0(isYes) }
    }
}
