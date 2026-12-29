import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// What Apple's age check changes on screen (project decision, 2026-12-23): Create account, the screens over the tabs, the
/// age question and Settings. The app never waits for Apple to open, an account changes only when the person says so, and
/// what is sent never says that Apple was asked (`AgeServer`). `AgeCheckModelTests` has the check itself.
@MainActor
final class AgeCheckScreensTests: XCTestCase {
    // MARK: - The words

    /// The approved words, character for character.
    func testTheWords() {
        XCTAssertEqual(AgeCheckCopy.ages13To17Title, "This account will be for ages 13 to 17")
        XCTAssertEqual(
            AgeCheckCopy.ages13To17Text,
            "Apple says a law where you live requires an age check, and that the Apple Account on this iPhone belongs to someone aged 13 to 17. You can vote and build your own civic record. Your votes won't be counted in results."
        )
        XCTAssertEqual(AgeCheckCopy.notNowTitle, "Not now")
        XCTAssertEqual(
            AgeCheckCopy.underThirteenText,
            "Accounts are for people 13 and older. Apple says the Apple Account on this iPhone belongs to someone under 13. You don't need an account to read bills."
        )
        XCTAssertEqual(AgeCheckCopy.whoseAccountTitle, "Who is this account for?")
        XCTAssertEqual(
            AgeCheckCopy.whoseAccountText,
            "Apple says a law where you live requires an age check, and that the Apple Account on this iPhone belongs to someone aged 13 to 17. This Billboard account says 18 or older."
        )
        XCTAssertEqual(AgeCheckCopy.ages13To17Button, "I'm 13 to 17")
        XCTAssertEqual(AgeCheckCopy.ages13To17Note, "You keep the account. Its votes leave results.")
        XCTAssertEqual(AgeCheckCopy.signOutTitle, "Sign out")
        XCTAssertEqual(
            AgeCheckCopy.signOutNote,
            "If this is your account and you're 18 or older, sign out here. Nothing in it changes. You can use it on an iPhone where Apple doesn't say 13 to 17."
        )
        XCTAssertEqual(AgeCheckCopy.confirmTitle, "Take this account's votes out of results?")
        XCTAssertEqual(
            AgeCheckCopy.confirmText(email: "jordan@example.com"),
            "This is the account for jordan@example.com. All its votes will leave results, usually within a few minutes. They stay in its own record."
        )
        XCTAssertEqual(
            AgeCheckCopy.confirmText(email: nil),
            "All its votes will leave results, usually within a few minutes. They stay in its own record."
        )
        XCTAssertEqual(AgeCheckCopy.noAccountTitle, "This iPhone can't use an account")
        XCTAssertEqual(
            AgeCheckCopy.noAccountText,
            "Accounts are for people 13 and older. Apple says the Apple Account on this iPhone belongs to someone under 13. You can still read every bill."
        )
        XCTAssertEqual(
            AgeCheckCopy.noAccountChoice,
            "If this Billboard account belongs to someone under 13, delete it. If it's yours and you share this iPhone, sign out. Signing out changes nothing in it."
        )
        XCTAssertEqual(AgeCheckCopy.signOutAndReadTitle, "Sign out and read bills")
        XCTAssertEqual(AgeCheckCopy.parentTitle, "A parent or guardian needs to agree")
        XCTAssertEqual(
            AgeCheckCopy.parentText,
            "Apple says a law where you live requires a parent or guardian to agree to this version of Billboard. It opens when they do."
        )
        XCTAssertNil(AgeCheckCopy.parentStatus(.notAsked))
        XCTAssertEqual(AgeCheckCopy.parentStatus(.asked), "Waiting for an answer from a parent or guardian.")
        XCTAssertEqual(AgeCheckCopy.parentStatus(.declined), "A parent or guardian said no. You can ask again.")
        XCTAssertEqual(AgeCheckCopy.parentButton(.notAsked), "Ask a parent or guardian")
        XCTAssertEqual(AgeCheckCopy.parentButton(.asked), "Ask again")
        XCTAssertEqual(AgeCheckCopy.parentButton(.declined), "Ask again")
        XCTAssertEqual(YourAgeCopy.stillAges13To17Title, "Apple still says 13 to 17")
        XCTAssertEqual(
            stillAges13To17Text,
            "A law where you live requires an age check, so we go by Apple's answer. After a birthday, Apple can take up to a year to change it. You can check again after December 29, 2027."
        )
    }

    /// No screen tells anyone to change their age with Apple.
    func testNoWordsSendAnyoneToApplesSettings() {
        let words = [
            AgeCheckCopy.ages13To17Title, AgeCheckCopy.ages13To17Text, AgeCheckCopy.underThirteenText, AgeCheckCopy.whoseAccountTitle,
            AgeCheckCopy.whoseAccountText, AgeCheckCopy.ages13To17Note, AgeCheckCopy.signOutNote, AgeCheckCopy.confirmTitle,
            AgeCheckCopy.confirmText(email: "jordan@example.com"), AgeCheckCopy.noAccountTitle, AgeCheckCopy.noAccountText,
            AgeCheckCopy.noAccountChoice, YourAgeCopy.stillAges13To17Title, stillAges13To17Text, AgeCheckCopy.parentTitle,
            AgeCheckCopy.parentText, ChangeNotice.text
        ]
        for line in words {
            for prompt in ["Settings", "iCloud", "update your", "change your", "correct your", "Family Sharing", "birthday in"] {
                XCTAssertFalse(line.localizedCaseInsensitiveContains(prompt), "\(prompt): \(line)")
            }
        }
    }

    private var stillAges13To17Text: String {
        YourAgeCopy.stillAges13To17Text(
            askAgainAfter: Date(timeIntervalSince1970: 1_830_099_600),
            locale: Locale(identifier: "en_US"),
            timeZone: TimeZone(identifier: "America/New_York")!
        )
    }

    // MARK: - An account that exists

    /// Each account on record against each of Apple's answers: what the root shows, and that the check alone sends nothing.
    func testWhatEachAccountSees() async throws {
        typealias Screen = SignedInGate.Screen
        let adult = ("attested_adult", nil as String?), teen = ("self_reported_under18", "13_17" as String?)
        let marked = ("self_reported_under18", nil as String?), none = ("unknown", nil as String?)
        let cases: [((String, String?), FakeAgeRange, Screen, Bool)] = [
            // An adult's account stays as it is, unless Apple says younger.
            (adult, FakeAgeRange(duties: []), .tabs, true),
            (adult, FakeAgeRange(duties: nil), .tabs, true),
            (adult, FakeAgeRange(range: .noAnswer), .tabs, true),
            (adult, FakeAgeRange(range: .range(lowest: 18)), .tabs, true),
            (adult, FakeAgeRange(range: .range(lowest: 16)), .whoseAccount, false),
            // 13 to 17 stays 13 to 17, also where Apple says 18.
            (teen, FakeAgeRange(duties: []), .tabs, true),
            (teen, FakeAgeRange(range: .noAnswer), .tabs, true),
            (teen, FakeAgeRange(range: .range(lowest: 13)), .tabs, true),
            (teen, FakeAgeRange(range: .range(lowest: 18)), .tabs, true),
            // Any account where Apple says under 13, one that would be asked its age included.
            (adult, FakeAgeRange(range: .range(lowest: nil)), .noAccountHere, false),
            (teen, FakeAgeRange(range: .range(lowest: nil)), .noAccountHere, false),
            (marked, FakeAgeRange(range: .range(lowest: nil)), .noAccountHere, false),
            (none, FakeAgeRange(range: .range(lowest: nil)), .noAccountHere, false),
            // The others are asked as they are anywhere else.
            (marked, FakeAgeRange(range: .range(lowest: 13)), .ageGate, false),
            (none, FakeAgeRange(range: .noAnswer), .ageGate, false)
        ]
        for ((status, group), apple, screen, canWrite) in cases {
            let name = "\(status) \(group ?? "-") \(String(describing: apple.dutiesAnswer)) \(apple.rangeAnswer)"
            let account = try makeAccount(status: status, group: group, apple: apple)
            await account.load()
            await answered(by: apple, in: account)
            XCTAssertEqual(account.screen, screen, name)
            XCTAssertEqual(account.store.canPerformUserWrites, canWrite, name)
            XCTAssertEqual(account.server.sent, [], name)

            let next = account.nextLaunch(ageCheck: AgeCheckModel(apple: FakeAgeRange(), store: account.mark))
            await next.load(asksApple: false)
            let isClosed = screen == .noAccountHere || screen == .whoseAccount
            XCTAssertEqual(next.screen, isClosed ? .askingApple : screen, "\(name), at the next launch")
            await next.askAboutLimit()
            XCTAssertEqual(next.screen, screen, "\(name), once Apple gave no answer")
            XCTAssertEqual(account.server.sent, [], name)
        }
    }

