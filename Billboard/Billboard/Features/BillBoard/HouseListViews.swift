import SwiftUI

// MARK: - Where the screens get the lists

private nonisolated struct HouseListsKey: EnvironmentKey {
    static let defaultValue = HouseLists()
}

extension EnvironmentValues {
    /// The House's weekly lists, for the bill page and Where bills stand. None (the default) shows nothing of them.
    var houseLists: HouseLists {
        get { self[HouseListsKey.self] }
        set { self[HouseListsKey.self] = newValue }
    }
}

extension View {
    /// Gives `lists` to the screens below, and draws the ones that show them again when a week starts or a list stops
    /// counting.
    func houseLists(_ lists: HouseLists) -> some View {
        modifier(HouseListsByTheClock(lists: lists))
    }

    /// Reads the lists for the signed-in app and gives them to its screens. `staysOffline` is a UI-test launch.
    func readsHouseLists(staysOffline: Bool = AppLaunchOptions.shouldStreamlineStartupForUITests) -> some View {
        modifier(HouseListsReader(store: HouseListsStore(), staysOffline: staysOffline))
    }
}

private struct HouseListsByTheClock: ViewModifier {
    let lists: HouseLists
    @State private var now = CongressCalendar.now()

    func body(content: Content) -> some View {
        content
            .environment(\.houseLists, lists.turned(at: now))
            .task(id: lists) {
                while let turn = lists.nextTurn(after: CongressCalendar.now()) {
                    // A timer that fires a little early waits again.
                    try? await Task.sleep(for: .seconds(max(turn.timeIntervalSince(CongressCalendar.now()), 0.1)))
                    guard !Task.isCancelled else { return }
                    now = CongressCalendar.now()
                }
            }
    }
}

/// Reads the lists when the app becomes active, at launch too, if they are old by then (`HouseListsStore`).
struct HouseListsReader: ViewModifier {
    @StateObject private var store: HouseListsStore
    private let staysOffline: Bool
    @Environment(\.scenePhase) private var scenePhase

    init(store: @autoclosure @escaping () -> HouseListsStore, staysOffline: Bool) {
        _store = StateObject(wrappedValue: store())
        self.staysOffline = staysOffline
    }

    func body(content: Content) -> some View {
        content
            .houseLists(store.lists)
            .onChange(of: scenePhase, initial: true) { _, phase in
                guard phase == .active, !staysOffline else { return }
                Task { await store.readIfOld() }
            }
    }
}

// MARK: - On Where bills stand

/// The House's lists on Where bills stand, a row for each that has bills to show, in a sheet of their own: they are not
/// groups (project decision, 2026-12-23). Nothing at all without one.
struct HouseListRows<RowLink: View>: View {
    /// How many bills of a list can be shown; nil until that is known.
    let count: (HouseLists.Week) -> Int?
    /// The link around a list's row, which opens its bills.
    @ViewBuilder let link: (HouseLists.Week, RollLinkRow) -> RowLink

    @Environment(\.houseLists) private var houseLists

    var body: some View {
        let weeks = houseLists.weeks().filter { count($0) != 0 }
        if !weeks.isEmpty {
            RollSheet {
                RollRows(weeks) { _, week in
                    let count = count(week)
                    link(week, RollLinkRow(
                        title: week.title(),
                        subtitle: HouseLists.meaning,
                        figure: count.map { BillsSearchView.figure($0) },
                        spokenFigure: count.map { BillsSearchList.spokenCount($0) }
                    ))
                    .buttonStyle(RowButtonStyle())
                    .accessibilityIdentifier("billStages.houseList.\(week.id)")
                }
            }
        }
    }
}

/// The bills of one of the House's lists for someone signed in, in the list's order, as a group's look
/// (`BillStageGroupScreen`), with their usual dates.
struct HouseListScreen: View {
    @ObservedObject var model: BillStagesModel
    /// The list as its row had it. What shows is the list as it is now, and nothing once it no longer counts.
    let week: HouseLists.Week

    @Environment(\.houseLists) private var houseLists

    var body: some View {
        let current = houseLists.weeks().first { $0.id == week.id }
        // "The House's list for the week of January 18" doesn't fit in the bar, which would cut off the date.
        BillStagesListPage(
            model: model, title: (current ?? week).title(), barTitle: BillStagesScreen.title, sentence: HouseLists.meaning
        ) { limit in
            model.list(of: current, limit: limit)
        }
    }
}
