import Amplify
import SwiftUI
import UIKit
import XCTest
@testable import Billboard

/// The age question (project decision, 2026-12-23): the first step of Create account, and once for an account with no
/// answer or marked as under 18 by an older app. What is sent and kept is checked against a small stand-in for the
/// server (`AgeServer`).
@MainActor
final class AgeQuestionTests: XCTestCase {
    /// Every screen of the age question, for the render and snapshot tests. They need an `AuthManager` and a `UserStore`.
    static var screens: [(name: String, view: AnyView)] {
        func signUp(_ step: CreateAccountView.Step, _ choice: AgeChoice? = nil, onReadBills: (() -> Void)? = nil) -> AnyView {
            AnyView(NavigationStack {
                CreateAccountView(step: step, ageChoice: choice, phoneAgeMark: PhoneAgeMarkStore(directory: nil), onReadBills: onReadBills)
            })
        }
        return [
            ("age-question", signUp(.age)),
            ("age-question-picked", signUp(.age, .ages13To17)),
            ("age-under-13", signUp(.underThirteen)),
            ("age-under-13-read-bills", signUp(.underThirteen, onReadBills: {})),
            ("age-gate", AnyView(NavigationStack { AgeQuestionGateView() })),
            ("age-gate-error", AnyView(NavigationStack { AgeQuestionGateView(choice: .under13, errorMessage: AuthErrorMessages.network) })),
            ("age-delete-account", AnyView(NavigationStack { AgeQuestionGateView(step: .deleteAccount) })),
            ("age-new-votes-count", AnyView(NavigationStack { NewVotesCountView {} })),
            ("account-ineligible", AnyView(NavigationStack { AccountIneligibleView(deletionStatus: .completed) }))
        ]
    }

    // MARK: - The words

    /// The approved words, character for character.
    func testTheWords() {
        XCTAssertEqual(AgeQuestionCopy.title, "How old are you?")
        XCTAssertEqual(AgeChoice.allCases.map(\.title), ["Under 13", "13 to 17", "18 or older"])
        XCTAssertEqual(AgeQuestionCopy.signUpNote, "We ask everyone who makes an account. We never ask for your birthday.")
        XCTAssertEqual(AgeQuestionCopy.accountNote, "We need this once for your account. We never ask for your birthday.")
        XCTAssertEqual(AgeQuestionCopy.continueTitle, "Continue")
        XCTAssertEqual(AgeQuestionCopy.nothingPickedHint, "Choose one to continue.")
        XCTAssertEqual(
            AgeQuestionCopy.ages13To17Note,
            "This account is for ages 13 to 17. You can vote and build your own civic record. Your votes are saved for you and aren't counted in results."
        )
        XCTAssertEqual(AgeQuestionCopy.changeTitle, "Change")
        XCTAssertEqual(AgeQuestionCopy.underThirteenTitle, "You can read every bill")
        XCTAssertEqual(
            AgeQuestionCopy.underThirteenText,
            "Accounts are for people 13 and older. You don't need one to read bills. Your answer stays on this iPhone."
        )
        XCTAssertEqual(AgeQuestionCopy.readBillsTitle, "Read bills")
        XCTAssertEqual(AgeQuestionCopy.deleteTitle, "This account has to be deleted")
        XCTAssertEqual(
            AgeQuestionCopy.deleteText,
            "Accounts are for people 13 and older. This account can't vote now, and its votes are leaving results. Deleting it removes its votes and settings, and can't be undone. You can still read every bill without an account."
        )
        XCTAssertEqual(DeleteAccountCopy.buttonTitle, "Delete account and data")
        XCTAssertEqual(AgeQuestionCopy.goBackTitle, "Go back")
        XCTAssertEqual(AgeQuestionCopy.newVotesCountTitle, "Your new votes count in results")
        XCTAssertEqual(
            AgeQuestionCopy.newVotesCountText,
            "Votes you cast before may not be counted. Each one that isn't says so on its bill, and you can vote again there."
        )
        XCTAssertEqual(AgeQuestionCopy.okTitle, "OK")
        XCTAssertEqual(AgeQuestionCopy.notSavedYet, "Your age isn't saved yet. Check your connection and try again. You can vote once it's saved.")
    }

    // MARK: - The question

    /// Nothing is picked, and Continue waits and says so. VoiceOver reads the question, the choices, the note and the
    /// button in that order, and hears which choice is picked.
    func testNothingIsPickedAndContinueWaits() throws {
        let host = signUpHost()
        defer { host.close() }
        for choice in AgeChoice.allCases {
            XCTAssertEqual(host.traits(of: choice.title)?.contains(.selected), false, "\(choice): \(host.text())")
            XCTAssertEqual(host.traits(of: choice.title)?.contains(.button), true, "\(choice)")
        }
        XCTAssertEqual(host.traits(of: "Continue")?.contains(.notEnabled), true)
        XCTAssertEqual(host.hint(of: "Continue"), "Choose one to continue.")
        XCTAssertEqual(host.traits(of: "How old are you?")?.contains(.header), true)

        let said = host.strings()
        let order = try ["How old are you?", "Under 13", "13 to 17", "18 or older", AgeQuestionCopy.signUpNote, "Continue"].map {
            try XCTUnwrap(said.firstIndex(of: $0), "\($0): \(said)")
        }
        XCTAssertEqual(order, order.sorted(), "\(said)")

        XCTAssertTrue(host.activate("13 to 17"), host.text())
        XCTAssertEqual(AgeChoice.allCases.map { host.traits(of: $0.title)?.contains(.selected) }, [false, true, false])
        XCTAssertEqual(host.traits(of: "Continue")?.contains(.notEnabled), false)
        XCTAssertNil(host.hint(of: "Continue"))
    }

