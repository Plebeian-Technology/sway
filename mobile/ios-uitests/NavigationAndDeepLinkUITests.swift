import XCTest

final class NavigationAndDeepLinkUITests: SwayUITestCase {
    func testDrawerNavigationSmokeAcrossAllPrimaryScreens() {
        launchAuthenticated()
        waitForElement("feed-screen")

        navigateToDrawerItem("drawer-item-home")
        waitForElement("botm-scroll")

        navigateToDrawerItem("drawer-item-bills")
        waitForElement("bills-list")

        navigateToDrawerItem("drawer-item-legislators")
        waitForElement("legislators-list")

        navigateToDrawerItem("drawer-item-orgs")
        waitForElement("orgs-list")

        navigateToDrawerItem("drawer-item-profile")
        waitForElement("profile-screen")
    }

    func testDeepLinkToBillDetail() throws {
        launchAuthenticated()
        waitForElement("feed-screen")
        waitForElement("feed-list")

        try openDeepLink("sway://bills/42")

        let req = server.waitForRequest(method: "GET", path: "/bills/42", timeout: 10)
        XCTAssertNotNil(req, "Expected GET /bills/42 after opening sway://bills/42")
        waitForElement("bill-detail-scroll")
    }

    func testDeepLinkToLegislatorDetail() throws {
        launchAuthenticated()
        waitForElement("feed-screen")
        waitForElement("feed-list")

        try openDeepLink("sway://legislators/10")

        let req = server.waitForRequest(method: "GET", path: "/legislators/10", timeout: 10)
        XCTAssertNotNil(req, "Expected GET /legislators/10 after opening sway://legislators/10")
        waitForElement("legislator-detail-header")
    }
}
