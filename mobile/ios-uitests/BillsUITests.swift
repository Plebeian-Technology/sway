import XCTest

final class BillsUITests: SwayUITestCase {
    func testBillsListModeSwitchSearchAndDetailNavigation() {
        launchAuthenticated()
        waitForElement("feed-screen")

        navigateToDrawerItem("drawer-item-bills")
        waitForElement("bills-list")
        waitForElement("bill-card-42")
        scrollToElement("bill-card-43", in: "bills-list")

        let allBillsSegment = scrollToElement("bills-mode-tabs-segment-1", in: "bills-list", direction: .up)
        server.resetRequests()
        allBillsSegment.tap()

        let allBillsReq = server.waitForRequest(method: "GET", path: "/bills", timeout: 10)
        XCTAssertNotNil(allBillsReq, "Expected GET /bills when switching to All Bills mode")

        waitForElement("bill-card-42")
        waitForElement("bill-card-43")

        let searchInput = scrollToElement("bills-search-input", in: "bills-list", direction: .up)
        searchInput.tap()
        searchInput.typeText("Transit")
        dismissKeyboardIfVisible()

        waitForAbsence("bill-card-42")
        let transitCard = scrollToElement("bill-card-43", in: "bills-list")
        transitCard.tap()

        let detailReq = server.waitForRequest(method: "GET", path: "/bills/43", timeout: 10)
        XCTAssertNotNil(detailReq, "Expected GET /bills/43 when opening bill card 43")
        waitForElement("bill-detail-scroll")
        waitForElement("bill-header-title")
    }
}
