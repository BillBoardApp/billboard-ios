import SwiftUI

/// The Bills tab's entry to Search bills (Civic Record spec 3.17, 4.24): the search capsule
/// (`SearchCapsule`, as Congress's "Find a member" field) with "Search bills" in `ink3`. Tapping it opens
/// Search bills, where you find a bill or browse your lists (Watching, Voted, Passed, Skipped, Topics, Life
/// areas). Browse opens its own search from the same capsule.
struct BillsSearchEntryCard<Destination: View>: View {
    let identifier: String
    @ViewBuilder let destination: () -> Destination

    var body: some View {
        NavigationLink(destination: destination) {
            SearchCapsule {
                Text("Search bills")
                    .textRole(.body)
                    .foregroundStyle(BillboardColors.dimText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    // Room above and below the words once they wrap at the largest sizes.
                    .padding(.vertical, BillboardStyle.Space.s)
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityLabel("Search bills")
        .accessibilityIdentifier(identifier)
    }
}

extension BillsSearchEntryCard where Destination == BillsSearchView {
    init() {
        self.init(identifier: "home.searchEntry") { BillsSearchView() }
    }
}
