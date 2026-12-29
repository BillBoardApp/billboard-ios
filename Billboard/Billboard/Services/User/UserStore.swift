import Amplify
import Combine
import Foundation
import os

@MainActor
final class UserStore: ObservableObject {
    private static let defaults = UserDefaults.standard
    private enum CacheKeys {
        static let cachedProfilePrefix = "BillBoard.userProfile.cached.v1."
    }
    private static let defaultCompliance = ComplianceSnapshot(
        adultStatus: .unknown,
        adultMethod: nil,
        adultStatusSetAt: nil,
        deletionStatus: .notRequested,
        canWrite: false
    )

    @Published private(set) var profile: UserProfile = .placeholder() {
        didSet {
            loadFollowedMembersArchiveIfAccountChanged()
            if profile.id != oldValue.id { locationSkip = FirstRunStorage.locationSkip(userID: profile.id) }
            guard !suppressProfileCacheWrite else { return }
            persistCachedProfileIfPossible(profile)
        }
    }
    /// This account's followed-members archive (REL-46 A4; `FollowedMembersArchive`): the followed members as the
    /// members list last named them, so Members you follow can name those who left Congress. Read from disk when the
    /// account changes; empty while signed out.
    @Published private(set) var archivedFollowedMembers: [FollowedMembersArchive.Entry] = []
    /// The account `archivedFollowedMembers` was read for.
    private var archivedFollowedMembersUserId: String?
    /// A refresh this session set the follows from the server, not only from the profile cached on disk (REL-46 A4).
    @Published private(set) var hasLoadedPreferences: Bool = false
    @Published private(set) var compliance: ComplianceSnapshot = UserStore.defaultCompliance
    /// True once `GET /me` answered for this session. Until then `compliance.adultStatus` is
    /// `.unknown` because nothing is known, not because the account has no age answer, so the age
    /// gate (`requiresAdultAttestation`) must not show.
    @Published private(set) var hasLoadedCompliance: Bool = false
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var hasRefreshedOnce: Bool = false
    /// Whether `profile` is the account's: a refresh loaded it, or it is the copy saved on the device. False before
    /// that and after a refresh that failed, whose profile may be the account's id with no follows, until one works.
    /// A save that fails leaves it alone, though it can set `errorMessage`, and so does a cancelled refresh (UX-48).
    @Published private(set) var isProfileLoaded: Bool = false
    /// Whether `profile` can tell that the account has no state or district: its attributes were read, or it is the copy
    /// saved on the device. False while they could not be read, so an account with a location is not asked "Where do you
    /// vote?", nor is a copy without its location saved for the next launch. Apart from `isProfileLoaded`, because the
    /// follows come from another request, which may have worked.
    @Published private(set) var isLocationKnown: Bool = false
    /// What the last failed load or save says, except the saves that only their control reports (`logFailure`). Whether
    /// the profile loaded is `isProfileLoaded`.
    @Published private(set) var errorMessage: String?
    /// True while "Where do you vote?" (`LocationSetupView`) is on screen. The profile has a location
    /// as soon as the district is saved, before the success panel's Continue, so the root keeps the
    /// setup screen and deep links wait until this clears (`SignedInGate`, `DeepLinkGate`).
    @Published private(set) var isCompletingOnboarding: Bool = false
    /// "Skip for now" on "Where do you vote?", as this account left it on this device (UX-40); nil when it never skipped
    /// here, and while signed out. Read again whenever the account changes, so two accounts never share it.
    @Published private(set) var locationSkip: LocationSkip?
    /// "Your new votes count in results" waits for its OK: an account an older app marked as under 18 is one for people 18
    /// or older now, by an answer given on this device.
    @Published private(set) var showsNewVotesCount: Bool = false
    /// What an account can do on this phone by Apple's age check (`AgeCheckModel.limit`); nil without a limit.
    @Published private(set) var phoneAgeLimit: PhoneAgeLimit?
    /// Apple is to be asked whether that limit still holds before a screen says so (`AgeCheckModel.limitMayBeOver`).
    @Published private(set) var phoneAgeLimitMayBeOver: Bool = false
    /// Set while the app is closed until a parent or guardian agrees to its latest change (`AgeCheckModel.parentConsent`).
    @Published private(set) var parentConsent: ParentConsent?
    private var suppressProfileCacheWrite = false

    /// Apple's age check for this launch.
    let ageCheck: AgeCheckModel
    private let preferencesService: any PreferencesServicing
    private let congressService: any CongressServicing
    /// The age answer kept on this device until the server records it (spec D 2.5.2).
    private let adultAnswerStore: AdultAnswerStore
    /// The email this session signed in with (`accountEmail`).
    private var signInEmail: String?
    /// Whether someone answered Under 13 on this phone.
    private let phoneAgeMark: PhoneAgeMarkStore
    /// The answer `submitAgeAnswer` is sending.
    private var ageAnswerBeingSent: AgeAnswer?

    init(
        preferencesService: any PreferencesServicing = PreferencesService.Live(),
        congressService: any CongressServicing = CongressService.Live(),
        adultAnswerStore: AdultAnswerStore = AdultAnswerStore(),
        phoneAgeMark: PhoneAgeMarkStore = PhoneAgeMarkStore(),
        ageCheck: AgeCheckModel? = nil
    ) {
        // Without one, Apple is never asked and there is no limit (tests).
        self.ageCheck = ageCheck ?? AgeCheckModel(apple: nil)
        self.preferencesService = preferencesService
        self.congressService = congressService
        self.adultAnswerStore = adultAnswerStore
        self.phoneAgeMark = phoneAgeMark
        // Deletes a mark that is over.
        phoneAgeMark.load()
        self.ageCheck.$limitMayBeOver.assign(to: &$phoneAgeLimitMayBeOver)
        self.ageCheck.$limit.assign(to: &$phoneAgeLimit)
        self.ageCheck.$parentConsent.assign(to: &$parentConsent)
    }

    #if DEBUG
    private static var didLogPreferencesSummary: Bool = false
    #endif

    /// The account's age answer: the server's, else the copy kept on this device for a start without a connection.
    private var effectiveAnswer: SavedAgeAnswer? {
        if compliance.adultStatus != .unknown {
            return SavedAgeAnswer(compliance)
        }
        return cachedAdultStatusUserID.flatMap(savedAgeAnswer(for:))
    }

    private var effectiveAdultStatus: AdultEligibilityStatus {
        effectiveAnswer?.status ?? .unknown
    }

    /// The server has no age answer for this account (as far as this session has heard from it).
    /// The root asks the age question only when no answer waits on this device either (spec D 2.5.2).
    var requiresAdultAttestation: Bool {
        hasRefreshedOnce
            && hasLoadedCompliance
            && compliance.adultStatus == .unknown
            && !compliance.isDeletingOrDeleted
    }

    /// The launch's refresh is still to hear from the server, so all that is known of the account's age is this phone's
    /// copy. The question may have been answered on another phone since.
    var isReadingAge: Bool {
        isLoading && !hasLoadedCompliance
    }

    /// The launch has ended and nothing says who the account is for: `GET /me` failed, on a phone with no copy of the
    /// answer (sign-out deletes it). It is read again before anything that depends on it, so it is never taken for an
    /// account for people 18 or older.
    var isAgeNotRead: Bool {
        hasRefreshedOnce && !hasLoadedCompliance && effectiveAnswer == nil && unsavedAgeAnswer == nil
    }

    /// Under 18 with no age group: an app before 1.4 marked the account so, or Under 13 was chosen in this one. The root
    /// asks the age question. 13 to 17 is not blocked.
    var isUnderageBlocked: Bool {
        isMarkedUnder18 && !compliance.isDeletingOrDeleted
    }

    /// The account was deleted, or is being deleted while it is marked as under 18: nothing here can open it.
    var isClosedByDeletion: Bool {
        compliance.deletionStatus == .completed || (compliance.deletionStatus == .inProgress && isMarkedUnder18)
    }

    private var isMarkedUnder18: Bool {
        effectiveAdultStatus == .selfReportedUnder18 && effectiveAnswer?.ageGroup != .ages13To17
    }

    /// The account's under-18 answer was Under 13, given on this phone.
    var answeredUnderThirteen: Bool {
        isUnderageBlocked && phoneAgeMark.isUnderThirteen(answer: compliance.adultStatusSetAt)
    }

