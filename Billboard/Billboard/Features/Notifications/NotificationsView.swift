import Combine
import SwiftUI
import UIKit
import UserNotifications

/// The Updates tab: the Weekly Brief, then Recent actions, the server's list of what Congress did on bills you voted
/// on or watch (UX-35, `RecentActionsStore`), each row with your own vote. Clear hides a row on this device, never
/// votes and never ends a watch, and offers Undo (spec D 2.1.3, UX-47).
///
/// Set as a record (Civic Record spec 4.49): the page title on paper, the Weekly Brief's front page first, then the
/// section under a `SectionHeader` with ruled rows (`UpdatesRows.swift`), all in the 16 pt list gutter. Every row
/// opens its bill with the vote panel, a decided bill's too (a project decision of 2026-10-17); no row shows other people's votes
/// (INT-11).
struct NotificationsView: View {
    let isActive: Bool

    @EnvironmentObject private var billsStore: BillsStore
    @EnvironmentObject private var userStore: UserStore
    @EnvironmentObject private var civicScoreStore: CivicScoreStore
    // Read through `billsStore.heldVote(forBillGUID:)` and `heldVoteIsUnsaved(forBillGUID:listLoadedAt:)`; observed so a
    // row's vote, and whether it may print the day and timing of the server's vote, follow a vote made elsewhere.
    @EnvironmentObject private var voteStore: BillVoteStore
    @EnvironmentObject private var weeklyDigestStore: WeeklyDigestStore
    @EnvironmentObject private var recentActionsStore: RecentActionsStore
    @AppStorage(AppNotificationStorage.pushPermissionPromptedKey) private var hasPromptedForPushPermission = false
    @AppStorage("BillBoard.pushPermission.primerDismissed.v1") private var hasDismissedPushPermissionPrimer = false
    @AppStorage(AppNotificationStorage.notificationsEnabledKey) private var notificationsEnabled = true
    @State private var pushAuthorizationStatus: UNAuthorizationStatus?
    @State private var didRequestPushPermission = false
    @State private var refreshErrorMessage: String?

    private var weeklyBriefSlot: WeeklyBriefSlot {
        Self.weeklyBriefSlot(
            hasDigest: weeklyDigestStore.digest != nil,
            isLoading: weeklyDigestStore.isLoading,
            errorMessage: weeklyDigestStore.errorMessage,
            isShowingStaleDigest: weeklyDigestStore.isShowingStaleDigest,
            isBriefExpected: Self.isBriefExpected(userStore: userStore, civicScoreStore: civicScoreStore),
            followsSomething: Self.followsSomething(userStore: userStore),
            foundNoBrief: weeklyDigestStore.foundNoBriefThisWeek
        )
    }

    /// Explain what Billboard sends before iOS asks, and only ask when the user opts in.
    private var showsPushPermissionPrimer: Bool {
        notificationsEnabled
            && pushAuthorizationStatus == .notDetermined
            && !hasDismissedPushPermissionPrimer
            && !didRequestPushPermission
    }

