import SwiftUI

/// How a location edit ended (spec D 4.1), passed to `LocationEditorView`'s `onDone`.
struct LocationEditorResult: Equatable {
    enum Method: Equatable {
        /// "Find my district": the address was geocoded (verified, or capped as not verified).
        case address
        /// "Choose your district": picked by the user, not verified.
        case chosenDistrict
    }

    /// Postal code, such as "VA".
    let state: String
    /// As stored in the profile: "11", or "At-Large".
    let district: String
    let method: Method
    /// The server's verification state after the save.
    let verification: DistrictVerificationStatus
    /// The district's senators and House member, from the members manifest (may be empty offline).
    let representatives: [CongressMemberManifestItem]
    /// The representatives were followed (setup always tries; Profile only on request).
    let followedRepresentatives: Bool

    var isVerified: Bool { verification.verified }
    /// Geocoded, but the address already has the most verified accounts allowed (C2 INT-03).
    var isAddressCapped: Bool { verification.isAddressCapped }
    /// "VA-11", "AK at-large".
    var locationLabel: String { DistrictPickerModel.locationLabel(state: state, district: district) }

    func withFollowedRepresentatives(_ followed: Bool) -> LocationEditorResult {
        LocationEditorResult(
            state: state,
            district: district,
            method: method,
            verification: verification,
            representatives: representatives,
            followedRepresentatives: followed
        )
    }
}

/// "Where do you vote?" (spec D 2.5.3): one screen to set the district, by address (verified) or by
/// picking it (not verified). Shared by first-run setup (`LocationSetupView`) and Profile's Change.
///
/// An account for ages 13 to 17 is never asked for its address (project decision, 2026-12-23): for it the screen is "Who
/// represents you?", with the state and district list alone, and nothing about verified or national results.
///
/// Hosts wrap it in a `NavigationStack`. In `.profile` it shows a Cancel button and dismisses itself
/// after `onDone`; in `.setup` it ends at Continue, which follows the representatives, or at "Skip for now".
struct LocationEditorView: View {
    enum Context: Equatable {
        case setup
        case profile
    }

    let context: Context
    /// Called when the district is saved, as the success panel appears (before Continue or Done).
    let onSaved: (LocationEditorResult) -> Void
    /// Called at Continue (setup) or Done (Profile).
    let onDone: (LocationEditorResult) -> Void
    /// Setup's "Skip for now", at the end of the form over Sign out (UX-40); nil in Profile. Not on the success panel,
    /// where the district is saved.
    let onSkip: (() -> Void)?
    /// Setup's "Sign out", a plain text button at the end of the form (spec 4.16, frame 18); nil in Profile.
    /// The success panel (frame 19) has only Continue.
    let onSignOut: (() -> Void)?
    let isSignOutDisabled: Bool

    private let congressService: any CongressServicing
    private let saveChosenLocation: (@MainActor (_ state: String, _ district: String) async throws -> Void)?

    /// - Parameters:
    ///   - congressService: nil means `CongressService.Live()`.
    ///   - form: what the form opens with before the profile's district and the saved address fill it in (tests).
    ///   - savedResult: opens on the success panel for this saved district (render tests); nil opens the form.
    ///   - saveChosenLocation: saves a chosen district in place of `UserStore.updateLocation` (tests: no account changes).
    init(
        context: Context,
        congressService: (any CongressServicing)? = nil,
        onSkip: (() -> Void)? = nil,
        onSignOut: (() -> Void)? = nil,
        isSignOutDisabled: Bool = false,
        form: LocationForm = LocationForm(),
        savedResult: LocationEditorResult? = nil,
        saveChosenLocation: (@MainActor (_ state: String, _ district: String) async throws -> Void)? = nil,
        onSaved: @escaping (LocationEditorResult) -> Void = { _ in },
        onDone: @escaping (LocationEditorResult) -> Void
    ) {
        self.context = context
        self.congressService = congressService ?? CongressService.Live()
        self.saveChosenLocation = saveChosenLocation
        self.onSkip = onSkip
        self.onSignOut = onSignOut
        self.isSignOutDisabled = isSignOutDisabled
        self.onSaved = onSaved
        self.onDone = onDone
        _form = State(initialValue: form)
        _savedResult = State(initialValue: savedResult)
    }

