import SwiftUI

/// Routes pushes and deep links for `TabsBar`. It restores the cached bills at startup,
/// reacts to bill, alert and manifest change notifications, opens bill links on the
/// Bills tab, and opens a tapped push about several bills that passed or failed on Updates
/// (`openBillPush`).
/// Links that arrive before navigation is allowed wait in `PendingAppDeepLink` or
/// `PendingPushDeepLink` and open once it is.
struct PushDeepLinkRouter: ViewModifier {
    /// The title of a Congress action (`alert`) push that arrives without one (spec D 2.4.1).
    static let actionInCongressTitle = "Action in Congress"

    @ObservedObject var billsStore: BillsStore
    @ObservedObject var billAlertsStore: BillAlertsStore
    @ObservedObject var readState: AppReadState
    @ObservedObject var appState: AppState
    @ObservedObject var voteStore: BillVoteStore

    @Binding var billBoardPath: NavigationPath
    /// Updates' stack: a tapped push about several bills that passed or failed opens Updates at its root list
    /// (`openBillPush`).
    @Binding var updatesPath: NavigationPath
    @Binding var profilePath: NavigationPath
    /// See `TabsBar.isReadyForDeepLinkNavigation`.
    let isReadyForDeepLinks: Bool
    let onCacheRestoreReady: @MainActor () -> Void
    /// A tapped Weekly Brief push opens Updates (UX-28): the tabs read the brief once with `trigger=push`.
    let onOpenWeeklyBriefFromPush: @MainActor () -> Void
    /// The bill that waits; tests give their own.
    var waitingBill = PendingAppDeepLink()

    @State private var hasRestoredCachedState = false
    /// Set when a deep link is left pending because navigation was not allowed yet.
    @State private var hasDeferredDeepLink = false

    private var canNavigateForDeepLink: Bool {
        hasRestoredCachedState && isReadyForDeepLinks
    }

    func body(content: Content) -> some View {
        content
            .task {
                HomePerfTimeline.mark("push_handler_bootstrap_started")
                await billsStore.restoreCachedStateIfNeeded()
                await MainActor.run {
                    onCacheRestoreReady()
                }
                HomePerfTimeline.mark(
                    "push_handler_cache_restore_ready",
                    detail: "activeManifestBills=\(billsStore.activeManifestBills.count)"
                )

                // Cold-start deep links: the delegate may fire before SwiftUI listeners attach.
                // They open as soon as navigation is allowed (see the onChange below).
                hasDeferredDeepLink = true
                hasRestoredCachedState = true
            }
            // Handled here rather than at the end of the task above: `isReadyForDeepLinks`
            // captured by that task is stale after its awaits, while this closure is rebuilt
            // with every update.
            .onChange(of: canNavigateForDeepLink) { _, canNavigate in
                guard canNavigate else { return }
                consumeDeferredDeepLinksIfReady()
            }
            .onReceive(NotificationCenter.default.publisher(for: .billboardBillsManifestDidChange)) { _ in
                Task { await billsStore.load(forceRefresh: true, mode: .manifestOnly) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .billboardBillDidChange)) { note in
                handleBillDidChange(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: .billboardBillAlertDidChange)) { note in
                handleBillAlertDidChange(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: .billboardDidReceiveBillDeepLink)) { note in
                handleAppDeepLink(note)
            }
            .onReceive(NotificationCenter.default.publisher(for: .billboardDidSavePendingPushDeepLink)) { _ in
                // A bill or weekly-brief push was tapped while the app was running. Open it
                // now, or once onboarding and the tour are done; either way it is consumed.
                hasDeferredDeepLink = true
                consumeDeferredDeepLinksIfReady()
            }
    }

    /// Where a tapped district check push lands (REL-46): the Profile tab at its root, with Profile's own Where you
    /// vote editor over it (`AppState.pendingProfileSheet`), which offers to follow the representatives found once
    /// the address is checked again. Not the tab bar's copy of the editor: Profile's updates the Where you vote line
    /// with the verification it saved.
    static func openWhereYouVote(appState: AppState, profilePath: inout NavigationPath) {
        appState.selectedTab = TabsBar.Tab.profile.rawValue
        profilePath = NavigationPath()
        appState.pendingProfileSheet = .whereYouVote
    }