    /// The app opens at once, whatever Apple is doing: the tabs are there and can save while its answer is still out. The
    /// answer counts when it comes.
    func testTheAppOpensWhileAppleIsSilent() async throws {
        for (holdsDuties, holdsRange) in [(true, false), (false, true)] {
            let apple = FakeAgeRange(range: .range(lowest: 16))
            let hold = CancellableGate()
            if holdsDuties { apple.holdsDuties = hold }
            if holdsRange { apple.holdsRange = hold }
            let account = try makeAccount(status: "attested_adult", apple: apple)
            account.store.ageCheck.appBecameActive()
            await account.load()
            XCTAssertEqual(account.screen, .tabs)
            XCTAssertTrue(account.store.canPerformUserWrites)
            XCTAssertEqual(apple.dutiesAsked, 1, "precondition: Apple has been asked")

            hold.open()
            await answered(by: apple, in: account)
            XCTAssertEqual(account.screen, .whoseAccount)
        }
    }

    /// Apple's question waits while the launch may still bring one of the app's own, and while one is up.
    func testTheRootHoldsApplesQuestion() async throws {
        let account = try makeAccount(status: "unknown", apple: FakeAgeRange())
        await account.load()
        XCTAssertEqual(account.screen, .ageGate)
        XCTAssertTrue(account.gate.holdsApplesQuestion)
        var answered = account.gate
        answered.isAgeQuestionAnswered = true
        XCTAssertFalse(answered.holdsApplesQuestion, "Apple's comes right after the answer")
        let next = account.nextLaunch(ageCheck: AgeCheckModel(apple: FakeAgeRange(), store: account.mark))
        next.showSavedCopy()
        XCTAssertEqual(next.screen, .tabs, "precondition: from the copy")
        XCTAssertTrue(next.gate.holdsApplesQuestion, "the server may have no age answer")

        let adult = try makeAccount(status: "attested_adult", apple: FakeAgeRange())
        await adult.load()
        XCTAssertFalse(adult.gate.holdsApplesQuestion)
        for screen in [SignedInGate.Screen.locationSetup, .whoseAccount, .newVotesCount, .loading] {
            var gate = adult.gate
            switch screen {
            case .locationSetup: gate.isCompletingLocationSetup = true
            case .whoseAccount: gate.isStoppedByAgeCheck = true
            case .newVotesCount: gate.showsNewVotesCount = true
            default: gate.hasRefreshedOnce = false
            }
            XCTAssertEqual(gate.screen, screen, "precondition")
            XCTAssertTrue(gate.holdsApplesQuestion, "\(screen)")
        }

        // Under 13 stands against any account, so Apple is asked while the server's answer is still out. 13 to 17 stands
        // against some, so there the server's comes first. A deleted account is closed either way.
        var limited = adult.gate
        limited.limitMayBeOver = true
        limited.isStoppedByAgeCheck = true
        limited.isReadingAge = true
        XCTAssertEqual(limited.screen, .loading)
        XCTAssertTrue(limited.holdsApplesQuestion)
        limited.phoneAgeLimit = .readingOnly
        XCTAssertEqual(limited.screen, .askingApple)
        XCTAssertFalse(limited.holdsApplesQuestion)
        limited.isClosedByDeletion = true
        XCTAssertEqual(limited.screen, .ineligible)
        XCTAssertTrue(limited.holdsApplesQuestion)
    }

    /// The age question takes the loading screen's place while Apple's question is pending: Apple's does not come in between,
    /// nor over the age question, and goes ahead once that is answered.
    func testApplesQuestionStaysBackWhileTheAgeQuestionComesUp() throws {
        let apple = FakeAgeRange(range: .range(lowest: 18))
        let account = try makeAccount(status: "unknown", apple: apple)
        let hold = CancellableGate()
        account.server.hold = hold
        APIClient.$current.withValue(account.server.client) {
            let page = host(
                SignedInRoot().environmentObject(signedOutAuth()).environmentObject(account.store),
                showing: "Billboard"
            )
            defer { page.close() }
            Task { await account.load() }
            account.store.ageCheck.appBecameActive()
            page.run(0.5)
            XCTAssertEqual(apple.dutiesAsked, 1)
            XCTAssertEqual(apple.rangesAsked, 0, "the account may be asked its age")

            hold.open()
            XCTAssertTrue(page.run(until: { page.text().contains(AgeQuestionCopy.title) }), page.text())
            page.run(0.5)
            XCTAssertEqual(apple.rangesAsked, 0, "it is being asked")
            XCTAssertTrue(page.activate("18 or older"), page.text())
            XCTAssertTrue(page.activate("Continue"), page.text())
            XCTAssertTrue(page.run(until: { apple.rangesAsked == 1 }))
        }
    }

    /// This phone's copy says 18 or older, but the account became one for ages 13 to 17 on another phone: nobody is asked
    /// who it is for while the server's answer is on its way.
    func testWhoseAccountWaitsForTheServersAnswer() async throws {
        let first = try makeAccount(status: "attested_adult", limit: .votesNotCounted)
        await first.load()
        XCTAssertEqual(first.screen, .whoseAccount)
        first.server.store(status: "self_reported_under18", group: "13_17")
        let apple = FakeAgeRange()
        let next = first.nextLaunch(ageCheck: AgeCheckModel(apple: apple, store: first.mark))
        next.showSavedCopy()
        XCTAssertEqual(next.screen, .loading)
        await next.load()
        XCTAssertEqual(next.screen, .tabs)
        XCTAssertTrue(next.store.canPerformUserWrites)
        XCTAssertEqual(apple.dutiesAsked, 0, "nor is Apple asked: the limit is in nobody's way")
    }

    // MARK: - Asking Apple again

    /// Each account on a phone with an earlier launch's limit against what Apple says now. Until it has answered nothing
    /// says that the account can't be used here, and nothing is saved from the phone. No answer leaves the screen of before.
    func testAppleIsAskedAgainBeforeAScreenCloses() async throws {
        typealias Screen = SignedInGate.Screen
        let adult = ("attested_adult", nil as String?), teen = ("self_reported_under18", "13_17" as String?)
        let marked = ("self_reported_under18", nil as String?), none = ("unknown", nil as String?)
        let cases: [((String, String?), PhoneAgeLimit, FakeAgeRange, Screen, Bool)] = [
            (adult, .votesNotCounted, FakeAgeRange(range: .range(lowest: 18)), .tabs, true),
            (adult, .votesNotCounted, FakeAgeRange(duties: []), .tabs, true),
            (adult, .votesNotCounted, FakeAgeRange(range: .range(lowest: 16)), .whoseAccount, false),
            (adult, .votesNotCounted, FakeAgeRange(range: .noAnswer), .whoseAccount, false),
            (adult, .votesNotCounted, FakeAgeRange(duties: nil), .whoseAccount, false),
            (adult, .readingOnly, FakeAgeRange(range: .range(lowest: 18)), .tabs, true),
            (adult, .readingOnly, FakeAgeRange(range: .range(lowest: 13)), .whoseAccount, false),
            (adult, .readingOnly, FakeAgeRange(range: .noAnswer), .noAccountHere, false),
            (teen, .readingOnly, FakeAgeRange(range: .range(lowest: 13)), .tabs, true),
            (teen, .readingOnly, FakeAgeRange(range: .range(lowest: nil)), .noAccountHere, false),
            (marked, .readingOnly, FakeAgeRange(range: .range(lowest: 13)), .ageGate, false),
            (none, .readingOnly, FakeAgeRange(range: .range(lowest: 13)), .ageGate, false)
        ]
        for ((status, group), limit, apple, screen, canWrite) in cases {
            let name = "\(status) \(group ?? "-") \(limit) \(String(describing: apple.dutiesAnswer)) \(apple.rangeAnswer)"
            let hold = CancellableGate()
            apple.holdsDuties = hold
            let account = try makeAccount(status: status, group: group, limit: limit, apple: apple)
            await account.load(asksApple: false)
            XCTAssertEqual(account.screen, .askingApple, name)
            XCTAssertFalse(account.gate.holdsApplesQuestion, "nothing else is asked meanwhile")
            let asked = Task { await account.askAboutLimit() }
            for _ in 0..<40 { await Task.yield() }
            XCTAssertEqual(apple.dutiesAsked, 1)
            XCTAssertEqual(account.screen, .askingApple, name)
            XCTAssertFalse(account.store.canPerformUserWrites, name)
            let isFollowed = await account.run { await $0.toggleMemberSubscription(manifestId: "K000384").value }
            XCTAssertFalse(isFollowed, name)

            hold.open()
            await asked.value
            XCTAssertEqual(account.screen, screen, name)
            XCTAssertEqual(account.store.canPerformUserWrites, canWrite, name)
            XCTAssertEqual(account.server.sent, [], "\(name): the account is as it was")
            XCTAssertEqual(account.preferences.putCalls, [], name)
        }
    }