    private enum Mode: Equatable {
        case address
        case chooseDistrict
    }

    private enum Field: Hashable {
        case line1
        case line2
        case city
        case zip
    }

    enum FollowState: Equatable {
        case idle
        case following
        case failed
    }

    static let addressNotFoundMessage = "We couldn't find that address. Check it, or choose your district instead."
    static let addressCappedMessage = "This address already has the most verified accounts allowed. Your district is saved, but your votes count as not verified."
    /// Legal-facing (project-approved 2026-10-17). True as built: the address goes through the user
    /// API to the Census geocoder and the server keeps only the district and salted hashes of the
    /// address; `VerificationAddressStore` keeps it on this iPhone (Keychain, not synced). No "once":
    /// every Find my district sends it again, and one lookup can be several geocoder requests.
    static let privacyNote = "We send your address to the U.S. Census Bureau to find your district. We don't keep your street address on our servers; your iPhone remembers it so you can change it later. We keep only a scrambled code of it so one address can't verify unlimited accounts."
    static let chosenDistrictNote = "If you choose your district yourself, your votes count in national results but not in state or district results."
    static let skipTitle = "Skip for now"
    /// Over Skip for now: what skipping means, read before the button is reached.
    static let skipNote = "You can add your address later in Profile. Until you do, your votes count only in national results."
    /// The screen's words in an account for ages 13 to 17. Approved word for word.
    static let ages13To17Title = "Who represents you?"
    static let ages13To17Intro = "Choose your state and district to see who represents you. We don't ask for your address."
    static let ages13To17SkipNote = "You can add this later in Profile."
    /// Choose your district's help link (UX-39j, approved 2026-11-23): house.gov's Find Your Representative, which
    /// finds the district and its member from an address or ZIP code. Checked 2026-12-03: it answers at this address
    /// with no redirect.
    static let findDistrictURL = URL(string: "https://www.house.gov/representatives/find-your-representative")!
    static let findDistrictLinkTitle = "Not sure of your district? Find it on house.gov"
    static let findDistrictLinkHint = "Opens house.gov in Safari."

    @EnvironmentObject private var userStore: UserStore
    @Environment(\.dismiss) private var dismiss
    /// Opens Choose your district's house.gov link in Safari (UX-39j).
    @Environment(\.openURL) private var openURL

    @State private var form: LocationForm
    @State private var mode: Mode = .address
    @State private var savedResult: LocationEditorResult?
    @State private var isBusy = false
    @State private var errorMessage: String?
    /// Failed finds and saves so far: each failure's line is a new view, said again even when the words are the same.
    @State private var errorCount = 0
    @State private var manifest: [CongressMemberManifestItem] = []
    @State private var followState: FollowState = .idle
    /// Failed follows so far: each failure's line is a new view, said again even when Try again fails at once.
    @State private var followFailureCount = 0
    @State private var hasPrefilled = false
    /// The account's age answer was looked for as the editor opened, because nothing had read it yet.
    @State private var hasLookedForAge = false
    @FocusState private var focusedField: Field?

    /// Read as the screen draws: the account's age answer can also change on another phone, and the address form goes then.
    private var asksForAddress: Bool {
        userStore.locationAsk == .address
    }

    /// The age answer decides what the form asks for, so the form waits while it is read. When it can't be, the form asks for
    /// a state and district (`UserStore.locationAsk`).
    private var waitsForAge: Bool {
        userStore.isAgeNotRead && !hasLookedForAge
    }

