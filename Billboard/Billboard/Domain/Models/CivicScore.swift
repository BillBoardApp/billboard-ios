import Foundation

struct VoteDay: Codable, Equatable {
    let date: String   // "YYYY-MM-DD"
    let count: Int
}

/// One Eastern week of `CivicScore.recentVoteWeeks` (UX-41 concept 3): Sunday to Saturday in America/New_York,
/// the Weekly Brief's week. `count` is the bills first voted on in it, Yea, Nay and Abstain alike.
struct VoteWeek: Codable, Equatable {
    /// The week's Sunday, "2026-10-25".
    let weekStart: String
    let count: Int
}

struct CivicRank: Codable, Equatable {
    let id: String
    let title: String
    let minScore: Int
    let approxVotesRequired: Int

    static let empty = CivicRank(
        id: "citizen",
        title: "Citizen",
        minScore: 0,
        approxVotesRequired: 0
    )
}

struct CivicHonor: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let description: String
    let bonusScore: Int
    let category: String
}

/// `GET /civic-score` (hand-written: the generated contract has no CivicScore type). The day fields stay for
/// apps 1.1 and 1.2; app 1.3 shows the weeks (UX-41 concept 3) and the frozen day-streak bonus (approved 2026-11-23,
/// `streakBonus`).
struct CivicScore: Codable, Equatable {
    let civicScore: Int
    let totalVotes: Int
    let currentStreak: Int
    let longestStreak: Int
    let lastVotedAt: String?
    let recentVoteDays: [VoteDay]?
    let voteScore: Int
    let streakBonus: Int
    let honorBonus: Int
    let coverageAreaCount: Int
    let rank: CivicRank
    let nextRank: CivicRank?
    let scoreToNextRank: Int
    let honors: [CivicHonor]
    /// The last 8 Eastern weeks, oldest first, this week last (UX-41 concept 3). Nil from a server before
    /// billboard-backend #43, in a score cached before 1.3, or when the field was malformed.
    var recentVoteWeeks: [VoteWeek]?
    /// The weeks of `recentVoteWeeks` with a vote, 0 to 8. Nil like `recentVoteWeeks`.
    var weeksVotedRecent: Int?

    /// The weeks voted in: the server's `weeksVotedRecent`, or the weeks of `recentVoteWeeks` with a count
    /// above 0 when it did not send one. Nil without either.
    var weeksVoted: Int? {
        // `VoteWeek.count` is the week's vote tally, not a collection size.
        // swiftlint:disable:next empty_count
        weeksVotedRecent ?? recentVoteWeeks.map { weeks in weeks.filter { $0.count > 0 }.count }
    }

    static let empty = CivicScore(
        civicScore: 0,
        totalVotes: 0,
        currentStreak: 0,
        longestStreak: 0,
        lastVotedAt: nil,
        recentVoteDays: nil,
        voteScore: 0,
        streakBonus: 0,
        honorBonus: 0,
        coverageAreaCount: 0,
        rank: .empty,
        nextRank: nil,
        scoreToNextRank: 0,
        honors: []
    )
}

extension CivicScore {
    /// The fields every app has read as before. The week fields (UX-41 concept 3) are read with `try?`, so a
    /// malformed one is left out instead of failing the score, and a score cached before 1.3 (without them)
    /// still reads from `CivicScoreStore`'s cache.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        civicScore = try container.decode(Int.self, forKey: .civicScore)
        totalVotes = try container.decode(Int.self, forKey: .totalVotes)
        currentStreak = try container.decode(Int.self, forKey: .currentStreak)
        longestStreak = try container.decode(Int.self, forKey: .longestStreak)
        lastVotedAt = try container.decodeIfPresent(String.self, forKey: .lastVotedAt)
        recentVoteDays = try container.decodeIfPresent([VoteDay].self, forKey: .recentVoteDays)
        voteScore = try container.decode(Int.self, forKey: .voteScore)
        streakBonus = try container.decode(Int.self, forKey: .streakBonus)
        honorBonus = try container.decode(Int.self, forKey: .honorBonus)
        coverageAreaCount = try container.decode(Int.self, forKey: .coverageAreaCount)
        rank = try container.decode(CivicRank.self, forKey: .rank)
        nextRank = try container.decodeIfPresent(CivicRank.self, forKey: .nextRank)
        scoreToNextRank = try container.decode(Int.self, forKey: .scoreToNextRank)
        honors = try container.decode([CivicHonor].self, forKey: .honors)
        recentVoteWeeks = try? container.decodeIfPresent([VoteWeek].self, forKey: .recentVoteWeeks)
        weeksVotedRecent = try? container.decodeIfPresent(Int.self, forKey: .weeksVotedRecent)
    }
}