    /// Who the account is for: the server's answer, else the one given on this device that the server does not have yet.
    /// Nil with no answer, and for a closed account.
    var ageGroup: AgeGroup? {
        if let unsaved = unsavedAgeAnswer { return unsaved }
        guard let answer = effectiveAnswer else { return nil }
        return answer.status == .attestedAdult ? .adult : answer.ageGroup
    }

    /// Votes from an account for ages 13 to 17 are never in the results other people see (project decision, 2026-12-23).
    var isAges13To17: Bool {
        ageGroup == .ages13To17
    }

    /// Apple's age check stands against using this account on this phone: it is one for people 18 or older where Apple says
    /// 13 to 17, or any account where Apple says under 13. The root says so, and nothing is saved here meanwhile. The
    /// account itself changes only when the person says so (project decision, 2026-12-23).
    var isStoppedByAgeCheck: Bool {
        guard let ageGroup else { return phoneAgeLimit == .readingOnly }
        return AgeCheckRules.limit(phoneAgeLimit, stops: ageGroup)
    }

    /// Nothing is saved from this phone: Apple's age check stands against the account here, or the app waits for a parent or
    /// guardian. The account stays as it is meanwhile.
    var savesWaitForAgeCheck: Bool {
        isStoppedByAgeCheck || parentConsent != nil
    }

    /// 13 to 17 was chosen, but the server holds the answer without its group (`keepingAgeGroup`): it predates ages 13 to
    /// 17. The account stays open to read, and nothing is saved until the server has the group.
    var isAgeGroupMissingOnServer: Bool {
        compliance.isAges13To17 && !compliance.canWrite && !compliance.isDeletingOrDeleted
    }

    /// The email the account's waiting answer is kept under (`AdultAnswerStore`): the profile's, else the one just signed in
    /// with. The profile has none when its attributes can't be read right after a sign-in, and the answer has to be found
    /// all the same, or a vote would go out without it.
    var accountEmail: String? {
        profile.email.trimmedNonEmpty ?? signInEmail.trimmedNonEmpty
    }

    /// The answer kept on this device while the server does not have it: no answer there, still the under-18 answer it was
    /// given over, or 13 to 17 without its group. It is sent again, never asked again. A group the server once confirmed
    /// and now leaves out is not sent again: an older server gives each answer a new date, which would read as a new
    /// "under 18" on the person's other phone (`keepingAgeGroup`).
    var unsavedAgeAnswer: AgeGroup? {
        // An answered account, nearly every one, has nothing to look up.
        guard compliance.adultStatus == .unknown || isUnderageBlocked || isAgeGroupMissingOnServer,
              !compliance.isDeletingOrDeleted,
              let waiting = adultAnswerStore.waitingAnswer(email: accountEmail) else { return nil }
        if isAgeGroupMissingOnServer { return waiting.group == .ages13To17 ? waiting.group : nil }
        if compliance.adultStatus == .unknown { return waiting.replacing == nil ? waiting.group : nil }
        // An answer given before the server's date was known holds over any under-18 answer.
        guard let replacing = waiting.replacing,
              replacing.isEmpty || replacing == compliance.adultStatusSetAt else { return nil }
        return waiting.group
    }

    /// Deletes the answer kept on this device once the server has said it holds one that ends the wait. The copy a launch
    /// starts from is not that yet.
    func clearSavedAgeAnswer() {
        guard hasLoadedCompliance, compliance.adultStatus != .unknown, !isAgeGroupMissingOnServer,
              unsavedAgeAnswer == nil else { return }
        adultAnswerStore.clear(email: accountEmail)
    }

    /// The account's age answer is not on the server, or not read yet: reading works, and voting and other saves wait
    /// (project decision, 2026-12-23). Trying either sends or reads it first, and says so when that fails
    /// (`saveFailure(_:)`).
    var savesWaitForAge: Bool {
        requiresAdultAttestation || isAgeNotRead || isAgeGroupMissingOnServer || unsavedAgeAnswer != nil
    }

    /// What the control that started a failed save says: that the account's age isn't saved while saves wait for it, else
    /// `message`. Trying again also sends the age answer again.
    func saveFailure(_ message: String) -> String {
        savesWaitForAge ? AgeQuestionCopy.notSavedYet : message
    }

    var canPerformUserWrites: Bool {
        guard !compliance.isDeletingOrDeleted, !savesWaitForAge, !savesWaitForAgeCheck, let answer = effectiveAnswer else { return false }
        return answer.status == .attestedAdult || answer.ageGroup == .ages13To17
    }

    func refresh() async {
        isLoading = true
        errorMessage = nil
        // A cancelled refresh did not finish: the launch screen waits for one that does (APPF-22).
        var isFinished = true
        defer {
            isLoading = false
            if isFinished { hasRefreshedOnce = true }
        }

        #if DEBUG
        print("[UserStore] refresh() starting")
        #endif

        do {
            let session = try await Amplify.Auth.fetchAuthSession()
            guard session.isSignedIn else {
                setProfile(.placeholder(), persist: false)
                isProfileLoaded = false
                isLocationKnown = false
                #if DEBUG
                print("[UserStore] not signed in; using placeholder profile")
                #endif
                return
            }

            let currentUser = try await Amplify.Auth.getCurrentUser()
            let attributes = try await Amplify.Auth.fetchUserAttributes()

            // Always populate the base profile from Cognito attributes.
            // Preferences are best-effort so a backend hiccup doesn't blank the whole profile UI.
            let base = UserProfileMapper.baseProfile(userId: currentUser.userId, attributes: attributes)
            if profile.id.trimmedNonEmpty != base.id.trimmedNonEmpty {
                setProfile(base, persist: false)
                isProfileLoaded = false
                isLocationKnown = true
            }

            await refreshComplianceStatus()

            let preferences: [PreferencesItem]
            do {
                preferences = try await preferencesService.getPreferences()
            } catch {
                // Leaving the screen mid-load is not a failure, nor a finished refresh (APPF-22).
                isFinished = !APIErrorResponse.isCancellation(error)
                guard isFinished else { return }
                isProfileLoaded = false
                setUserFacingError(
                    "Could not load your preferences right now.",
                    debug: error,
                    context: "refresh() preferences fetch failed"
                )

                return
            }

            let summary = PreferencesInterpreter.summarize(preferences)

            #if DEBUG
            if !Self.didLogPreferencesSummary {
                Self.didLogPreferencesSummary = true

                let kindCounts = Dictionary(grouping: preferences, by: { $0.kind })
                    .mapValues { $0.count }

                let typeCounts = Dictionary(grouping: preferences, by: { ($0.type ?? "(nil)").trimmingCharacters(in: .whitespacesAndNewlines) })
                    .mapValues { $0.count }

                let congressRawValues = preferences
                    .filter { $0.kind == .congressMember }
                    .map { $0.value }
                    .filter { !$0.isEmpty }

                let invalidCongressIDs = congressRawValues.filter { UUID(uuidString: $0) == nil }
                let mappedFromManifestIDs = invalidCongressIDs.filter { !$0.isEmpty }

                print("[Preferences] total=\(preferences.count) kindCounts=\(kindCounts) typeCounts=\(typeCounts)")
                print("[Preferences] congressMember raw=\(congressRawValues.count) parsedUnique=\(summary.subscribedMemberIDs.count) invalidUUID=\(invalidCongressIDs.count) mappedFromManifestID=\(mappedFromManifestIDs.count)")
                if let sample = invalidCongressIDs.prefix(3).first {
                    print("[Preferences] invalid congressMember sample=\(sample)")
                }
            }
            #endif

            isLocationKnown = true
            setProfile(base.applying(summary))
            didLoadPreferences()

            #if DEBUG
            print(
                "[UserStore] refresh() completed userId=\(currentUser.userId) " +
                "subs: topics=\(summary.subscribedSubCategories.count) " +
                "lifeAreas=\(summary.subscribedLifeAreas.count) " +
                "members=\(summary.subscribedMemberIDs.count) " +
                "contentTypes=\(summary.selectedBillContentTypes.count)"
            )
            #endif
        } catch {
            isFinished = !APIErrorResponse.isCancellation(error)
            guard isFinished else { return }
            isProfileLoaded = false
            setUserFacingError(
                "Could not load your profile right now.",
                debug: error,
                context: "refresh() failed"
            )
            // Keep whatever we last had (or placeholder)
        }
    }

