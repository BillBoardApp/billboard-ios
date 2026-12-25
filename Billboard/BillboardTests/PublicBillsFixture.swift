import Foundation
@testable import Billboard

/// Public bill files as the server writes them (billboard-backend/contracts, `public-bills-index` and
/// `public-bills-file`), with made-up bills.
enum PublicBillsFixture {
    static let recentFile = "recent-3f0c9a1be27d4458.json"
    static let newerRecentFile = "recent-aaaaaaaaaaaaaaaa.json"
    static let congress119File = "congress-119-5b7e30d9c1f8a264.json"
    static let congress120File = "congress-120-81d2f6c07a94be35.json"

    static func data(_ object: Any) -> Data {
        // Fixture dictionaries are always valid JSON objects.
        try! JSONSerialization.data(withJSONObject: object)
    }

    /// The index. `ended` are the Congresses it says have ended, and `groups` how many bills each group of a Congress has.
    static func index(
        recent: String = recentFile,
        congresses: [(number: Int, file: String)] = [(119, congress119File)],
        ended: Set<Int> = [],
        groups: [Int: [String: Int]] = [:],
        browseEnabled: Bool = true,
        lastCheckedAt: String = "2026-11-20T16:40:00.000Z",
        houseLists: [[String: Any]]? = nil
    ) -> Data {
        var index: [String: Any] = [
            "lastCheckedAt": lastCheckedAt,
            "browseEnabled": browseEnabled,
            "recent": ["file": recent, "since": "2026-10-23", "count": 3],
            "congresses": congresses.map { congress in
                [
                    "congress": congress.number, "ended": ended.contains(congress.number), "file": congress.file,
                    "writtenAt": "2026-11-20T12:00:00.000Z", "count": 4,
                    "groups": groups[congress.number].map { $0.map { ["group": $0, "count": $1] as [String: Any] } }
                        ?? [["group": "in_committee", "count": 3], ["group": "approved", "count": 1]]
                ] as [String: Any]
            }
        ]
        index["houseLists"] = houseLists
        return data(index)
    }

    /// One of the House's weekly lists in the index: `guids` in order, with the vote on changes to the ones in `changed`.
    static func houseList(_ weekOf: String, showUntil: String, _ guids: [String], changesTo changed: Set<String> = []) -> [String: Any] {
        [
            "weekOf": weekOf, "readAt": "2027-01-08T14:40:00.000Z", "showUntil": showUntil,
            "bills": guids.map { changed.contains($0) ? ["guid": $0, "senateChanges": true] : ["guid": $0] as [String: Any] }
        ]
    }

    static func file(_ bills: [[String: Any]], pairs: [[String]] = []) -> Data {
        data([
            "bills": bills,
            "companionGroups": pairs.map { ["primaryGuid": $0[0], "memberGuids": $0, "relationship": "identical"] as [String: Any] }
        ])
    }

    /// A row, with `more` in place of or beside the usual fields.
    static func row(_ guid: String, title: String, updatedAt: String, _ more: [String: Any] = [:]) -> [String: Any] {
        let locator = BillsService.deriveLocator(from: guid)
        return [
            "guid": guid,
            "congress": locator?.congress ?? "",
            "billType": locator?.billType ?? "",
            "billNumber": locator?.billID ?? "",
            "title": title,
            "subCategories": ["Transportation"],
            "lifeAreas": [],
            "updatedAt": updatedAt,
            "billStatus": "New"
        ].merging(more) { $1 }
    }

    /// One bill as `GET /public/processed-bill` answers.
    static func bill(_ guid: String, title: String, _ more: [String: Any] = [:]) -> Data {
        let locator = BillsService.deriveLocator(from: guid)
        return data([
            "schemaVersion": 1,
            "kind": "processed",
            "storedAt": "2026-11-18T15:00:00.000Z",
            "identifier": ["congress": locator?.congress, "billType": locator?.billType, "billNumber": locator?.billID],
            "guid": guid,
            "title": title,
            "officialTitle": "To improve county bridges, and for other purposes.",
            "link": "https://www.congress.gov/bill/119th-congress/house-bill/1234",
            "soWhat": "Counties would get more time to repair bridges.",
            "billBreakdown": [
                "who": "County road departments", "what": "Extends a repair deadline", "how": "Changes an existing program",
                "when": "From 2027", "where": "Every state", "why": "Repairs take longer than planned"
            ],
            "internalSchema": 2,
            "subCategories": ["Transportation"],
            "lifeAreas": ["Local Development"],
            "sponsors": ["D000001"],
            "sponsorDetails": [["bioguideId": "D000001", "name": "Jane Doe", "title": "Rep", "party": "D", "state": "CA", "district": "12"]],
            "cosponsors": [],
            "actions": [["actionDate": "2026-11-10", "text": "Introduced in House", "type": "IntroReferral"]],
            "committees": [["name": "Transportation Committee", "chamber": "House", "activities": [["name": "Referred to", "date": "2026-11-10"]]]],
            "billStatus": "New"
        ].merging(more) { $1 })
    }
}

/// The public bills address in a test: answers each request by its path (`v1/index.json`, or a bill's guid) and records
/// the requests.
final class PublicBillsServer: @unchecked Sendable {
    enum Reply {
        case ok(Data)
        case status(Int)
        case failure(any Error)
        /// Answered when the test says so.
        case held(HeldReply)
    }

    /// The answer to a request that waits for `answer(_:)`.
    final class HeldReply: Sendable {
        private let stream: AsyncStream<Reply>
        private let continuation: AsyncStream<Reply>.Continuation

        init() {
            (stream, continuation) = AsyncStream.makeStream()
        }

        func answer(_ reply: Reply) {
            continuation.yield(reply)
            continuation.finish()
        }

        fileprivate func reply() async -> Reply? {
            for await reply in stream { return reply }
            return nil
        }
    }

    private let lock = NSLock()
    private var replies: [String: Reply]
    private var recorded: [URLRequest] = []

    init(_ replies: [String: Reply] = [:]) {
        self.replies = replies
    }

    subscript(_ path: String) -> Reply? {
        get { lock.withLock { replies[path] } }
        set { lock.withLock { replies[path] = newValue } }
    }

    var requests: [URLRequest] { lock.withLock { recorded } }

    /// What was asked for, in order.
    var paths: [String] { requests.map(Self.path) }

    func forgetRequests() {
        lock.withLock { recorded = [] }
    }

    private static func path(of request: URLRequest) -> String {
        guard let url = request.url else { return "" }
        let guid = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "guid" }?.value
        return guid ?? String(url.path().dropFirst())
    }

    /// A service that asks this server and saves in `directory` (nil: saves nothing).
    func service(savingIn directory: URL? = nil) -> PublicBillsService {
        PublicBillsService(
            client: PublicBillsClient(baseURL: URL(string: "https://bills.example.com")) { [self] request, _ in
                var reply = lock.withLock {
                    recorded.append(request)
                    return replies[Self.path(of: request)]
                }
                if case .held(let held) = reply { reply = await held.reply() }
                func answer(_ status: Int, _ body: Data = Data()) -> (Data, URLResponse) {
                    // A literal https address always makes a response.
                    (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
                }
                switch reply {
                case .ok(let body): return answer(200, body)
                case .status(let status): return answer(status)
                case .failure(let error): throw error
                case .held, nil: return answer(403)
                }
            },
            files: PublicBillFilesCache(directory: directory)
        )
    }
}
