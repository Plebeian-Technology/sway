import XCTest

final class ProfileAndNotificationsUITests: SwayUITestCase {
    func testProfileThemeNotificationPrefsAndSignOut() {
        launchAuthenticated()
        waitForElement("feed-screen")

        navigateToDrawerItem("drawer-item-profile")
        waitForElement("profile-screen")
        waitForElement("profile-identity")
        waitForElement("profile-row-address")
        waitForElement("profile-my-memberships-row")
        waitForElement("profile-row-notification-preferences")
        waitForElement("profile-row-passkey-management")
        let themeRow = waitForHittable("profile-row-theme")

        themeRow.tap()
        let themeReq = server.waitForRequest(method: "PATCH", path: "/users/preferences", timeout: 10)
        XCTAssertNotNil(themeReq, "Expected PATCH /users/preferences when cycling theme")

        waitForHittable("profile-row-notification-preferences").tap()
        waitForElement("notification-prefs-screen")
        waitForElement("org-defaults-cadence-daily")

        let botmSwitch = app.switches.matching(identifier: "pref-switch-botm_announcement")
            .matching(NSPredicate(format: "enabled == true")).firstMatch
        XCTAssertTrue(botmSwitch.waitForExistence(timeout: 10), "Expected the Bill of the Month switch to be enabled")
        botmSwitch.tap()

        let prefReq = server.waitForRequest(
            method: "PATCH",
            path: "/api/v1/notification_preferences/botm_announcement",
            timeout: 10
        )
        XCTAssertNotNil(prefReq, "Expected PATCH /api/v1/notification_preferences/botm_announcement")
        XCTAssertEqual(prefReq?.jsonDictionary?["enabled"] as? Bool, false)
        XCTAssertFalse(element("notification-prefs-error").exists)

        scrollToElement("org-defaults-cadence-daily", in: "notification-prefs-screen").tap()
        waitForHittable("org-defaults-save").tap()

        let orgDefaultsReq = server.waitForRequest(
            method: "PATCH",
            path: "/api/v1/notification_preferences/org_defaults",
            timeout: 10
        )
        XCTAssertNotNil(orgDefaultsReq, "Expected PATCH /api/v1/notification_preferences/org_defaults")
        XCTAssertEqual(orgDefaultsReq?.jsonDictionary?["org_position_cadence_default"] as? String, "daily")
        waitForElement("notification-prefs-save-status")

        tapNavigationBackButton(preferredTitle: "Profile")
        waitForElement("profile-screen")

        scrollToElement("btn-sign-out", in: "profile-scroll").tap()
        let deleteReq = server.waitForRequest(method: "DELETE", path: "/api/v1/devices/1", timeout: 10)
        XCTAssertNotNil(deleteReq, "Expected DELETE /api/v1/devices/1 on sign out")

        waitForElement("auth-screen")
    }

    func testAccountDeletionRequiresConfirmationAndSignsOut() {
        server.setOverride(method: "DELETE", path: "/users/1") { _ in .empty() }
        launchAuthenticated()
        waitForElement("feed-screen")

        navigateToDrawerItem("drawer-item-profile")
        scrollToElement("btn-delete-account", in: "profile-scroll").tap()
        waitForElement("delete-account-screen")
        waitForHittable("btn-open-delete-account-sheet").tap()
        waitForHittable("btn-destructive-cancel").tap()
        waitForAbsence("btn-destructive-confirm")
        XCTAssertTrue(server.requests(method: "DELETE", path: "/users/1").isEmpty)

        waitForHittable("btn-open-delete-account-sheet").tap()
        waitForHittable("btn-destructive-confirm").tap()
        XCTAssertNotNil(server.waitForRequest(method: "DELETE", path: "/users/1"))
        waitForElement("auth-screen")
        waitForAbsence("delete-account-screen")
    }
}