    private var districtChoices: [DistrictChoice] {
        guard let stateCode = form.stateCode else { return [] }
        return DistrictPickerModel.districtChoices(for: stateCode, manifest: manifest)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
                if let savedResult {
                    LocationSavedPanel(
                        result: savedResult,
                        context: context,
                        showsVerification: asksForAddress,
                        followState: followState,
                        followFailure: userStore.saveFailure,
                        unfollowedRepresentativeCount: unfollowedRepresentativeIDs(savedResult).count,
                        followFailureCount: followFailureCount,
                        onContinue: { following in Task { await finishSetup(savedResult, following: following) } },
                        onFollow: { Task { await followFromProfile(savedResult) } },
                        onDone: {
                            let unfollowed = unfollowedRepresentativeIDs(savedResult)
                            onDone(savedResult.withFollowedRepresentatives(unfollowed.isEmpty && !savedResult.representatives.isEmpty))
                            dismiss()
                        }
                    )
                } else if waitsForAge {
                    ProgressView()
                        .tint(BillboardColors.interactive)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("location.reading")
                } else {
                    intro
                    switch asksForAddress ? mode : .chooseDistrict {
                    case .address:
                        addressForm
                    case .chooseDistrict:
                        districtChooser
                    }

                    if let onSkip {
                        skipForNow(onSkip)
                    }

                    // The end of the form (frame 18), on its own 44 pt row so its target stays clear of the
                    // link above. Not on the success panel (frame 19): Continue is the way on from there.
                    if let onSignOut {
                        Button("Sign out", action: onSignOut)
                            .buttonStyle(BillboardButtonStyle(kind: .textButton))
                            .disabled(isSignOutDisabled)
                            .accessibilityIdentifier("setup.signOut")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
            // The 20 pt gutter of the screens before the tabs (spec 4.10).
            .padding(.horizontal, BillboardStyle.Space.xl)
            .padding(.top, BillboardStyle.Space.xl)
            .padding(.bottom, BillboardStyle.Space.xxl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .billboardBackground()
        .navigationTitle(context == .profile ? "Where you vote" : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if context == .profile, savedResult == nil {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isBusy)
                        .accessibilityIdentifier("location.cancel")
                }
            }
        }
        .interactiveDismissDisabled(isBusy || (context == .profile && savedResult != nil))
        .task {
            if waitsForAge {
                await userStore.refreshComplianceStatus()
                hasLookedForAge = true
            }
            prefillIfNeeded()
            await loadManifest()
        }
    }

    // MARK: - Form

    private var intro: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
            // In Profile the navigation bar carries the title.
            if context == .setup {
                Text(asksForAddress ? "Where do you vote?" : Self.ages13To17Title)
                    .textRole(.title)
                    .foregroundStyle(BillboardColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }

            Text(asksForAddress ? "We use your address to find your district and your representatives." : Self.ages13To17Intro)
                .textRole(.body)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var addressForm: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
            RecordField(
                label: "Street address",
                text: $form.line1,
                prompt: "123 Main St",
                isDisabled: isBusy,
                identifier: "location.street",
                focus: $focusedField,
                focusValue: .line1
            )
            .textContentType(.streetAddressLine1)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onSubmit { focusedField = .line2 }

            RecordField(
                label: "Apt or unit (optional)",
                text: $form.line2,
                prompt: "Apt 4B",
                isDisabled: isBusy,
                identifier: "location.unit",
                focus: $focusedField,
                focusValue: .line2
            )
            .textContentType(.streetAddressLine2)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onSubmit { focusedField = .city }

            RecordField(
                label: "City",
                text: $form.city,
                prompt: "Fairfax",
                isDisabled: isBusy,
                identifier: "location.city",
                focus: $focusedField,
                focusValue: .city
            )
            .textContentType(.addressCity)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onSubmit { focusedField = .zip }

            // State and ZIP share a line (frame 18), one above the other at accessibility sizes.
            if dynamicTypeSize.isAccessibilitySize {
                statePicker
                zipField
            } else {
                HStack(alignment: .top, spacing: BillboardStyle.Space.m) {
                    statePicker
                    zipField
                }
            }

            // Legal-facing: word for word (`privacyNote`).
            Text(Self.privacyNote)
                .textRole(.caption)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("location.privacyNote")

            BBActionButton(
                title: "Find my district",
                action: { Task { await findDistrict() } },
                loadingTitle: "Finding your district…",
                isEnabled: form.canFindDistrict && !isBusy,
                isLoading: isBusy,
                disabledHint: form.findDistrictHint
            )
            .accessibilityIdentifier("location.find")

            errorText

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    errorMessage = nil
                    form.reconcileDistrict(with: districtChoices)
                    mode = .chooseDistrict
                }
            } label: {
                Text("Don't want to share your address? Choose your district")
                    .multilineTextAlignment(.center)
            }
            .buttonStyle(BillboardButtonStyle(kind: .textLink))
            .frame(maxWidth: .infinity)
            .disabled(isBusy)
            .accessibilityIdentifier("location.chooseDistrict")
        }
    }

    private var zipField: some View {
        RecordField(
            label: "ZIP",
            text: $form.zip,
            prompt: "22030",
            isDisabled: isBusy,
            identifier: "location.zip",
            focus: $focusedField,
            focusValue: .zip
        )
        .textContentType(.postalCode)
        .keyboardType(.numbersAndPunctuation)
        .autocorrectionDisabled()
        .submitLabel(.go)
        .onSubmit(findDistrictFromKeyboard)
    }

    private var districtChooser: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
            statePicker

            RecordMenuField(
                label: "District",
                selection: $form.district,
                options: districtChoices.map { .init(value: $0.value, title: $0.label) },
                unsetValue: "",
                isDisabled: isBusy || form.stateCode == nil,
                identifier: "location.district"
            )

            findDistrictLink

            if asksForAddress {
                Text(Self.chosenDistrictNote)
                    .textRole(.caption)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            BBActionButton(
                title: "Continue",
                action: { Task { await saveChosenDistrict() } },
                loadingTitle: "Saving…",
                isEnabled: form.canChooseDistrict(choices: districtChoices) && !isBusy,
                isLoading: isBusy,
                disabledHint: form.chooseDistrictHint(choices: districtChoices)
            )
            .accessibilityIdentifier("location.chooseDistrict.continue")

            errorText

            if asksForAddress {
                Button("Use my address instead") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        errorMessage = nil
                        mode = .address
                    }
                }
                .buttonStyle(BillboardButtonStyle(kind: .textLink))
                .frame(maxWidth: .infinity)
                .disabled(isBusy)
                .accessibilityIdentifier("location.useAddress")
            }
        }
    }

    /// "Not sure of your district? Find it on house.gov" under the District menu, in Choose your district only
    /// (UX-39j): a text link that opens house.gov in Safari through `openURL`, as About's links do. Its
    /// `arrow.up.right` (`findDistrictLinkArrow`) says it leaves the app; VoiceOver hears the sentence alone, as the
    /// link's label, and the hint. The target is at least 44 pt tall, and the sentence wraps (AX5) rather than
    /// truncating. The form is this view's own state, so it is as it was when the person comes back from Safari.
    private var findDistrictLink: some View {
        Button {
            openURL(Self.findDistrictURL)
        } label: {
            Text("\(Self.findDistrictLinkTitle)\(findDistrictLinkArrow)")
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(BillboardButtonStyle(kind: .textLink))
        .disabled(isBusy)
        .accessibilityLabel(Self.findDistrictLinkTitle)
        .accessibilityHint(Self.findDistrictLinkHint)
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isLink)
        .accessibilityIdentifier("location.findDistrictLink")
    }

    /// The link's `arrow.up.right`, set in the sentence after "house.gov" behind a no-break space, so it ends the
    /// sentence's last line at every size rather than standing beside its first line. Caption-sized and semibold like
    /// About's arrow, and not underlined.
    private var findDistrictLinkArrow: Text {
        Text("\u{00A0}\(Image(systemName: "arrow.up.right"))")
            .font(TextRole.Face.text.font(size: TextRole.caption.scaledSize(for: dynamicTypeSize), weight: .semibold))
            .underline(false)
    }

    /// "Skip for now" under its note, on a 44 pt row of its own so its target stays clear of Sign out's.
    private func skipForNow(_ onSkip: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
            Text(asksForAddress ? Self.skipNote : Self.ages13To17SkipNote)
                .textRole(.caption)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Button(Self.skipTitle, action: onSkip)
                .buttonStyle(BillboardButtonStyle(kind: .textButton))
                .disabled(isBusy)
                .accessibilityIdentifier("setup.skip")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    /// The State menu in the field style (spec 3.17): the state's name in ink, "Choose" in ink 3 until one is
    /// picked; never system blue.
    private var statePicker: some View {
        RecordMenuField(
            label: "State",
            selection: $form.state,
            options: DistrictPickerModel.states.map { .init(value: $0.code, title: $0.name) },
            unsetValue: "",
            isDisabled: isBusy,
            identifier: "location.state"
        )
        .onChange(of: form.state) { _, _ in
            form.reconcileDistrict(with: districtChoices)
        }
    }

    /// A failed find or save, under the button, said to VoiceOver as it appears (UX-45): VoiceOver's focus stays on the
    /// button, whose label changes back from "Finding your district…" at the same moment, so the line is queued after it.
    @ViewBuilder
    private var errorText: some View {
        if let errorMessage {
            RecordErrorText(errorMessage, announces: true)
                .accessibilityIdentifier("location.error")
                .id(errorCount)
        }
    }

    // MARK: - Actions

    private func prefillIfNeeded() {
        guard !hasPrefilled else { return }
        hasPrefilled = true

        let profile = userStore.profile
        if let stateCode = DistrictPickerModel.stateCode(from: profile.state) {
            form.state = stateCode
            form.district = DistrictPickerModel.normalizedDistrict(profile.district, state: stateCode) ?? ""
        }
        if asksForAddress, let draft = VerificationAddressStore.load(userId: profile.id.trimmedNonEmpty) {
            form.line1 = draft.line1
            form.line2 = draft.line2 ?? ""
            form.city = draft.city
            form.zip = draft.zip
            if form.state.isEmpty, let draftState = DistrictPickerModel.stateCode(from: draft.state) {
                form.state = draftState
            }
        }
    }

    /// Any cached members manifest at once, then a fresh one when the cache is stale or missing.
    private func loadManifest() async {
        if manifest.isEmpty, let cached = congressService.cachedCongressMembersManifest(), !cached.isEmpty {
            manifest = cached
        }
        guard congressService.cachedCongressMembersManifest(maxAge: ManifestCachePolicy.ttl)?.isEmpty != false else { return }
        if let fresh = try? await congressService.getCongressMembersManifest(), !fresh.isEmpty {
            manifest = fresh
        }
    }

    private func findDistrictFromKeyboard() {
        focusedField = nil
        guard form.canFindDistrict, !isBusy else { return }
        Task { await findDistrict() }
    }

    private func findDistrict() async {
        guard asksForAddress, form.canFindDistrict, let stateCode = form.stateCode, !isBusy else { return }
        focusedField = nil
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        let line1 = form.line1.trimmed
        let line2 = form.line2.trimmedNonEmpty
        let city = form.city.trimmed
        let zip = form.zip.trimmed

        do {
            let status = try await userStore.verifyDistrictWithAddress(
                line1: line1,
                line2: line2,
                city: city,
                state: stateCode,
                zip: zip
            )
            guard let resolved = status.resolved,
                  let resolvedState = DistrictPickerModel.stateCode(from: resolved.state),
                  let resolvedDistrict = DistrictPickerModel.normalizedDistrict(resolved.districtId, state: resolvedState)
            else {
                showError(Self.addressNotFoundMessage)
                return
            }

            VerificationAddressStore.save(
                line1: line1,
                line2: line2,
                city: city,
                state: resolvedState,
                zip: zip,
                userId: userStore.profile.id.trimmedNonEmpty
            )
            form.state = resolvedState
            form.district = resolvedDistrict
            await showSaved(state: resolvedState, district: resolvedDistrict, method: .address, verification: status)
        } catch {
            showError(Self.message(for: error))
        }
    }

    private func saveChosenDistrict() async {
        guard let stateCode = form.stateCode,
              let district = form.chosenDistrict,
              form.canChooseDistrict(choices: districtChoices),
              !isBusy
        else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }

        do {
            try await (saveChosenLocation ?? userStore.updateLocation(state:district:))(stateCode, district)
            let status = try await DistrictVerificationService.submitManualSelection(state: stateCode, district: district)
            VerificationAddressStore.clear(userId: userStore.profile.id.trimmedNonEmpty)
            await showSaved(state: stateCode, district: district, method: .chosenDistrict, verification: status)
        } catch {
            showError(Self.message(for: error))
        }
    }

    /// Shows a failed find or save under the button, which says it to VoiceOver (`errorText`).
    private func showError(_ message: String) {
        errorCount += 1
        errorMessage = message
    }

    private func showSaved(
        state: String,
        district: String,
        method: LocationEditorResult.Method,
        verification: DistrictVerificationStatus
    ) async {
        if manifest.isEmpty {
            await loadManifest()
        }
        let result = LocationEditorResult(
            state: state,
            district: district,
            method: method,
            verification: verification,
            representatives: DistrictPickerModel.representatives(in: manifest, state: state, district: district),
            followedRepresentatives: false
        )
        followState = .idle
        withAnimation(.easeInOut(duration: 0.2)) {
            savedResult = result
        }
        onSaved(result)
    }

    private func unfollowedRepresentativeIDs(_ result: LocationEditorResult) -> [String] {
        let followed = Set(userStore.profile.subscribedMemberIDs)
        return result.representatives
            .map(\.id)
            .filter { !followed.contains(UUID.deterministic(from: $0)) }
    }

    /// Setup's Continue: follows the representatives (today's `subscribeToCongressMembers`), then
    /// finishes. A failed follow keeps the panel with Try again and Continue without following.
    private func finishSetup(_ result: LocationEditorResult, following: Bool) async {
        guard followState != .following else { return }
        let toFollow = following ? unfollowedRepresentativeIDs(result) : []
        if !toFollow.isEmpty {
            followState = .following
            do {
                try await userStore.subscribeToCongressMembers(manifestIds: toFollow)
            } catch {
                followFailureCount += 1
                followState = .failed
                return
            }
        }
        followState = .idle
        onDone(result.withFollowedRepresentatives(following && !result.representatives.isEmpty))
    }

    private func followFromProfile(_ result: LocationEditorResult) async {
        let toFollow = unfollowedRepresentativeIDs(result)
        guard !toFollow.isEmpty, followState != .following else { return }
        followState = .following
        do {
            try await userStore.subscribeToCongressMembers(manifestIds: toFollow)
            followState = .idle
        } catch {
            followFailureCount += 1
            followState = .failed
        }
    }

    /// User copy for a failed save: the service's own copy (offline, rate limited, address not
    /// found), else a plain fallback.
    static func message(for error: Error) -> String {
        let message = AuthErrorMessages.message(for: error, context: .general)
        return message == AuthErrorMessages.generic
            ? "Couldn't save your district. Try again."
            : message
    }
}

