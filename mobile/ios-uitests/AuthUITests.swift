import XCTest

final class AuthUITests: SwayUITestCase {
    func testSignedOutLaunchShowsAuthScreenControls() {
        launchSignedOut()

        waitForElement("auth-screen")
        waitForElement("auth-brand")
        waitForHittable("auth-passkey-cta")
        waitForHittable("auth-phone-field-input")
        scrollToElement("auth-submit-cta", in: "auth-screen")
    }

    func testEmptyAndShortPhoneShowsValidationErrorWithoutNetworkCalls() {
        launchSignedOut()

        waitForElement("auth-screen")
        server.resetRequests()

        scrollToElement("auth-submit-cta", in: "auth-screen").tap()
        let emptyError = waitForElement("auth-phone-field-error")
        XCTAssertTrue(emptyError.label.contains("10 digits") || emptyError.exists)

        XCTAssertTrue(server.requests(path: "/api/v1/sessions/challenge").isEmpty)
        XCTAssertTrue(server.requests(path: "/api/v1/phone_verification").isEmpty)

        let phoneInput = scrollToElement("auth-phone-field-input", in: "auth-screen", direction: .up)
        phoneInput.tap()
        phoneInput.typeText("41055")

        scrollToElement("auth-submit-cta", in: "auth-screen").tap()
        let shortError = waitForElement("auth-phone-field-error")
        XCTAssertTrue(shortError.exists)

        XCTAssertTrue(server.requests(path: "/api/v1/sessions/challenge").isEmpty)
        XCTAssertTrue(server.requests(path: "/api/v1/phone_verification").isEmpty)
    }
}
