import Foundation

// MARK: - Widening the Bills list's window

extension BillsStore {
    /// Widens the Bills list's window a week at a time from `window`, loading each wider window, until
    /// `hasPendingBills` finds a bill to show in it, the window can go no further
    /// (`BillboardHistoryWindow.canExpandFurther`), or the task is cancelled. With `widenFirst` it widens at
    /// least once; otherwise only while `window` shows nothing. `didWiden` gets each new window before its load
    /// (the Bills tab keeps it for the session).
    ///
    /// It stops at the first load that does not complete (`loadReportingSuccess` returns false: it failed, was
    /// cancelled, or another load was running): no wider window is tried in this widening, so a server that
    /// cannot answer gets one request, not one a week up to a year. The failed load's error shows with its
    /// retry, and the next refresh tries again.
    ///
    /// A window up to 8 weeks is asked inline and a wider one is read from the snapshot
    /// (`BillsService.ManifestWindow`). Once the store holds every bill, a wider window needs no request: the
    /// loads that follow are not forced, so they reuse the manifest in memory while the cached copy is fresh,
    /// and the snapshot is read once per widening, not once a week.
    func widenHistoryWindow(
        from window: BillboardHistoryWindow,
        widenFirst: Bool,
        didWiden: (BillboardHistoryWindow) -> Void,
        hasPendingBills: (BillboardHistoryWindow) -> Bool
    ) async {
        var window = window
        var shouldWiden = widenFirst || !hasPendingBills(window)
        while shouldWiden, !Task.isCancelled, window.canExpandFurther() {
            window = window.nextExpanded
            didWiden(window)
            let loaded = await loadReportingSuccess(
                forceRefresh: !hasFullManifestCoverage,
                mode: .manifestOnly,
                historyWindow: window
            )
            guard loaded else {
                HomePerfTimeline.mark("history_widening_stopped_after_failed_load", detail: "historyWindow=\(window.rawValue)")
                return
            }
            shouldWiden = !hasPendingBills(window)
        }
    }
}