    /// Opens a pending push that names no bills: the Weekly Brief on Updates, the district check on Profile
    /// (`openWhereYouVote`). False for a bill or alert push, which opens a bill. A tapped Weekly Brief push also asks
    /// for its one read of the brief (`readWeeklyBrief`; UX-28, approved 2026-11-23). A pending link opens once, so each tap reads once.
    static func openPendingWithoutBills(
        _ pending: PendingPushDeepLink.Kind,
        appState: AppState,
        profilePath: inout NavigationPath,
        readWeeklyBrief: @MainActor () -> Void = {}
    ) -> Bool {
        switch pending {
        case .weeklyDigest:
            appState.selectedTab = TabsBar.Tab.updates.rawValue
            readWeeklyBrief()
        case .districtCheck:
            openWhereYouVote(appState: appState, profilePath: &profilePath)
        case .digest, .alert:
            return false
        }
        return true
    }

    /// Where a tapped bill push lands (UX-35, approved 2026-11-23). `target` is the bill it names
    /// (`BillsStore.pushDeepLinkTarget(forGUIDs:)`): one bill, or the members of one companion group, opens that bill
    /// on Bills, whatever the push's type. A push that names several bills goes by its type
    /// (`tab(forSeveralBillsOfType:)`):
    /// - `passed` and `failed`, outcomes that Updates lists as Recent actions, open Updates at its root list, as a
    ///   second tap on the Updates tab does;
    /// - `new`, `updated`, `digest`, none, or a type the app does not know open Bills at its root, as before. The
    ///   server sends `digest` both for several bills with actions in Congress and for several bills of different
    ///   types.
    static func openBillPush(
        target: BillLinkTarget?,
        notificationType: String?,
        appState: AppState,
        billBoardPath: inout NavigationPath,
        updatesPath: inout NavigationPath
    ) {
        if let target {
            appState.selectedTab = TabsBar.Tab.home.rawValue
            billBoardPath = NavigationPath()
            billBoardPath.append(TabsBar.AppRoute.billDetail(target))
            return
        }
        switch Self.tab(forSeveralBillsOfType: notificationType) {
        case .updates:
            appState.selectedTab = TabsBar.Tab.updates.rawValue
            updatesPath = NavigationPath()
        default:
            appState.selectedTab = TabsBar.Tab.home.rawValue
            billBoardPath = NavigationPath()
        }
    }