    /// The three choices are the same size, a comfortable target, and none runs into the next, at the default size and at
    /// the largest.
    func testTheChoicesLookTheSame() throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            let host = signUpHost(size: size)
            defer { host.close() }
            let frames = try AgeChoice.allCases.map { try XCTUnwrap(host.frame(of: $0.title), "\(size): \(host.text())") }
            for frame in frames {
                XCTAssertGreaterThanOrEqual(frame.height, 44, "\(size)")
                XCTAssertEqual(frame.width, frames[0].width, accuracy: 0.5, "\(size)")
                XCTAssertEqual(frame.height, frames[0].height, accuracy: 0.5, "\(size)")
            }
            XCTAssertGreaterThan(frames[1].minY, frames[0].maxY, "\(size)")
            XCTAssertGreaterThan(frames[2].minY, frames[1].maxY, "\(size)")
        }
    }

    // MARK: - Create account

    /// The age comes before the email. Until it is answered nothing is sent and this install is not registered.
    func testCreateAccountAsksTheAgeFirst() {
        for (choice, showsNote) in [(AgeChoice.ages13To17, true), (.adult, false)] {
            let appAttest = FakeAppAttestManager()
            let transport = RecordingTransport()
            APIClient.$current.withValue(transport.client) {
                let host = signUpHost(appAttest: appAttest)
                defer { host.close() }
                XCTAssertNil(host.label(ofIdentifier: "signup.email"), host.text())
                XCTAssertTrue(host.activate(choice.title), host.text())
                XCTAssertEqual(appAttest.prepareCount, 0, "nothing before Continue")

                XCTAssertTrue(host.activate("Continue"), host.text())
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: "signup.email") != nil }), host.text())
                XCTAssertTrue(host.run(until: { appAttest.prepareCount == 1 }), "registered once past the question")
                XCTAssertEqual(host.text().contains(AgeQuestionCopy.ages13To17Note), showsNote, host.text())
                XCTAssertFalse(host.text().contains("Under 13"))

                guard showsNote else { return }
                XCTAssertTrue(host.activate(identifier: "signup.changeAge"), host.text())
                XCTAssertEqual(host.traits(of: "13 to 17")?.contains(.selected), true, "Change goes back to the person's own choice")
            }
            XCTAssertTrue(transport.requests.isEmpty)
        }
    }

    /// Continue is below the fold at the largest text sizes: the form after it still starts at its top.
    func testTheFormStartsAtItsTop() throws {
        let host = signUpHost(size: .accessibility5, height: 500)
        defer { host.close() }
        XCTAssertTrue(host.activate("13 to 17"), host.text())
        let page = try XCTUnwrap(Self.scrollView(in: host.window), "the page scrolls")
        let bottom = page.contentSize.height - page.bounds.height + page.adjustedContentInset.bottom
        XCTAssertGreaterThan(bottom, 0, "precondition: it is taller than the screen")
        page.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        host.run(0.1)
        XCTAssertTrue(host.activate("Continue"), host.text())
        XCTAssertTrue(host.run(untilSettled: { host.label(ofIdentifier: "signup.changeAge") != nil }), host.text())
        XCTAssertEqual(page.contentOffset.y, -page.adjustedContentInset.top, accuracy: 1)
    }

    /// Under 13 ends there: no email is asked, nothing is sent and the install is not registered. The phone remembers it
    /// for 30 days, and Create account opens on the same screen meanwhile.
    func testUnder13MakesNoAccount() throws {
        let mark = try temporaryMark()
        let appAttest = FakeAppAttestManager()
        let transport = RecordingTransport()
        APIClient.$current.withValue(transport.client) {
            let host = signUpHost(appAttest: appAttest, mark: mark)
            defer { host.close() }
            XCTAssertTrue(host.activate("Under 13"), host.text())
            XCTAssertFalse(mark.blocksNewAccounts(), "a choice alone is not an answer")
            XCTAssertTrue(host.activate("Continue"), host.text())
            XCTAssertTrue(host.text().contains(AgeQuestionCopy.underThirteenTitle), host.text())
            XCTAssertTrue(host.text().contains(AgeQuestionCopy.underThirteenText), host.text())
            XCTAssertNil(host.label(ofIdentifier: "signup.email"))
            XCTAssertNil(host.label(ofIdentifier: "age.readBills"), "hidden while there is nowhere to go")

            let again = signUpHost(appAttest: appAttest, mark: mark)
            defer { again.close() }
            XCTAssertTrue(again.text().contains(AgeQuestionCopy.underThirteenTitle), again.text())
            XCTAssertFalse(again.text().contains("How old are you?"))
        }
        XCTAssertEqual(appAttest.prepareCount, 0)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testReadBillsGoesWhereItIsTold() {
        var opened = 0
        let host = signUpHost(step: .underThirteen, onReadBills: { opened += 1 })
        defer { host.close() }
        XCTAssertTrue(host.activate("Read bills"), host.text())
        XCTAssertEqual(opened, 1)
    }

    // MARK: - What the phone remembers

    func testThePhoneRemembersUnder13For30Days() throws {
        let mark = try temporaryMark()
        let chosen = Date(timeIntervalSince1970: 1_800_000_000)
        let day: TimeInterval = 24 * 60 * 60
        XCTAssertFalse(mark.blocksNewAccounts(now: chosen))
        mark.rememberUnderThirteen(now: chosen)
        XCTAssertTrue(mark.blocksNewAccounts(now: chosen))
        XCTAssertTrue(mark.blocksNewAccounts(now: chosen.addingTimeInterval(30 * day - 1)))
        XCTAssertFalse(mark.blocksNewAccounts(now: chosen.addingTimeInterval(30 * day)))
        XCTAssertEqual(mark.load(now: chosen), PhoneAgeMark(), "deleted once it is over")

        mark.rememberUnderThirteen(now: chosen)
        XCTAssertFalse(mark.blocksNewAccounts(now: chosen.addingTimeInterval(-day)), "a phone clock that was ahead")
    }

    /// An account's Under 13 is told from any other answer by its date, and a slip put right opens Create account again.
    /// Somebody else's Under 13 on this phone stays.
    func testAnAccountsUnder13IsTiedToItsAnswer() throws {
        let mark = try temporaryMark()
        mark.rememberUnderThirteen(answer: "a")
        XCTAssertTrue(mark.isUnderThirteen(answer: "a"))
        XCTAssertFalse(mark.isUnderThirteen(answer: "b"))
        XCTAssertFalse(mark.isUnderThirteen(answer: nil))
        mark.forgetUnderThirteen(answer: "b")
        XCTAssertTrue(mark.blocksNewAccounts())
        mark.forgetUnderThirteen(answer: "a")
        XCTAssertFalse(mark.blocksNewAccounts())
        XCTAssertFalse(mark.isUnderThirteen(answer: "a"))
    }

    /// A child answered Under 13 on Create account, then an account holder tapped it by mistake: putting the slip right
    /// leaves the child's answer.
    func testPuttingASlipRightLeavesAnUnder13FromCreateAccount() throws {
        let mark = try temporaryMark()
        mark.rememberUnderThirteen()
        mark.rememberUnderThirteen(answer: "a")
        mark.forgetUnderThirteen(answer: "a")
        XCTAssertFalse(mark.isUnderThirteen(answer: "a"))
        XCTAssertTrue(mark.blocksNewAccounts())
    }

    /// The account's Under 13 holds for as long as the account may be opened here. Once it is deleted nothing about it is
    /// left but the 30 days.
    func testADeletedAccountsUnder13GoesWithIt() async throws {
        let account = try await account(status: "unknown")
        try await account.answer(.under13)
        let answer = account.store.compliance.adultStatusSetAt
        let later = Date().addingTimeInterval(PhoneAgeMark.underThirteenLasts + 60)
        XCTAssertEqual(account.mark.load(now: later), PhoneAgeMark(underThirteenAnswer: answer), "still to be deleted")

        try await account.answer(.under13)
        account.store.forgetDeletedAccountsAge()
        XCTAssertFalse(account.mark.isUnderThirteen(answer: account.store.compliance.adultStatusSetAt))
        XCTAssertTrue(account.mark.blocksNewAccounts())
        XCTAssertEqual(account.mark.load(now: later), PhoneAgeMark())
    }

    func testTheMarkIsLeftOutOfBackups() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("age-mark-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        PhoneAgeMarkStore(directory: directory).rememberUnderThirteen()
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    // MARK: - An account that exists

    /// An account without an answer, and one an older app marked as under 18, are asked once. An adult is not.
    func testWhoIsAsked() async throws {
        for (status, screen) in [("unknown", SignedInGate.Screen.ageGate), ("self_reported_under18", .ageGate), ("attested_adult", .tabs)] {
            let account = try await account(status: status)
            XCTAssertEqual(account.screen, screen, status)
        }
    }

    /// This phone's copy says under 18, but the question was answered on another phone since: nobody is asked again while
    /// the server's answer is on its way. Only once it can't be read does the copy decide.
    func testTheQuestionWaitsForTheServersAnswer() async throws {
        let first = try await account(status: "self_reported_under18")
        XCTAssertEqual(first.screen, .ageGate, "precondition: the copy it leaves is of an account marked as under 18")
        first.server.store(status: "self_reported_under18", group: "13_17")

        let next = first.nextLaunch()
        next.showSavedCopy()
        XCTAssertTrue(next.store.isUnderageBlocked, "precondition: from the copy")
        XCTAssertEqual(next.screen, .loading)
        await next.load()
        XCTAssertEqual(next.screen, .tabs)

        let marked = try await account(status: "self_reported_under18")
        marked.server.isOffline = true
        let offline = await marked.relaunched()
        XCTAssertEqual(offline.screen, .ageGate)
    }

    /// 13 to 17 and 18 or older open the account. "18 or older" is the only answer that sends `isAdult: true`.
    func testAnAnswerOpensTheAccount() async throws {
        for status in ["unknown", "self_reported_under18"] {
            for (choice, body) in [
                (AgeChoice.ages13To17, ["isAdult": false, "ageGroup": "13_17"] as NSDictionary),
                (.adult, ["isAdult": true, "ageGroup": "18_plus"] as NSDictionary)
            ] {
                let account = try await account(status: status)
                try await account.answer(choice)
                XCTAssertEqual(account.server.sent, [body])
                XCTAssertEqual(account.store.ageGroup, choice.group)
                XCTAssertTrue(account.store.canPerformUserWrites)
                XCTAssertNil(account.answers.waitingAnswer(email: account.email))

                // Votes from before may be out of results only where the account was marked as under 18.
                let saysVotesCount = status == "self_reported_under18" && choice == .adult
                XCTAssertEqual(account.screen, saysVotesCount ? .newVotesCount : .tabs, "\(status) \(choice)")
                account.store.dismissNewVotesCount()
                XCTAssertEqual(account.screen, .tabs)
            }
        }
    }

    /// The answer can't be saved: the app opens to read, voting and other saves wait, and nobody is asked again. The next
    /// launch sends it.
    func testAnAnswerThatCantBeSavedWaits() async throws {
        for status in ["unknown", "self_reported_under18"] {
            for choice in [AgeChoice.ages13To17, .adult] {
                let account = try await account(status: status)
                account.server.isOffline = true
                try await account.answer(choice)
                XCTAssertEqual(account.screen, .tabs, "\(status) \(choice)")
                XCTAssertTrue(account.store.savesWaitForAge)
                XCTAssertFalse(account.store.canPerformUserWrites)
                XCTAssertEqual(account.store.isAges13To17, choice == .ages13To17, "it is one already, so a vote could not count")

                let stillOffline = await account.relaunched()
                XCTAssertEqual(stillOffline.screen, .tabs, "\(status) \(choice): not asked again")

                account.server.isOffline = false
                let online = await account.relaunched()
                XCTAssertEqual(online.store.unsavedAgeAnswer, choice.group, "sent again at launch")
                let saved = await online.saveWaitingAnswer()
                XCTAssertTrue(saved)
                XCTAssertEqual(online.store.ageGroup, choice.group)
                XCTAssertTrue(online.store.canPerformUserWrites)
                XCTAssertNil(account.answers.waitingAnswer(email: account.email), "nothing waits any more")
            }
        }
    }

    /// A waiting answer holds only over the one it was given over: a later answer from another phone wins, and a yes left
    /// from a sign-up never undoes an under-18 answer.
    func testALaterAnswerFromAnotherPhoneWins() async throws {
        let account = try await account(status: "self_reported_under18")
        account.server.isOffline = true
        try await account.answer(.adult)
        account.server.isOffline = false
        account.server.store(status: "self_reported_under18")
        let next = await account.relaunched()
        XCTAssertNil(next.store.unsavedAgeAnswer)
        XCTAssertEqual(next.screen, .ageGate)

        let signedUp = try await self.account(status: "self_reported_under18")
        signedUp.answers.save(.adult, email: signedUp.email)
        XCTAssertNil(signedUp.store.unsavedAgeAnswer)
        XCTAssertEqual(signedUp.screen, .ageGate)
    }

    /// The same with no new launch between: a follow, or Try again, reads what the server holds before it sends the answer
    /// that waits here, so the later one stays whichever way it goes.
    func testALaterAnswerFromAnotherPhoneWinsWithoutARelaunch() async throws {
        for (waiting, status, group) in [
            (AgeChoice.adult, "self_reported_under18", "13_17" as String?),
            (.ages13To17, "attested_adult", nil)
        ] {
            let account = try await account(status: "self_reported_under18")
            account.server.isOffline = true
            try await account.answer(waiting)
            account.server.isOffline = false
            account.server.store(status: status, group: group)

            let followed = await account.run { await $0.toggleMemberSubscription(manifestId: "K000384").value }
            XCTAssertTrue(followed, "the account can save now")
            XCTAssertEqual(account.server.sent, [], "\(waiting): not sent over the later answer")
            XCTAssertEqual(account.store.ageGroup, waiting == .adult ? .ages13To17 : .adult)
            XCTAssertNil(account.answers.waitingAnswer(email: account.email))
        }
    }

    /// The first sign-in after Create account sends the answer given there, unless the account has one by now.
    func testTheFirstSignInSendsTheAnswerUnlessThereIsOne() async throws {
        let account = try await account(status: "unknown")
        account.answers.save(.adult, email: account.email)
        let sent = await account.run { [email = account.email] in await $0.saveSignUpAgeAnswer(email: email) }
        XCTAssertTrue(sent)
        XCTAssertEqual(account.server.sent, [["isAdult": true, "ageGroup": "18_plus"]])
        XCTAssertNil(account.answers.waitingAnswer(email: account.email))

        let answered = try await self.account(status: "unknown")
        answered.answers.save(.adult, email: answered.email)
        answered.server.store(status: "self_reported_under18", group: "13_17")
        let kept = await answered.run { [email = answered.email] in await $0.saveSignUpAgeAnswer(email: email) }
        XCTAssertTrue(kept)
        XCTAssertEqual(answered.server.sent, [], "answered on another phone meanwhile")
        XCTAssertEqual(answered.store.ageGroup, .ages13To17)
        XCTAssertNil(answered.answers.waitingAnswer(email: answered.email))
    }

    /// Right after the first sign-in the account's attributes, its email among them, may not load, nor the answer go out.
    /// Votes and saves wait all the same, and Try again sends the answer.
    func testAnAnswerWaitsWithoutTheProfilesEmail() async throws {
        let account = try makeAccount(status: "unknown", group: nil, preferences: nil)
        account.answers.save(.ages13To17, email: account.email)
        account.server.isOffline = true
        await account.load(readsAttributes: false)
        XCTAssertEqual(account.store.profile.email, "", "precondition")
        XCTAssertTrue(account.store.savesWaitForAge)
        XCTAssertTrue(account.store.isAges13To17)

        account.server.isOffline = false
        let saved = await account.saveWaitingAnswer()
        XCTAssertTrue(saved)
        XCTAssertEqual(account.server.sent, [["isAdult": false, "ageGroup": "13_17"]])
        XCTAssertNil(account.answers.waitingAnswer(email: account.email))
    }

    // MARK: - An answer that could not be read

    /// A new sign-in starts with no copy of the answer on the phone, so the launch tries its read again, as it does for the
    /// attributes. With a copy one try is enough.
    func testTheLaunchReadsTheAnswerAgain() async throws {
        let account = try makeAccount(status: "self_reported_under18", group: "13_17", preferences: nil)
        account.server.failingReads = 2
        await account.load()
        XCTAssertEqual(account.server.reads, 3)
        XCTAssertTrue(account.store.isAges13To17)

        account.server.failingReads = 9
        let next = await account.relaunched()
        XCTAssertEqual(account.server.reads, 4)
        XCTAssertTrue(next.store.isAges13To17, "from the copy")
    }

    /// Still not read: the account is not taken for one of either group. It is not asked its age, reading works, and the
    /// first save reads the answer.
    func testAnAnswerThatWasNeverReadIsReadBeforeASave() async throws {
        for (status, group) in [("self_reported_under18", "13_17" as String?), ("attested_adult", nil)] {
            let preferences = StaticPreferencesService(items: [])
            let account = try makeAccount(status: status, group: group, preferences: preferences)
            account.server.isOffline = true
            await account.load()
            XCTAssertTrue(account.store.isAgeNotRead)
            XCTAssertNil(account.store.ageGroup)
            XCTAssertEqual(account.screen, .tabs)
            let offline = await account.run { await $0.toggleMemberSubscription(manifestId: "K000384").value }
            XCTAssertFalse(offline)
            XCTAssertEqual(preferences.putCalls, [])

            account.server.isOffline = false
            let followed = await account.run { await $0.toggleMemberSubscription(manifestId: "K000384").value }
            XCTAssertTrue(followed)
            XCTAssertFalse(account.store.isAgeNotRead)
            XCTAssertTrue(account.store.canPerformUserWrites)
            XCTAssertEqual(account.server.sent, [], "read, not asked or sent")
        }
    }

    /// The first vote reads the answer too, and goes as it was tapped: an adult sees nothing new, and a vote at 13 to 17
    /// says that it is not counted. While the answer can't be read no vote is cast, and the strip says so.
    func testAVoteReadsAnAnswerThatWasNeverRead() throws {
        for (status, group) in [("self_reported_under18", "13_17" as String?), ("attested_adult", nil)] {
            let account = try loadedAccount(status: status, group: group, isOffline: true)
            XCTAssertTrue(account.store.isAgeNotRead, "precondition")
            let votes = FakeBillVotesService()
            let page = billPage(for: account, votes: votes)
            APIClient.$current.withValue(account.server.client) {
                let host = AccessibilityTreeText.Host(page.view, size: CGSize(width: 390, height: 9000), settle: 0.6)
                defer { host.close() }
                XCTAssertTrue(host.run(until: { host.traits(of: "Vote Yea")?.contains(.notEnabled) == false }), host.text())
                XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier) != nil }), host.text())
                XCTAssertEqual(host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier), "Error: \(AgeQuestionCopy.notSavedYet)")
                XCTAssertEqual(votes.setFeedbackCalls, [])

                account.server.isOffline = false
                XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
                XCTAssertTrue(host.run(until: { votes.setFeedbackCalls.count == 1 }), host.text())
                XCTAssertEqual(votes.setFeedbackCalls.map(\.countedInResults), [status == "attested_adult"])
                XCTAssertTrue(host.run(until: { host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier) == nil }), host.text())
            }
            withExtendedLifetime(page) {}
        }
    }

    /// The answer read so late can be 18 or older on a phone where Apple says 13 to 17. The vote that read it is not cast:
    /// Apple is asked again, then the root asks who the account is for, and it goes, uncounted, once the person has said 13
    /// to 17 and votes again.
    func testAVoteStopsWhereTheAnswerItReadIsNotForThisPhone() throws {
        let account = try loadedAccount(status: "attested_adult", isOffline: true, limit: .votesNotCounted)
        XCTAssertTrue(account.store.isAgeNotRead, "precondition")
        XCTAssertEqual(account.screen, .tabs, "precondition")
        let votes = FakeBillVotesService()
        let page = billPage(for: account, votes: votes)
        APIClient.$current.withValue(account.server.client) {
            let host = AccessibilityTreeText.Host(page.view, size: CGSize(width: 390, height: 9000), settle: 0.6)
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.traits(of: "Vote Yea")?.contains(.notEnabled) == false }), host.text())
            XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier) != nil }), host.text())

            account.server.isOffline = false
            XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
            XCTAssertTrue(host.run(until: { account.screen == .askingApple }))
            host.run(0.6)
            XCTAssertEqual(votes.setFeedbackCalls, [])
            XCTAssertNil(host.label(ofIdentifier: BillVoteBarModel.summaryIdentifier), "and none is shown")
            XCTAssertNil(host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier), "the age is read now")
            XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
            XCTAssertEqual(votes.setFeedbackCalls, [], "nor another, while Apple is asked again")

            Task { await account.askAboutLimit() }
            XCTAssertTrue(host.run(until: { account.screen == .whoseAccount }), "Apple gave no answer")
            XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
            XCTAssertEqual(votes.setFeedbackCalls, [], "nor while the person has not said who the account is for")

            let answered = expectation(description: "13 to 17 is saved")
            Task {
                try? await account.submit(.ages13To17)
                answered.fulfill()
            }
            wait(for: [answered], timeout: 10)
            XCTAssertEqual(account.screen, .tabs)
            XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
            XCTAssertTrue(host.run(until: { votes.setFeedbackCalls.count == 1 }), host.text())
            XCTAssertEqual(votes.setFeedbackCalls.map(\.countedInResults), [false])
        }
        withExtendedLifetime(page) {}
    }

    /// The same for a follow and a watch.
    func testASaveStopsWhereTheAnswerItReadIsNotForThisPhone() async throws {
        for save in [
            { await $0.toggleMemberSubscription(manifestId: "K000384").value },
            { await $0.addWatch(guid: "BILLS-119hr1")?.value ?? false }
        ] as [@MainActor (UserStore) async -> Bool] {
            let preferences = StaticPreferencesService(items: [])
            let account = try makeAccount(status: "attested_adult", group: nil, preferences: preferences, limit: .votesNotCounted)
            account.server.isOffline = true
            await account.load()
            XCTAssertTrue(account.store.isAgeNotRead, "precondition")

            account.server.isOffline = false
            let isSaved = await account.run(save)
            XCTAssertFalse(isSaved)
            XCTAssertEqual(preferences.putCalls, [])
            XCTAssertEqual(account.screen, .askingApple)
            await account.askAboutLimit()
            XCTAssertEqual(account.screen, .whoseAccount)
            XCTAssertEqual(account.store.profile.subscribedMemberIDs, [])
            XCTAssertEqual(account.store.profile.watchedBillGUIDs, [])
        }
    }

    /// Two phones at once: the answer that lost does not wait to overwrite the one that is stored.
    func testAnAnswerThatLostIsNotKept() async throws {
        let account = try await account(status: "unknown")
        account.server.storesInstead = "attested_adult"
        do {
            try await account.answer(.ages13To17)
            XCTFail("the server holds another answer")
        } catch {
            XCTAssertEqual(APIErrorDebug.httpStatusCode(from: error), 409)
        }
        XCTAssertNil(account.answers.waitingAnswer(email: account.email))
        XCTAssertEqual(account.screen, .tabs)
        XCTAssertEqual(account.store.ageGroup, .adult)
    }

    /// Under 13 is sent at once as under 18, never as under 13. The account can't vote, the phone says at each start that
    /// it has to be deleted, and another answer puts a slip right.
    func testUnder13OnAnAccount() async throws {
        for status in ["unknown", "self_reported_under18"] {
            let account = try await account(status: status)
            try await account.answer(.under13)
            XCTAssertEqual(account.server.sent, [["isAdult": false]])
            XCTAssertTrue(account.store.answeredUnderThirteen)
            XCTAssertFalse(account.store.canPerformUserWrites)
            XCTAssertEqual(account.screen, .ageGate, "the screen says it has to be deleted")
            XCTAssertTrue(account.mark.blocksNewAccounts())

            let next = await account.relaunched()
            XCTAssertTrue(next.store.answeredUnderThirteen, status)

            try await next.answer(.ages13To17)
            XCTAssertFalse(next.store.answeredUnderThirteen)
            XCTAssertTrue(next.store.canPerformUserWrites)
            XCTAssertFalse(account.mark.blocksNewAccounts())
        }
    }

    /// The delete screen says voting has stopped, so an Under 13 that can't be sent does not show it.
    func testUnder13ThatCantBeSentIsNotKept() async throws {
        let account = try await account(status: "unknown")
        account.server.isOffline = true
        do {
            try await account.answer(.under13)
            XCTFail("it was not saved")
        } catch {
            XCTAssertEqual(AuthErrorMessages.message(for: error, context: .ageAttestation), AuthErrorMessages.network)
        }
        XCTAssertFalse(account.store.answeredUnderThirteen)
        XCTAssertFalse(account.mark.blocksNewAccounts())
        XCTAssertEqual(account.screen, .ageGate)
    }

    /// The screens themselves: Under 13, then Go back to a question with nothing picked.
    func testTheAccountsScreenGoesFromUnder13BackToTheQuestion() throws {
        let account = try loadedAccount(status: "unknown")
        APIClient.$current.withValue(account.server.client) {
            let host = host(
                NavigationStack { AgeQuestionGateView() }.environmentObject(signedOutAuth()).environmentObject(account.store),
                showing: AgeQuestionCopy.title
            )
            defer { host.close() }
            XCTAssertTrue(host.text().contains(AgeQuestionCopy.accountNote), host.text())
            XCTAssertNotNil(host.label(ofIdentifier: "ageGate.signOut"))
            XCTAssertTrue(host.activate("Under 13"), host.text())
            XCTAssertTrue(host.activate("Continue"), host.text())
            XCTAssertTrue(host.run(until: { host.text().contains(AgeQuestionCopy.deleteTitle) }), host.text())
            XCTAssertTrue(host.text().contains(AgeQuestionCopy.deleteText), host.text())
            XCTAssertNotNil(host.label(ofIdentifier: "ageGate.deleteAccount"))

            XCTAssertTrue(host.activate("Go back"), host.text())
            XCTAssertTrue(host.run(until: { host.text().contains("How old are you?") }), host.text())
            XCTAssertEqual(host.traits(of: "Under 13")?.contains(.selected), false)
        }
        // The next start opens on the delete screen.
        let next = host(
            NavigationStack { AgeQuestionGateView() }.environmentObject(signedOutAuth()).environmentObject(account.store),
            showing: AgeQuestionCopy.deleteTitle
        )
        defer { next.close() }
        XCTAssertFalse(next.text().contains(AgeQuestionCopy.title), next.text())
    }

    // MARK: - While the answer waits

    /// Following and watching wait too: each try sends the answer first, and saves only once the server has it.
    func testOtherSavesWaitForTheAnswer() async throws {
        let preferences = StaticPreferencesService(items: [])
        let account = try await account(status: "unknown", preferences: preferences)
        account.server.isOffline = true
        try await account.answer(.ages13To17)

        let follow = await account.run { await $0.toggleMemberSubscription(manifestId: "K000384").value }
        XCTAssertFalse(follow)
        let watch = await account.run { await $0.addWatch(guid: "BILLS-119hr1")?.value }
        XCTAssertEqual(watch, false)
        XCTAssertEqual(preferences.putCalls, [])
        XCTAssertEqual(account.store.profile.subscribedMemberIDs, [])
        XCTAssertEqual(account.store.profile.watchedBillGUIDs, [])

        account.server.isOffline = false
        let followed = await account.run { await $0.toggleMemberSubscription(manifestId: "K000384").value }
        XCTAssertTrue(followed)
        XCTAssertEqual(preferences.putCalls.count, 1)
        XCTAssertFalse(account.store.savesWaitForAge)
    }

    /// A vote tapped on the bill page while the answer waits is not cast. The strip says why, with Try again, which sends
    /// the answer; then the vote goes, as one that is not counted for 13 to 17.
    func testAVoteWaitsForTheAnswer() throws {
        let account = try loadedAccount(status: "unknown")
        account.answers.save(.ages13To17, email: account.email)
        account.server.isOffline = true
        XCTAssertTrue(account.store.savesWaitForAge, "precondition")

        let votes = FakeBillVotesService()
        let page = billPage(for: account, votes: votes)
        APIClient.$current.withValue(account.server.client) {
            let host = AccessibilityTreeText.Host(page.view, size: CGSize(width: 390, height: 9000), settle: 0.6)
            defer { host.close() }
            XCTAssertTrue(host.run(until: { host.traits(of: "Vote Yea")?.contains(.notEnabled) == false }), host.text())
            XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
            XCTAssertEqual(host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier), "Error: \(AgeQuestionCopy.notSavedYet)")
            XCTAssertEqual(votes.setFeedbackCalls, [], "no vote is cast")
            XCTAssertNil(host.label(ofIdentifier: BillVoteBarModel.summaryIdentifier), "and none is shown")

            XCTAssertTrue(host.activate(identifier: BillVoteBarModel.refusalTryAgainIdentifier, settle: 0.6), host.text())
            XCTAssertNotNil(host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier), "still offline")

            account.server.isOffline = false
            XCTAssertTrue(host.activate(identifier: BillVoteBarModel.refusalTryAgainIdentifier, settle: 0.6), host.text())
            XCTAssertTrue(host.run(until: { host.label(ofIdentifier: BillVoteBarModel.refusalIdentifier) == nil }), host.text())
            XCTAssertEqual(votes.setFeedbackCalls, [], "Try again sends the answer, not a vote")

            XCTAssertTrue(host.activate("Vote Yea", settle: 0.6), host.text())
            XCTAssertTrue(host.run(until: { votes.setFeedbackCalls.count == 1 }), host.text())
            XCTAssertEqual(votes.setFeedbackCalls.map(\.countedInResults), [false])
        }
        withExtendedLifetime(page) {}
    }

    /// A follow that waits for the age answer says that, and not only that it failed: in setup, which a new account whose
    /// answer still waits goes through, in Profile's editor, and for a bill type in App settings.
    func testASaveThatWaitsSaysWhy() throws {
        let account = try loadedAccount(status: "unknown")
        account.answers.save(.ages13To17, email: account.email)
        account.server.isOffline = true
        let saved = LocationEditorResult(
            state: "VA",
            district: "11",
            method: .chosenDistrict,
            verification: .empty,
            representatives: [Self.senator],
            followedRepresentatives: false
        )
        APIClient.$current.withValue(account.server.client) {
            for (context, button) in [(LocationEditorView.Context.setup, "Continue"), (.profile, "Follow your representatives")] {
                let panel = host(
                    NavigationStack { LocationEditorView(context: context, congressService: FakeCongressService(), savedResult: saved) { _ in } }
                        .environmentObject(account.store),
                    showing: button
                )
                defer { panel.close() }
                XCTAssertTrue(panel.activate(button), panel.text())
                XCTAssertTrue(panel.run(until: { panel.text().contains(AgeQuestionCopy.notSavedYet) }), panel.text())
                XCTAssertFalse(panel.text().contains("We couldn't follow your representatives."), panel.text())
            }

            let settings = host(NavigationStack { AppSettingsView() }.environmentObject(account.store), showing: AppSettingsCopy.replayTitle, height: 1600)
            defer { settings.close() }
            let billType = settings.label(ofIdentifier: "settings.billType.\(BillContentTypePreference.jointResolutions.rawValue)")
            XCTAssertTrue(settings.activate(billType ?? ""), settings.text())
            XCTAssertTrue(settings.run(until: { settings.label(ofIdentifier: AppSettingsCopy.billTypesErrorIdentifier) != nil }), settings.text())
            XCTAssertEqual(settings.label(ofIdentifier: AppSettingsCopy.billTypesErrorIdentifier), AgeQuestionCopy.notSavedYet)
        }
    }

    private static var senator: CongressMemberManifestItem {
        CongressMemberManifestItem(dto: UserAPIContractsV1.CongressMemberManifestItem(
            bioguideId: "K000384",
            name: "Tim Kaine",
            chamber: "Senate",
            state: "VA",
            party: "Democratic",
            district: nil,
            depictionImageUrl: nil,
            updatedAt: nil,
            currentCongressBillsSupportedCount: nil,
            trackedSponsoredCount: nil,
            trackedSupportedCount: nil,
            currentCongressCounts: nil
        ))
    }

    /// The automatic resend of an earlier unsaved vote waits as well.
    func testTheAutomaticResendWaits() async throws {
        let votes = FakeBillVotesService()
        let (billsStore, voteStore, scope) = await makeCompanionStore(bills: [companionTestBill("BILLS-119hr1")], groups: [], votes: votes)
        votes.setFeedbackError = URLError(.notConnectedToInternet)
        let bill = try XCTUnwrap(billsStore.bills.first)
        _ = await billsStore.submitVote(billID: bill.id, vote: .yea, watch: nil)?.value
        votes.setFeedbackError = nil
        votes.batchResult = .success(["BILLS-119hr1": .notVoted])

        let account = try await account(status: "unknown")
        billsStore.connect(userStore: account.store)
        let waiting = await billsStore.resendUnsavedVotesOnce()
        XCTAssertEqual(waiting, [:])
        XCTAssertEqual(votes.setFeedbackCalls.count, 1)

        try await account.answer(.adult)
        let sent = await billsStore.resendUnsavedVotesOnce()
        XCTAssertEqual(sent, ["BILLS-119hr1": .stored])
        await settleBillsCache(scope: scope)
        withExtendedLifetime(voteStore) {}
    }

    // MARK: - Settings, Your age

    func testTheSettingsWords() {
        XCTAssertEqual(YourAgeCopy.title, "Your age")
        XCTAssertEqual(YourAgeCopy.text(for: .ages13To17), "Your account is for ages 13 to 17.")
        XCTAssertEqual(YourAgeCopy.text(for: .adult), "Your account is for people 18 or older.")
        XCTAssertEqual(YourAgeCopy.change(from: .ages13To17), .init(
            group: .adult,
            buttonTitle: "Change to 18 or older",
            question: "Count your votes from now on?",
            message: "New votes will count in results. Votes you cast before stay out. Each one says so on its bill, and you can vote again there.",
            confirmTitle: "I'm 18 or older"
        ))
        XCTAssertEqual(YourAgeCopy.change(from: .adult), .init(
            group: .ages13To17,
            buttonTitle: "Change to 13 to 17",
            question: "Take your votes out of results?",
            message: "All your votes will leave results, usually within a few minutes. If you change this back later, you'd have to vote again on each bill. You keep your votes in your own record. If we checked your address, we remove your account's link to it.",
            confirmTitle: "I'm 13 to 17"
        ))
    }

    /// The row says who the account is for, the page offers only the other group, and a warning comes before the change.
    func testYourAgeInSettings() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (group, row, change) in [
            (AgeGroup.ages13To17, "Your age, 13 to 17", YourAgeCopy.change(from: .ages13To17)),
            (.adult, "Your age, 18 or older", YourAgeCopy.change(from: .adult))
        ] {
            let account = try loadedAccount(status: group == .adult ? "attested_adult" : "self_reported_under18", group: group == .adult ? nil : "13_17")
            let settings = host(
                NavigationStack { ProfileSettingsMenuView() }.environmentObject(signedOutAuth()).environmentObject(account.store),
                showing: row
            )
            defer { settings.close() }

            let page = host(
                NavigationStack { YourAgeView() }.environmentObject(account.store),
                showing: YourAgeCopy.text(for: group),
                height: 844,
                scene: scene
            )
            defer { page.close() }
            XCTAssertTrue(page.activate(identifier: "yourAge.change"), page.text())
            XCTAssertTrue(page.run(until: { page.window.rootViewController?.presentedViewController is UIAlertController }), "the warning")
            let alert = try XCTUnwrap(page.window.rootViewController?.presentedViewController as? UIAlertController)
            XCTAssertEqual(alert.title, change.question)
            XCTAssertEqual(alert.message, change.message)
            XCTAssertEqual(Set(alert.actions.map(\.title)), [change.confirmTitle, "Cancel"])
            XCTAssertTrue(account.server.sent.isEmpty, "nothing changes before the answer")
        }
    }

    /// The warning's button makes the change, both ways: the page says so, and VoiceOver hears it, because the words change
    /// above the button it is on. A change that can't be sent says why and leaves the account as it was. The button says
    /// that it is saving meanwhile.
    func testYourAgeChangesTheAnswer() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (from, to, body) in [
            (AgeGroup.adult, AgeGroup.ages13To17, ["isAdult": false, "ageGroup": "13_17"] as NSDictionary),
            (.ages13To17, .adult, ["isAdult": true, "ageGroup": "18_plus"] as NSDictionary)
        ] {
            let account = try loadedAccount(status: from == .adult ? "attested_adult" : "self_reported_under18", group: from == .adult ? nil : "13_17")
            let spoken = SpokenLines()
            try APIClient.$current.withValue(account.server.client) {
                let page = host(
                    NavigationStack { YourAgeView() }
                        .environmentObject(account.store)
                        .environment(\.announceToVoiceOver, spoken.announce),
                    showing: YourAgeCopy.text(for: from),
                    height: 844,
                    scene: scene
                )
                defer { page.close() }

                account.server.isOffline = true
                try confirmChange(on: page)
                XCTAssertTrue(page.run(until: { Self.shows(AuthErrorMessages.network, in: page.window) }), page.text())
                XCTAssertEqual(account.store.ageGroup, from)
                XCTAssertEqual(account.server.sent, [])
                XCTAssertEqual(spoken.lines, [AuthErrorMessages.network])

                account.server.isOffline = false
                let hold = CancellableGate()
                account.server.hold = hold
                try confirmChange(on: page)
                XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "yourAge.change") == "Saving…" }), page.text())
                hold.open()
                XCTAssertTrue(page.run(until: { page.text().contains(YourAgeCopy.text(for: to)) }), page.text())
                XCTAssertEqual(account.server.sent, [body])
                XCTAssertEqual(account.store.ageGroup, to)
                XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "yourAge.change") == YourAgeCopy.change(from: to).buttonTitle }), page.text())
                XCTAssertFalse(Self.shows(AuthErrorMessages.network, in: page.window), "the failure's line goes")
                XCTAssertEqual(spoken.lines, [AuthErrorMessages.network, YourAgeCopy.text(for: to)])
            }
        }
    }

    /// Whether an element labelled `words` is on the screen. A list keeps a footer it took away, hidden, where the page's
    /// strings still find its words.
    private static func shows(_ words: String, in view: UIView) -> Bool {
        guard !view.isHidden else { return false }
        if view.accessibilityElements?.contains(where: { ($0 as? NSObject)?.accessibilityLabel == words }) == true { return true }
        return view.subviews.contains { shows(words, in: $0) }
    }

    /// Taps the page's button, then the warning's.
    private func confirmChange(on page: AccessibilityTreeText.Host) throws {
        XCTAssertTrue(page.run(until: { page.window.rootViewController?.presentedViewController == nil }), "no warning is up")
        XCTAssertTrue(page.activate(identifier: "yourAge.change"), page.text())
        XCTAssertTrue(page.run(until: { page.window.rootViewController?.presentedViewController is UIAlertController }), "the warning")
        let alert = try XCTUnwrap(page.window.rootViewController?.presentedViewController as? UIAlertController)
        let confirm = try XCTUnwrap(alert.actions.first { $0.style != .cancel })
        // UIKit runs an action only for a touch, and keeps its handler to itself.
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try XCTUnwrap(confirm.value(forKey: "handler"))
        alert.dismiss(animated: false)
        unsafeBitCast(handler as AnyObject, to: Handler.self)(confirm)
    }

    /// The question's button says that it is saving, too.
    func testTheQuestionSaysThatItIsSaving() throws {
        let account = try loadedAccount(status: "unknown")
        let hold = CancellableGate()
        account.server.hold = hold
        APIClient.$current.withValue(account.server.client) {
            let page = host(
                NavigationStack { AgeQuestionGateView() }.environmentObject(signedOutAuth()).environmentObject(account.store),
                showing: AgeQuestionCopy.title
            )
            defer { page.close() }
            XCTAssertTrue(page.activate("13 to 17"), page.text())
            XCTAssertTrue(page.activate("Continue"), page.text())
            XCTAssertTrue(page.run(until: { page.label(ofIdentifier: "age.continue") == "Saving…" }), page.text())
            hold.open()
            XCTAssertTrue(page.run(until: { account.store.ageGroup == .ages13To17 }), page.text())
        }
    }

    /// An account with no answer has no row: the question comes first.
    func testNoRowWithoutAnAnswer() throws {
        let account = try loadedAccount(status: "unknown")
        let settings = host(
            NavigationStack { ProfileSettingsMenuView() }.environmentObject(signedOutAuth()).environmentObject(account.store),
            showing: DownloadVotesCopy.rowTitle
        )
        defer { settings.close() }
        XCTAssertFalse(settings.text().contains("Your age"), settings.text())
    }

    /// The home address typed on this phone goes with a change to 13 to 17 (the server removes the codes it kept).
    func testA13To17AccountKeepsNoAddressOnThisPhone() async throws {
        let account = try await account(status: "attested_adult")
        let keychain = KeychainStore(accessibility: .systemDefault)
        let entry = "verification_address_draft.\(account.userId)"
        VerificationAddressStore.save(line1: "10 Main St", line2: nil, city: "Fairfax", state: "VA", zip: "22030", userId: account.userId)
        addTeardownBlock { keychain.delete(account: entry) }
        XCTAssertNotNil(keychain.data(account: entry), "precondition")
        try await account.submit(.ages13To17)
        XCTAssertNil(keychain.data(account: entry))
    }

    /// Settings can change the answer either way, any number of times.
    func testTheAnswerChangesBothWays() async throws {
        let account = try await account(status: "attested_adult")
        for group in [AgeGroup.ages13To17, .adult, .ages13To17] {
            try await account.submit(group)
            XCTAssertEqual(account.store.ageGroup, group)
            XCTAssertTrue(account.store.canPerformUserWrites)
            XCTAssertFalse(account.store.showsNewVotesCount, "the warning said it already")
        }
    }

    /// Your age, in light and dark at the default size and the largest, for review.
    func testYourAgeRenders() throws {
        let account = try loadedAccount(status: "self_reported_under18", group: "13_17")
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            for size in [DynamicTypeSize.large, .accessibility5] {
                let screens: [(String, AnyView)] = [
                    ("your-age", AnyView(NavigationStack { YourAgeView(errorMessage: AuthErrorMessages.network) })),
                    ("settings", AnyView(NavigationStack { ProfileSettingsMenuView() }))
                ]
                for (screen, view) in screens {
                    let image = try HostedRender.image(
                        view.environmentObject(signedOutAuth()).environmentObject(account.store).environment(\.dynamicTypeSize, size),
                        width: 390,
                        height: 844,
                        style: style
                    )
                    let attachment = XCTAttachment(image: UIImage(cgImage: image))
                    attachment.name = "\(screen)-\(name)-\(size == .large ? "default" : "AX5")"
                    attachment.lifetime = .keepAlways
                    add(attachment)
                    XCTAssertGreaterThan(try SnapshotContent.share(of: UIImage(cgImage: image)), SnapshotContent.minimumShare, "\(screen) \(name)")
                }
            }
        }
    }

    // MARK: - Helpers

    private func signedOutAuth(_ appAttest: FakeAppAttestManager = FakeAppAttestManager()) -> AuthManager {
        let auth = AuthManager(appAttest: appAttest)
        auth.cancelSignIn()
        return auth
    }

    private func signUpHost(
        step: CreateAccountView.Step = .age,
        appAttest: FakeAppAttestManager = FakeAppAttestManager(),
        mark: PhoneAgeMarkStore = PhoneAgeMarkStore(directory: nil),
        size: DynamicTypeSize = .large,
        height: CGFloat = 1600,
        onReadBills: (() -> Void)? = nil
    ) -> AccessibilityTreeText.Host {
        let auth = signedOutAuth(appAttest)
        let user = UserStore(preferencesService: StaticPreferencesService(items: []), congressService: FakeCongressService())
        let isClosed = step == .underThirteen || mark.blocksNewAccounts()
        return host(
            NavigationStack { CreateAccountView(step: step, phoneAgeMark: mark, onReadBills: onReadBills) }
                .environmentObject(auth)
                .environmentObject(user)
                .environment(\.dynamicTypeSize, size),
            showing: isClosed ? AgeQuestionCopy.underThirteenTitle : AgeQuestionCopy.title,
            height: height
        )
    }

    /// `view` hosted, once `words` are on it: the first screen a process hosts takes longer than a fixed wait.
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

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    /// A mark in a folder of its own.
    private func temporaryMark() throws -> PhoneAgeMarkStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("age-mark-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return PhoneAgeMarkStore(directory: directory)
    }

    /// An account whose launch has loaded it, with this age answer on the server.
    private func account(status: String, group: String? = nil, preferences: StaticPreferencesService? = nil) async throws -> AgeTestAccount {
        let account = try makeAccount(status: status, group: group, preferences: preferences)
        await account.load()
        return account
    }

    /// The same for a test that hosts a view: those run the main run loop, which an async test holds.
    private func loadedAccount(
        status: String,
        group: String? = nil,
        isOffline: Bool = false,
        limit: PhoneAgeLimit? = nil
    ) throws -> AgeTestAccount {
        let account = try makeAccount(status: status, group: group, preferences: nil, limit: limit)
        account.server.isOffline = isOffline
        let loaded = expectation(description: "the refresh ended")
        Task { @MainActor in
            await account.load()
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 10)
        return account
    }

    /// The page of a bill nobody has voted on, for the account's own stores. The stores hold each other weakly, so the test
    /// keeps the page.
    private func billPage(for account: AgeTestAccount, votes: FakeBillVotesService) -> (view: AnyView, votes: BillVoteStore) {
        let guid = "BILLS-119hr4100"
        votes.singleResult = .success(.notVoted)
        let bill = Bill(
            id: UUID.deterministic(from: guid),
            title: "A bill",
            category: "Other",
            soWhat: "",
            storedAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-60 * 60)),
            link: "https://www.govinfo.gov/app/details/BILLS-119hr4100ih",
            billStatus: .new,
            guid: guid,
            userVoted: false,
            isPriority: true
        )
        let scope = "age-question-tests-\(UUID().uuidString)"
        addTeardownBlock { BillsStore.clearCachedBills(scope: scope) }
        let service = FakeBillsService()
        service.cachedManifest = []
        let billsStore = BillsStore(bills: [bill], cacheScope: scope, service: service, preferencesService: FakePreferencesService())
        let voteStore = BillVoteStore(cache: BillVoteCache(config: .init(persistenceKey: nil)), service: votes)
        billsStore.connect(voteStore: voteStore)
        voteStore.connect(userStore: account.store)
        let view = NavigationStack { BillDetail(billID: bill.id) }
            .environmentObject(billsStore)
            .environmentObject(voteStore)
            .environmentObject(AppReadState(scope: .user("age-question-tests"), store: InMemoryReadStateStore()))
            .environmentObject(account.store)
            .environmentObject(CongressMembersManifestStore(service: FakeCongressService()))
        return (AnyView(view), voteStore)
    }

    /// `limit` is what Apple's age check led to on this phone earlier.
    private func makeAccount(
        status: String,
        group: String?,
        preferences: StaticPreferencesService?,
        limit: PhoneAgeLimit? = nil
    ) throws -> AgeTestAccount {
        let suiteName = "age-question-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let userId = "age-question-tests-\(UUID().uuidString)"
        addTeardownBlock { @MainActor in
            UserDefaults().removePersistentDomain(forName: suiteName)
            UserStore.clearCachedProfile(userId: userId)
            UserDefaults.standard.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
        }
        let server = AgeServer()
        if status != "unknown" { server.store(status: status, group: group) }
        let mark = try temporaryMark()
        if let limit { mark.rememberCheck(limit: limit, change: AgeCheckRules.currentChange, askedAgainAt: nil) }
        return AgeTestAccount(
            userId: userId,
            server: server,
            answers: AdultAnswerStore(defaults: defaults),
            mark: mark,
            preferences: preferences ?? StaticPreferencesService(items: []),
            ageCheck: limit.map { _ in AgeCheckModel(apple: FakeAgeRange(), store: mark) }
        )
    }
}

