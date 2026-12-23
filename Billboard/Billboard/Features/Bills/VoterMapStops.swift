import Foundation

/// What VoiceOver steps through on the results map, one swipe up or down at a time (decided 2026-12-22): each region
/// with a result, in the order of its spoken name, then one last stop that says how many regions have none to show.
///
/// The order is by name and never by votes, so it doesn't rank a side and stays the same as votes come in. The numbers in
/// district names count as numbers: the 2nd district comes before the 10th. A region is skipped when the map hatches it
/// (`VoterMapRegionStat.hasEnoughVotes`), as most are, so nobody swipes through forty that all say the same.
struct VoterMapStops: Equatable {
    enum Stop: Hashable {
        case region(String)
        /// How many regions have no result to show: too few votes, or a district the server leaves out because its result
        /// would give away a smaller one's.
        case notShown
    }

    /// Every region's id, by spoken name.
    private let regionIDs: [String]
    private let idsWithAResult: Set<String>

    init(stats: some Sequence<VoterMapRegionStat>, minDecisionVotes: Int) {
        let named = stats.map { stat in
            (stat: stat, name: VoteResultsFormatting.regionSpokenName(id: stat.id, label: stat.label))
        }.sorted { a, b in
            switch a.name.compare(b.name, options: [.caseInsensitive, .numeric]) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: return a.stat.id < b.stat.id
            }
        }
        regionIDs = named.map(\.stat.id)
        idsWithAResult = Set(named.filter { $0.stat.hasEnoughVotes(minDecisionVotes: minDecisionVotes) }.map(\.stat.id))
    }

    var notShownCount: Int { regionIDs.count - idsWithAResult.count }

    /// A swipe up: the next stop, the first one from no selection, and the same one at the end. From a region that was
    /// tapped and has no result to show, the next in name order.
    func next(after stop: Stop?) -> Stop? {
        if stop == .notShown { return stop }
        let start = position(of: stop).map { $0 + 1 } ?? 0
        if let id = regionIDs[start...].first(where: idsWithAResult.contains) { return .region(id) }
        return notShownCount > 0 ? .notShown : stop
    }

    /// A swipe down: the stop before, the last one from no selection, and the same one at the start.
    func previous(before stop: Stop?) -> Stop? {
        if stop == nil, notShownCount > 0 { return .notShown }
        let end = position(of: stop) ?? regionIDs.count
        return regionIDs[..<end].last(where: idsWithAResult.contains).map(Stop.region) ?? stop
    }

    /// The region's place in name order; nil for no region.
    private func position(of stop: Stop?) -> Int? {
        guard case .region(let id)? = stop else { return nil }
        return regionIDs.firstIndex(of: id)
    }
}