    private func refreshPushAuthorizationStatus() async {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<UNAuthorizationStatus, Never>) in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
        pushAuthorizationStatus = status
    }

    private func requestPushPermission() {
        didRequestPushPermission = true
        hasPromptedForPushPermission = true
        // The app delegate requests authorization and registers for remote notifications.
        NotificationCenter.default.post(name: .billboardShouldPromptPushPermission, object: nil)
    }

    private func dismissPushPermissionPrimer() {
        withAnimation(.easeOut(duration: 0.2)) {
            hasDismissedPushPermissionPrimer = true
        }
    }

    /// Pull to refresh: Recent actions and the Weekly Brief. A failed read over rows on screen says so in the banner;
    /// with no row to show, the section's COULDN'T LOAD says it.
    private func refreshUpdates() async {
        await recentActionsStore.refresh()
        await weeklyDigestStore.refresh(profile: userStore.profile)
        if case .rows = recentActionsStore.listState {
            refreshErrorMessage = recentActionsStore.errorMessage
        }
    }

    private func retryWeeklyDigest() {
        Task { await weeklyDigestStore.refresh(profile: userStore.profile, forceRefresh: true) }
    }

    private func retryRecentActions() {
        Task { await recentActionsStore.refresh() }
    }

    /// A Recent actions row: it opens the bill with the vote panel, at the companion group's page
    /// (`BillsStore.deepLinkTarget(forGUID:)`), and Clear hides it on this device.
    private func rowLink(_ row: RecentAction) -> some View {
        let shown = RecentActionsStore.shown(
            row,
            billsStore: billsStore,
            watchedGUIDs: userStore.profile.watchedBillGUIDs,
            followsAreKnown: Self.followsAreKnown(userStore: userStore)
        )
        return NavigationLink(destination: { Self.billPage(billsStore.deepLinkTarget(forGUID: row.billGuid)) }) {
            UpdatesBillRow(
                item: row,
                vote: shown.vote,
                isVoteUnsaved: billsStore.heldVoteIsUnsaved(forBillGUID: row.billGuid, listLoadedAt: recentActionsStore.lastLoadedAt),
                isWatched: shown.isWatched,
                passedChamber: billsStore.oneChamberPassage(
                    forGUID: row.billGuid,
                    typeCode: row.billType,
                    passedHouseOn: row.passedHouseOn,
                    passedSenateOn: row.passedSenateOn
                )
            )
        }
        .buttonStyle(RowButtonStyle())
        .navigationLinkIndicatorVisibility(.hidden)
        .accessibilityIdentifier("updates.recentActions.row")
        .updatesListRow()
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                clear(row)
            } label: {
                Label("Clear", systemImage: "xmark")
            }
        }
    }

    var body: some View {
        let listState = recentActionsStore.listState
        List {
            // The page title on paper under the compact masthead, with today's date (spec 3.21); its own
            // 4 pt inset puts it at 20 pt on the 16 pt list gutter.
            TimelineView(.everyMinute) { context in
                let dateline = MastheadDateline(date: context.date)
                PageTitle(title: "Updates", deck: dateline.date, deckAccessibilityLabel: dateline.spokenDate)
            }
            .updatesListRow()

            if showsPushPermissionPrimer {
                UpdatesPushPrimer(onEnable: requestPushPermission, onNotNow: dismissPushPermissionPrimer)
                    .padding(.top, UpdatesLayout.headToContent)
                    .updatesListRow()
            }

            // The Weekly Brief first, as a front page with no section head (spec 4.49, 3.26). When an
            // earlier brief is on screen after a failed refresh, the line saying so sits above its slip.
            switch weeklyBriefSlot {
            case .hidden:
                EmptyView()
            case .brief(let staleError):
                if let staleError {
                    WeeklyDigestErrorCard(message: staleError, isShowingPreviousBrief: true, retry: retryWeeklyDigest)
                        .padding(.top, UpdatesLayout.headToContent)
                        .updatesListRow()
                }
                if let digest = weeklyDigestStore.digest {
                    Group {
                        if digest.isRead {
                            WeeklyDigestCompactCard(digest: digest)
                        } else {
                            WeeklyDigestPreviewCard(digest: digest, companions: billsStore.companionGroupIndex)
                        }
                    }
                    .padding(.top, UpdatesLayout.headToContent)
                    .updatesListRow()
                }
            case .loading:
                WeeklyDigestLoadingCard()
                    .padding(.top, UpdatesLayout.headToContent)
                    .updatesListRow()
            case .howToGetOne:
                UpdatesSectionHint(text: Self.weeklyBriefHowToGetOne)
                    .accessibilityIdentifier("updates.weeklyBrief.howToGetOne")
                    .padding(.top, UpdatesLayout.headToContent)
                    .updatesListRow()
            case .failed(let message):
                WeeklyDigestErrorCard(message: message, isShowingPreviousBrief: false, retry: retryWeeklyDigest)
                    .padding(.top, UpdatesLayout.headToContent)
                    .updatesListRow()
            }

            // Clear all sits on the title's baseline under the full-width rule (spec 3.5).
            SectionHeader(
                Self.recentActionsTitle,
                trailing: Self.clearAllShows(listState) ? .button(
                    Self.clearAllTitle,
                    accessibilityLabel: Self.clearAllAccessibilityLabel,
                    accessibilityIdentifier: "updates.recentActions.clearAll",
                    action: { clearAll() }
                ) : .none
            )
            .padding(.top, UpdatesLayout.sectionSpacing)
            .updatesListRow()

            UpdatesSectionHint(text: Self.recentActionsHint)
                .padding(.top, BillboardStyle.Space.s)
                .updatesListRow()

            switch listState {
            case .loading:
                Self.loadingRow
                    .padding(.top, UpdatesLayout.headToContent)
                    .updatesListRow()
            case .empty:
                RecordNotice(.nothingYet, title: Self.emptyTitle)
                    .padding(.top, UpdatesLayout.headToContent)
                    .updatesListRow()
            case .failed(let message):
                RecordNotice(
                    .couldNotLoad,
                    title: message,
                    action: .init(title: Self.tryAgainTitle, accessibilityIdentifier: "updates.recentActions.retry", perform: retryRecentActions)
                )
                .padding(.top, UpdatesLayout.headToContent)
                .updatesListRow()
            case .rows(let rows):
                ForEach(rows) { row in
                    rowLink(row)
                }
            }
        }
        .listStyle(.plain)
        // Rows keep their own measures (spec 2.8): no 44 pt floor that would centre a short row, such as
        // the hint, in extra space.
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .refreshable {
            await refreshUpdates()
        }
        .billboardBackground()
        .overlay(alignment: .top) {
            BBErrorBanner(message: $refreshErrorMessage)
        }
        .navigationTitle("Updates")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(Self.didChange(recentActionsStore.$rows)) { _ in
            // A list that arrives while Updates shows is seen (approved 2026-11-23).
            guard isActive else { return }
            recentActionsStore.markAllSeen()
        }
        .task(id: isActive) {
            // No system prompt here: the primer card asks only when the user opts in.
            guard isActive else { return }
            await refreshPushAuthorizationStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Picks up the answer to the system prompt, or a change made in iOS Settings.
            Task { await refreshPushAuthorizationStatus() }
        }
        .task(id: isActive) {
            // The brief always shows in Updates (approved 2026-11-23): Profile's Weekly Brief switch is only the Sunday push's.
            guard isActive else { return }
            await weeklyDigestStore.refresh(profile: userStore.profile)
        }
        .task(id: isActive) {
            // Recent actions: the rows on screen are seen, and the list is read again when it is over 2 minutes old.
            guard isActive else { return }
            recentActionsStore.markAllSeen()
            await recentActionsStore.refreshIfOlder(than: RecentActionsStore.updatesRefreshAge)
        }
        .accessibilityIdentifier("updates.screen")
    }

    /// Clears one row on this device, with Undo: "Cleared H.R. 77". It writes no vote and no preference, so the watch
    /// stays (UX-47).
    private func clear(_ row: RecentAction) {
        recentActionsStore.clear([row.id], message: .cleared(numbers: [row.officialNumber]))
    }

    /// Clear all: every row shown, as one action with one Undo ("Cleared 4 actions"). Every watch stays (UX-47).
    private func clearAll() {
        let shown = recentActionsStore.visibleRows
        guard !shown.isEmpty else { return }
        recentActionsStore.clear(shown.map(\.id), message: .clearedActions(count: shown.count))
    }
}

