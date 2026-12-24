import Foundation
import os

enum AdultEligibilityStatus: String, Codable {
    case attestedAdult = "attested_adult"
    case selfReportedUnder18 = "self_reported_under18"
    case unknown
}

/// Who an account is for (project decision, 2026-12-23). The raw values are the server's. The group comes beside
/// `AdultEligibilityStatus`, whose three values stay as they are because apps 1.2 and 1.3 cannot read a fourth: 13 to
/// 17 is `selfReportedUnder18` with this group, and under 18 without it is closed.
nonisolated enum AgeGroup: String, Equatable, Sendable {
    /// Can vote and save. Its votes stay in the account and are never in the results other people see.
    case ages13To17 = "13_17"
    case adult = "18_plus"
}

/// An age answer as the app sends it (`POST /adult-attestation`).
nonisolated enum AgeAnswer: Equatable, Sendable {
    case group(AgeGroup)
    /// Under 18, with no group: the account closes. The server is never told that someone is under 13.
    case under18

    /// True only for an explicit "18 or older".
    var isAdult: Bool { self == .group(.adult) }

    var ageGroup: AgeGroup? {
        guard case .group(let group) = self else { return nil }
        return group
    }
}

enum AccountDeletionStatus: String, Codable {
    case notRequested = "not_requested"
    case inProgress = "in_progress"
    case completed = "completed"
    case failed = "failed"
}

struct ComplianceSnapshot: Equatable {
    let adultStatus: AdultEligibilityStatus
    let adultMethod: String?
    let adultStatusSetAt: String?
    let deletionStatus: AccountDeletionStatus
    let canWrite: Bool
    /// `ages13To17` or nil: the server sends no group for any other account, and none at all before it knew the field.
    var ageGroup: AgeGroup?

    var isAges13To17: Bool {
        adultStatus == .selfReportedUnder18 && ageGroup == .ages13To17
    }

    var isDeletingOrDeleted: Bool {
        deletionStatus == .inProgress || deletionStatus == .completed
    }
}

struct AccountDeletionSnapshot: Equatable {
    let deletionStatus: AccountDeletionStatus
    let deletionRequestedAt: String?
    let deletionCompletedAt: String?
    let deletionError: String?
}

