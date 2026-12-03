import XCTest

final class OrganizationsUITests: SwayUITestCase {
    func testFollowOrganizationAndOpenDetail() {
        launchAuthenticated()
        waitForElement("feed-screen")

        navigateToDrawerItem("drawer-item-orgs")
        waitForElement("orgs-list")
        waitForElement("org-card-7")

        let followButton = waitForHittable("org-card-follow-btn-7")
        followButton.tap()

        let followReq = server.waitForRequest(method: "POST", path: "/organization_follows", timeout: 10)
        XCTAssertNotNil(followReq, "Expected POST /organization_follows")
        XCTAssertEqual(followReq?.jsonDictionary?["organization_id"] as? Int, 7)

        let prefSheet = waitForElement("org-pref-sheet-7")
        let saveButton = element("org-pref-sheet-save")
        let skipButton = element("org-pref-sheet-skip")
        if saveButton.exists {
            let sheetScroll = prefSheet.scrollViews.firstMatch
            if sheetScroll.exists {
                _ = scrollToElement(saveButton, in: sheetScroll)
            }
            waitForHittable("org-pref-sheet-save").tap()
            _ = server.waitForRequest(method: "PATCH", path: "/organization_follows/101/preferences", timeout: 10)
            waitForAbsence("org-pref-sheet-7")
        } else if skipButton.exists {
            waitForHittable("org-pref-sheet-skip").tap()
            waitForAbsence("org-pref-sheet-7")
        }

        waitForHittable("org-card-7").tap()

        let detailReq = server.waitForRequest(method: "GET", path: "/public/organizations/7", timeout: 10)
        XCTAssertNotNil(detailReq, "Expected GET /public/organizations/7")

        waitForElement("org-detail-header")
        scrollToElement("position-card-3")
    }
}
