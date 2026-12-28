import Combine
import Foundation

@MainActor
final class CongressMembersManifestStore: ObservableObject {
    /// Kept in roster order (last name, then first name), so filtered lists need no re-sort.
    @Published private(set) var items: [CongressMemberManifestItem] = []
    /// Who held the seats `items` cannot tell, from the same answer; nil when it had none.
    @Published private(set) var seatHistory: CongressSeatHistory?
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var hasLoadedOnce: Bool = false
    @Published private(set) var errorMessage: String?
    /// The last load that finished got the list, from the server or from a cache still fresh. False until then and
    /// after a failed load; a load that starts or is cancelled (APPF-22) leaves it as it was, so a list kept from the
    /// cache after a failed load does not count as loaded while a retry runs, nor after the retry is cancelled.
    @Published private(set) var loadedWithoutError: Bool = false

    private let service: any CongressServicing

    /// Whether the list can say which followed members left Congress (REL-46 A4): it loaded without an error and
    /// looks like a whole Congress (`CongressTabModel.canTellWhoLeft`).
    var canTellWhoLeft: Bool {
        CongressTabModel.canTellWhoLeft(manifest: items, loadedWithoutError: loadedWithoutError)
    }

    init(service: any CongressServicing = CongressService.Live()) {
        self.service = service
        if let cachedAny = service.cachedCongressMembersManifest(),
           !cachedAny.isEmpty {
            items = Self.sortedItems(cachedAny.members)
            seatHistory = cachedAny.seatHistory

            if let cachedFresh = service.cachedCongressMembersManifest(maxAge: ManifestCachePolicy.ttl),
               !cachedFresh.isEmpty {
                hasLoadedOnce = true
                loadedWithoutError = true
            }
        }
    }

    func load(forceRefresh: Bool = false) async {
        if isLoading { return }

        if !forceRefresh,
           !items.isEmpty,
           let cachedFresh = service.cachedCongressMembersManifest(maxAge: ManifestCachePolicy.ttl),
           !cachedFresh.isEmpty {
            // The list on hand may be one kept after a failed load: the fresh cache replaces it, so the list and
            // `loadedWithoutError` always agree, and the failure it said is over.
            let fresh = sorted(cachedFresh.members)
            if fresh != items { items = fresh }
            if cachedFresh.seatHistory != seatHistory { seatHistory = cachedFresh.seatHistory }
            errorMessage = nil
            hasLoadedOnce = true
            loadedWithoutError = true
            return
        }

        if !forceRefresh,
           items.isEmpty,
           let cachedAny = service.cachedCongressMembersManifest(),
           !cachedAny.isEmpty {
            items = sorted(cachedAny.members)
            seatHistory = cachedAny.seatHistory

            if let cachedFresh = service.cachedCongressMembersManifest(maxAge: ManifestCachePolicy.ttl),
               !cachedFresh.isEmpty {
                errorMessage = nil
                hasLoadedOnce = true
                loadedWithoutError = true
                return
            }
            // A stale list now on hand has not loaded, whatever an earlier empty answer said.
            loadedWithoutError = false
        }

        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            hasLoadedOnce = true
        }

        do {
            let fresh = try await service.getCongressMembersManifest()
            items = sorted(fresh.members)
            seatHistory = fresh.seatHistory
            loadedWithoutError = true
        } catch {
            // Leaving the screen mid-load is not a failure (APPF-22).
            if APIErrorResponse.isCancellation(error) { return }
            errorMessage = "Could not load members right now."
            loadedWithoutError = false
            #if DEBUG
            print("[CongressMembersManifestStore] load failed: \(CongressService.debugString(for: error))")
            #endif
        }
    }

    private func sorted(_ items: [CongressMemberManifestItem]) -> [CongressMemberManifestItem] {
        Self.sortedItems(items)
    }

    private static func sortedItems(_ items: [CongressMemberManifestItem]) -> [CongressMemberManifestItem] {
        CongressMemberManifestItem.rosterSorted(items)
    }
}
