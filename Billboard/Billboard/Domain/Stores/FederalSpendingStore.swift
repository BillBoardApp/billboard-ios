import Combine
import Foundation
import os

/// The figures "Where federal money goes" shows, made by the page each time it opens.
///
/// - It reads the server once a visit (`load`), and again on pull to refresh and Try again (`refresh`).
/// - The last answer is kept on the device, so the page shows at once and works offline. A failed read keeps it. The
///   figures are public and the same for every account, so there is one copy; sign-out removes it.
@MainActor
final class FederalSpendingStore: ObservableObject {
    /// What the page shows.
    enum State: Equatable {
        /// The first read, or one tried again after a failure, with no answer kept on the device.
        case loading
        case failed(message: String)
        case loaded(FederalSpending)
    }

    @Published private var spending: FederalSpending?
    @Published private var isLoading = false
    @Published private var errorMessage: String?

    private let defaults: UserDefaults
    private let service: any FederalSpendingServicing
    /// The server has answered this store, so this visit reads no more on its own.
    private var hasServersAnswer = false
    /// The read out now; it clears itself when it ends.
    private var inFlight: Task<Void, Never>?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "BillBoard", category: "federalSpending")

    /// How many times the kept answer was cleared in this run of the app, now and when this store was made.
    private static var clearCount = 0
    private let clearCountAtInit: Int

    init(defaults: UserDefaults = .standard, service: any FederalSpendingServicing = FederalSpendingService.Live()) {
        self.defaults = defaults
        self.service = service
        clearCountAtInit = Self.clearCount
        spending = defaults.data(forKey: Self.storageName).flatMap {
            try? JSONDecoder.usingDefaultKeys().decode(FederalSpending.self, from: $0)
        }
    }

    var state: State {
        if let spending { return .loaded(spending) }
        if let errorMessage, !isLoading { return .failed(message: errorMessage) }
        return .loading
    }

    /// The page shows: it reads the server unless it already has this visit, for example on the way back from an area.
    func load() async {
        guard !hasServersAnswer else { return }
        await refresh()
    }

    /// Reads the server. A read already out is joined. The read is the store's own task, so leaving the page does not
    /// stop it.
    func refresh() async {
        if let inFlight {
            await inFlight.value
            return
        }
        let running = Task {
            await read()
            inFlight = nil
        }
        inFlight = running
        await running.value
    }

    private func read() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let answer = try await service.fetchFederalSpending()
            // An answer whose areas do not add up has none (`FederalSpending.year`). It never replaces one that has them.
            if answer.year == nil, spending?.year != nil { throw APIServiceError.invalidPayload("federal-spending") }
            spending = answer
            errorMessage = nil
            hasServersAnswer = true
            keep(answer)
        } catch {
            if APIErrorResponse.isCancellation(error) { return }
            errorMessage = UserFacingLoadError.message(for: error, loading: "spending")
            let status = APIErrorDebug.httpStatusCode(from: error).map(String.init) ?? "none"
            logger.error("Federal spending read failed: status=\(status, privacy: .public)")
        }
    }

    // MARK: - On the device

    private static let storageName = "BillBoard.federalSpending.v1"

    /// Keeps the answer, unless the account signed out after this store was made.
    private func keep(_ answer: FederalSpending) {
        guard Self.clearCount == clearCountAtInit, let data = try? JSONEncoder().encode(answer) else { return }
        defaults.set(data, forKey: Self.storageName)
    }

    /// Removes the kept answer, at sign-out and account deletion (`UserLocalDataPurge`). A store made before this writes
    /// nothing more.
    static func clearCache(defaults: UserDefaults = .standard) {
        clearCount += 1
        defaults.removeObject(forKey: storageName)
    }
}
