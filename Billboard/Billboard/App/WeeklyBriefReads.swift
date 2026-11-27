import Foundation

/// The Weekly Brief reads the tabs make (UX-28), apart from `TabsBar` so tests can drive them: the first read, once
/// the profile has loaded with its id, and after it a read on each return to the app and at each time the brief's
/// badge can change (`WeeklyDigestStore.nextBadgeCheck`). A later change to the profile reads nothing: the server
/// writes each person's brief on Sunday and keeps it as written all week. The Sunday push adds two: one when it
/// arrives while the app runs, and one when it is tapped.
///
/// A later read is kept, so the tabs cancel it when they go at sign-out (`cancel`). The store also writes nothing
/// for an account that signed out after it was made, so a read that answers late leaves nothing on the device.
@MainActor
final class WeeklyBriefReads {
    private(set) var hasCompletedFirstRead = false
    /// The read started by `readAgain`, until it finishes.
    private(set) var laterRead: Task<Void, Never>?
    /// The reads started by the Sunday push, until each finishes.
    private var pushReads: [UUID: Task<Void, Never>] = [:]

    /// The reads the Sunday push started that have not finished, for tests to wait on.
    var pushReadsOut: [Task<Void, Never>] { Array(pushReads.values) }

    /// The first read, once the profile has loaded (`profileHasLoaded`) with an id. A profile load that leaves no
    /// id leaves it to the next load.
    func firstReadIfReady(store: WeeklyDigestStore, profile: UserProfile, profileHasLoaded: Bool) async {
        guard profileHasLoaded, !hasCompletedFirstRead else { return }
        guard !profile.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        await store.refresh(profile: profile)
        hasCompletedFirstRead = true
    }

    /// A read on a return to the app, or when the badge can change: this week's brief if it is not here yet
    /// (`WeeklyDigestStore.refreshOnReturnToApp`). Nothing before the first read, and nothing while one is out.
    func readAgain(store: WeeklyDigestStore, profile: UserProfile) {
        guard hasCompletedFirstRead, laterRead == nil else { return }
        laterRead = Task { [weak self] in
            defer { self?.laterRead = nil }
            await store.refreshOnReturnToApp(profile: profile)
        }
    }

    /// A Weekly Brief push arrived while the app runs (`billboardWeeklyBriefPushReceived`): the brief is read again
    /// only when the push names a release other than the brief on hand (`WeeklyDigestStore.refreshOnPushReceipt`).
    func readAfterPushArrival(digestID: String?, store: WeeklyDigestStore, profile: UserProfile) {
        startPushRead { await store.refreshOnPushReceipt(digestID: digestID, profile: profile) }
    }

    /// A tap on the Sunday push, where its pending link opens Updates (`PushDeepLinkRouter`), on a cold launch too:
    /// one read with `trigger=push`, even when this week's brief is here, so the server counts every open (a project
    /// decision, D59). The brief keeps its read state.
    func readAfterPushTap(store: WeeklyDigestStore, profile: UserProfile) {
        startPushRead { await store.refresh(profile: profile, trigger: .push) }
    }

    private func startPushRead(_ read: @escaping @MainActor () async -> Void) {
        let id = UUID()
        pushReads[id] = Task { [weak self] in
            defer { self?.pushReads[id] = nil }
            await read()
        }
    }

    /// Stops the reads that are out, when the tabs go (sign-out or a switch of account).
    func cancel() {
        laterRead?.cancel()
        pushReads.values.forEach { $0.cancel() }
    }
}