    /// On the screen: the loading view stands until Apple has answered, so no closed screen comes up only to go again. That
    /// view is not one of the app's questions, so Apple's comes. An answer that changes nothing brings the closed screen.
    func testNoClosedScreenComesUpBeforeApplesAnswer() throws {
        let cases: [(PhoneAgeLimit, Int?, SignedInGate.Screen, String?)] = [
            (.votesNotCounted, 18, .tabs, nil),
            (.readingOnly, 18, .tabs, nil),
            (.votesNotCounted, 16, .whoseAccount, AgeCheckCopy.whoseAccountTitle),
            (.readingOnly, nil, .noAccountHere, AgeCheckCopy.noAccountTitle)
        ]
        for (limit, lowest, screen, title) in cases {
            let apple = FakeAgeRange(range: .range(lowest: lowest))
            let hold = CancellableGate()
            apple.holdsRange = hold
            let account = try loadedAccount(status: "attested_adult", limit: limit, apple: apple, asksApple: false)
            // The next launch, so that this phone's copy shows first.
            let next = account.nextLaunch(ageCheck: AgeCheckModel(apple: apple, store: account.mark))
            var screens: [SignedInGate.Screen] = []
            APIClient.$current.withValue(next.server.client) {
                let page = host(
                    SignedInRoot { screens.append($0) }
                        .environmentObject(signedOutAuth())
                        .environmentObject(next.store),
                    showing: "Billboard"
                )
                defer { page.close() }
                next.store.ageCheck.appBecameActive()
                Task { await next.load(asksApple: false) }
                XCTAssertTrue(page.run(until: { apple.rangesAsked == 1 }), page.text())
                page.run(0.5)
                XCTAssertEqual(next.screen, .askingApple)
                XCTAssertFalse(page.text().contains(AgeCheckCopy.signOutTitle), page.text())

                hold.open()
                XCTAssertTrue(page.run(until: { next.screen == screen }), "\(next.screen)")
                page.run(0.3)
                if let title { XCTAssertTrue(page.text().contains(title), page.text()) }
                XCTAssertEqual(screens.filter { $0 != .loading }, [.askingApple, screen], "\(limit) \(String(describing: lowest))")
                XCTAssertEqual(apple.rangesAsked, 1)
            }
        }
    }

    /// Nobody signed in means nothing to ask. Apple is asked when someone signs in to an account the limit stands against,
    /// however long the app has been open, and once: the next sign-in finds the screen at once.
    func testSigningInAsksApple() throws {
        let apple = FakeAgeRange(range: .noAnswer)
        let account = try makeAccount(status: "attested_adult", limit: .votesNotCounted, apple: apple)
        APIClient.$current.withValue(account.server.client) {
            let page = host(
                SignedInRoot().environmentObject(signedOutAuth()).environmentObject(account.store),
                showing: "Billboard"
            )
            defer { page.close() }
            account.store.ageCheck.appBecameActive()
            page.run(0.3)
            XCTAssertEqual(apple.dutiesAsked, 0)

            for signIn in 1...2 {
                Task { await account.load(asksApple: false) }
                XCTAssertTrue(page.run(until: { page.text().contains(AgeCheckCopy.whoseAccountTitle) }), page.text())
                XCTAssertEqual(apple.rangesAsked, 1, "sign-in \(signIn)")
                account.store.clearForSignOut()
                XCTAssertTrue(page.run(until: { !page.text().contains(AgeCheckCopy.whoseAccountTitle) }), page.text())
            }
        }
    }

    /// The real root, signed out, tells the check when the app leaves the front and when it is back.
    func testTheRootSaysWhenTheAppIsInFront() throws {
        let apple = FakeAgeRange(range: .range(lowest: 18))
        let user = try store(limit: .votesNotCounted, apple: apple)
        let phase = ScenePhaseBox()
        let page = host(
            RootInPhase(phase: phase).environmentObject(signedOutAuth()).environmentObject(user),
            showing: "Sign in"
        )
        defer { page.close() }
        for away in [ScenePhase.inactive, .background] {
            phase.value = away
            page.run(0.2)
        }
        Task { await user.ageCheck.askAboutLimit() }
        page.run(0.3)
        XCTAssertEqual(apple.dutiesAsked, 0)
        phase.value = .active
        XCTAssertTrue(page.run(until: { user.phoneAgeLimit == nil }))
        XCTAssertEqual(apple.rangesAsked, 1)
    }

    /// Within the 12 months the screen shows at once, as before, and Settings names the day that counts from the launch's
    /// question: the same one for both.
    func testSettingsCountsFromTheLaunchsQuestion() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let apple = FakeAgeRange(range: .range(lowest: 13))
        let account = try loadedAccount(status: "self_reported_under18", group: "13_17", limit: .readingOnly, apple: apple)
        XCTAssertEqual(account.screen, .tabs, "13 by now")
        let day = try XCTUnwrap(account.store.ageCheck.askAgainAfter)
        try APIClient.$current.withValue(account.server.client) {
            let page = host(
                NavigationStack { YourAgeView() }.environmentObject(account.store),
                showing: YourAgeCopy.text(for: .ages13To17),
                height: 844,
                scene: scene
            )
            defer { page.close() }
            try tap("I'm 18 or older", in: open(YourAgeCopy.change(from: .ages13To17).question, from: "yourAge.change", on: page))
            let notice = try alert(YourAgeCopy.stillAges13To17Title, on: page)
            XCTAssertEqual(notice.message, YourAgeCopy.stillAges13To17Text(askAgainAfter: day))
            try tap("OK", in: notice)
        }
        XCTAssertEqual(apple.rangesAsked, 1)
        XCTAssertEqual(account.server.sent, [])

        account.server.store(status: "attested_adult")
        let next = account.nextLaunch(ageCheck: AgeCheckModel(apple: apple, store: account.mark))
        let loaded = expectation(description: "the refresh ended")
        Task {
            await next.load(asksApple: false)
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        XCTAssertEqual(next.screen, .whoseAccount)
    }

    /// An "18 or older" from a sign-up that still waits is not sent from a phone where Apple says 13 to 17: the person is
    /// asked who the account is for, and their answer takes its place.
    func testAWaitingAdultAnswerIsNotSentWhereAppleSaysYounger() async throws {
        let account = try makeAccount(status: "unknown", limit: .votesNotCounted)
        account.answers.save(.adult, email: account.email)
        await account.load()
        XCTAssertEqual(account.screen, .whoseAccount)
        let isSaved = await account.saveWaitingAnswer()
        XCTAssertFalse(isSaved)
        XCTAssertEqual(account.server.sent, [])

        try await account.submit(.ages13To17)
        account.store.clearSavedAgeAnswer()
        XCTAssertEqual(account.server.sent, [Self.ages13To17Body])
        XCTAssertEqual(account.screen, .tabs)
        XCTAssertNil(account.answers.waitingAnswer(email: account.email))

        let grown = try makeAccount(status: "unknown", limit: .votesNotCounted, apple: FakeAgeRange(range: .range(lowest: 18)))
        grown.answers.save(.adult, email: grown.email)
        await grown.load()
        XCTAssertEqual(grown.screen, .tabs)
        let isSent = await grown.saveWaitingAnswer()
        XCTAssertTrue(isSent, "Apple says 18 now")
        XCTAssertEqual(grown.store.ageGroup, .adult)
    }

    /// No vote leaves this phone while the check stands against the account, not even one that failed earlier.
    func testAnUnsavedVoteWaits() async throws {
        for limit in [PhoneAgeLimit.votesNotCounted, .readingOnly] {
            let votes = FakeBillVotesService()
            let (billsStore, voteStore, scope) = await makeCompanionStore(bills: [companionTestBill("BILLS-119hr1")], groups: [], votes: votes)
            votes.setFeedbackError = URLError(.notConnectedToInternet)
            let bill = try XCTUnwrap(billsStore.bills.first)
            _ = await billsStore.submitVote(billID: bill.id, vote: .yea, watch: nil)?.value
            votes.setFeedbackError = nil
            votes.batchResult = .success(["BILLS-119hr1": .notVoted])
            XCTAssertEqual(votes.setFeedbackCalls.count, 1, "precondition")

            let account = try makeAccount(status: "attested_adult", limit: limit)
            await account.load()
            billsStore.connect(userStore: account.store)
            let sent = await billsStore.resendUnsavedVotesOnce()
            XCTAssertEqual(sent, [:])
            XCTAssertEqual(votes.setFeedbackCalls.count, 1, "\(limit)")
            await settleBillsCache(scope: scope)
            withExtendedLifetime(voteStore) {}
        }
    }