    /// The tab a tapped push about several bills opens, by its `notificationType` (`openBillPush`): Updates for
    /// `passed` and `failed`, Bills for every other type. `alert` maps to Updates only as a safeguard: the server sends
    /// several bills' actions as `digest`, and a bill push typed `alert` takes the single-alert path
    /// (`PushNotificationPayload.isBillAlertRelevant`), which opens its first bill. So `alert` reaches this mapping
    /// only from a push without the `bill` domain.
    static func tab(forSeveralBillsOfType notificationType: String?) -> TabsBar.Tab {
        switch notificationType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case PushNotificationPayload.NotificationType.passed.rawValue,
             PushNotificationPayload.NotificationType.failed.rawValue,
             PushNotificationPayload.NotificationType.alert.rawValue:
            return .updates
        default:
            return .home
        }
    }

    private func handleBillDidChange(_ note: Notification) {
        let guid = (note.userInfo?["guid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasUserInteraction = (note.userInfo?["user_interaction"] as? Bool) ?? false
        let notificationType = (note.userInfo?["notificationType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let billID = guid.flatMap { $0.isEmpty ? nil : UUID.deterministic(from: $0) }
        // A companion group (APPF-23) opens on its primary when that bill is loaded; a bill that is not
        // loaded is fetched by the detail screen (APPF-26).
        let routeTarget = guid.flatMap { $0.isEmpty ? nil : billsStore.deepLinkTarget(forGUID: $0) }

        let revoteGuids = Self.clearVotesForUpdatedPush(
            guids: [guid].compactMap { $0 },
            notificationType: notificationType,
            billsStore: billsStore,
            readState: readState,
            voteStore: voteStore
        )

        if wasUserInteraction, let routeTarget {
            if canNavigateForDeepLink {
                // Deep link straight to bill detail.
                appState.selectedTab = TabsBar.Tab.home.rawValue
                billBoardPath = NavigationPath()
                billBoardPath.append(TabsBar.AppRoute.billDetail(routeTarget))
            } else if let guid, !guid.isEmpty {
                // Not allowed to navigate yet: open the bill once onboarding and the tour are done.
                waitingBill.save(guid)
                hasDeferredDeepLink = true
            }
        }

        Task {
            await billsStore.load(forceRefresh: true, mode: .manifestOnly)
            for revoteGuid in revoteGuids {
                billsStore.requireRevote(billID: UUID.deterministic(from: revoteGuid))
            }
            if let billID {
                await billsStore.ensureHydrated(billID: billID)
            }
            if let routeBillID = routeTarget?.billID, routeBillID != billID {
                await billsStore.ensureHydrated(billID: routeBillID)
            }
        }
    }

    private func handleBillAlertDidChange(_ note: Notification) {
        let wasUserInteraction = (note.userInfo?["user_interaction"] as? Bool) ?? false
        let alertIdRaw = (note.userInfo?["alertId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let billId = (note.userInfo?["billId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = (note.userInfo?["category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subCategory = (note.userInfo?["subCategory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let updatedAt = (note.userInfo?["updatedAt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (note.userInfo?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = (note.userInfo?["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = (note.userInfo?["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let alertText = (note.userInfo?["alertText"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let actionDate = (note.userInfo?["actionDate"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let actionCode = (note.userInfo?["actionCode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let actionType = (note.userInfo?["actionType"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedBillId = billId.flatMap { $0.isEmpty ? nil : $0 }
        let resolvedCategory = category.flatMap { $0.isEmpty ? nil : $0 } ?? subtitle.flatMap { $0.isEmpty ? nil : $0 } ?? "Bills"
        let resolvedSubCategory = subCategory.flatMap { $0.isEmpty ? nil : $0 } ?? body.flatMap { $0.isEmpty ? nil : $0 }
        let resolvedAlertText = alertText.flatMap { $0.isEmpty ? nil : $0 }

        let date = FlexibleISO8601.parse(updatedAt) ?? Date()

        let alertId: UUID = {
            if let raw = alertIdRaw, !raw.isEmpty {
                return UUID(uuidString: raw) ?? UUID.deterministic(from: raw)
            }
            let key = [
                "bill_alert",
                resolvedBillId ?? "(nil)",
                updatedAt ?? "(nil)",
                resolvedCategory,
                resolvedSubCategory ?? "(nil)",
                resolvedAlertText ?? "(nil)",
                actionDate ?? "(nil)",
                actionCode ?? "(nil)",
                actionType ?? "(nil)",
                title ?? "(nil)",
                body ?? "(nil)"
            ].joined(separator: "|")
            return UUID.deterministic(from: key)
        }()
        let billUUID = resolvedBillId.map { UUID.deterministic(from: $0) }

        let alert = BillAlert(
            id: alertId,
            sponsorMemberID: nil,
            billID: billUUID,
            title: title.flatMap { $0.isEmpty ? nil : $0 } ?? PushDeepLinkRouter.actionInCongressTitle,
            category: resolvedCategory,
            summary: resolvedAlertText ?? body.flatMap { $0.isEmpty ? nil : $0 } ?? resolvedSubCategory ?? "",
            soWhat: resolvedAlertText ?? body.flatMap { $0.isEmpty ? nil : $0 } ?? resolvedSubCategory ?? "",
            lifeAreas: [],
            subCategory: resolvedSubCategory,
            alertText: resolvedAlertText,
            actionDate: actionDate.flatMap { $0.isEmpty ? nil : $0 },
            actionCode: actionCode.flatMap { $0.isEmpty ? nil : $0 },
            actionType: actionType.flatMap { $0.isEmpty ? nil : $0 },
            date: date
        )

        billAlertsStore.ingest(alert)

        if wasUserInteraction {
            guard canNavigateForDeepLink else {
                // The push delegate saved this tap as a pending deep link; it opens once
                // onboarding and the tour are done.
                hasDeferredDeepLink = true
                return
            }
            // Handled now, so it must not replay from the pending store later.
            PendingPushDeepLink.clear()

            // Deep link straight to bill detail (alerts are no longer a first-class UI).
            billAlertsStore.remove(alert.id)
            guard let resolvedBillId else { return }
            let routeTarget = billsStore.deepLinkTarget(forGUID: resolvedBillId)

            appState.selectedTab = TabsBar.Tab.home.rawValue
            billBoardPath = NavigationPath()
            billBoardPath.append(TabsBar.AppRoute.billDetail(routeTarget))

            Task { await billsStore.ensureHydrated(billID: routeTarget.billID) }
        }
    }

    private func handleAppDeepLink(_ note: Notification) {
        let guid = (note.userInfo?["guid"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let guid, !guid.isEmpty else { return }
        guard canNavigateForDeepLink else {
            // The app saved the link in PendingAppDeepLink before posting; it opens once
            // onboarding and the tour are done.
            hasDeferredDeepLink = true
            return
        }
        waitingBill.clear()
        navigateToBillDetail(guid: guid)
    }

    /// Opens deep links that were left pending (cold start, onboarding, compliance gates,
    /// the product tour) once navigation is allowed. Links that were already handled are
    /// not replayed.
    private func consumeDeferredDeepLinksIfReady() {
        guard hasDeferredDeepLink, canNavigateForDeepLink else { return }
        hasDeferredDeepLink = false
        consumePendingDeepLinkIfAny()
        consumePendingAppDeepLinkIfAny()
    }

    private func consumePendingAppDeepLinkIfAny() {
        guard let guid = waitingBill.consume() else { return }
        navigateToBillDetail(guid: guid)
    }

    private func navigateToBillDetail(guid: String) {
        let cleanedGuid = guid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedGuid.isEmpty else { return }

        // A companion group (APPF-23) opens on its primary when that bill is loaded; a bill that is not
        // loaded is fetched by the detail screen (APPF-26).
        let target = billsStore.deepLinkTarget(forGUID: cleanedGuid)
        appState.selectedTab = TabsBar.Tab.home.rawValue
        billBoardPath = NavigationPath()
        billBoardPath.append(TabsBar.AppRoute.billDetail(target))

        Task {
            await billsStore.load(forceRefresh: true, mode: .manifestOnly, loadFullManifest: true)
            await billsStore.ensureHydrated(billID: target.billID)
        }
    }

    /// Re-surfaces bills for "updated" pushes only, and for a companion group (APPF-23) only when the pushed bill
    /// holds the counted vote (`revoteGUIDs(forUpdatedPushGUID:)`): their votes are cleared, and the guids to ask
    /// again for are returned. "new", "passed", "failed", and "alert" are informational — prior vote state is kept.
    ///
    /// A group whose vote this device does not know (a new phone) has nothing to clear, and the push may name the member
    /// that holds the vote. The pushed bill is then only marked as asked again (`BillVoteStore.markAskedAgain(for:)`),
    /// so the Bills list's own read does not take off, with the old vote, the card the push has just brought in, before
    /// it is opened.
    static func clearVotesForUpdatedPush(
        guids: [String],
        notificationType: String?,
        billsStore: BillsStore,
        readState: AppReadState,
        voteStore: BillVoteStore
    ) -> [String] {
        guard notificationType?.lowercased() == "updated" else { return [] }
        var revoteGuids: [String] = []
        for guid in guids {
            let cleared = billsStore.revoteGUIDs(forUpdatedPushGUID: guid)
            guard !cleared.isEmpty else {
                if billsStore.heldVote(forBillGUID: guid) == nil {
                    voteStore.markAskedAgain(for: guid)
                }
                continue
            }
            revoteGuids.append(contentsOf: cleared)
            billsStore.companionMemberBillIDs(forGUID: guid).forEach(readState.undismissBill)
            cleared.forEach(voteStore.clearVote(for:))
        }
        return revoteGuids
    }

    private func consumePendingDeepLinkIfAny() {
        guard let pending = PendingPushDeepLink.consume(),
              !Self.openPendingWithoutBills(
                pending,
                appState: appState,
                profilePath: &profilePath,
                readWeeklyBrief: onOpenWeeklyBriefFromPush
              ) else { return }

        switch pending {
        case .digest(let billIds, let notificationType):
            let trimmedIds = billIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            guard !trimmedIds.isEmpty else { return }
            let revoteGuids = Self.clearVotesForUpdatedPush(
                guids: trimmedIds,
                notificationType: notificationType,
                billsStore: billsStore,
                readState: readState,
                voteStore: voteStore
            )

            // One bill (or the members of one companion group, APPF-23) opens on Bills. Several open Updates or Bills
            // by the push's type (UX-35).
            let target = billsStore.pushDeepLinkTarget(forGUIDs: trimmedIds)
            Self.openBillPush(
                target: target,
                notificationType: notificationType,
                appState: appState,
                billBoardPath: &billBoardPath,
                updatesPath: &updatesPath
            )
            if let target {
                let id = target.billID
                Task {
                    await billsStore.load(forceRefresh: true, mode: .manifestOnly, loadFullManifest: true)
                    for revoteGuid in revoteGuids {
                        billsStore.requireRevote(billID: UUID.deterministic(from: revoteGuid))
                    }
                    await billsStore.ensureHydrated(billID: id)
                    for guid in trimmedIds where UUID.deterministic(from: guid) != id {
                        await billsStore.ensureHydrated(billID: UUID.deterministic(from: guid))
                    }
                }
            } else {
                Task {
                    await billsStore.load(forceRefresh: true, mode: .manifestOnly, loadFullManifest: true)
                    for revoteGuid in revoteGuids {
                        billsStore.requireRevote(billID: UUID.deterministic(from: revoteGuid))
                    }

                    // Ensure all bills are hydrated
                    for guid in trimmedIds {
                        await billsStore.ensureHydrated(billID: UUID.deterministic(from: guid))
                    }
                }
            }

        case .weeklyDigest, .districtCheck:
            // Opened by `openPendingWithoutBills` above.
            break

        case .alert(let alert):
            // Build a BillAlert instance and navigate to bill detail (alerts are not shown as a standalone UI).
            let alertIdRaw = (alert.alertId?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let resolvedBillId = alert.billId?.trimmingCharacters(in: .whitespacesAndNewlines)
            let billId = resolvedBillId.flatMap { $0.isEmpty ? nil : $0 }

            let category = (alert.category?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let subCategory = (alert.subCategory?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let title = (alert.title?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let subtitle = (alert.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let body = (alert.body?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }

            let alertText = (alert.alertText?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let actionDate = (alert.actionDate?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let actionCode = (alert.actionCode?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let actionType = (alert.actionType?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            let updatedAt = (alert.updatedAt?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }

            let resolvedCategory = category ?? subtitle ?? "Bills"
            let resolvedSubCategory = subCategory ?? (body?.isEmpty == false ? body : nil)
            let resolvedAlertText = alertText

            let date = FlexibleISO8601.parse(updatedAt) ?? Date()

            let alertId: UUID = {
                if let raw = alertIdRaw {
                    return UUID(uuidString: raw) ?? UUID.deterministic(from: raw)
                }
                let key = [
                    "bill_alert",
                    billId ?? "(nil)",
                    updatedAt ?? "(nil)",
                    resolvedCategory,
                    resolvedSubCategory ?? "(nil)",
                    resolvedAlertText ?? "(nil)",
                    actionDate ?? "(nil)",
                    actionCode ?? "(nil)",
                    actionType ?? "(nil)",
                    title ?? "(nil)",
                    body ?? "(nil)"
                ].joined(separator: "|")
                return UUID.deterministic(from: key)
            }()
            let billUUID = billId.map { UUID.deterministic(from: $0) }

            let built = BillAlert(
                id: alertId,
                sponsorMemberID: nil,
                billID: billUUID,
                title: title ?? PushDeepLinkRouter.actionInCongressTitle,
                category: resolvedCategory,
                summary: resolvedAlertText ?? (body ?? (resolvedSubCategory ?? "")),
                soWhat: resolvedAlertText ?? (body ?? (resolvedSubCategory ?? "")),
                lifeAreas: [],
                subCategory: resolvedSubCategory,
                alertText: resolvedAlertText,
                actionDate: actionDate,
                actionCode: actionCode,
                actionType: actionType,
                date: date
            )

            billAlertsStore.ingest(built)

            billAlertsStore.remove(built.id)

            guard let billId else {
                appState.selectedTab = TabsBar.Tab.home.rawValue
                return
            }
            let routeTarget = billsStore.deepLinkTarget(forGUID: billId)

            appState.selectedTab = TabsBar.Tab.home.rawValue
            billBoardPath = NavigationPath()
            billBoardPath.append(TabsBar.AppRoute.billDetail(routeTarget))

            Task { await billsStore.ensureHydrated(billID: routeTarget.billID) }
        }
    }
}
