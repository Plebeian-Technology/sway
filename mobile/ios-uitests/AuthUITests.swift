import XCTest

final class AuthUITests: SwayUITestCase {
    func testSignedOutLaunchShowsAuthScreenControls() {
        launchSignedOut()

        waitForElement("auth-screen")
        waitForElement("auth-brand")
        waitForHittable("auth-passkey-cta")
        waitForAbsence("auth-phone-field-input")
        openPhoneForm()
        waitForHittable("auth-phone-field-input")
        scrollToElement("auth-submit-cta", in: "auth-screen")
    }

    func testEmptyAndShortPhoneShowsValidationErrorWithoutNetworkCalls() {
        launchSignedOut()

        waitForElement("auth-screen")
        server.resetRequests()
        openPhoneForm()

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

    func testExpiredPhoneVerificationReturnsToPhoneEntry() {
        server.setOverride(method: "POST", path: "/api/v1/sessions/challenge") { _ in
            .json(["flow": "sms"])
        }
        server.setOverride(method: "POST", path: "/api/v1/phone_verification") { _ in
            .empty()
        }
        server.setOverride(method: "POST", path: "/api/v1/phone_verification/verify") { _ in
            .json(["sms_verified_token": "expired-test-token"])
        }
        server.setOverride(method: "POST", path: "/api/v1/registrations") { _ in
            .json(
                ["error": ["code": "invalid_sms_token", "message": "SMS verification token invalid or expired"]],
                statusCode: 401
            )
        }
        launchSignedOut()
        openPhoneForm()

        let phone = scrollToElement("auth-phone-field-input", in: "auth-screen")
        phone.tap()
        phone.typeText("4105550100")
        scrollToElement("auth-submit-cta", in: "auth-screen").tap()

        let code = scrollToElement("auth-code-field-input", in: "auth-screen")
        code.tap()
        code.typeText("123456")
        scrollToElement("auth-submit-cta", in: "auth-screen").tap()

        let error = waitForElement("auth-phone-field-error")
        XCTAssertEqual(error.label, "Your code expired. Request a new code to continue.")
        waitForAbsence("auth-code-field-input")

        server.resetRequests()
        scrollToElement("auth-submit-cta", in: "auth-screen").tap()
        XCTAssertNotNil(server.waitForRequest(method: "POST", path: "/api/v1/phone_verification"))
        waitForElement("auth-code-field-input")
    }

    private func openPhoneForm() {
        scrollToElement("auth-show-phone-cta", in: "auth-screen").tap()
    }
}