    /// Fast-path refresh: accepts pre-fetched Cognito data so we skip the
    /// redundant fetchAuthSession / getCurrentUser / fetchUserAttributes calls
    /// that the full `refresh()` performs. Only the backend preferences call remains.
    ///
    /// `attributes` is nil when they could not be read. The state and district are among them: the copy saved on the
    /// device then keeps its own, and without a copy the location is not known (`isLocationKnown`).
    func refresh(userId: String, attributes: [AuthUserAttribute]?) async {
        isLoading = true
        errorMessage = nil
        // A cancelled refresh did not finish: the launch screen waits for one that does (APPF-22).
        var isFinished = true
        defer {
            isLoading = false
            if isFinished { hasRefreshedOnce = true }
        }

        #if DEBUG
        print("[UserStore] refresh(userId:attributes:) fast-path starting")
        #endif

        let isSavedCopy = attributes == nil && profile.id.trimmedNonEmpty == userId.trimmedNonEmpty
        let base = isSavedCopy ? profile : UserProfileMapper.baseProfile(userId: userId, attributes: attributes ?? [])
        if profile.id.trimmedNonEmpty != base.id.trimmedNonEmpty {
            setProfile(base, persist: false)
            isProfileLoaded = false
            isLocationKnown = attributes != nil
        }
        await readComplianceAtLaunch()

        let preferences: [PreferencesItem]
        do {
            preferences = try await preferencesService.getPreferences()
        } catch {
            // Leaving the screen mid-load is not a failure, nor a finished refresh (APPF-22).
            isFinished = !APIErrorResponse.isCancellation(error)
            guard isFinished else { return }
            isProfileLoaded = false
            setUserFacingError(
                "Could not load your preferences right now.",
                debug: error,
                context: "refresh(userId:attributes:) preferences fetch failed"
            )
            return
        }

        let summary = PreferencesInterpreter.summarize(preferences)

        #if DEBUG
        if !Self.didLogPreferencesSummary {
            Self.didLogPreferencesSummary = true

            let kindCounts = Dictionary(grouping: preferences, by: { $0.kind })
                .mapValues { $0.count }

            let typeCounts = Dictionary(grouping: preferences, by: { ($0.type ?? "(nil)").trimmingCharacters(in: .whitespacesAndNewlines) })
                .mapValues { $0.count }

            print("[Preferences] total=\(preferences.count) kindCounts=\(kindCounts) typeCounts=\(typeCounts)")
        }
        #endif

        if attributes != nil { isLocationKnown = true }
        setProfile(base.applying(summary))
        didLoadPreferences()

        #if DEBUG
        print(
            "[UserStore] refresh(userId:attributes:) completed " +
            "subs: topics=\(summary.subscribedSubCategories.count) " +
            "lifeAreas=\(summary.subscribedLifeAreas.count) " +
            "members=\(summary.subscribedMemberIDs.count) " +
            "contentTypes=\(summary.selectedBillContentTypes.count)"
        )
        #endif
    }

    func clearForSignOut() {
        setProfile(.placeholder(), persist: false)
        compliance = Self.defaultCompliance
        hasLoadedCompliance = false
        errorMessage = nil
        isLoading = false
        hasRefreshedOnce = false
        isProfileLoaded = false
        isLocationKnown = false
        hasLoadedPreferences = false
        isCompletingOnboarding = false
        showsNewVotesCount = false
        signInEmail = nil
    }

    /// Marks the store as actively refreshing before we surface a cached snapshot.
    /// This keeps downstream observers from treating cache hydration as a completed
    /// network-backed refresh and kicking off duplicate startup work.
    ///
    /// `signInEmail` is the email this session signed in with, nil on a launch that found it signed in (`accountEmail`).
    func prepareForRefreshBootstrap(signInEmail: String? = nil) {
        self.signInEmail = signInEmail
        isLoading = true
        errorMessage = nil
    }

    func hydrateCachedProfileIfAvailable(userId: String) {
        guard let normalizedUserId = userId.trimmedNonEmpty else { return }
        guard let cached = Self.cachedProfile(for: normalizedUserId) else { return }

        setProfile(cached, persist: false)
        errorMessage = nil
        hasRefreshedOnce = true
        isProfileLoaded = true
        isLocationKnown = true

        if let saved = savedAgeAnswer(for: normalizedUserId) {
            compliance = ComplianceSnapshot(
                adultStatus: saved.status,
                adultMethod: nil,
                adultStatusSetAt: saved.setAt,
                deletionStatus: .notRequested,
                canWrite: saved.status == .attestedAdult || saved.ageGroup == .ages13To17,
                ageGroup: saved.ageGroup
            )
        }
    }

    /// Reads `GET /me`. False when it could not be read.
    @discardableResult
    func refreshComplianceStatus() async -> Bool {
        do {
            try await loadCompliance()
            #if DEBUG
            print(
                "[UserStore] compliance refreshed: " +
                "deletionStatus=\(compliance.deletionStatus.rawValue) " +
                "canWrite=\(compliance.canWrite)"
            )
            #endif
            return true
        } catch {
            #if DEBUG
            print("[UserStore] refreshComplianceStatus() failed: \(error.localizedDescription)")
            #endif
            return false
        }
    }

    /// The launch's read of `GET /me`. Without this phone's copy of the age answer the app would open not knowing who the
    /// account is for (`isAgeNotRead`), so a read that fails is tried again, as the attributes' is (`LaunchAttributes`).
    private func readComplianceAtLaunch() async {
        for delay in effectiveAnswer == nil ? LaunchAttributes.delays : [0] {
            guard (try? await AdultAnswerRetry.taskSleep(delay)) != nil else { return }
            if await refreshComplianceStatus() { return }
        }
    }

    /// Reads `GET /me` into `compliance`, and returns it as the server sent it.
    @discardableResult
    private func loadCompliance() async throws -> ComplianceSnapshot {
        let snapshot = try await AccountComplianceService.fetchMe()
        let userId = await resolveCachedAdultStatusUserID()
        if ageAnswerBeingSent == .group(.adult), snapshot.adultStatus == .attestedAdult, isUnderageBlocked {
            // Before the answer opens the account, so the tabs do not show first.
            showsNewVotesCount = true
        }
        compliance = keepingAgeGroup(snapshot, userId: userId)
        if compliance.adultStatus != .attestedAdult { showsNewVotesCount = false }
        hasLoadedCompliance = true
        saveAgeAnswer(SavedAgeAnswer(compliance), userId: userId)
        if compliance.adultStatus == .selfReportedUnder18, let userId {
            // No home address for ages 13 to 17, on a phone that hears of an answer given on another too.
            VerificationAddressStore.clear(userId: userId)
        }
        return snapshot
    }

    /// The age question's Continue on an account that exists.
    ///
    /// Under 13 is sent as under 18 with no group, and throws when that is not saved: the screen says that voting has
    /// stopped, so it must have. The other two throw only when the server holds a different answer by now. When theirs
    /// just can't be saved it waits on this device, and the app opens to read (`savesWaitForAge`).
    func answerAgeQuestion(_ choice: AgeChoice) async throws {
        let replacing = compliance.adultStatus == .unknown ? nil : compliance.adultStatusSetAt ?? ""
        guard let group = choice.group else {
            try await submitAgeAnswer(.under18)
            phoneAgeMark.rememberUnderThirteen(answer: compliance.adultStatusSetAt)
            return
        }
        do {
            try await submitAgeAnswer(.group(group))
        } catch {
            adultAnswerStore.save(group, email: accountEmail, replacing: replacing)
            guard unsavedAgeAnswer != nil else {
                adultAnswerStore.clear(email: accountEmail)
                throw error
            }
            // The waiting answer is not published, and it opens the app.
            objectWillChange.send()
        }
        phoneAgeMark.forgetUnderThirteen(answer: replacing)
    }

    /// Try again where someone votes or saves while the age answer waits: sends it once more. True once nothing waits.
    ///
    /// What the server holds is read first: the answer may have been given on another phone since, and a later one stays.
    @discardableResult
    func saveWaitingAgeAnswer() async -> Bool {
        guard await refreshComplianceStatus() else { return !savesWaitForAge }
        // "18 or older" is not sent from a phone where Apple says otherwise: the root asks who the account is for. While the
        // app waits for a parent, no answer is.
        if let group = unsavedAgeAnswer, !savesWaitForAgeCheck {
            try? await submitAgeAnswer(.group(group))
        }
        clearSavedAgeAnswer()
        return !savesWaitForAge
    }