/// What VoiceOver was told, in order.
@MainActor
private final class SpokenLines {
    private(set) var lines: [String] = []

    var announce: @MainActor @Sendable (String) -> Void {
        { [self] line in lines.append(line) }
    }
}

/// One signed-in account on one phone: its store, and what the phone and the server keep.
@MainActor
final class AgeTestAccount {
    let userId: String
    /// What the waiting answer is kept under. The store hashes it, so any text does.
    let email: String
    let server: AgeServer
    let answers: AdultAnswerStore
    let mark: PhoneAgeMarkStore
    let preferences: StaticPreferencesService
    let store: UserStore

    init(
        userId: String,
        server: AgeServer,
        answers: AdultAnswerStore,
        mark: PhoneAgeMarkStore,
        preferences: StaticPreferencesService,
        ageCheck: AgeCheckModel? = nil,
        email: String? = nil
    ) {
        self.userId = userId
        self.email = email ?? "account \(userId)"
        self.server = server
        self.answers = answers
        self.mark = mark
        self.preferences = preferences
        store = UserStore(
            preferencesService: preferences,
            congressService: FakeCongressService(),
            adultAnswerStore: answers,
            phoneAgeMark: mark,
            ageCheck: ageCheck
        )
    }

    /// The launch: this phone's copy, then the server, then Apple where an earlier limit stands against the account (unless
    /// `asksApple` is false). Without `readsAttributes` it is the start after a sign-in whose attributes could not be read.
    func load(readsAttributes: Bool = true, asksApple: Bool = true) async {
        showSavedCopy(signInEmail: readsAttributes ? nil : email)
        await APIClient.$current.withValue(server.client) {
            await store.refresh(userId: userId, attributes: !readsAttributes ? nil : [
                AuthUserAttribute(.email, value: email),
                AuthUserAttribute(.custom("state"), value: "VA"),
                AuthUserAttribute(.custom("district"), value: "11")
            ])
        }
        if asksApple { await askAboutLimit() }
    }