    /// "Your new votes count in results" doesn't come back after the account became one for ages 13 to 17.
    func testNewVotesDontCountAfterAll() async throws {
        let account = try makeAccount(status: "self_reported_under18", apple: FakeAgeRange())
        await account.load()
        try await account.answer(.adult)
        XCTAssertEqual(account.screen, .newVotesCount, "precondition")
        try await account.submit(.ages13To17)
        XCTAssertEqual(account.screen, .tabs)
    }

    // MARK: - Who is this account for?

    /// "I'm 13 to 17" changes nothing until it is confirmed for the account that is named. What is then sent is what the age
    /// question sends, with nothing about Apple. An answer that can't be sent says why and leaves the account as it was.
    func testTheAccountChangesOnlyOnceConfirmed() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let account = try loadedAccount(status: "attested_adult", limit: .votesNotCounted)
        var signOuts = 0
        try APIClient.$current.withValue(account.server.client) {
            let page = host(
                NavigationStack { WhoseAccountView { signOuts += 1 } }.environmentObject(account.store),
                showing: AgeCheckCopy.whoseAccountTitle,
                height: 844,
                scene: scene
            )
            defer { page.close() }

            let warning = try open(AgeCheckCopy.confirmTitle, from: "whoseAccount.ages13To17", on: page)
            XCTAssertEqual(warning.message, AgeCheckCopy.confirmText(email: account.email))
            XCTAssertEqual(Set(warning.actions.map(\.title)), ["I'm 13 to 17", "Cancel"])
            XCTAssertEqual(warning.actions.first { $0.title == "Cancel" }?.style, .cancel)
            try tap("Cancel", in: warning)
            page.run(0.3)
            XCTAssertEqual(account.server.sent, [])
            XCTAssertEqual(account.store.ageGroup, .adult)

            account.server.isOffline = true
            try tap("I'm 13 to 17", in: open(AgeCheckCopy.confirmTitle, from: "whoseAccount.ages13To17", on: page))
            XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "whoseAccount.error") == AuthErrorMessages.network }), page.text())
            XCTAssertEqual(account.store.ageGroup, .adult)
            XCTAssertEqual(account.screen, .whoseAccount)

            account.server.isOffline = false
            try tap("I'm 13 to 17", in: open(AgeCheckCopy.confirmTitle, from: "whoseAccount.ages13To17", on: page))
            XCTAssertTrue(page.run(until: { account.store.ageGroup == .ages13To17 }), page.text())
            XCTAssertEqual(account.server.sent, [Self.ages13To17Body])
            XCTAssertEqual(account.screen, .tabs)
            XCTAssertEqual(signOuts, 0)
        }
    }

    /// An answer that can't be sent says so where the person can see it, also at the largest text size, where the screen is
    /// more than twice as long as the phone.
    func testAFailedAnswerIsInView() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for size in [DynamicTypeSize.large, .accessibility5] {
            let account = try loadedAccount(status: "attested_adult", limit: .votesNotCounted)
            account.server.isOffline = true
            try APIClient.$current.withValue(account.server.client) {
                let page = host(
                    NavigationStack { WhoseAccountView {} }.environmentObject(account.store).environment(\.dynamicTypeSize, size),
                    showing: AgeCheckCopy.whoseAccountTitle,
                    height: 844,
                    scene: scene
                )
                defer { page.close() }
                try tap("I'm 13 to 17", in: open(AgeCheckCopy.confirmTitle, from: "whoseAccount.ages13To17", on: page))
                XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "whoseAccount.error") != nil }), page.text())
                page.run(0.5)
                let line = try XCTUnwrap(page.frame(ofIdentifier: "whoseAccount.error"))
                XCTAssertGreaterThanOrEqual(line.minY, 0, "\(size)")
                XCTAssertLessThanOrEqual(line.maxY, 844, "\(size)")
                let signOut = try XCTUnwrap(page.frame(ofIdentifier: "whoseAccount.signOut"))
                XCTAssertLessThan(line.maxY, signOut.minY, "\(size): it is about the choice above it")
            }
        }
    }

    /// Sign out, on either screen, only signs out: nothing is sent about the account, and it is the same afterwards.
    func testSigningOutChangesNothingInTheAccount() throws {
        for (limit, button) in [(PhoneAgeLimit.votesNotCounted, "Sign out"), (.readingOnly, "Sign out and read bills")] {
            let account = try loadedAccount(status: "attested_adult", limit: limit)
            var signOuts = 0
            let view = limit == .votesNotCounted
                ? AnyView(WhoseAccountView { signOuts += 1 })
                : AnyView(NoAccountHereView { signOuts += 1 })
            APIClient.$current.withValue(account.server.client) {
                let page = host(NavigationStack { view }.environmentObject(account.store), showing: button)
                defer { page.close() }
                XCTAssertTrue(page.activate(button), page.text())
                XCTAssertTrue(page.run(until: { signOuts == 1 }), page.text())
            }
            account.store.clearForSignOut()
            XCTAssertEqual(account.server.sent, [])
            XCTAssertEqual(account.mark.load().limit, limit, "it is about the phone, so it stays")

            let elsewhere = try loadedAccount(status: "attested_adult", server: account.server)
            XCTAssertEqual(elsewhere.screen, .tabs)
            XCTAssertEqual(elsewhere.store.ageGroup, .adult)
            XCTAssertTrue(elsewhere.store.canPerformUserWrites)
        }
    }

    /// The two screens over the tabs, as VoiceOver reads them: a title, the words, and each choice before what it does.
    func testVoiceOverReadsTheScreensInOrder() throws {
        let account = try loadedAccount(status: "attested_adult", limit: .votesNotCounted)
        let screens: [(AnyView, [String])] = [
            (AnyView(WhoseAccountView {}), [
                AgeCheckCopy.whoseAccountTitle, AgeCheckCopy.whoseAccountText, "I'm 13 to 17", AgeCheckCopy.ages13To17Note,
                "Sign out", AgeCheckCopy.signOutNote
            ]),
            (AnyView(NoAccountHereView {}), [
                AgeCheckCopy.noAccountTitle, AgeCheckCopy.noAccountText, AgeCheckCopy.noAccountChoice, "Delete account and data",
                "Sign out and read bills"
            ]),
            (AnyView(Ages13To17HereSection(onContinue: {}, onNotNow: {})), [
                AgeCheckCopy.ages13To17Title, AgeCheckCopy.ages13To17Text, "Continue", "Not now"
            ])
        ]
        for (view, expected) in screens {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let page = host(
                    NavigationStack { view }.environmentObject(account.store).environment(\.dynamicTypeSize, size),
                    showing: expected[0],
                    height: 3000
                )
                defer { page.close() }
                let said = page.strings().filter(expected.contains)
                XCTAssertEqual(said, expected, "\(size)")
                XCTAssertEqual(page.traits(of: expected[0])?.contains(.header), true, expected[0])
                var below: CGFloat = 0
                for words in expected {
                    let frame = try XCTUnwrap(page.frame(of: words), words)
                    XCTAssertGreaterThanOrEqual(frame.minY, below - 0.5, "\(size): \(words) runs into the line above")
                    XCTAssertLessThanOrEqual(frame.maxX, 390, "\(size): \(words)")
                    below = frame.maxY
                    if page.traits(of: words)?.contains(.button) == true {
                        XCTAssertGreaterThanOrEqual(frame.height, 44, "\(size): \(words)")
                    }
                }
            }
        }
    }

    // MARK: - Create account

    /// 18 or older where Apple says 13 to 17: Apple is asked again, and one screen says what the account will be. Nothing is
    /// registered or sent before Continue, which goes on as the person's own 13 to 17 does.
    func testAnAdultAnswerOnAPhoneFor13To17() throws {
        let apple = FakeAgeRange(range: .range(lowest: 16))
        let appAttest = FakeAppAttestManager()
        let transport = RecordingTransport()
        try APIClient.$current.withValue(transport.client) {
            let user = try store(limit: .votesNotCounted, apple: apple)
            let page = signUpHost(user, appAttest: appAttest)
            defer { page.close() }
            XCTAssertTrue(page.activate("18 or older"), page.text())
            XCTAssertTrue(page.activate("Continue"), page.text())
            XCTAssertTrue(page.run(until: { page.text().contains(AgeCheckCopy.ages13To17Text) }), page.text())
            XCTAssertEqual(apple.awaited, [true])
            XCTAssertEqual(appAttest.prepareCount, 0)
            XCTAssertNil(page.label(ofIdentifier: "signup.email"))

            XCTAssertTrue(page.activate("Continue"), page.text())
            XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "signup.email") != nil }), page.text())
            XCTAssertTrue(page.text().contains(AgeQuestionCopy.ages13To17Note), page.text())
            XCTAssertFalse(page.text().contains("Apple"), page.text())
            XCTAssertTrue(page.run(until: { appAttest.prepareCount == 1 }))
            XCTAssertEqual(apple.rangesAsked, 1)
        }
        // The app that hosts the tests may be signed in, and what it loads for its own screens meanwhile is recorded too.
        let paths = transport.requests.map(\.path)
        XCTAssertFalse(paths.contains("adult-attestation"), "\(paths)")
    }

    /// Not now goes back to where Create account was opened, with no account and nothing kept of the answer.
    func testNotNowStops() throws {
        let user = try store(limit: .votesNotCounted, apple: FakeAgeRange(range: .range(lowest: 16)))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let page = host(
            NavigationStack {
                NavigationLink("Open") { CreateAccountView(step: .ages13To17Here, ageChoice: .adult, phoneAgeMark: PhoneAgeMarkStore(directory: nil)) }
            }
            .environmentObject(signedOutAuth())
            .environmentObject(user),
            showing: "Open",
            height: 844,
            scene: scene
        )
        defer { page.close() }
        XCTAssertTrue(page.activate("Open"), page.text())
        XCTAssertTrue(page.run(untilSettled: { page.text().contains(AgeCheckCopy.ages13To17Title) }), page.text())
        XCTAssertTrue(page.activate("Not now"), page.text())
        XCTAssertTrue(page.run(untilSettled: { page.navigationController?.viewControllers.count == 1 }), page.text())
    }

    /// Everyone else goes straight to the form: 13 to 17 on that phone without asking Apple again, and 18 or older where
    /// Apple says 18, says that no law applies, or gives no answer.
    func testWhoGoesStraightToTheForm() throws {
        let cases: [(AgeChoice, PhoneAgeLimit?, FakeAgeRange, Int)] = [
            (.ages13To17, .votesNotCounted, FakeAgeRange(range: .range(lowest: 13)), 0),
            (.adult, .votesNotCounted, FakeAgeRange(range: .range(lowest: 18)), 1),
            (.adult, .votesNotCounted, FakeAgeRange(duties: []), 0),
            (.adult, nil, FakeAgeRange(duties: []), 0),
            (.adult, nil, FakeAgeRange(duties: nil), 0),
            (.adult, nil, FakeAgeRange(range: .noAnswer), 1),
            (.adult, nil, FakeAgeRange(range: .range(lowest: 18)), 1)
        ]
        for (choice, limit, apple, ranges) in cases {
            let user = try store(limit: limit, apple: apple)
            if limit == nil { user.ageCheck.appBecameActive() }
            let page = signUpHost(user)
            defer { page.close() }
            XCTAssertTrue(page.activate(choice.title), page.text())
            XCTAssertTrue(page.activate("Continue"), page.text())
            XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "signup.email") != nil }), "\(choice) \(page.text())")
            XCTAssertEqual(page.text().contains(AgeQuestionCopy.ages13To17Note), choice == .ages13To17)
            XCTAssertEqual(apple.rangesAsked, ranges, "\(choice)")
        }
    }

    /// The launch's own question to Apple stays back while the age question is on the screen, and comes once that is
    /// answered. Continue says that it is checking, and uses the answer.
    func testTheTwoQuestionsNeverShowAtOnce() throws {
        for (lowest, title) in [(16, AgeCheckCopy.ages13To17Title), (nil, AgeQuestionCopy.underThirteenTitle)] as [(Int?, String)] {
            let apple = FakeAgeRange(range: .range(lowest: lowest))
            let hold = CancellableGate()
            apple.holdsRange = hold
            let user = try store(limit: nil, apple: apple)
            let page = signUpHost(user)
            defer { page.close() }
            user.ageCheck.appBecameActive()
            page.run(0.5)
            XCTAssertEqual(apple.dutiesAsked, 1)
            XCTAssertEqual(apple.rangesAsked, 0, "the age question is up")

            XCTAssertTrue(page.activate("18 or older"), page.text())
            page.run(0.3)
            XCTAssertEqual(apple.rangesAsked, 0, "a choice alone is not an answer")
            XCTAssertTrue(page.activate("Continue"), page.text())
            XCTAssertTrue(page.run(until: { apple.rangesAsked == 1 }))
            XCTAssertEqual(page.label(ofIdentifier: "age.continue"), "Checking…")
            XCTAssertNil(page.label(ofIdentifier: "signup.email"))
            hold.open()
            XCTAssertTrue(page.run(until: { page.text().contains(title) }), page.text())
            XCTAssertNil(page.label(ofIdentifier: "signup.email"))
        }
    }

    /// Where Apple says under 13 Create account is closed, and asks no age. It asks Apple again each time, because children
    /// turn 13, and opens when the answer has changed.
    func testCreateAccountIsClosedWhereAppleSaysUnder13() throws {
        let apple = FakeAgeRange(range: .range(lowest: nil))
        let user = try store(limit: .readingOnly, apple: apple)
        var opened = 0
        let page = signUpHost(user, showing: AgeQuestionCopy.underThirteenTitle, onReadBills: { opened += 1 })
        XCTAssertTrue(page.run(until: { apple.rangesAsked == 1 }))
        page.run(0.3)
        XCTAssertTrue(page.text().contains(AgeCheckCopy.underThirteenText), page.text())
        XCTAssertFalse(page.text().contains(AgeQuestionCopy.title), page.text())
        XCTAssertTrue(page.activate("Read bills"), page.text())
        XCTAssertEqual(opened, 1)
        page.close()

        apple.rangeAnswer = .range(lowest: 13)
        let later = signUpHost(user, showing: AgeQuestionCopy.title)
        defer { later.close() }
        XCTAssertEqual(apple.rangesAsked, 2)
        XCTAssertEqual(user.phoneAgeLimit, .votesNotCounted)
    }

    /// The form can open without the question, after a sign-up that expired. Create account stops there too, before
    /// anything is sent.
    func testTheFormStopsWhereAppleSaysYounger() throws {
        let user = try store(limit: .votesNotCounted, apple: FakeAgeRange(range: .range(lowest: 16)))
        let page = host(
            NavigationStack {
                CreateAccountView(
                    step: .enterDetails, ageChoice: .adult, email: "jordan@example.com", password: "Passw0rd!", confirmPassword: "Passw0rd!",
                    phoneAgeMark: PhoneAgeMarkStore(directory: nil)
                )
            }
            .environmentObject(signedOutAuth(StalledAppAttest()))
            .environmentObject(user),
            showing: "Create your account",
            height: 1600
        )
        defer { page.close() }
        XCTAssertTrue(page.activate(identifier: "signup.submit"), page.text())
        XCTAssertTrue(page.run(until: { page.text().contains(AgeCheckCopy.ages13To17Title) }), page.text())
    }

    // MARK: - The age question for an account that exists

    /// 18 or older where Apple says 13 to 17 is not sent. The account goes on as one for ages 13 to 17 if the person says
    /// so, and Not now goes back to a question with nothing picked. The votes of an account with no answer are in results,
    /// so Continue asks once more, for the account named, before they leave. Those of one marked as under 18 are out already.
    func testTheAccountsQuestionOnAPhoneFor13To17() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (status, hasCountedVotes) in [("unknown", true), ("self_reported_under18", false)] {
            let apple = FakeAgeRange(range: .range(lowest: 16))
            let account = try loadedAccount(status: status, limit: .votesNotCounted, apple: apple)
            try APIClient.$current.withValue(account.server.client) {
                let page = host(
                    NavigationStack { AgeQuestionGateView() }.environmentObject(signedOutAuth()).environmentObject(account.store),
                    showing: AgeQuestionCopy.title,
                    height: 844,
                    scene: scene
                )
                defer { page.close() }
                for tries in 1...2 {
                    XCTAssertTrue(page.activate("18 or older"), page.text())
                    XCTAssertTrue(page.activate("Continue"), page.text())
                    XCTAssertTrue(page.run(until: { page.text().contains(AgeCheckCopy.ages13To17Title) }), page.text())
                    XCTAssertEqual(account.server.sent, [])
                    XCTAssertEqual(apple.rangesAsked, 1, "asked again once in 12 months")
                    guard tries == 1 else { break }
                    XCTAssertTrue(page.activate("Not now"), page.text())
                    XCTAssertTrue(page.run(until: { page.text().contains(AgeQuestionCopy.title) }), page.text())
                    XCTAssertEqual(page.traits(of: "18 or older")?.contains(.selected), false)
                }
                if hasCountedVotes {
                    let warning = try open(AgeCheckCopy.confirmTitle, from: "ages13To17Here.continue", on: page)
                    XCTAssertEqual(warning.message, AgeCheckCopy.confirmText(email: account.email))
                    try tap("Cancel", in: warning)
                    page.run(0.3)
                    XCTAssertEqual(account.server.sent, [])
                    XCTAssertNil(account.store.ageGroup)
                    XCTAssertTrue(page.text().contains(AgeCheckCopy.ages13To17Title), page.text())
                    try tap("I'm 13 to 17", in: open(AgeCheckCopy.confirmTitle, from: "ages13To17Here.continue", on: page))
                } else {
                    XCTAssertTrue(page.activate("Continue"), page.text())
                }
                XCTAssertTrue(page.run(until: { account.store.ageGroup == .ages13To17 }), page.text())
                XCTAssertEqual(account.server.sent, [Self.ages13To17Body])
                XCTAssertEqual(account.screen, .tabs)
            }
        }
    }

    // MARK: - Settings, Your age

    /// 18 or older in Settings where Apple still says 13 to 17: nothing is sent, and a notice names the day Apple can be
    /// asked again. Until then it is not asked. Without an answer from Apple the page says so, and it can be tried again.
    func testAChangeToAdultFollowsApplesAnswer() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let apple = FakeAgeRange(range: .noAnswer)
        let account = try loadedAccount(status: "self_reported_under18", group: "13_17", limit: .votesNotCounted, apple: apple)
        let question = YourAgeCopy.change(from: .ages13To17).question
        try APIClient.$current.withValue(account.server.client) {
            let page = host(
                NavigationStack { YourAgeView() }.environmentObject(account.store),
                showing: YourAgeCopy.text(for: .ages13To17),
                height: 844,
                scene: scene
            )
            defer { page.close() }
            try tap("I'm 18 or older", in: open(question, from: "yourAge.change", on: page))
            XCTAssertTrue(page.run(until: { page.text().contains(AuthErrorMessages.generic) }), page.text())
            XCTAssertEqual(apple.rangesAsked, 1)

            apple.rangeAnswer = .range(lowest: 16)
            for _ in 1...2 {
                try tap("I'm 18 or older", in: open(question, from: "yourAge.change", on: page))
                let notice = try alert(YourAgeCopy.stillAges13To17Title, on: page)
                let day = try XCTUnwrap(account.store.ageCheck.askAgainAfter)
                XCTAssertEqual(notice.message, YourAgeCopy.stillAges13To17Text(askAgainAfter: day))
                XCTAssertEqual(notice.actions.map(\.title), ["OK"])
                try tap("OK", in: notice)
                XCTAssertEqual(apple.rangesAsked, 2, "the kept limit decides the second time")
            }
            XCTAssertEqual(account.server.sent, [])
            XCTAssertEqual(account.store.ageGroup, .ages13To17)
        }
    }

    /// Once Apple says 18 the change goes through, and nothing more is said.
    func testAChangeToAdultGoesThroughOnceAppleSays18() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let account = try loadedAccount(
            status: "self_reported_under18", group: "13_17", limit: .votesNotCounted, apple: FakeAgeRange(range: .range(lowest: 18))
        )
        try APIClient.$current.withValue(account.server.client) {
            let page = host(
                NavigationStack { YourAgeView() }.environmentObject(account.store),
                showing: YourAgeCopy.text(for: .ages13To17),
                height: 844,
                scene: scene
            )
            defer { page.close() }
            try tap("I'm 18 or older", in: open(YourAgeCopy.change(from: .ages13To17).question, from: "yourAge.change", on: page))
            XCTAssertTrue(page.run(until: { account.store.ageGroup == .adult }), page.text())
            XCTAssertEqual(account.server.sent, [["isAdult": true, "ageGroup": "18_plus"]])
            XCTAssertNil(account.store.phoneAgeLimit)
        }
    }

    // MARK: - A parent or guardian has to agree

    /// The real root, signed out: the screen stands in place of sign-in, also while someone is on Create account, and
    /// sign-in is back as soon as a parent agrees.
    func testTheRootWaitsForAParent() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let apple = FakeAgeRange(duties: [.ageRange, .parentConsent], range: .range(lowest: 13))
        let user = try store(limit: nil, apple: apple, followsEarlierVersion: true)
        let page = host(
            RootView().environmentObject(signedOutAuth()).environmentObject(user),
            showing: "Create account",
            height: 844,
            scene: scene
        )
        defer { page.close() }
        XCTAssertTrue(page.activate("Create account"), page.text())
        XCTAssertTrue(page.run(untilSettled: { page.text().contains(AgeQuestionCopy.title) }), page.text())
        XCTAssertNil(user.parentConsent, "Apple's question waits for this one")

        XCTAssertTrue(page.activate("13 to 17"), page.text())
        XCTAssertTrue(page.activate("Continue"), page.text())
        user.ageCheck.appBecameActive()
        XCTAssertTrue(page.run(untilSettled: { page.text().contains(AgeCheckCopy.parentTitle) }), page.text())
        XCTAssertNil(page.label(ofIdentifier: "signup.email"))
        XCTAssertFalse(page.text().contains("Sign in"), page.text())
        for account in ["Delete account and data", "Sign out"] {
            XCTAssertFalse(page.text().contains(account), "nobody is signed in: \(page.text())")
        }

        XCTAssertTrue(page.run(until: { apple.isListening }))
        apple.answerAsParent(true)
        XCTAssertTrue(page.run(untilSettled: { page.text().contains("Sign in") }), page.text())
        XCTAssertFalse(page.text().contains(AgeCheckCopy.parentTitle), page.text())
    }

    /// The button asks, and the screen says where that stands, to VoiceOver too. A request that fails says so, and the app
    /// stays closed.
    func testAskingAParent() throws {
        let apple = FakeAgeRange()
        apple.parentRequest = .failed
        let user = try store(limit: .votesNotCounted, apple: apple, consent: .notAsked)
        var said: [String] = []
        let page = host(
            ParentScreen().environmentObject(user).environment(\.announceToVoiceOver, { said.append($0) }),
            showing: AgeCheckCopy.parentTitle
        )
        defer { page.close() }
        XCTAssertTrue(page.activate("Ask a parent or guardian"), page.text())
        XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "parentConsent.error") == AuthErrorMessages.generic }), page.text())
        XCTAssertEqual(user.parentConsent, .notAsked)

        apple.parentRequest = .sent
        XCTAssertTrue(page.activate("Ask a parent or guardian"), page.text())
        XCTAssertTrue(page.run(until: { page.text().contains("Waiting for an answer from a parent or guardian.") }), page.text())
        XCTAssertNil(page.label(ofIdentifier: "parentConsent.error"))
        apple.answerAsParent(false)
        XCTAssertTrue(page.run(until: { page.text().contains("A parent or guardian said no. You can ask again.") }), page.text())
        XCTAssertTrue(page.activate("Ask again"), page.text())
        XCTAssertTrue(page.run(until: { user.parentConsent == .asked }), page.text())
        page.run(0.2)
        XCTAssertEqual(apple.parentRequests.count, 3)
        XCTAssertEqual(said, [
            AuthErrorMessages.generic, "Waiting for an answer from a parent or guardian.",
            "A parent or guardian said no. You can ask again.", "Waiting for an answer from a parent or guardian."
        ])
    }

    /// While the app waits, nothing is saved from this phone: no change, no vote that failed earlier and no waiting age
    /// answer. Afterwards the account is as it was.
    func testNothingIsSavedWhileTheAppWaitsForAParent() async throws {
        let votes = FakeBillVotesService()
        let (billsStore, voteStore, scope) = await makeCompanionStore(bills: [companionTestBill("BILLS-119hr1")], groups: [], votes: votes)
        votes.setFeedbackError = URLError(.notConnectedToInternet)
        let bill = try XCTUnwrap(billsStore.bills.first)
        _ = await billsStore.submitVote(billID: bill.id, vote: .yea, watch: nil)?.value
        votes.setFeedbackError = nil
        votes.batchResult = .success(["BILLS-119hr1": .notVoted])

        let apple = FakeAgeRange()
        let account = try makeAccount(status: "self_reported_under18", group: "13_17", limit: .votesNotCounted, apple: apple, consent: .asked)
        await account.load()
        billsStore.connect(userStore: account.store)
        XCTAssertFalse(account.store.canPerformUserWrites)
        let isFollowed = await account.run { await $0.toggleMemberSubscription(manifestId: "K000384").value }
        XCTAssertFalse(isFollowed)
        XCTAssertEqual(account.preferences.putCalls, [])
        let held = await billsStore.resendUnsavedVotesOnce()
        XCTAssertEqual(held, [:])
        XCTAssertEqual(votes.setFeedbackCalls.count, 1, "only the one that failed")

        let unanswered = try makeAccount(status: "unknown", limit: .votesNotCounted, consent: .asked)
        unanswered.answers.save(.ages13To17, email: unanswered.email)
        await unanswered.load()
        _ = await unanswered.saveWaitingAnswer()
        XCTAssertEqual(unanswered.server.sent, [])
        XCTAssertEqual(unanswered.answers.waitingAnswer(email: unanswered.email)?.group, .ages13To17, "it is still there")

        for _ in 0..<40 { await Task.yield() }
        apple.answerAsParent(true)
        XCTAssertTrue(account.store.canPerformUserWrites)
        XCTAssertEqual(account.screen, .tabs)
        XCTAssertEqual(account.server.sent, [], "the account did not change")
        await settleBillsCache(scope: scope)
        withExtendedLifetime(voteStore) {}
    }

    /// What VoiceOver reads and where a finger can go, before and after asking, signed in and not. Delete account and data
    /// opens that screen, and Sign out only signs out.
    func testTheParentScreensOrderAndChoices() throws {
        let status = [ParentConsent.asked: "Waiting for an answer from a parent or guardian.", .declined: "A parent or guardian said no. You can ask again."]
        for consent in [ParentConsent.notAsked, .asked, .declined] {
            for isSignedIn in [true, false] {
                for size in [DynamicTypeSize.large, .accessibility5] {
                    var signOuts = 0
                    let user = try store(limit: .votesNotCounted, apple: FakeAgeRange(), consent: consent)
                    let page = host(
                        NavigationStack { ParentConsentView(consent: consent, onSignOut: isSignedIn ? { signOuts += 1 } : nil) }
                            .environmentObject(signedOutAuth())
                            .environmentObject(user)
                            .environment(\.dynamicTypeSize, size),
                        showing: AgeCheckCopy.parentTitle,
                        height: 3000
                    )
                    defer { page.close() }
                    let expected = [AgeCheckCopy.parentTitle, AgeCheckCopy.parentText] + [status[consent]].compactMap { $0 }
                        + [consent == .notAsked ? "Ask a parent or guardian" : "Ask again"]
                        + (isSignedIn ? ["Delete account and data", "Sign out"] : [])
                    // The wordmark in the bar aside.
                    XCTAssertEqual(page.strings().filter { $0 != "Billboard" }, expected, "\(consent) \(size)")
                    XCTAssertEqual(page.traits(of: expected[0])?.contains(.header), true)
                    var below: CGFloat = 0
                    for words in expected {
                        let frame = try XCTUnwrap(page.frame(of: words), words)
                        XCTAssertGreaterThanOrEqual(frame.minY, below - 0.5, "\(size): \(words) runs into the line above")
                        XCTAssertLessThanOrEqual(frame.maxX, 390, "\(size): \(words)")
                        below = frame.maxY
                        if page.traits(of: words)?.contains(.button) == true {
                            XCTAssertGreaterThanOrEqual(frame.height, 44, "\(size): \(words)")
                        }
                    }
                    guard isSignedIn, size == .large, consent == .asked else { continue }
                    XCTAssertTrue(page.activate("Sign out"), page.text())
                    XCTAssertTrue(page.run(until: { signOuts == 1 }))
                    XCTAssertEqual(user.parentConsent, .asked, "it is about the phone, so it stays")
                    XCTAssertTrue(page.activate("Delete account and data"), page.text())
                    XCTAssertTrue(page.run(untilSettled: { page.text().contains(DeleteAccountCopy.warning) }), page.text())
                }
            }
        }
    }

    // MARK: - Drawings

    /// Every new screen in light and dark, at the default size and the largest, for review.
    func testTheScreensRender() throws {
        let account = try loadedAccount(status: "attested_adult", limit: .votesNotCounted, email: "jordan@example.com")
        let young = try store(limit: .readingOnly, apple: FakeAgeRange())
        func signUp(_ step: CreateAccountView.Step, _ user: UserStore) -> AnyView {
            AnyView(NavigationStack {
                CreateAccountView(step: step, ageChoice: .adult, phoneAgeMark: PhoneAgeMarkStore(directory: nil), onReadBills: {})
            }.environmentObject(user))
        }
        func parent(_ consent: ParentConsent, errorMessage: String? = nil, onSignOut: (() async -> Void)? = nil) -> AnyView {
            AnyView(NavigationStack {
                ParentConsentView(consent: consent, errorMessage: errorMessage, onSignOut: onSignOut)
            }.environmentObject(young))
        }
        let screens: [(String, AnyView)] = [
            ("sign-up-ages-13-to-17", signUp(.ages13To17Here, account.store)),
            ("sign-up-under-13", signUp(.underThirteenHere, young)),
            ("whose-account", AnyView(NavigationStack { WhoseAccountView {} }.environmentObject(account.store))),
            ("whose-account-error", AnyView(NavigationStack { WhoseAccountView(errorMessage: AuthErrorMessages.network) {} }.environmentObject(account.store))),
            ("no-account-here", AnyView(NavigationStack { NoAccountHereView {} }.environmentObject(young))),
            ("parent-not-asked", parent(.notAsked) {}),
            ("parent-asked", parent(.asked) {}),
            ("parent-said-no", parent(.declined) {}),
            ("parent-signed-out", parent(.notAsked)),
            ("parent-error", parent(.notAsked, errorMessage: AuthErrorMessages.generic) {})
        ]
        for (styleName, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                for (name, view) in screens {
                    let image = UIImage(cgImage: try HostedRender.image(
                        view.environmentObject(signedOutAuth()).environment(\.dynamicTypeSize, size),
                        width: 390,
                        height: size == .large ? 844 : 2000,
                        style: style,
                        scale: 2
                    ))
                    attach(image, name: "\(name)-\(styleName)-\(size == .large ? "default" : "AX5")")
                    XCTAssertGreaterThan(try SnapshotContent.share(of: image), SnapshotContent.minimumShare, "\(name) \(styleName)")
                }
            }
        }
    }

    /// The alerts, over the screens they belong to.
    func testTheAlertsRender() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let adult = try loadedAccount(status: "attested_adult", limit: .votesNotCounted, email: "jordan@example.com")
        let unanswered = try loadedAccount(status: "unknown", limit: .votesNotCounted, email: "jordan@example.com")
        let teen = try loadedAccount(
            status: "self_reported_under18", group: "13_17", limit: .votesNotCounted, apple: FakeAgeRange(range: .range(lowest: 16))
        )
        for (styleName, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            for size in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let suffix = "\(styleName)-\(size == .large ? "default" : "AX5")"
                try APIClient.$current.withValue(teen.server.client) {
                    let confirm = host(
                        NavigationStack { WhoseAccountView {} }.environmentObject(adult.store),
                        showing: AgeCheckCopy.whoseAccountTitle, height: 844, scene: scene
                    )
                    defer { confirm.close() }
                    confirm.window.overrideUserInterfaceStyle = style
                    confirm.window.traitOverrides.preferredContentSizeCategory = size
                    _ = try open(AgeCheckCopy.confirmTitle, from: "whoseAccount.ages13To17", on: confirm)
                    confirm.run(0.6)
                    attach(drawing(of: confirm.window), name: "whose-account-confirm-\(suffix)")

                    let question = host(
                        NavigationStack { AgeQuestionGateView(step: .ages13To17Here) }
                            .environmentObject(signedOutAuth())
                            .environmentObject(unanswered.store),
                        showing: AgeCheckCopy.ages13To17Title, height: 844, scene: scene
                    )
                    defer { question.close() }
                    question.window.overrideUserInterfaceStyle = style
                    question.window.traitOverrides.preferredContentSizeCategory = size
                    _ = try open(AgeCheckCopy.confirmTitle, from: "ages13To17Here.continue", on: question)
                    question.run(0.6)
                    attach(drawing(of: question.window), name: "account-question-confirm-\(suffix)")

                    let settings = host(
                        NavigationStack { YourAgeView() }.environmentObject(teen.store),
                        showing: YourAgeCopy.text(for: .ages13To17), height: 844, scene: scene
                    )
                    defer { settings.close() }
                    settings.window.overrideUserInterfaceStyle = style
                    settings.window.traitOverrides.preferredContentSizeCategory = size
                    try tap("I'm 18 or older", in: open(YourAgeCopy.change(from: .ages13To17).question, from: "yourAge.change", on: settings))
                    _ = try alert(YourAgeCopy.stillAges13To17Title, on: settings)
                    settings.run(0.6)
                    attach(drawing(of: settings.window), name: "settings-apple-still-says-\(suffix)")
                }
            }
        }
    }

    // MARK: - Helpers

    /// What an answer of 13 to 17 sends, whoever or whatever led to it.
    private static let ages13To17Body: NSDictionary = ["isAdult": false, "ageGroup": "13_17"]

    private func signedOutAuth(_ appAttest: any AppAttestManaging = FakeAppAttestManager()) -> AuthManager {
        let auth = AuthManager(appAttest: appAttest)
        auth.cancelSignIn()
        return auth
    }

    private func temporaryMark(limit: PhoneAgeLimit?, consent: ParentConsent? = nil) -> PhoneAgeMarkStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("age-check-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let mark = PhoneAgeMarkStore(directory: directory)
        if let limit { mark.rememberCheck(limit: limit, change: AgeCheckRules.currentChange, askedAgainAt: nil) }
        if let consent { mark.rememberParentConsent(consent) }
        return mark
    }

    /// A signed-out phone's store, checked earlier with this `limit`, on an update that waits for a parent with `consent`.
    private func store(
        limit: PhoneAgeLimit?,
        apple: FakeAgeRange,
        consent: ParentConsent? = nil,
        followsEarlierVersion: Bool = false
    ) throws -> UserStore {
        let mark = temporaryMark(limit: limit, consent: consent)
        return UserStore(
            preferencesService: StaticPreferencesService(items: []),
            congressService: FakeCongressService(),
            phoneAgeMark: mark,
            ageCheck: AgeCheckModel(apple: apple, store: mark, followsEarlierVersion: followsEarlierVersion || consent != nil)
        )
    }

    /// An account with this answer on the server, on a phone checked earlier with this `limit`, and on an update that waits for
    /// a parent with `consent`.
    private func makeAccount(
        status: String,
        group: String? = nil,
        limit: PhoneAgeLimit? = nil,
        apple: FakeAgeRange? = nil,
        server: AgeServer? = nil,
        email: String? = nil,
        consent: ParentConsent? = nil
    ) throws -> AgeTestAccount {
        let suiteName = "age-check-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let userId = "age-check-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            UserDefaults().removePersistentDomain(forName: suiteName)
            UserStore.clearCachedProfile(userId: userId)
            UserDefaults.standard.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
        }
        let accountServer = server ?? AgeServer()
        if server == nil, status != "unknown" { accountServer.store(status: status, group: group) }
        let mark = temporaryMark(limit: limit, consent: consent)
        return AgeTestAccount(
            userId: userId,
            server: accountServer,
            answers: AdultAnswerStore(defaults: defaults),
            mark: mark,
            preferences: StaticPreferencesService(items: []),
            ageCheck: AgeCheckModel(apple: apple ?? FakeAgeRange(), store: mark, followsEarlierVersion: consent != nil),
            email: email
        )
    }

    /// The same once its launch has loaded it, for a test that hosts a view: those run the main run loop, which an async
    /// test holds.
    private func loadedAccount(
        status: String,
        group: String? = nil,
        limit: PhoneAgeLimit? = nil,
        apple: FakeAgeRange? = nil,
        server: AgeServer? = nil,
        email: String? = nil,
        asksApple: Bool = true
    ) throws -> AgeTestAccount {
        let account = try makeAccount(status: status, group: group, limit: limit, apple: apple, server: server, email: email)
        let loaded = expectation(description: "the refresh ended")
        Task { @MainActor in
            await account.load(asksApple: asksApple)
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        return account
    }

    /// Starts the launch's check, if it has not started, and lets it run on to its end.
    private func answered(by apple: FakeAgeRange, in account: AgeTestAccount) async {
        account.store.ageCheck.appBecameActive()
        for _ in 0..<40 { await Task.yield() }
        XCTAssertEqual(apple.dutiesAsked, 1)
    }

    private func signUpHost(
        _ user: UserStore,
        appAttest: FakeAppAttestManager = FakeAppAttestManager(),
        showing words: String = AgeQuestionCopy.title,
        onReadBills: (() -> Void)? = nil
    ) -> AccessibilityTreeText.Host {
        host(
            NavigationStack { CreateAccountView(phoneAgeMark: PhoneAgeMarkStore(directory: nil), onReadBills: onReadBills) }
                .environmentObject(signedOutAuth(appAttest))
                .environmentObject(user),
            showing: words,
            height: 1600
        )
    }

    /// `view` hosted, once `words` are on it.
    private func host(
        _ view: some View,
        showing words: String,
        height: CGFloat = 1200,
        scene: UIWindowScene? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> AccessibilityTreeText.Host {
        let host = AccessibilityTreeText.Host(view, size: CGSize(width: 390, height: height), settle: 0.3, scene: scene)
        XCTAssertTrue(host.run(untilSettled: { host.text().contains(words) }), host.text(), file: file, line: line)
        return host
    }

    /// Taps the page's button for `alert`, once no other alert is up, and returns the alert.
    private func open(_ alert: String, from button: String, on page: AccessibilityTreeText.Host) throws -> UIAlertController {
        XCTAssertTrue(page.run(until: { page.window.rootViewController?.presentedViewController == nil }), "no alert is up")
        XCTAssertTrue(page.activate(identifier: button), page.text())
        return try self.alert(alert, on: page)
    }

    /// The alert titled `title` over `page`, once it is up.
    private func alert(_ title: String, on page: AccessibilityTreeText.Host) throws -> UIAlertController {
        func shown() -> UIAlertController? { page.window.rootViewController?.presentedViewController as? UIAlertController }
        XCTAssertTrue(page.run(until: { shown()?.title == title }), "\(title), not \(shown()?.title ?? "none")")
        return try XCTUnwrap(shown())
    }

    /// Taps a button of `alert`. UIKit runs an action only for a touch, and keeps its handler to itself.
    private func tap(_ title: String, in alert: UIAlertController) throws {
        let action = try XCTUnwrap(alert.actions.first { $0.title == title }, title)
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try XCTUnwrap(action.value(forKey: "handler"))
        alert.dismiss(animated: false)
        unsafeBitCast(handler as AnyObject, to: Handler.self)(action)
    }

    private func drawing(of window: UIWindow) -> UIImage {
        UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    private func attach(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = "apple-age-check-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The scene phase a test gives the root.
private final class ScenePhaseBox: ObservableObject {
    @Published var value: ScenePhase = .active
}

/// The real root in the scene phase of `phase`, as the app's scene hands it on.
private struct RootInPhase: View {
    @ObservedObject var phase: ScenePhaseBox

    var body: some View {
        RootView().environment(\.scenePhase, phase.value)
    }
}

/// The signed-in root as far as Apple's questions go: its own screens for its gate, and its hold (`RootView`, which signs in
/// with the simulator's own session).
private struct SignedInRoot: View {
    @EnvironmentObject private var userStore: UserStore
    @State private var isAgeQuestionAnswered = false
    /// Told of each screen as it comes up.
    private let onScreen: (SignedInGate.Screen) -> Void

    init(onScreen: @escaping (SignedInGate.Screen) -> Void = { _ in }) {
        self.onScreen = onScreen
    }

    var body: some View {
        let gate = SignedInGate(
            userStore: userStore,
            hasStoredAdultAnswer: userStore.unsavedAgeAnswer != nil,
            adultAnswerRetry: .finished,
            isAgeQuestionAnswered: isAgeQuestionAnswered
        )
        SignedInScreens(screen: gate.screen, isAgeQuestionAnswered: $isAgeQuestionAnswered) {}
            .holdsApplesQuestion(userStore.ageCheck, while: gate.holdsApplesQuestion)
            .onChange(of: gate.screen, initial: true) { _, screen in onScreen(screen) }
    }
}

/// The parent's screen as the root shows it: for as long as the store says that the app waits.
private struct ParentScreen: View {
    @EnvironmentObject private var userStore: UserStore

    var body: some View {
        if let consent = userStore.parentConsent {
            NavigationStack { ParentConsentView(consent: consent, onSignOut: nil) }
        }
    }
}

/// Never lets a sign-up past its first step, so that a form that goes on by mistake still sends nothing.
private final class StalledAppAttest: AppAttestManaging {
    func prepareIfNeeded() async {}

    func performProtected<T: Sendable>(
        method: String,
        path: String,
        body: Data?,
        send: @Sendable (_ headers: [String: String]) async throws -> T
    ) async throws -> T {
        throw CancellationError()
    }

    func signUpMetadata(email: String) async -> [String: String] {
        while true { try? await Task.sleep(for: .seconds(3600)) }
    }
}