/// The success panel (Civic Record spec 4.16, frame 19): "You're in VA-11." in the `title` role (VoiceOver:
/// "You're in Virginia's 11th district."), the VERIFIED stamp in ink or NOT VERIFIED in ink 3 with how the
/// district was found (or the address-cap notice), the representatives as a roll sheet (monograms with party
/// discs, affiliation lines led by the party letter), then setup's Continue or Profile's Follow and Done. No
/// seal or pin symbols, no green.
struct LocationSavedPanel: View {
    let result: LocationEditorResult
    let context: LocationEditorView.Context
    /// The stamp, the address-cap notice and "Found from your address.": not in an account for ages 13 to 17, also when it
    /// became one while an address was being looked up. The notice would say that its votes count (project decision,
    /// 2026-12-23).
    var showsVerification = true
    let followState: LocationEditorView.FollowState
    /// The words for a failed follow while the account's age answer waits (`UserStore.saveFailure(_:)`).
    var followFailure: (String) -> String = { $0 }
    /// Representatives on the panel the profile does not follow yet.
    let unfollowedRepresentativeCount: Int
    /// Failed follows so far, so each failure's line is said, even one that comes before the screen redraws.
    var followFailureCount = 0
    /// Setup: true follows the representatives first ("Continue"); false skips that ("Continue
    /// without following", offered after a failed follow).
    let onContinue: (Bool) -> Void
    /// Profile: "Follow your representatives".
    let onFollow: () -> Void
    /// Profile: "Done".
    let onDone: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight

