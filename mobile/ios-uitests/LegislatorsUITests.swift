import XCTest

final class LegislatorsUITests: SwayUITestCase {
    func testLegislatorsTabsAndDetailRecord() {
        launchAuthenticated()
        waitForElement("feed-screen")

        navigateToDrawerItem("drawer-item-legislators")
        waitForElement("legislators-list")
        waitForElement("legislator-card-10")

        waitForHittable("legislators-tabs-segment-1").tap()
        waitForElement("legislator-card-10")

        waitForHittable("legislators-tabs-segment-2").tap()
        waitForElement("legislators-history-list")
        waitForElement("legislator-history-card-11")

        waitForHittable("legislators-tabs-segment-0").tap()
        let legCard = waitForHittable("legislator-card-10")
        legCard.tap()

        let detailReq = server.waitForRequest(method: "GET", path: "/legislators/10", timeout: 10)
        XCTAssertNotNil(detailReq, "Expected GET /legislators/10")

        waitForElement("legislator-detail-header")
        waitForElement("legislator-detail-score-tiles")
        scrollToElement("legislator-botm-record")
        scrollToElement("botm-record-row-42")
    }
}
