import Combine
import Foundation

/// The House's weekly lists for someone signed in. The signed-in API has none, so the index of the public bill files is
/// read for them (`PublicBillsClient`: a request with nothing about the account, the phone or the app in it). Browse has the
/// same index already (`BrowseStore.houseLists`).
///
/// Read when the app becomes active and never because a bill or a list was opened: when a request is made must not show what
/// someone reads. Kept in memory only.
@MainActor
final class HouseListsStore: ObservableObject {
    @Published private(set) var lists = HouseLists()

    /// How old a read may be when the app becomes active, and how long one that failed is left alone.
    static let readLasts: TimeInterval = 30 * 60
    static let failureLasts: TimeInterval = 5 * 60

    let service: PublicBillsService
    private let now: () -> Date
    /// When the last read began, and for how long there is no other.
    private var lastRead: (began: Date, lasts: TimeInterval)?

    /// The service saves no file, unlike Browse's.
    init(
        service: PublicBillsService = PublicBillsService(files: PublicBillFilesCache(directory: nil)),
        now: @escaping () -> Date = Date.init
    ) {
        self.service = service
        self.now = now
    }

    /// Reads the lists, unless that was done a while ago or is under way. When there is no answer, the lists read before stay
    /// for as long as they count and nobody is told: that there is no list is ordinary. Whether Browse is switched off
    /// (`browseEnabled`) doesn't matter here.
    func readIfOld() async {
        let began = now()
        if let lastRead, (0...lastRead.lasts).contains(began.timeIntervalSince(lastRead.began)) { return }
        lastRead = (began, Self.readLasts)
        do {
            lists = HouseLists(try await service.index().houseLists)
        } catch {
            lastRead = (began, Self.failureLasts)
        }
    }
}