    /// The first sign-in after Create account, with `email`: sends the answer given there, unless the account has one by
    /// now. True once nothing waits.
    func saveSignUpAgeAnswer(email: String) async -> Bool {
        guard adultAnswerStore.waitingAnswer(email: email) != nil else { return true }
        signInEmail = email
        return await saveWaitingAgeAnswer()
    }

    /// The account was deleted on this phone, so its Under 13 needs no telling from another answer any more. No account can
    /// be made here for the rest of the 30 days all the same.
    func forgetDeletedAccountsAge() {
        phoneAgeMark.forgetAccount(answer: compliance.adultStatusSetAt)
    }

    /// OK on "Your new votes count in results".
    func dismissNewVotesCount() {
        showsNewVotesCount = false
    }

    /// Sends the account's age answer and waits until the server has exactly that one. Throws when it does not.
    func submitAgeAnswer(_ answer: AgeAnswer) async throws {
        ageAnswerBeingSent = answer
        defer { ageAnswerBeingSent = nil }
        let reply: ComplianceSnapshot
        do {
            reply = try await AccountComplianceService.submitAgeAnswer(answer)
        } catch {
            // A 409: another answer was stored first, or the account is being deleted. The screens follow what is stored.
            if APIErrorDebug.httpStatusCode(from: error) == 409 {
                await refreshComplianceStatus()
            }
            throw error
        }
        // What was chosen, with the date the server gave it: a server that predates ages 13 to 17 answers without the
        // group (`keepingAgeGroup`), and an under-18 answer takes a group kept from before away.
        if reply.adultStatus == (answer.isAdult ? .attestedAdult : .selfReportedUnder18) {
            let given = SavedAgeAnswer(status: reply.adultStatus, ageGroup: answer.isAdult ? nil : answer.ageGroup, setAt: reply.adultStatusSetAt)
            saveAgeAnswer(given, userId: await resolveCachedAdultStatusUserID())
        }
        guard answer != .group(.ages13To17) || reply.isAges13To17 else {
            // Kept until a server has the group, wherever it was given.
            adultAnswerStore.save(.ages13To17, email: accountEmail)
            await refreshComplianceStatus()
            throw AccountComplianceService.ServiceError.attestationNotApplied
        }
        try await confirmComplianceAfterAnswer(answer)
    }