    /// What the root does before a screen says that the phone's limit stands against the account (`SignedInScreens`).
    func askAboutLimit() async {
        guard screen == .askingApple else { return }
        store.ageCheck.appBecameActive()
        await store.ageCheck.askAboutLimit()
    }

    /// The launch's first moment, before anything is read.
    func showSavedCopy(signInEmail: String? = nil) {
        store.prepareForRefreshBootstrap(signInEmail: signInEmail)
        store.hydrateCachedProfileIfAvailable(userId: userId)
    }

    /// The same account at its next launch, before it.
    func nextLaunch(ageCheck: AgeCheckModel? = nil) -> AgeTestAccount {
        AgeTestAccount(userId: userId, server: server, answers: answers, mark: mark, preferences: preferences, ageCheck: ageCheck, email: email)
    }

    /// The same account at the next launch.
    func relaunched() async -> AgeTestAccount {
        let next = nextLaunch()
        await next.load()
        return next
    }

    func answer(_ choice: AgeChoice) async throws {
        try await APIClient.$current.withValue(server.client) {
            try await store.answerAgeQuestion(choice)
        }
    }

    func submit(_ group: AgeGroup) async throws {
        try await APIClient.$current.withValue(server.client) {
            try await store.submitAgeAnswer(.group(group))
        }
    }

