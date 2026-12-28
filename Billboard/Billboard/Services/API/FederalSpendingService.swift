import Foundation

/// The public figures behind "Where federal money goes", from `GET /federal-spending`.
enum FederalSpendingService {
    private static let path = "federal-spending"
    private static let label = "FederalSpendingService federal-spending"

    static func fetchFederalSpending() async throws -> FederalSpending {
        try decode(await APIClient.current.payload(.get, path, label: label))
    }

    /// The figures in a `GET /federal-spending` answer. A body that is not the contract's throws, and so does one with
    /// no block that adds up, which leaves nothing to show.
    static func decode(_ data: Data) throws -> FederalSpending {
        guard !data.isEmpty else { throw APIServiceError.invalidPayload(path) }
        let answer = try APIDecoding.decode(UserAPIContractsV1.FederalSpending.self, from: data, label: label)
        guard let spending = FederalSpending(dto: answer) else { throw APIServiceError.invalidPayload(path) }
        return spending
    }
}
