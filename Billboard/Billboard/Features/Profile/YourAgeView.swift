import SwiftUI

/// The words of Settings > Your age (project decision, 2026-12-23). Approved word for word.
nonisolated enum YourAgeCopy {
    static let title = "Your age"
    static let cancelTitle = "Cancel"

    /// 18 or older was chosen on a phone where Apple says 13 to 17 (`AgeCheckModel`).
    static let stillAges13To17Title = "Apple still says 13 to 17"

    static func stillAges13To17Text(askAgainAfter date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let day = DateFormatter()
        day.locale = locale
        day.timeZone = timeZone
        day.dateStyle = .long
        day.timeStyle = .none
        return "A law where you live requires an age check, so we go by Apple's answer. After a birthday, Apple can take up to a year to change it. You can check again after \(day.string(from: date))."
    }

    /// What the page says about the account.
    static func text(for group: AgeGroup) -> String {
        switch group {
        case .ages13To17: return "Your account is for ages 13 to 17."
        case .adult: return "Your account is for people 18 or older."
        }
    }

    /// A change to `group`: the page's button, then what the person confirms.
    struct Change: Equatable {
        let group: AgeGroup
        let buttonTitle: String
        let question: String
        let message: String
        let confirmTitle: String
    }

    /// The one change an account for `group` can make.
    static func change(from group: AgeGroup) -> Change {
        switch group {
        case .ages13To17:
            return Change(
                group: .adult,
                buttonTitle: "Change to 18 or older",
                question: "Count your votes from now on?",
                message: "New votes will count in results. Votes you cast before stay out. Each one says so on its bill, and you can vote again there.",
                confirmTitle: "I'm 18 or older"
            )
        case .adult:
            return Change(
                group: .ages13To17,
                buttonTitle: "Change to 13 to 17",
                question: "Take your votes out of results?",
                message: "All your votes will leave results, usually within a few minutes. If you change this back later, you'd have to vote again on each bill. You keep your votes in your own record. If we checked your address, we remove your account's link to it.",
                confirmTitle: "I'm 13 to 17"
            )
        }
    }
}

/// Settings' "Your age · 13 to 17" row. The group sits under the title where the two don't fit on one line.
struct YourAgeRow: View {
    let ageGroup: AgeGroup

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: BillboardStyle.Space.m) {
                title
                Spacer(minLength: BillboardStyle.Space.s)
                group
            }
            VStack(alignment: .leading, spacing: BillboardStyle.Space.xs) {
                title
                group
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var title: some View { SettingsRowText(YourAgeCopy.title) }
    private var group: some View { SettingsRowText(ageGroup.title, color: BillboardColors.secondaryText) }
}

/// Settings > Your age (project decision, 2026-12-23): who the account is for, and one button to change it to the other
/// group, after a warning about its votes. The person changes it: no birthday is kept, so nothing changes on one. Under
/// 13 is not offered: Delete account and data, one row down in Settings, is for that.
///
/// On a phone where Apple says 13 to 17, a change to 18 or older asks Apple again first, at most once in 12 months, a launch
/// that asked about the limit included (`AgeCheckModel.askAboutLimit()`), and goes ahead only when Apple's answer has changed.
struct YourAgeView: View {
    @EnvironmentObject private var userStore: UserStore
    @Environment(\.announceToVoiceOver) private var announceToVoiceOver

    /// The change being confirmed. Kept while its alert closes, so the words don't change as it goes.
    @State private var change: YourAgeCopy.Change?
    @State private var isConfirming = false
    /// Apple still says 13 to 17, and can be asked again after this day.
    @State private var askAgainAfter: Date?
    @State private var showsStillAges13To17 = false
    @State private var isBusy = false
    @State private var errorMessage: String?

    /// Starts with `errorMessage` under the button (tests).
    init(errorMessage: String? = nil) {
        _errorMessage = State(initialValue: errorMessage)
    }

    var body: some View {
        List {
            if let group = userStore.ageGroup {
                let next = YourAgeCopy.change(from: group)

                Section {
                    SettingsRowText(YourAgeCopy.text(for: group))
                        .accessibilityIdentifier("yourAge.group")
                }
                .recordListRows()

                Section {
                    Button {
                        change = next
                        isConfirming = true
                    } label: {
                        HStack(spacing: BillboardStyle.Space.s) {
                            if isBusy {
                                ProgressView()
                                    .tint(BillboardColors.interactive)
                                    .accessibilityHidden(true)
                            }
                            SettingsRowText(isBusy ? AgeQuestionCopy.savingTitle : next.buttonTitle, color: isBusy ? BillboardColors.dimText : BillboardColors.interactive)
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowButtonStyle())
                    .disabled(isBusy)
                    .accessibilityIdentifier("yourAge.change")
                } footer: {
                    if let errorMessage {
                        RecordErrorText(errorMessage)
                            .accessibilityIdentifier("yourAge.error")
                    }
                }
                .recordListRows()
            }
        }
        .recordList()
        // Said from the list, not its footer: a list makes its rows only as they scroll into view.
        .announcesToVoiceOver(errorMessage)
        .alert(change?.question ?? YourAgeCopy.title, isPresented: $isConfirming, presenting: change) { change in
            Button(change.confirmTitle) {
                Task { await save(change) }
            }
            Button(YourAgeCopy.cancelTitle, role: .cancel) {}
        } message: { change in
            Text(change.message)
        }
        .alert(YourAgeCopy.stillAges13To17Title, isPresented: $showsStillAges13To17, presenting: askAgainAfter) { _ in
            Button(AgeQuestionCopy.okTitle, role: .cancel) {}
        } message: { date in
            Text(YourAgeCopy.stillAges13To17Text(askAgainAfter: date))
        }
        .navigationTitle(YourAgeCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .glassNavigationBar()
        .accessibilityIdentifier("yourAge.screen")
    }

    @MainActor
    private func save(_ change: YourAgeCopy.Change) async {
        guard !isBusy else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        if change.group == .adult, await !userStore.ageCheck.allows(.adult, isNewAccount: false) {
            // Where Apple says under 13 the root says so.
            guard userStore.phoneAgeLimit == .votesNotCounted else { return }
            askAgainAfter = userStore.ageCheck.askAgainAfter
            showsStillAges13To17 = askAgainAfter != nil
            // Apple gave no answer: it can be asked again now.
            if askAgainAfter == nil { errorMessage = AuthErrorMessages.generic }
            return
        }
        do {
            try await userStore.submitAgeAnswer(.group(change.group))
            // The words change above the button VoiceOver is on.
            announceToVoiceOver(YourAgeCopy.text(for: change.group))
        } catch {
            errorMessage = AuthErrorMessages.message(for: error, context: .ageAttestation)
        }
    }
}