extension NotificationsView {
    /// Emits on the next main-queue turn after `publisher` sends. A store's `@Published` publisher sends
    /// before the store changes (willSet), so a handler that reads the store from it sees the old value; by
    /// the next turn the write is done (APPF-31).
    ///
    /// The result keeps its concrete type, with no `map` or `AnyPublisher`: `body` builds it again on every
    /// update, and `onReceive` keeps its subscription only while the new publisher equals the old one (the
    /// same subject on the main queue). An erased publisher is a new object each time, so every update
    /// resubscribed, and a resubscription replays the current value.
    static func didChange<Value>(_ publisher: Published<Value>.Publisher) -> Publishers.ReceiveOn<Published<Value>.Publisher, DispatchQueue> {
        publisher.receive(on: DispatchQueue.main)
    }

    /// Whether the account's watches are known on this device: the profile has loaded from the server without an
    /// error (the rule `followsSomething` uses). Until then a row's Watching may come from the server.
    static func followsAreKnown(userStore: UserStore) -> Bool {
        userStore.hasRefreshedOnce && userStore.errorMessage == nil
    }

    /// Clear all shows only over rows.
    static func clearAllShows(_ state: RecentActionsStore.ListState) -> Bool {
        if case .rows = state { return true }
        return false
    }

    /// The first load, before any list: the spinner in ink alone, with no words (VoiceOver reads the system's "In
    /// progress").
    static var loadingRow: some View {
        ProgressView()
            .tint(BillboardColors.interactive)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, BillboardStyle.Space.s)
            .accessibilityIdentifier("updates.recentActions.loading")
    }
}

private extension View {
    /// A row of the Updates list (spec 4.49): in the 16 pt gutter, on paper, without the system separator
    /// (rows draw their own hairline). A link row also hides the system's disclosure chevron
    /// (`navigationLinkIndicatorVisibility(.hidden)` on the link): in a plain List it takes a trailing
    /// column, so the row would stop short of the gutter and a read Weekly Brief would show two chevrons.
    func updatesListRow() -> some View {
        self
            .padding(.horizontal, UpdatesLayout.gutter)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(BillboardColors.background)
    }
}

extension NotificationsView {
    /// What the top of Updates shows for the Weekly Brief.
    enum WeeklyBriefSlot: Equatable {
        /// Nothing: the brief is off in Profile, or none came this week and none is being built.
        case hidden
        /// The brief: its UNREAD front page or, once opened, its row. `staleError` is the line saying an earlier
        /// week's brief is on screen because this week's could not be loaded.
        case brief(staleError: String?)
        /// "Building your Weekly Brief", while the brief the person can expect is loading.
        case loading
        /// Nothing followed or watched, and this week's check found no brief: one quiet line on how to get one.
        case howToGetOne
        /// COULDN'T LOAD with Try again, when there is no brief to show.
        case failed(message: String)
    }