    /// Profile's Follow your representatives: a secondary capsule, or from AX4 the ink text button that setup's
    /// "Continue without following" is, centred, so its words stay whole (project decision of 2026-10-29). At AX5
    /// "representatives" is about 318 pt wide in the button face; a capsule in a 375 pt phone's 335 pt column leaves it
    /// 303 pt inside its padding, full width or not, so it broke as "representative / s", and with less padding the
    /// capsule's round ends cut through the word. At AX4 it is 277 pt, but 303.3 pt with Bold Text, so the text button
    /// starts there; up to AX3 the capsule keeps it whole. At AX5 with Bold Text the word is 348 pt, wider than the
    /// column, so the label is also set at 93% there (`TextRole.boldTextAX5Scale`).
    static func followButtonKind(at size: DynamicTypeSize) -> BillboardButtonKind {
        size >= followTextButtonSize ? .textButton : .secondary
    }

    /// The size from which Follow your representatives is the text button.
    static let followTextButtonSize: DynamicTypeSize = .accessibility4

    /// A failed follow, said to VoiceOver as it appears (UX-45); a failed Try again says it again.
    static let setupFollowFailedMessage = "We couldn't follow your representatives. Try again, or continue and follow them in Congress."
    static let profileFollowFailedMessage = "We couldn't follow your representatives. Try again in a moment."