    private func confirmComplianceAfterAnswer(_ answer: AgeAnswer) async throws {
        let maxAttempts = 6
        var lastError: Error?

        for attempt in 1...maxAttempts {
            do {
                let stored = try await loadCompliance()
                if Self.didSave(answer, in: stored) {
                    return
                }
            } catch {
                // A cancelled check stops the confirmation instead of retrying it (APPF-22).
                if APIErrorResponse.isCancellation(error) { throw CancellationError() }
                lastError = error
            }

            if attempt < maxAttempts {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }

        if let lastError {
            throw lastError
        }

        throw AccountComplianceService.ServiceError.attestationNotApplied
    }

    /// The server holds exactly `answer`, as `GET /me` sent it. Any other answer is not this one saved.
    private static func didSave(_ answer: AgeAnswer, in stored: ComplianceSnapshot) -> Bool {
        if stored.isDeletingOrDeleted { return true }
        switch answer {
        case .group(.adult): return stored.adultStatus == .attestedAdult
        case .group(.ages13To17): return stored.isAges13To17
        case .under18: return stored.adultStatus == .selfReportedUnder18 && stored.ageGroup == nil
        }
    }

    /// `snapshot`, with 13 to 17 put back when the server left it out of the answer this device knows. A server that
    /// predates ages 13 to 17 sends such an account as plain "under 18", which would close it. The answer's date tells the
    /// two apart: the same date is the same answer, and a later one is a new answer (project decision, 2026-12-23).
    private func keepingAgeGroup(_ snapshot: ComplianceSnapshot, userId: String?) -> ComplianceSnapshot {
        guard snapshot.adultStatus == .selfReportedUnder18, snapshot.ageGroup == nil,
              let setAt = snapshot.adultStatusSetAt,
              let saved = userId.flatMap(savedAgeAnswer(for:)),
              saved.ageGroup == .ages13To17, saved.setAt == setAt else { return snapshot }
        var kept = snapshot
        kept.ageGroup = .ages13To17
        return kept
    }

    private var cachedAdultStatusUserID: String? {
        profile.id.trimmedNonEmpty
    }

    private func savedAgeAnswer(for userId: String) -> SavedAgeAnswer? {
        SavedAgeAnswer(stored: Self.defaults.object(forKey: cachedAdultStatusKey(for: userId)))
    }

    /// Keeps `answer` for the next start. No answer leaves the copy as it is.
    private func saveAgeAnswer(_ answer: SavedAgeAnswer, userId: String?) {
        guard answer.status != .unknown, let userId else { return }
        Self.defaults.set(answer.stored, forKey: cachedAdultStatusKey(for: userId))
    }

    private func resolveCachedAdultStatusUserID() async -> String? {
        if let cachedAdultStatusUserID {
            return cachedAdultStatusUserID
        }

        do {
            let currentUser = try await Amplify.Auth.getCurrentUser()
            return currentUser.userId.trimmedNonEmpty
        } catch {
            return nil
        }
    }

    private func cachedAdultStatusKey(for userId: String) -> String {
        "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)"
    }

    private static func cachedProfileKey(for userId: String) -> String {
        "\(CacheKeys.cachedProfilePrefix)\(userId)"
    }

    /// Reads the cached profile from disk. A copy left in UserDefaults by an
    /// older build is moved to the file cache and deleted on first read.
    private static func cachedProfile(for userId: String) -> UserProfile? {
        if let data = UserProfileDiskCache.data(userId: userId) {
            return decodeCachedProfile(data)
        }

        guard let legacyData = defaults.data(forKey: cachedProfileKey(for: userId)) else {
            return nil
        }

        UserProfileDiskCache.store(legacyData, userId: userId)
        defaults.removeObject(forKey: cachedProfileKey(for: userId))
        return decodeCachedProfile(legacyData)
    }

    /// Topic names are canonicalized (LLM-10): a profile cached by R1 may hold "Social Justice" or
    /// "Identity Politics", and the picker and the Bills matching must see the new names before the
    /// preferences refresh lands (a DELETE with an old name would also delete the new row).
    private static func decodeCachedProfile(_ data: Data) -> UserProfile? {
        do {
            return try JSONDecoder.usingDefaultKeys().decode(UserProfile.self, from: data).canonicalizingTopics()
        } catch {
            AppLog.decodingFailure(error, decoding: UserProfile.self, label: "UserStore cached profile", logger: AppLog.store)
            return nil
        }
    }

    static func clearCachedProfile(userId: String?, defaults: UserDefaults = .standard) {
        guard let userId = userId.trimmedNonEmpty else { return }
        UserProfileDiskCache.remove(userId: userId)
        defaults.removeObject(forKey: cachedProfileKey(for: userId))
    }

    static func clearAllCachedProfiles(defaults: UserDefaults = .standard) {
        UserProfileDiskCache.removeAll()
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(CacheKeys.cachedProfilePrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    private func setProfile(_ updated: UserProfile, persist: Bool = true) {
        let previousSuppressState = suppressProfileCacheWrite
        suppressProfileCacheWrite = !persist
        profile = updated
        suppressProfileCacheWrite = previousSuppressState
    }

    private func persistCachedProfileIfPossible(_ profile: UserProfile) {
        // The next launch takes the copy's location as the account's (`isLocationKnown`).
        guard isLocationKnown, let userId = profile.id.trimmedNonEmpty else { return }
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(profile) else { return }

        UserProfileDiskCache.store(data, userId: userId)
        // Drop any copy an older build left in UserDefaults.
        Self.defaults.removeObject(forKey: Self.cachedProfileKey(for: userId))
    }

    // MARK: - Onboarding helpers

    func setCompletingOnboarding(_ isCompleting: Bool) {
        isCompletingOnboarding = isCompleting
    }

    /// "Skip for now" on "Where do you vote?" (UX-40): remembered for this account on this device, and the setup screen
    /// stops holding itself, so the tabs open. Nothing is sent to the server.
    func skipLocationSetup() {
        setLocationSkip(.skipped)
        isCompletingOnboarding = false
    }

    /// The account skipped "Where do you vote?" on this device, so the root does not ask again (`SignedInGate`).
    var hasSkippedLocationSetup: Bool {
        locationSkip != nil
    }

    /// The one reminder for someone who skipped shows on Bills, for as long as the account has no location.
    var showsLocationReminder: Bool {
        locationSkip == .reminding && lacksLocationAfterRefresh
    }

    /// This account saved a vote (`asksForTopics(afterVote:)`), or the topic prompt that vote brought has closed: the
    /// reminder shows, or waits while the prompt is up (`LocationReminderPolicy`).
    func updateLocationReminder(isTopicPromptUp: Bool) {
        guard let next = LocationReminderPolicy.skip(locationSkip, isTopicPromptUp: isTopicPromptUp) else { return }
        setLocationSkip(next)
    }

    /// The reminder's Not now.
    func endLocationReminder() {
        setLocationSkip(.reminded)
    }

    private func setLocationSkip(_ skip: LocationSkip) {
        guard profile.id.trimmedNonEmpty != nil, skip != locationSkip else { return }
        FirstRunStorage.setLocationSkip(skip, userID: profile.id)
        locationSkip = skip
    }

    /// True when the profile has no state or no district, so "Where do you vote?" is needed.
    /// Topics are no longer required (spec D 2.5.3): they are asked after the first vote.
    var needsOnboarding: Bool {
        OnboardingGate.needsLocationSetup(profile)
    }

    /// Only show onboarding once the profile has loaded (`isProfileLoaded`) and its location was read
    /// (`isLocationKnown`). If refresh failed (for example, offline cold start), avoid forcing
    /// users into account setup based on placeholder data.
    var shouldShowOnboarding: Bool {
        lacksLocationAfterRefresh && canPerformUserWrites
    }

    /// The account's profile loaded and is known to have no state or district: `shouldShowOnboarding` without
    /// its write check. The root uses it for an account whose sign-up age answer has not reached the
    /// server yet (`SignedInGate`): the server accepts that account's writes. It does not read `errorMessage`, which a
    /// save that failed sets too.
    var lacksLocationAfterRefresh: Bool {
        hasRefreshedOnce && !isLoading && isProfileLoaded && isLocationKnown && needsOnboarding
    }

    /// Updates the Cognito-backed profile location fields.
    ///
    /// Implementation notes:
    /// - `state` is stored in a Cognito custom attribute `custom:state`.
    /// - `district` is stored in a Cognito custom attribute `custom:district`.
    func updateLocation(state: String, district: String) async throws {
        let cleanedState = state.uppercasedTrimmed
        let cleanedDistrict = district.trimmed

        guard !cleanedState.isEmpty else { return }
        guard !cleanedDistrict.isEmpty else { return }

        let previous = profile
        setProfile(profile.updating(state: cleanedState, district: cleanedDistrict))

        do {
            _ = try await Amplify.Auth.update(userAttribute: AuthUserAttribute(.custom("state"), value: cleanedState))
            _ = try await Amplify.Auth.update(userAttribute: AuthUserAttribute(.custom("district"), value: cleanedDistrict))
        } catch {
            setProfile(previous)
            setUserFacingError(
                "Couldn't save your location.",
                debug: error,
                context: "updateLocation() failed"
            )
            throw error
        }
    }

    /// Verifies district using a full street address (higher-confidence mode).
    ///
    /// Call this when user supplies a real address. The API resolves state/district from address.
    /// We then mirror resolved state/district into Cognito custom attributes.
    @discardableResult
    func verifyDistrictWithAddress(
        line1: String,
        line2: String? = nil,
        city: String,
        state: String,
        zip: String,
        claimedDistrict: String? = nil
    ) async throws -> DistrictVerificationStatus {
        let status = try await DistrictVerificationService.submitAddress(
            line1: line1,
            line2: line2,
            city: city,
            state: state,
            zip: zip,
            claimedDistrict: claimedDistrict
        )

        if let resolved = status.resolved {
            let resolvedState = resolved.state.uppercasedTrimmed
            let resolvedDistrict =
                DistrictNormalization.normalize(resolved.districtId, userState: resolvedState)
                ?? resolved.districtId.trimmed

            let previous = profile
            setProfile(profile.updating(state: resolvedState, district: resolvedDistrict))

            do {
                _ = try await Amplify.Auth.update(userAttribute: AuthUserAttribute(.custom("state"), value: resolvedState))
                _ = try await Amplify.Auth.update(userAttribute: AuthUserAttribute(.custom("district"), value: resolvedDistrict))
            } catch {
                setProfile(previous)
                setUserFacingError(
                    "Couldn't save your verified district.",
                    debug: error,
                    context: "verifyDistrictWithAddress() profile sync failed"
                )
                throw error
            }
        }

        return status
    }

    /// Manual location mode (no address), useful to intentionally remove address-based verification.
    @discardableResult
    func removeAddressVerificationKeepLocation() async throws -> DistrictVerificationStatus {
        let cleanedState = profile.state.uppercasedTrimmed
        let cleanedDistrict = profile.district.trimmed

        guard !cleanedState.isEmpty else {
            throw DistrictVerificationService.ServiceError.invalidInput("State is required.")
        }
        guard !cleanedDistrict.isEmpty else {
            throw DistrictVerificationService.ServiceError.invalidInput("District is required.")
        }

        return try await DistrictVerificationService.removeAddressByManualSelection(
            state: cleanedState,
            district: cleanedDistrict
        )
    }

    /// Sets initial preferences in bulk. Intended for the first-run onboarding flow.
    func setInitialPreferences(subCategories: [String], lifeAreas: [String]) async throws {
        guard await canSaveFollowedTopics() else { throw ValidationError.ageNotSaved }

        // Current topic names only (LLM-10): the picker never offers an old name, and this keeps it so.
        let cleanedSubCategories = SubscriptionsConfig.canonicalTopics(subCategories.compactMap { $0.trimmedNonEmpty })
        let cleanedLifeAreas = lifeAreas
            .compactMap { $0.trimmedNonEmpty }

        let previous = profile
        setProfile(profile.updating(
            subscribedSubCategories: Array(Set(cleanedSubCategories)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending },
            subscribedLifeAreas: Array(Set(cleanedLifeAreas)).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        ))

        let items = PreferencesMutations.categoryItems(for: cleanedSubCategories)
            + PreferencesMutations.lifeAreaItems(for: cleanedLifeAreas)

        do {
            if !items.isEmpty {
                try await putPreferences(items)
            }
        } catch {
            if APIErrorDebug.httpStatusCode(from: error) == 403 {
                await refreshComplianceStatus()
            }
            setProfile(previous)
            setUserFacingError(
                "Couldn't save your topics.",
                debug: error,
                context: "setInitialPreferences() failed"
            )
            throw error
        }
    }

    /// Follows these members in one save. A failure unfollows only the ones it followed: an unfollow saved meanwhile stays.
    ///
    /// - Parameter reportsFailure: false leaves `errorMessage` alone when the save fails: the control that started it
    ///   says so (UX-48; the departed-follows notice's Follow your representatives, REL-46 A4).
    func subscribeToCongressMembers(manifestIds: [String], reportsFailure: Bool = true) async throws {
        let cleaned = manifestIds
            .compactMap { $0.trimmedNonEmpty }

        guard !cleaned.isEmpty else { return }

        let newUUIDs = cleaned.map { UUID.deterministic(from: $0) }
        let added = Set(newUUIDs).subtracting(profile.subscribedMemberIDs)

        let next = Array(Set(profile.subscribedMemberIDs).union(newUUIDs)).sorted { $0.uuidString < $1.uuidString }
        setProfile(profile.updating(subscribedMemberIDs: next))

        let items = PreferencesMutations.congressMemberItems(values: cleaned)

        do {
            try await putPreferences(items)
        } catch {
            setProfile(profile.updating(subscribedMemberIDs: profile.subscribedMemberIDs.filter { !added.contains($0) }))
            if reportsFailure {
                setUserFacingError("Couldn't follow those members.", debug: error, context: "subscribeToCongressMembers() failed")
            } else {
                logFailure(error, context: "subscribeToCongressMembers() failed")
            }
            throw error
        }
        rememberMemberPreferenceValues(cleaned)
        archiveFollowedMembersFromCachedManifest()
    }

    /// Before the topic picker's Save. An age answer that waits goes first, so tapping Save again is also its Try again.
    private func canSaveFollowedTopics() async -> Bool {
        if !canPerformUserWrites { await saveWaitingAgeAnswer() }
        return canPerformUserWrites
    }

    /// `PUT /preferences`, once the age answer is saved (`savesWaitForAge`).
    private func putPreferences(_ items: [PreferencesItem]) async throws {
        try await waitForAge()
        try await preferencesService.putPreferences(items)
    }

    /// `DELETE /preferences`, as `putPreferences`.
    private func deletePreferences(_ items: [PreferencesItem]) async throws {
        try await waitForAge()
        try await preferencesService.deletePreferences(items)
    }

    /// Sends the age answer that waits, if any, and throws while it still does. It throws too while Apple's age check says so
    /// (`savesWaitForAgeCheck`), which an answer read just now can bring; the root shows why then.
    private func waitForAge() async throws {
        if savesWaitForAge {
            guard await saveWaitingAgeAnswer() else { throw ValidationError.ageNotSaved }
        }
        guard !savesWaitForAgeCheck else { throw ValidationError.ageNotSaved }
    }

    // MARK: - Follow mutations (optimistic + backend sync)

    /// Replaces the followed topics and life areas (the topic picker's Save, spec D 2.5.7): adds,
    /// then deletes, each list's difference from the profile, and restores both on any failure.
    ///
    /// Names are compared as current names (LLM-10), so a legacy name still in the profile is never
    /// sent in a DELETE: the server deletes the old and the new row for either name, which would
    /// remove the topic just followed.
    func updateFollowedTopics(topics: [String], lifeAreas: [String]) async throws {
        guard await canSaveFollowedTopics() else { throw ValidationError.ageNotSaved }

        let byName: (String, String) -> Bool = { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let previousTopics = SubscriptionsConfig.canonicalTopics(profile.subscribedSubCategories)
        let previousLifeAreas = profile.subscribedLifeAreas
        let updatedTopics = SubscriptionsConfig.canonicalTopics(topics.compactMap { $0.trimmedNonEmpty }).sorted(by: byName)
        let updatedLifeAreas = Array(Set(lifeAreas.compactMap { $0.trimmedNonEmpty })).sorted(by: byName)

        let (topicsToAdd, topicsToRemove) = PreferencesMutations.diffStrings(previous: previousTopics, updated: updatedTopics)
        let (areasToAdd, areasToRemove) = PreferencesMutations.diffStrings(previous: previousLifeAreas, updated: updatedLifeAreas)
        let addItems = PreferencesMutations.categoryItems(for: topicsToAdd) + PreferencesMutations.lifeAreaItems(for: areasToAdd)
        let removeItems = PreferencesMutations.categoryItems(for: topicsToRemove) + PreferencesMutations.lifeAreaItems(for: areasToRemove)
        guard !addItems.isEmpty || !removeItems.isEmpty else { return }

        let previous = profile
        setProfile(profile.updating(subscribedSubCategories: updatedTopics, subscribedLifeAreas: updatedLifeAreas))

        do {
            if !addItems.isEmpty {
                try await putPreferences(addItems)
            }
            if !removeItems.isEmpty {
                try await deletePreferences(removeItems)
            }
        } catch {
            if APIErrorDebug.httpStatusCode(from: error) == 403 {
                await refreshComplianceStatus()
            }
            setProfile(profile.updating(
                subscribedSubCategories: previous.subscribedSubCategories,
                subscribedLifeAreas: previous.subscribedLifeAreas
            ))
            setUserFacingError(
                "Couldn't update the topics you follow.",
                debug: error,
                context: "updateFollowedTopics() failed"
            )
            throw error
        }
    }

    /// Replace the subscribed sub-categories with `newSubs` (optimistic + backend sync).
    func updateSubscribedSubCategories(_ newSubs: [String]) {
        Task { await updateSubscribedSubCategoriesAsync(newSubs) }
    }

    private func updateSubscribedSubCategoriesAsync(_ newSubs: [String]) async {
        // Compared as current names (LLM-10): see `updateFollowedTopics`.
        let previous = SubscriptionsConfig.canonicalTopics(profile.subscribedSubCategories)
        let updated = SubscriptionsConfig.canonicalTopics(newSubs)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        setProfile(profile.updating(subscribedSubCategories: updated))

        // Compute diffs: additions and removals
        let (toAdd, toRemove) = PreferencesMutations.diffStrings(previous: previous, updated: updated)

        #if DEBUG
        print("[UserStore] updateSubscribedSubCategoriesAsync() diffs -> toAdd=\(toAdd) toRemove=\(toRemove)")
        #endif

        // Build PreferenceItem payloads
        let addItems = PreferencesMutations.categoryItems(for: toAdd)
        let removeItems = PreferencesMutations.categoryItems(for: toRemove)

        #if DEBUG
        print("[UserStore] updateSubscribedSubCategoriesAsync() prepared payloads -> addItems=\(addItems) removeItems=\(removeItems)")
        #endif
        do {
            // First add new prefs (if any), then delete removed prefs (if any).
            if !addItems.isEmpty {
                #if DEBUG
                print("[UserStore] calling PreferencesService.putPreferences(addItems.count=\(addItems.count))")
                #endif
                try await putPreferences(addItems)
            }

            if !removeItems.isEmpty {
                #if DEBUG
                print("[UserStore] calling PreferencesService.deletePreferences(removeItems.count=\(removeItems.count))")
                #endif
                try await deletePreferences(removeItems)
            }
        } catch {
            // rollback on any failure
            setProfile(profile.updating(subscribedSubCategories: previous))
            setUserFacingError(
                "Couldn't update the topics you follow.",
                debug: error,
                context: "updateSubscribedSubCategoriesAsync() failed"
            )
        }
    }

    /// Replace the subscribed life areas with `newAreas` (optimistic + backend sync).
    func updateSubscribedLifeAreas(_ newAreas: [String]) {
        Task { await updateSubscribedLifeAreasAsync(newAreas) }
    }

    private func updateSubscribedLifeAreasAsync(_ newAreas: [String]) async {
        let previous = profile.subscribedLifeAreas
        let updated = newAreas.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        setProfile(profile.updating(subscribedLifeAreas: updated))

        // Compute diffs: additions and removals
        let (toAdd, toRemove) = PreferencesMutations.diffStrings(previous: previous, updated: updated)

        #if DEBUG
        print("[UserStore] updateSubscribedLifeAreasAsync() diffs -> toAdd=\(toAdd) toRemove=\(toRemove)")
        #endif

        // Build PreferenceItem payloads
        let addItems = PreferencesMutations.lifeAreaItems(for: toAdd)
        let removeItems = PreferencesMutations.lifeAreaItems(for: toRemove)

        #if DEBUG
        print("[UserStore] updateSubscribedLifeAreasAsync() prepared payloads -> addItems=\(addItems) removeItems=\(removeItems)")
        #endif

        do {
            if !addItems.isEmpty {
                #if DEBUG
                print("[UserStore] calling PreferencesService.putPreferences(addItems.count=\(addItems.count))")
                #endif
                try await putPreferences(addItems)
            }

            if !removeItems.isEmpty {
                #if DEBUG
                print("[UserStore] calling PreferencesService.deletePreferences(removeItems.count=\(removeItems.count))")
                #endif
                try await deletePreferences(removeItems)
            }
        } catch {
            // rollback on any failure
            setProfile(profile.updating(subscribedLifeAreas: previous))
            setUserFacingError(
                "Couldn't update the life areas you follow.",
                debug: error,
                context: "updateSubscribedLifeAreasAsync() failed"
            )
        }
    }

    /// Replaces the bill types (App settings' switches): optimistic, then saved. The task's value is false when the
    /// save failed and the old types were put back; the switch that started it says so (UX-48).
    @discardableResult
    func updateSelectedBillContentTypes(_ newTypes: [BillContentTypePreference]) -> Task<Bool, Never> {
        Task { await updateSelectedBillContentTypesAsync(newTypes) }
    }

    private func updateSelectedBillContentTypesAsync(_ newTypes: [BillContentTypePreference]) async -> Bool {
        let allTypes = Set(BillContentTypePreference.allCases)
        let cleanedSet = Set(newTypes)
        guard !cleanedSet.isEmpty else { return true }

        let previous = profile.selectedBillContentTypes
        let explicitSelection = cleanedSet == allTypes
            ? []
            : Array(cleanedSet).sorted { $0.sortOrder < $1.sortOrder }

        setProfile(profile.updating(selectedBillContentTypes: explicitSelection))

        let (toAddRaw, toRemoveRaw) = PreferencesMutations.diffStrings(
            previous: previous.map(\.rawValue),
            updated: explicitSelection.map(\.rawValue)
        )

        let addItems = PreferencesMutations.contentTypeItems(
            for: toAddRaw.compactMap(BillContentTypePreference.init(rawValue:))
        )
        let removeItems = PreferencesMutations.contentTypeItems(
            for: toRemoveRaw.compactMap(BillContentTypePreference.init(rawValue:))
        )

        do {
            if !addItems.isEmpty {
                try await putPreferences(addItems)
            }

            if !removeItems.isEmpty {
                try await deletePreferences(removeItems)
            }
        } catch {
            setProfile(profile.updating(selectedBillContentTypes: previous))
            logFailure(error, context: "updateSelectedBillContentTypesAsync() failed")
            return false
        }
        return true
    }

    /// Unfollows a member: optimistic, then saved. False when the save failed and the member was followed again.
    @discardableResult
    func removeMember(_ memberId: UUID) -> Task<Bool, Never> {
        removeMembers([memberId])
    }

    /// Unfollows members in one `DELETE /preferences` (the departed-follows notice's Unfollow, REL-46 A4): optimistic,
    /// then saved. The DELETE names what each member's rows store (`PreferencesMutations.congressMemberDeleteValues`),
    /// so a follow an older build saved as a UUID string goes too. The task's value is false when the save failed and
    /// the members were followed again; the control that started it says so (UX-48), and `errorMessage` is left alone.
    @discardableResult
    func removeMembers(_ memberIds: [UUID]) -> Task<Bool, Never> {
        Task { await removeMembersAsync(memberIds) }
    }

    /// Follows or unfollows a member (Follow on the member page, Unfollow on the Congress tab): optimistic, then
    /// saved. The task's value is false when the save failed and the old follows were put back; the control that
    /// started it says so (UX-48).
    @discardableResult
    func toggleMemberSubscription(manifestId: String) -> Task<Bool, Never> {
        Task {
            let uuid = UUID.deterministic(from: manifestId)
            let subscribed = profile.subscribedMemberIDs.contains(uuid)
            return await setMemberSubscribedAsync(manifestId: manifestId, subscribed: !subscribed)
        }
    }

    private func setMemberSubscribedAsync(manifestId: String, subscribed: Bool) async -> Bool {
        let cleanedManifestId = manifestId.trimmed
        guard !cleanedManifestId.isEmpty else { return true }

        let memberUUID = UUID.deterministic(from: cleanedManifestId)
        let previous = profile.subscribedMemberIDs

        let next: [UUID]
        if subscribed {
            next = Array(Set(previous).union([memberUUID])).sorted { $0.uuidString < $1.uuidString }
        } else {
            next = previous.filter { $0 != memberUUID }
        }

        // An unfollow names what the member's rows store (REL-46 A4): an older build saved some as a UUID string.
        let stored = profile.memberPreferenceValues[memberUUID] ?? []
        let values = subscribed
            ? [cleanedManifestId]
            : PreferencesMutations.congressMemberDeleteValues(storedValues: stored, manifestId: cleanedManifestId, uuid: memberUUID)

        setProfile(profile.updating(subscribedMemberIDs: next))

        let items = PreferencesMutations.congressMemberItems(values: values)

        do {
            if subscribed {
                try await putPreferences(items)
            } else {
                try await deletePreferences(items)
            }
        } catch {
            setProfile(profile.updating(subscribedMemberIDs: previous))
            logFailure(error, context: "setMemberSubscribedAsync() failed")
            return false
        }
        if subscribed {
            rememberMemberPreferenceValues([cleanedManifestId])
            archiveFollowedMembersFromCachedManifest()
        } else {
            forgetUnfollowedMembers([memberUUID])
        }
        return true
    }

    // MARK: - Watch sync

    /// Add a bill GUID to the backend watchlist (optimistic + backend sync).
    ///
    /// - Parameters:
    ///   - rollbackOnFailure: When true, restore the previous watch list if backend sync fails.
    ///     Backfill callers can pass false to avoid retry loops when auth/backend is temporarily forbidden.
    ///   - onRollback: Runs just before a failed save restores the previous watch list, in the same turn.
    /// - Returns: The save, or nil when the profile already holds every guid. Its value is false when the save
    ///   failed (or user writes are not allowed); the Watch control says so (UX-48).
    @discardableResult
    func addWatch(guid: String, rollbackOnFailure: Bool = true, onRollback: (() -> Void)? = nil) -> Task<Bool, Never>? {
        addWatches(guids: [guid], rollbackOnFailure: rollbackOnFailure, onRollback: onRollback)
    }

    /// Add many bill GUIDs to the backend watchlist in a single request.
    ///
    /// Used by cache backfill so we don't issue one network request per bill.
    @discardableResult
    func addWatches(
        guids: [String],
        rollbackOnFailure: Bool = true,
        onRollback: (() -> Void)? = nil
    ) -> Task<Bool, Never>? {
        let cleanedUnique = Array(
            Set(
                guids.compactMap { $0.trimmedNonEmpty }
            )
        ).sorted()
        guard !cleanedUnique.isEmpty else { return nil }

        let previous = profile.watchedBillGUIDs
        let previousSet = Set(previous)
        let toAdd = cleanedUnique.filter { !previousSet.contains($0) }
        guard !toAdd.isEmpty else { return nil }

        let updated = Array(previousSet.union(toAdd)).sorted()
        setProfile(profile.updating(watchedBillGUIDs: updated))

        return Task {
            if savesWaitForAge { await saveWaitingAgeAnswer() }
            guard canPerformUserWrites else {
                if rollbackOnFailure {
                    onRollback?()
                    setProfile(profile.updating(watchedBillGUIDs: previous))
                }
                #if DEBUG
                print("[UserStore] addWatches() skipped; user writes are currently ineligible")
                #endif
                return false
            }

            do {
                let items = PreferencesMutations.watchItems(for: toAdd)
                try await putPreferences(items)
                return true
            } catch {
                if APIErrorDebug.httpStatusCode(from: error) == 403 {
                    await refreshComplianceStatus()
                }
                if rollbackOnFailure {
                    onRollback?()
                    setProfile(profile.updating(watchedBillGUIDs: previous))
                }
                #if DEBUG
                print("[UserStore] addWatches() error -> \(PreferencesService.debugString(for: error))")
                #endif
                return false
            }
        }
    }

    /// Remove a bill GUID from the backend watchlist (optimistic + backend sync).
    ///
    /// - Returns: The save, or nil when the profile does not hold the guid. Its value is false when the save failed
    ///   and the watch was put back; the Watch control says so (UX-48).
    @discardableResult
    func removeWatch(guid: String) -> Task<Bool, Never>? {
        let cleaned = guid.trimmed
        guard !cleaned.isEmpty else { return nil }
        guard profile.watchedBillGUIDs.contains(cleaned) else { return nil }

        let previous = profile.watchedBillGUIDs
        let updated = previous.filter { $0 != cleaned }
        setProfile(profile.updating(watchedBillGUIDs: updated))

        return Task {
            do {
                let items = PreferencesMutations.watchItems(for: [cleaned])
                try await deletePreferences(items)
                return true
            } catch {
                setProfile(profile.updating(watchedBillGUIDs: previous))
                #if DEBUG
                print("[UserStore] removeWatch() error -> \(PreferencesService.debugString(for: error))")
                #endif
                return false
            }
        }
    }

    private enum ValidationError: UserFacingError {
        case ageNotSaved

        nonisolated var errorDescription: String? {
            switch self {
            case .ageNotSaved: return AgeQuestionCopy.notSavedYet
            }
        }
    }

    private func setUserFacingError(_ message: String, debug error: Error, context: String) {
        errorMessage = message
        logFailure(error, context: context)
    }

    /// A failed save in the debug log only. Watch, Follow and the bill types leave `errorMessage` alone: the control
    /// that started the save says it failed (UX-48).
    private func logFailure(_ error: Error, context: String) {
        #if DEBUG
        print("[UserStore] \(context): \(PreferencesService.debugString(for: error))")
        #endif
    }

}

// MARK: - Unfollowing by stored value, and the followed-members archive (REL-46 A4)

extension UserStore {
    private func removeMembersAsync(_ memberIds: [UUID]) async -> Bool {
        let removed = Set(memberIds).intersection(profile.subscribedMemberIDs)
        guard !removed.isEmpty else { return true }
        // A profile cached before 1.3 has no stored values: the member's id in the list, else in the archive.
        let manifestIDs = FollowedMembersArchive.manifestIDs(for: removed, manifest: congressService.cachedCongressMembersManifest() ?? [], entries: archivedFollowedMembers)
        let values = profile.congressMemberDeleteValues(for: removed, manifestIDs: manifestIDs)
        setProfile(profile.updating(subscribedMemberIDs: profile.subscribedMemberIDs.filter { !removed.contains($0) }))

        do {
            try await deletePreferences(PreferencesMutations.congressMemberItems(values: values))
        } catch {
            // Only these members come back, so a follow saved meanwhile stays.
            let restored = Set(profile.subscribedMemberIDs).union(removed).sorted { $0.uuidString < $1.uuidString }
            setProfile(profile.updating(subscribedMemberIDs: restored))
            logFailure(error, context: "removeMembersAsync() failed")
            return false
        }
        forgetUnfollowedMembers(removed)
        return true
    }

    /// A refresh set the follows from the server (`hasLoadedPreferences`), so the profile is the account's
    /// (`isProfileLoaded`); the archive takes those the cached list names.
    private func didLoadPreferences() {
        hasLoadedPreferences = true
        isProfileLoaded = true
        archiveFollowedMembersFromCachedManifest()
    }

    /// Notes the values a follow just saved, so its unfollow names them.
    private func rememberMemberPreferenceValues(_ manifestIds: [String]) {
        let updated = profile.rememberingMemberPreferenceValues(manifestIds)
        if updated != profile { setProfile(updated) }
    }

    /// After an unfollow saved: forgets the members' stored values and takes them out of the archive, unless they were
    /// followed again meanwhile.
    private func forgetUnfollowedMembers(_ memberIds: Set<UUID>) {
        let unfollowed = memberIds.subtracting(profile.subscribedMemberIDs)
        guard !unfollowed.isEmpty else { return }
        let updated = profile.forgettingMemberPreferenceValues(unfollowed)
        if updated != profile { setProfile(updated) }
        updateFollowedMembersArchive(FollowedMembersArchive.removing(unfollowed, from: archivedFollowedMembers))
    }

    /// Adds or updates, in this account's archive, the followed members `manifest` lists, and keeps the others: a
    /// member who left Congress keeps their name (`FollowedMembersArchive`). Runs where the follows load or change,
    /// with the cached members list, and when the members list changes on the Congress tab and on Profile, so the
    /// archive fills even if the Congress tab is never opened.
    func archiveFollowedMembers(listedIn manifest: [CongressMemberManifestItem]) {
        guard !manifest.isEmpty, !profile.subscribedMemberIDs.isEmpty else { return }
        let followed = Set(profile.subscribedMemberIDs)
        updateFollowedMembersArchive(FollowedMembersArchive.upserting(archivedFollowedMembers, followedIDs: followed, manifest: manifest))
    }

    /// `archiveFollowedMembers(listedIn:)` with the members list on disk, the one `CongressMembersManifestStore` reads.
    private func archiveFollowedMembersFromCachedManifest() {
        guard !profile.subscribedMemberIDs.isEmpty, let manifest = congressService.cachedCongressMembersManifest() else { return }
        archiveFollowedMembers(listedIn: manifest)
    }

    /// Stores `entries` as this account's archive when they differ from it.
    private func updateFollowedMembersArchive(_ entries: [FollowedMembersArchive.Entry]) {
        guard let userId = profile.id.trimmedNonEmpty, userId == archivedFollowedMembersUserId else { return }
        guard entries != archivedFollowedMembers else { return }
        FollowedMembersArchive.store(entries, userId: userId)
        archivedFollowedMembers = entries
    }

    /// Reads the account's archive once its profile is set; a signed-out profile has none.
    private func loadFollowedMembersArchiveIfAccountChanged() {
        let userId = profile.id.trimmedNonEmpty
        guard userId != archivedFollowedMembersUserId else { return }
        archivedFollowedMembersUserId = userId
        archivedFollowedMembers = userId.map { FollowedMembersArchive.entries(userId: $0) } ?? []
    }
}

/// The age answer `UserStore` keeps on this device for a start without a connection. The date tells a new answer from an
/// old one.
private struct SavedAgeAnswer: Equatable {
    var status: AdultEligibilityStatus
    var ageGroup: AgeGroup?
    var setAt: String?

    init(status: AdultEligibilityStatus, ageGroup: AgeGroup?, setAt: String?) {
        self.status = status
        self.ageGroup = ageGroup
        self.setAt = setAt
    }

    init(_ snapshot: ComplianceSnapshot) {
        self.init(status: snapshot.adultStatus, ageGroup: snapshot.ageGroup, setAt: snapshot.adultStatusSetAt)
    }

    /// Reads what `stored` wrote, and the status alone that apps 1.1 to 1.3 kept under the same name.
    init?(stored: Any?) {
        let fields = stored as? [String: String] ?? (stored as? String).map { ["status": $0] }
        guard let fields, let status = fields["status"].flatMap(AdultEligibilityStatus.init(rawValue:)), status != .unknown else { return nil }
        self.init(status: status, ageGroup: fields["ageGroup"].flatMap(AgeGroup.init(rawValue:)), setAt: fields["setAt"])
    }

    var stored: [String: String] {
        var fields = ["status": status.rawValue]
        fields["ageGroup"] = ageGroup?.rawValue
        fields["setAt"] = setAt
        return fields
    }
}

@MainActor
enum UserLocalDataPurge {
    static func purge(userId: String?, defaults: UserDefaults = .standard) {
        // The member pages' records and the account's own votes read with them (UX-39d), held in memory.
        CongressMemberRecordCache.shared.removeAll()
        guard let userId = userId.trimmedNonEmpty else {
            clearAllKnownUserData(defaults: defaults)
            return
        }
        UserStore.clearCachedProfile(userId: userId, defaults: defaults)
        defaults.removeObject(forKey: "\(AccountComplianceStorage.cachedAdultStatusKeyPrefix)\(userId)")
        UserDefaultsReadStateStore.clear(scope: .user(userId), defaults: defaults)
        BillsStore.clearCachedBills(scope: userId, defaults: defaults)
        BillVoteCache.clearPersistence(scope: userId, defaults: defaults)
        BillAlertsStore.clearCache(scope: userId, defaults: defaults)
        CivicScoreStore.clearCache(scope: userId, userDefaults: defaults)
        WeeklyDigestStore.clearCache(scope: userId, defaults: defaults)
        RecentActionsStore.clearCache(scope: userId, defaults: defaults)
        FollowedMembersArchive.remove(userId: userId)
        VoteExportFolder.standard.removeAll()
        clearLegacyUserData(defaults: defaults)
    }

    private static func clearLegacyUserData(defaults: UserDefaults) {
        BillsStore.clearCachedBills(scope: nil, defaults: defaults)
        BillVoteCache.clearLegacyPersistence(defaults: defaults)
        BillAlertsStore.clearLegacyCache(defaults: defaults)
        CivicScoreStore.clearLegacyCache(userDefaults: defaults)
    }

    private static func clearAllKnownUserData(defaults: UserDefaults) {
        UserStore.clearAllCachedProfiles(defaults: defaults)
        WeeklyDigestStore.clearAllCaches(defaults: defaults)
        RecentActionsStore.clearAllCaches(defaults: defaults)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(AccountComplianceStorage.cachedAdultStatusKeyPrefix) {
            defaults.removeObject(forKey: key)
        }
        // A vote not saved yet is sent again on its own (APPF-30 step 2): none may wait for the next account.
        BillVoteCache.clearAllUnsavedVotes(defaults: defaults)
        FollowedMembersArchive.removeAll()
        VoteExportFolder.standard.removeAll()
        clearLegacyUserData(defaults: defaults)
    }
}
