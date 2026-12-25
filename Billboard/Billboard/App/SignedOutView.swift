import SwiftUI

/// A screen of the app without an account, over Sign in. Each is a value on one path, so a link or the account sheet can
/// move between them from wherever someone is.
enum SignedOutRoute: Hashable {
    case forgotPassword
    case createAccount
    /// The code step for an account whose email was never confirmed.
    case confirmEmail(PendingSignUpConfirmation)
    case browse
    case search
    case billStages
    case billStageGroup(BrowseStageGroup)
    case houseList(BrowseHouseList)
    case bill(guid: String)

    /// Reading without an account.
    var isReading: Bool {
        switch self {
        case .browse, .search, .billStages, .billStageGroup, .houseList, .bill: return true
        case .forgotPassword, .createAccount, .confirmEmail: return false
        }
    }
}

/// The app without an account: Sign in, and over it Create account and Browse. It makes none of the signed-in app's
/// stores.
///
/// From a bill in Browse, tapping Yea, Nay, Abstain, Watch or Follow opens one sheet (`BrowseAccountSheet`). Its Create
/// account and Sign in remember that bill, and nothing else, on this phone only (`PendingAppDeepLink`), so the tabs open it
/// once there is an account. Going back to reading forgets it.
struct SignedOutView: View {
    @StateObject private var store: BrowseStore
    @State private var path: [SignedOutRoute]
    /// The bill of the account sheet, while that is up.
    @State private var billNeedingAccount: BillNeedingAccount?
    /// The bills on the path whose pages have their answer (`BrowseBillPage.onAnswered`).
    @State private var answeredBills: Set<String> = []
    private let phoneAgeMark: PhoneAgeMarkStore
    private let waitingBill: PendingAppDeepLink

    private struct BillNeedingAccount: Identifiable {
        let guid: String
        let canMakeAccount: Bool
        var id: String { guid }
    }

    /// Everything here is for tests: the app opens on Sign in.
    init(
        store: BrowseStore? = nil,
        path: [SignedOutRoute] = [],
        phoneAgeMark: PhoneAgeMarkStore = PhoneAgeMarkStore(),
        waitingBill: PendingAppDeepLink = PendingAppDeepLink()
    ) {
        _store = StateObject(wrappedValue: store ?? BrowseStore())
        _path = State(initialValue: path)
        self.phoneAgeMark = phoneAgeMark
        self.waitingBill = waitingBill
    }

    var body: some View {
        NavigationStack(path: $path) {
            LoginView(path: $path)
                .navigationDestination(for: SignedOutRoute.self) { screen(for: $0) }
        }
        .houseLists(store.houseLists)
        .sheet(item: $billNeedingAccount) { bill in
            BrowseAccountSheet(
                canMakeAccount: bill.canMakeAccount,
                onCreateAccount: { createAccount(for: bill.guid) },
                onSignIn: { signIn(for: bill.guid) },
                onKeepReading: { billNeedingAccount = nil }
            )
        }
        .onAppear(perform: openLinkIfAny)
        .onReceive(NotificationCenter.default.publisher(for: .billboardDidReceiveBillDeepLink)) { _ in
            openLinkIfAny()
        }
        .onChange(of: path) { _, path in
            if path.last?.isReading == true { forgetBillForAccount() }
            answeredBills = answeredBills.filter { path.contains(.bill(guid: $0)) }
        }
    }

    @ViewBuilder
    private func screen(for route: SignedOutRoute) -> some View {
        switch route {
        case .forgotPassword:
            ForgotPasswordView()
        case .createAccount:
            CreateAccountView(
                phoneAgeMark: phoneAgeMark,
                onReadBills: readBills,
                onUnderThirteen: forgetBillForAccount,
                onBackToSignIn: { path = [] }
            )
        case .confirmEmail(let pending):
            CreateAccountView(
                confirming: pending,
                phoneAgeMark: phoneAgeMark,
                onReadBills: readBills,
                onUnderThirteen: forgetBillForAccount
            )
        case .browse:
            BrowseBillsView(store: store)
        case .search:
            BrowseSearchView(store: store)
        case .billStages:
            BrowseStagesScreen(store: store)
        case .billStageGroup(let list):
            BrowseStageGroupScreen(list: list, store: store)
        case .houseList(let list):
            BrowseHouseListScreen(list: list, store: store)
        case .bill(let guid):
            BrowseBillPage(
                guid: guid,
                store: store,
                onNeedsAccount: {
                    billNeedingAccount = BillNeedingAccount(guid: guid, canMakeAccount: !phoneAgeMark.blocksNewAccounts())
                },
                onAnswered: {
                    answeredBills.insert(guid)
                    waitingBill.clear(billGuid: guid)
                }
            )
        }
    }

    // MARK: The bill someone needs an account for

    private func createAccount(for guid: String) {
        waitingBill.save(guid, waitingFor: .account)
        billNeedingAccount = nil
        // A link can open a bill over Create account: back to the form they had started, not a second one.
        if let open = path.lastIndex(of: .createAccount) {
            path.removeSubrange((open + 1)...)
        } else {
            path.append(.createAccount)
        }
    }

    private func signIn(for guid: String) {
        waitingBill.save(guid, waitingFor: .account)
        billNeedingAccount = nil
        path = []
    }

    private func forgetBillForAccount() {
        waitingBill.clear(waitingFor: .account)
    }

    // MARK: Ways into Browse

    /// "Read bills" after Under 13. Create account leaves the path, so Back doesn't lead there again.
    private func readBills() {
        path = [.browse]
    }

    /// A shared bill link opened while nobody is signed in: straight to that bill, over whatever was open.
    ///
    /// The bill page forgets the link once it has the bill (`onAnswered`). Until then, with no connection or browsing
    /// switched off, it waits for a sign-in as it did before there was Browse, and is not opened here a second time. A link
    /// to the bill that is open already, and has loaded, has nothing to wait for.
    private func openLinkIfAny() {
        guard let guid = waitingBill.billGuid(waitingFor: .browse) else { return }
        billNeedingAccount = nil
        let bill = SignedOutRoute.bill(guid: guid)
        let isOpen = path.last == bill
        if isOpen, answeredBills.contains(guid) {
            waitingBill.clear()
        } else {
            waitingBill.save(guid)
        }
        guard !isOpen else { return }
        path += path.isEmpty ? [.browse, bill] : [bill]
    }
}