    func saveWaitingAnswer() async -> Bool {
        await run { await $0.saveWaitingAgeAnswer() }
    }

    func run<Result>(_ body: @MainActor (UserStore) async -> Result) async -> Result {
        await APIClient.$current.withValue(server.client) { await body(store) }
    }

    /// What the root shows once the launch's own resend of a waiting answer has ended.
    var screen: SignedInGate.Screen { gate.screen }

    var gate: SignedInGate {
        SignedInGate(
            userStore: store,
            hasStoredAdultAnswer: store.unsavedAgeAnswer != nil,
            adultAnswerRetry: .finished
        )
    }
}

/// A server that holds one account's age answer, as the contract describes it; every other request fails as offline.
@MainActor
final class AgeServer {
    private var status = "unknown"
    private var group: String?
    private var setAt: String?
    private var answers = 0
    var isOffline = false
    /// How many more reads of the account fail, while other requests work.
    var failingReads = 0
    private(set) var reads = 0
    /// Holds every request until it opens.
    var hold: CancellableGate?
    /// Another phone's answer, stored in place of the next one sent here, which gets a 409.
    var storesInstead: String?
    /// The bodies of the answers sent.
    private(set) var sent: [NSDictionary] = []

    var client: APIClient {
        APIClient(transport: { [self] request in try await self.respond(to: request) })
    }