    /// The headline as VoiceOver reads it: the district code in words.
    static func spokenHeadline(state: String, district: String) -> String {
        let headline = DistrictPickerModel.successHeadline(state: state, district: district)
        let label = DistrictPickerModel.locationLabel(state: state, district: district)
        guard headline == "You're in \(label).", let spoken = SpokenForm.district(label) else { return headline }
        return "You're in \(spoken)."
    }

    /// The line under the stamp: how the district was set. The address cap has its own notice.
    var statusNote: String? {
        if result.isAddressCapped { return nil }
        if showsVerification, result.isVerified { return "Found from your address." }
        return result.method == .chosenDistrict ? "You chose this district." : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BillboardStyle.Space.l) {
            VStack(alignment: .leading, spacing: BillboardStyle.Space.s) {
                Text(DistrictPickerModel.successHeadline(state: result.state, district: result.district))
                    .textRole(.title)
                    .foregroundStyle(BillboardColors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Self.spokenHeadline(state: result.state, district: result.district))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("location.success.headline")
                    // Said as the panel replaces the form, queued after the button's own label change (UX-45).
                    .announcesToVoiceOver(Self.spokenHeadline(state: result.state, district: result.district))

                if showsVerification {
                    StatusStamp(result.isVerified ? .verified : .notVerified)
                        .padding(.top, BillboardStyle.Space.xs)
                }

                if showsVerification, result.isAddressCapped {
                    RecordNoticeText(LocationEditorView.addressCappedMessage)
                        .accessibilityIdentifier("location.success.capped")
                } else if let statusNote {
                    Text(statusNote)
                        .textRole(.body)
                        .foregroundStyle(BillboardColors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if result.representatives.isEmpty {
                Text("We couldn't load your representatives right now. You can find them in Congress.")
                    .textRole(.body)
                    .foregroundStyle(BillboardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: BillboardStyle.Space.m) {
                    SectionHeader("Your representatives")
                    RollSheet {
                        RollRows(result.representatives) { _, member in
                            RepresentativeRow(member: member)
                        }
                    }
                }
                .padding(.top, BillboardStyle.Space.s)
            }

            switch context {
            case .setup:
                setupActions
            case .profile:
                profileActions
            }
        }
    }

    @ViewBuilder
    private var setupActions: some View {
        if !result.representatives.isEmpty {
            Text("We'll follow them for you. You can change this in Congress.")
                .textRole(.body)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        BBActionButton(
            title: followState == .failed ? "Try again" : "Continue",
            action: { onContinue(true) },
            loadingTitle: "Following…",
            isEnabled: followState != .following,
            isLoading: followState == .following
        )
        .accessibilityIdentifier("location.continue")

        if followState == .failed {
            RecordErrorText(followFailure(Self.setupFollowFailedMessage), announces: true)
                .id(followFailureCount)

            Button("Continue without following") {
                onContinue(false)
            }
            .buttonStyle(BillboardButtonStyle(kind: .textButton))
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("location.continueWithoutFollowing")
        }
    }

    @ViewBuilder
    private var profileActions: some View {
        // Kept while the follow runs: the profile marks them followed at once (undone if the save fails).
        if unfollowedRepresentativeCount > 0 || followState == .following {
            let follow = BBActionButton(
                title: "Follow your representatives",
                action: onFollow,
                loadingTitle: "Following…",
                isEnabled: followState != .following,
                isLoading: followState == .following,
                kind: Self.followButtonKind(at: dynamicTypeSize),
                labelScale: TextRole.boldTextAX5Scale(at: dynamicTypeSize, legibilityWeight: legibilityWeight)
            )
            Group {
                if dynamicTypeSize >= Self.followTextButtonSize {
                    follow.frame(maxWidth: .infinity)
                } else {
                    follow
                }
            }
            .accessibilityIdentifier("location.followRepresentatives")

            if followState == .failed {
                RecordErrorText(followFailure(Self.profileFollowFailedMessage), announces: true)
                    .id(followFailureCount)
            }
        } else if !result.representatives.isEmpty {
            Text("You follow your representatives.")
                .textRole(.body)
                .foregroundStyle(BillboardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        BBActionButton(
            title: "Done",
            action: onDone,
            isEnabled: followState != .following
        )
        .accessibilityIdentifier("location.done")
    }
}

/// One representative on the success panel (spec 3.15): the 44 pt monogram with the party disc, "Sen. Tim
/// Kaine" in the `name` role and "D · Senate · VA" in the docket face. Not a link: setup has nowhere to go.
private struct RepresentativeRow: View {
    let member: CongressMemberManifestItem

    var body: some View {
        let party = CongressMemberLabel.party(of: member)
        let chamber = CongressMemberLabel.chamber(of: member)
        MemberRollRow(
            name: CongressMemberLabel.titledName(member.name, chamber: chamber),
            monogramName: member.name,
            party: party,
            affiliation: CongressMemberLabel.affiliation(party: party, state: member.state, district: member.district, chamber: chamber),
            photoURL: member.depictionImageUrl,
            monogramSize: .roll,
            trailing: .none,
            accessibilityLabel: CongressMemberLabel.spokenDescription(
                name: member.name,
                party: party,
                state: member.state,
                district: member.district,
                chamber: chamber
            )
        )
    }
}