enum AccountComplianceService {
    enum ServiceError: UserFacingError, Equatable {
        case invalidPayload
        case attestationNotApplied
        /// The associated detail comes from the backend or the app and is for logs
        /// only; `errorDescription` is fixed user copy.
        case accountDeletionFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidPayload:
                return "We couldn't read the server's response. Please try again."
            case .attestationNotApplied:
                return "Age verification did not complete. Please try again."
            case .accountDeletionFailed:
                return "We couldn't finish deleting your account. Please try again."
            }
        }
    }

    static func fetchMe() async throws -> ComplianceSnapshot {
        let data = try await APIClient.current.payload(
            .get,
            "me",
            label: "AccountComplianceService me"
        )

        let decoded: MeDTO = try decodeResponse(from: data, label: "AccountComplianceService me")
        let snapshot = decoded.snapshot
        // The age answer stays out of the log.
        AppLog.api.debug("[AccountComplianceService me] userId=\(decoded.userId ?? "(nil)", privacy: .private) deletionStatus=\(snapshot.deletionStatus.rawValue, privacy: .public)")
        return snapshot
    }

    /// Sends the account's age answer. A server from before `ageGroup` ignores the group and answers without it, so 13
    /// to 17 is saved only when it comes back.
    static func submitAgeAnswer(_ answer: AgeAnswer) async throws -> ComplianceSnapshot {
        struct Payload: Encodable {
            let isAdult: Bool
            /// Left out of the body when nil.
            let ageGroup: String?
        }
        let body = try JSONEncoder().encode(Payload(isAdult: answer.isAdult, ageGroup: answer.ageGroup?.rawValue))

        let data = try await APIClient.current.payload(
            .post,
            "adult-attestation",
            body: body,
            label: "AccountComplianceService adult-attestation"
        )

        return try await decodeAdultAttestationSnapshot(from: data)
    }

    /// Opts in to the backend deleting the Cognito user as the last step of
    /// `DELETE /account-data`. The backend only does so for clients that ask,
    /// because older builds delete the user themselves and fail if it is already
    /// gone; this build tolerates that (`AuthManager.deleteCurrentAccount`).
    /// The handler accepts the `X-Billboard-Delete-Sign-In` header or this query
    /// parameter with "1" or "true"; `APIClient` sends no per-request headers,
    /// so the query parameter carries it.
    static let deleteAccountDataQueryParameters: [String: String] = ["deleteSignIn": "1"]

    static func deleteAccountData() async throws -> AccountDeletionSnapshot {
        let data = try await APIClient.current.payload(
            .delete,
            "account-data",
            query: deleteAccountDataQueryParameters,
            label: "AccountComplianceService account-data delete"
        )

        let decoded: AccountDataDTO = try decodeResponse(from: data, label: "AccountComplianceService account-data delete")
        if decoded.deletionStatus == .failed {
            let detail = decoded.deletionError ?? "Account deletion failed."
            AppLog.api.error("[AccountComplianceService account-data delete] deletion failed: \(detail, privacy: .private)")
            throw ServiceError.accountDeletionFailed(detail)
        }
        return decoded.snapshot
    }

    static func fetchAccountDataStatus() async throws -> AccountDeletionSnapshot {
        let data = try await APIClient.current.payload(
            .get,
            "account-data/status",
            label: "AccountComplianceService account-data status"
        )

        let decoded: AccountDataDTO = try decodeResponse(from: data, label: "AccountComplianceService account-data status")
        return decoded.snapshot
    }

    private struct MeDTO: Decodable {
        let userId: String?
        let adultStatus: AdultEligibilityStatus?
        let adultMethod: String?
        let adultStatusSetAt: String?
        let deletionStatus: AccountDeletionStatus?
        let canWrite: Bool?
        let ageGroup: String?

        var snapshot: ComplianceSnapshot {
            ComplianceSnapshot(
                adultStatus: adultStatus ?? .unknown,
                adultMethod: adultMethod,
                adultStatusSetAt: adultStatusSetAt,
                deletionStatus: deletionStatus ?? .notRequested,
                canWrite: canWrite ?? false,
                ageGroup: ageGroup.flatMap(AgeGroup.init(rawValue:))
            )
        }
    }

    private struct AdultAttestationDTO: Decodable {
        let adultStatus: AdultEligibilityStatus?
        let adultMethod: String?
        let adultStatusSetAt: String?
        let canWrite: Bool?
        let ageGroup: String?

        var snapshot: ComplianceSnapshot {
            ComplianceSnapshot(
                adultStatus: adultStatus ?? .unknown,
                adultMethod: adultMethod,
                adultStatusSetAt: adultStatusSetAt,
                deletionStatus: .notRequested,
                canWrite: canWrite ?? false,
                ageGroup: ageGroup.flatMap(AgeGroup.init(rawValue:))
            )
        }
    }

    private struct AdultAttestationEnvelopeDTO: Decodable {
        let snapshot: AdultAttestationDTO?
        let compliance: AdultAttestationDTO?
        let result: AdultAttestationDTO?
        let item: AdultAttestationDTO?
        let data: AdultAttestationDTO?

        var resolvedSnapshot: ComplianceSnapshot? {
            snapshot?.snapshot
                ?? compliance?.snapshot
                ?? result?.snapshot
                ?? item?.snapshot
                ?? data?.snapshot
        }
    }

    private struct AccountDataDTO: Decodable {
        let deletionStatus: AccountDeletionStatus?
        let deletionRequestedAt: String?
        let deletionCompletedAt: String?
        let deletionError: String?

        var snapshot: AccountDeletionSnapshot {
            AccountDeletionSnapshot(
                deletionStatus: deletionStatus ?? .notRequested,
                deletionRequestedAt: deletionRequestedAt,
                deletionCompletedAt: deletionCompletedAt,
                deletionError: deletionError
            )
        }
    }

    private static func decodeResponse<T: Decodable>(from data: Data, label: String) throws -> T {
        if let parsed = try? APIDecoding.decode(T.self, from: data, decoder: .convertingFromSnakeCase(), label: label) {
            return parsed
        }

        throw ServiceError.invalidPayload
    }

    private static func decodeResponseIfPresent<T: Decodable>(from data: Data) -> T? {
        guard !data.isEmpty else { return nil }
        return try? JSONDecoder.convertingFromSnakeCase().decode(T.self, from: data)
    }

    private static func decodeAdultAttestationSnapshot(from data: Data) async throws -> ComplianceSnapshot {
        if let decoded: AdultAttestationDTO = decodeResponseIfPresent(from: data) {
            return decoded.snapshot
        }

        if let decoded: MeDTO = decodeResponseIfPresent(from: data) {
            return decoded.snapshot
        }

        if let envelope: AdultAttestationEnvelopeDTO = decodeResponseIfPresent(from: data),
           let snapshot = envelope.resolvedSnapshot {
            return snapshot
        }

        return try await fetchMe()
    }
}