    /// Stores an answer with a date of its own.
    func store(status: String, group: String? = nil) {
        answers += 1
        self.status = status
        self.group = group
        setAt = String(format: "2027-03-01T15:%02d:00.000Z", answers)
    }

    private func respond(to request: APIClient.Request) async throws -> Data {
        guard !isOffline else { throw URLError(.notConnectedToInternet) }
        try await hold?.wait()
        switch request.path {
        case "me":
            reads += 1
            if failingReads > 0 {
                failingReads -= 1
                throw httpStatusError(500, path: request.path)
            }
            return account
        case "adult-attestation":
            let body = try jsonObject(request.body)
            sent.append(body)
            if let other = storesInstead {
                storesInstead = nil
                store(status: other)
                throw httpStatusError(409, path: request.path)
            }
            let isAdult = body["isAdult"] as? Bool == true
            store(status: isAdult ? "attested_adult" : "self_reported_under18", group: isAdult ? nil : body["ageGroup"] as? String)
            return account
        default:
            throw URLError(.notConnectedToInternet)
        }
    }

    private var account: Data {
        var fields: [String: Any] = [
            "adultStatus": status,
            "adultMethod": NSNull(),
            "adultStatusSetAt": setAt ?? NSNull(),
            "deletionStatus": "not_requested",
            "canWrite": status == "attested_adult" || group != nil
        ]
        fields["ageGroup"] = group
        return (try? JSONSerialization.data(withJSONObject: fields)) ?? Data()
    }
}
