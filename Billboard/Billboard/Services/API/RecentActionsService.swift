import Foundation

/// Updates' Recent actions (UX-35): the reader's bills with an action in Congress in the server's window, newest
/// first, one row per bill, from `GET /recent-actions`. The server builds the list from the reader's own votes and
/// watches only.
protocol RecentActionsServicing: Sendable {
    /// The list, in the server's order.
    func fetchRecentActions() async throws -> [RecentAction]
}

enum RecentActionsService {
    static let path = "recent-actions"
    private static let label = "RecentActionsService recent-actions"

    /// The list from `GET /recent-actions`.
    static func fetchRecentActions() async throws -> [RecentAction] {
        let data = try await APIClient.current.payload(.get, path, label: label)
        return try decode(data)
    }

    /// The rows in a `GET /recent-actions` answer (`UserAPIContractsV1.RecentActions`), in its order. An item without
    /// an id or a bill guid is left out, and so is a second item with an id already listed. A body that is not the
    /// contract's throws, and its decoding failure is logged (type, coding path and reason; no values).
    static func decode(_ data: Data) throws -> [RecentAction] {
        guard !data.isEmpty else { throw APIServiceError.invalidPayload(path) }
        let list = try APIDecoding.decode(UserAPIContractsV1.RecentActions.self, from: data, label: label)
        var seen = Set<String>()
        return list.items.compactMap { RecentAction(dto: $0) }.filter { seen.insert($0.id).inserted }
    }

    struct Live: RecentActionsServicing {
        nonisolated init() {}

        func fetchRecentActions() async throws -> [RecentAction] {
            try await RecentActionsService.fetchRecentActions()
        }
    }
}