    /// The quiet line for someone who follows nothing a brief is built from (feature review N2).
    static let weeklyBriefHowToGetOne = "Follow topics or members to get a Weekly Brief."

    /// Whether the account follows something a brief is built from (`WeeklyDigestStore.followsSomething`). The
    /// profile's follows count once they are the account's: a finished profile load without an error, or the copy
    /// saved on the device (the rule `UserStore.lacksLocationAfterRefresh` uses). A first launch whose preferences
    /// request failed has the account's id and no follows, and that person may follow topics.
    static func followsSomething(userStore: UserStore) -> Bool {
        WeeklyDigestStore.followsSomething(
            userStore.profile,
            followsAreKnown: userStore.hasRefreshedOnce && userStore.errorMessage == nil
        )
    }

    /// Whether the person has voted, from the Civic Score's Bills voted (`totalVotes`, server read or this user's
    /// cached copy), or nil before the score has loaded.
    static func hasVoted(civicScoreStore: CivicScoreStore) -> Bool? {
        guard civicScoreStore.phase == .loaded else { return nil }
        return civicScoreStore.score.totalVotes > 0
    }

    /// Whether Updates shows the brief's loading slip for this account (`WeeklyDigestStore.isBriefExpected`): it
    /// follows something a brief is built from, or has voted.
    static func isBriefExpected(userStore: UserStore, civicScoreStore: CivicScoreStore) -> Bool {
        WeeklyDigestStore.isBriefExpected(
            for: userStore.profile,
            followsAreKnown: userStore.hasRefreshedOnce && userStore.errorMessage == nil,
            hasVoted: hasVoted(civicScoreStore: civicScoreStore)
        )
    }

    /// The Weekly Brief's slot at the top of Updates. A brief on hand always shows. Without one, the loading slip
    /// shows only while a brief is expected (`isBriefExpected`): the person follows something a brief is built from
    /// or has voted, since the server's brief also lists bills they voted on that were updated that week. For
    /// someone who follows no topics, life areas or members, watches no bills and never voted, it flashed on every
    /// visit and came to nothing (feature review N2), so they see nothing while it loads. Someone who follows
    /// nothing (`followsSomething` false) gets one quiet line on how to get a brief once this week's check found
    /// none (`foundNoBrief`), kept while Updates checks again. A failed check is COULDN'T LOAD for everyone, as the
    /// brief might have come.
    static func weeklyBriefSlot(
        hasDigest: Bool,
        isLoading: Bool,
        errorMessage: String?,
        isShowingStaleDigest: Bool,
        isBriefExpected: Bool,
        followsSomething: Bool,
        foundNoBrief: Bool
    ) -> WeeklyBriefSlot {
        if hasDigest {
            // A failed refresh matters only when the brief on screen is from an earlier week.
            let staleError = !isLoading && isShowingStaleDigest ? errorMessage : nil
            return .brief(staleError: staleError)
        }
        let howToGetOne = !followsSomething && foundNoBrief
        if isLoading {
            // Checking again keeps the line this week's earlier check put up.
            if howToGetOne { return .howToGetOne }
            return isBriefExpected ? .loading : .hidden
        }
        if let errorMessage { return .failed(message: errorMessage) }
        return howToGetOne ? .howToGetOne : .hidden
    }

    // MARK: Recent actions copy (UX-35, approved 2026-11-23)

    /// The section's head (kept).
    static let recentActionsTitle = "Recent actions"

    /// The hint under the head, always shown. Each row opens its bill with the vote bar, so it never says that no vote
    /// is needed.
    static let recentActionsHint = "What Congress did on bills you voted on or watch."

    /// NOTHING YET's title under the hint (kept).
    static let emptyTitle = "No recent actions"

    /// The header's button and what VoiceOver reads for it.
    static let clearAllTitle = "Clear all"
    static let clearAllAccessibilityLabel = "Clear all recent actions"

    /// COULDN'T LOAD's button.
    static let tryAgainTitle = "Try again"

    /// The page a Recent actions row opens: the companion group's page (`BillsStore.deepLinkTarget(forGUID:)`), fetched
    /// when it is not loaded, full with the vote bar, a decided bill's too (a Civic Record project decision of 2026-10-17).
    /// `DecidedBillVotingTests` opens it from here.
    static func billPage(_ target: BillLinkTarget) -> BillDetail {
        BillDetail(billID: target.billID, linkGUID: target.guid)
    }
}
