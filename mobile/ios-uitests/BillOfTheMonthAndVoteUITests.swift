import XCTest

final class BillOfTheMonthAndVoteUITests: SwayUITestCase {
    func testBillOfTheMonthTabsVoteAndReportSummary() {
        launchAuthenticated()
        waitForElement("feed-screen")

        navigateToDrawerItem("drawer-item-home")
        waitForElement("botm-scroll")

        waitForElement("bill-header-title")
        scrollToElement("bill-summary-section", in: "botm-scroll")

        scrollToElement("tab-votes", in: "botm-scroll", direction: .up).tap()
        waitForElement("votes-tab-content")
        waitForElement("bill-score-bar")

        scrollToElement("tab-summaries", in: "botm-scroll", direction: .up).tap()
        waitForElement("botm-summaries")
        waitForElement("org-positions-section")
        scrollToElement("public-testimony-section", in: "botm-scroll")

        scrollToElement("tab-bill", in: "botm-scroll", direction: .up).tap()
        waitForElement("bill-tab-content")

        scrollToElement("vote-panel-for", in: "botm-scroll").tap()
        waitForElement("vote-panel-confirm")
        waitForHittable("vote-panel-confirm-submit").tap()

        let voteReq = server.waitForRequest(method: "POST", path: "/user_votes", timeout: 10)
        XCTAssertNotNil(voteReq, "Expected POST /user_votes to be sent")
        XCTAssertEqual(voteReq?.jsonDictionary?["bill_id"] as? Int, 42)
        XCTAssertEqual(voteReq?.jsonDictionary?["support"] as? String, "FOR")

        waitForAbsence("vote-panel-confirm")
        XCTAssertFalse(element("vote-panel-error").exists)
        waitForElement("vote-panel-caption")

        scrollToElement("btn-report-inaccurate-summary", in: "botm-scroll").tap()
        let reportSheet = waitForElement("report-summary-sheet")

        waitForHittable("report-summary-reason-factual_inaccuracy").tap()
        let detailsInput = waitForHittable("report-summary-details")
        detailsInput.tap()
        detailsInput.typeText("Summary misstates the housing preservation fund cap in section 2.")

        let sheetScroll = reportSheet.scrollViews.firstMatch
        let submitButton = element("report-summary-submit")
        if sheetScroll.exists {
            XCTAssertTrue(scrollToElement(submitButton, in: sheetScroll))
        } else {
            waitForHittable("report-summary-submit")
        }
        submitButton.tap()

        let reportReq = server.waitForRequest(method: "POST", path: "/bills/42/summary_reports", timeout: 10)
        XCTAssertNotNil(reportReq, "Expected POST /bills/42/summary_reports to be sent")
        let nestedReport = reportReq?.jsonDictionary?["bill_summary_report"] as? [String: Any]
        XCTAssertEqual(nestedReport?["reason"] as? String, "factual_inaccuracy")

        waitForElement("report-summary-confirmation")
    }
}
