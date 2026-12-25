import Foundation

/// Why the public bills address gave nothing the app can use.
nonisolated enum PublicBillsError: Error, Equatable {
    /// `PUBLIC_BILLS_BASE_URL` in Info.plist is not an https address.
    case noAddress
    /// 429: this phone, or everyone together, asked too often.
    case tooManyRequests
    /// 404: there is no such bill.
    case notFound
    /// The answer had another status outside 2xx, or was not HTTP (nil).
    case httpStatus(Int?)
    /// The answer went over its size limit, and the download was stopped.
    case tooLarge
    /// The index names a file in another form than the contract's. The name goes into a web address and a path on the
    /// phone, so nothing else is taken.
    case badFileName
    /// The answer does not decode.
    case unreadable
}

/// Asks the public bills address (`https://bills.billboard-project.com`) for what anyone may read without an account:
/// the index and the files it names, and one bill.
///
/// A request says nothing about who is asking: no sign-in token, no cookie, no install ID, no app or iOS version and not
/// the phone's languages. So it never goes through `APIClient` or Amplify, which add the token and the app's version. It
/// has a `URLSession` of its own that keeps no cookies, credentials or answers, and each answer is limited in time and
/// size. No log line of the app names what was asked for.
///
/// Tests give their own `transport`.
nonisolated struct PublicBillsClient: Sendable {
    /// Answers a request with a body of at most `byteLimit` bytes.
    typealias Transport = @Sendable (_ request: URLRequest, _ byteLimit: Int) async throws -> (Data, URLResponse)

    /// Time allowed between bytes, and for a whole answer.
    static let requestTimeout: TimeInterval = 30
    static let resourceTimeout: TimeInterval = 90

    /// The most bytes an answer may have, after decompression: well over what each has today. The index is about 1 KB; a
    /// Congress's file was about 11 MB in December 2026; the server's own limit for one bill is 10 MB.
    static let indexByteLimit = 1_000_000
    static let fileByteLimit = 40_000_000
    static let billByteLimit = 10_000_000

    /// `PUBLIC_BILLS_BASE_URL` in Info.plist; nil when it is not an https address.
    static let configuredBaseURL = baseURL(from: Bundle.main.object(forInfoDictionaryKey: "PUBLIC_BILLS_BASE_URL") as? String)

    static func baseURL(from raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), let url = URL(string: raw),
              url.scheme?.lowercased() == "https", url.host()?.isEmpty == false else { return nil }
        return url
    }

    private let baseURL: URL?
    private let transport: Transport

    init(baseURL: URL? = PublicBillsClient.configuredBaseURL, transport: @escaping Transport = PublicBillsClient.liveTransport) {
        self.baseURL = baseURL
        self.transport = transport
    }

    // MARK: Requests

    /// The index: which files there are, and when the list was last checked.
    func index() async throws -> Data {
        try await get("v1/index.json", byteLimit: Self.indexByteLimit)
    }

    /// A file the index names.
    func file(_ name: String) async throws -> Data {
        guard PublicBillsFileName.isValid(name) else { throw PublicBillsError.badFileName }
        return try await get("v1/\(name)", byteLimit: Self.fileByteLimit)
    }

    /// One bill, as the server's public route gives it.
    func bill(_ guid: String) async throws -> Data {
        guard let guid = BillGuid.validated(guid) else { throw PublicBillsError.notFound }
        return try await get("public/processed-bill", query: [URLQueryItem(name: "guid", value: guid)], byteLimit: Self.billByteLimit)
    }

    private func get(_ path: String, query: [URLQueryItem] = [], byteLimit: Int) async throws -> Data {
        guard var url = baseURL?.appending(path: path) else { throw PublicBillsError.noAddress }
        if !query.isEmpty { url.append(queryItems: query) }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport(Self.request(for: url), byteLimit)
        } catch {
            throw APIErrorResponse.cancellation(from: error) ?? error
        }
        switch (response as? HTTPURLResponse)?.statusCode {
        case .some(200...299): return data
        case 429: throw PublicBillsError.tooManyRequests
        case 404: throw PublicBillsError.notFound
        case let status: throw PublicBillsError.httpStatus(status)
        }
    }

    /// The GET for `url`. The language and the user agent are fixed: URLSession would fill in the phone's languages, and
    /// the app's and iOS's versions.
    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: requestTimeout)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue("Billboard", forHTTPHeaderField: "User-Agent")
        return request
    }

    // MARK: Session

    static func makeSessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        return configuration
    }

    private static let session = URLSession(configuration: makeSessionConfiguration())

    static let liveTransport: Transport = { try await download($0, byteLimit: $1, session: session) }

    /// The whole answer to `request`, or `PublicBillsError.tooLarge` as soon as its body is over `byteLimit`:
    /// `URLSession.data(for:)` would keep any amount in memory first.
    static func download(_ request: URLRequest, byteLimit: Int, session: URLSession) async throws -> (Data, URLResponse) {
        let (answers, continuation) = AsyncThrowingStream.makeStream(of: (Data, URLResponse).self)
        let task = session.dataTask(with: request)
        task.delegate = LimitedDownload(byteLimit: byteLimit) { result in
            switch result {
            case .success(let answer):
                continuation.yield(answer)
                continuation.finish()
            case .failure(let error):
                continuation.finish(throwing: error)
            }
        }
        return try await withTaskCancellationHandler {
            task.resume()
            for try await answer in answers { return answer }
            throw CancellationError()
        } onCancel: {
            task.cancel()
        }
    }
}

/// Collects one answer and stops it when it is over the limit. URLSession calls a task's delegate on the session's own
/// serial queue, one call at a time, so nothing here is touched by two threads at once.
nonisolated private final class LimitedDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let byteLimit: Int
    private let finish: @Sendable (Result<(Data, URLResponse), Error>) -> Void
    private var body = Data()
    private var isTooLarge = false

    init(byteLimit: Int, finish: @escaping @Sendable (Result<(Data, URLResponse), Error>) -> Void) {
        self.byteLimit = byteLimit
        self.finish = finish
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !isTooLarge else { return }
        guard body.count + data.count <= byteLimit else {
            isTooLarge = true
            body = Data()
            dataTask.cancel()
            return
        }
        body.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if isTooLarge {
            finish(.failure(PublicBillsError.tooLarge))
        } else if let error {
            finish(.failure(error))
        } else if let response = task.response {
            finish(.success((body, response)))
        } else {
            finish(.failure(PublicBillsError.httpStatus(nil)))
        }
    }
}

/// The names the index gives its files (contracts, `public-bills-index`): `recent-<16 hex>.json` and
/// `congress-<number>-<16 hex>.json`.
nonisolated enum PublicBillsFileName {
    static func isValid(_ name: String) -> Bool {
        name.range(of: #"^(recent|congress-[0-9]{1,4})-[0-9a-f]{16}\.json$"#, options: .regularExpression) != nil
    }
}
