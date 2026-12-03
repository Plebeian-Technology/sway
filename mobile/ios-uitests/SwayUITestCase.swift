import XCTest

class SwayUITestCase: XCTestCase {
    enum ScrollDirection {
        case down
        case up
    }

    var server: MockSwayServer!
    var app: XCUIApplication!
    private var interruptionObserver: NSObjectProtocol?

    override func setUpWithError() throws {
        try super.setUpWithError()
        continueAfterFailure = false

        server = MockSwayServer()
        try server.start()

        app = XCUIApplication()
        interruptionObserver = addUIInterruptionMonitor(withDescription: "System Dialogs") { alert in
            for label in ["Allow", "OK", "Continue", "Don’t Allow", "Don't Allow"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }
    }

    override func tearDownWithError() throws {
        if let observer = interruptionObserver {
            removeUIInterruptionMonitor(observer)
            interruptionObserver = nil
        }
        app?.terminate()
        app = nil
        server?.stop()
        server = nil
        try super.tearDownWithError()
    }

    func launchSignedOut(extraEnvironment: [String: String] = [:]) {
        var env = baseLaunchEnvironment()
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        app.launchEnvironment = env
        app.launch()
    }

    func launchAuthenticated(
        bearerToken: String = "uitest-bearer-token",
        userId: String = "1",
        extraEnvironment: [String: String] = [:]
    ) {
        var env = baseLaunchEnvironment()
        env["SWAY_UITEST_BEARER_TOKEN"] = bearerToken
        env["SWAY_UITEST_USER_ID"] = userId
        for (key, value) in extraEnvironment {
            env[key] = value
        }
        app.launchEnvironment = env
        app.launch()
    }

    private func baseLaunchEnvironment() -> [String: String] {
        return [
            "SWAY_UITEST_API_URL": "http://127.0.0.1:\(server.port)",
            "SWAY_UITEST_RESET": "1",
            "SWAY_UITEST_EMBEDDED_BUNDLE": "1",
        ]
    }

    func element(_ id: String) -> XCUIElement {
        return app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func allElements(_ id: String) -> [XCUIElement] {
        return app.descendants(matching: .any).matching(identifier: id).allElementsBoundByIndex
    }

    func hittableElement(_ id: String) -> XCUIElement? {
        return allElements(id).first { $0.exists && $0.isHittable }
    }

    @discardableResult
    func waitForElement(
        _ id: String,
        timeout: TimeInterval = 15,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let el = element(id)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if el.exists {
                return el
            }
            dismissSpringboardAlertIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertTrue(el.exists, "Expected element '\(id)' to exist within \(timeout)s", file: file, line: line)
        return el
    }

    @discardableResult
    func waitForHittable(
        _ id: String,
        timeout: TimeInterval = 15,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let hit = hittableElement(id) {
                return hit
            }
            dismissSpringboardAlertIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        let fallback = element(id)
        XCTAssertTrue(
            fallback.exists && fallback.isHittable,
            "Expected element '\(id)' to become hittable within \(timeout)s",
            file: file,
            line: line
        )
        return fallback
    }

    func waitForAbsence(
        _ id: String,
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element(id))
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(result, .completed, "Expected element '\(id)' to disappear within \(timeout)s", file: file, line: line)
    }

    @discardableResult
    func scrollToElement(
        _ element: XCUIElement,
        in scrollView: XCUIElement,
        maxSwipes: Int = 8
    ) -> Bool {
        for _ in 0...maxSwipes {
            if element.exists && element.isHittable && isVisible(element, inside: scrollView) {
                return true
            }
            scrollView.swipeUp()
        }
        return element.exists && element.isHittable && isVisible(element, inside: scrollView)
    }

    @discardableResult
    func scrollToElement(
        _ id: String,
        in scrollContainerID: String? = nil,
        direction: ScrollDirection = .down,
        maxSwipes: Int = 8,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let container: XCUIElement
        if let scrollContainerID = scrollContainerID {
            container = waitForElement(scrollContainerID, file: file, line: line)
        } else {
            container = app.scrollViews.firstMatch
        }

        for _ in 0...maxSwipes {
            if let hit = hittableElement(id), isVisible(hit, inside: container) {
                return hit
            }
            dismissSpringboardAlertIfNeeded()
            switch direction {
            case .down:
                container.swipeUp()
            case .up:
                container.swipeDown()
            }
        }

        let finalEl = hittableElement(id) ?? element(id)
        XCTAssertTrue(
            finalEl.exists && finalEl.isHittable,
            "Expected element '\(id)' to be visible after scrolling \(direction)",
            file: file,
            line: line
        )
        return finalEl
    }

    func openDrawer(file: StaticString = #filePath, line: UInt = #line) {
        let menuButton = waitForHittable("brand-header-menu", file: file, line: line)
        menuButton.tap()
        waitForHittable("drawer-brand-block", file: file, line: line)
    }

    func navigateToDrawerItem(_ testID: String, file: StaticString = #filePath, line: UInt = #line) {
        openDrawer(file: file, line: line)
        let item = waitForHittable(testID, file: file, line: line)
        item.tap()
    }

    func tapNavigationBackButton(preferredTitle: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let navButtons = app.navigationBars.buttons
        if let title = preferredTitle {
            let titled = navButtons.matching(identifier: title).firstMatch
            if titled.exists && titled.isHittable {
                titled.tap()
                return
            }
            let labeled = navButtons[title]
            if labeled.exists && labeled.isHittable {
                labeled.tap()
                return
            }
        }
        let firstHittable = navButtons.allElementsBoundByIndex.first { $0.exists && $0.isHittable }
        XCTAssertNotNil(firstHittable, "Expected a hittable navigation bar back button", file: file, line: line)
        firstHittable?.tap()
    }

    func openDeepLink(_ urlString: String, file: StaticString = #filePath, line: UInt = #line) throws {
        guard let url = URL(string: urlString) else {
            XCTFail("Invalid deep link URL: \(urlString)", file: file, line: line)
            return
        }
        if #available(iOS 16.4, *) {
            app.open(url)
        } else {
            throw XCTSkip("XCUIApplication.open(_:) requires iOS 16.4 or newer")
        }
    }

    func dismissKeyboardIfVisible() {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        for keyName in ["Done", "Search", "Return", "done", "search", "return"] {
            let key = keyboard.buttons[keyName]
            if key.exists && key.isHittable {
                key.tap()
                return
            }
        }
        if app.toolbars.buttons["Done"].exists && app.toolbars.buttons["Done"].isHittable {
            app.toolbars.buttons["Done"].tap()
            return
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
    }

    func dismissKeyboardByTapping(_ nonInteractiveElementID: String, timeout: TimeInterval = 3) {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }

        func waitUntilKeyboardHidden(for duration: TimeInterval) {
            let deadline = Date().addingTimeInterval(duration)
            while keyboard.exists && Date() < deadline {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
            }
        }

        if let target = hittableElement(nonInteractiveElementID) {
            target.tap()
            waitUntilKeyboardHidden(for: timeout)
        }

        if keyboard.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.16)).tap()
            waitUntilKeyboardHidden(for: min(timeout, 1.5))
        }
    }

    func dismissSpringboardAlertIfNeeded() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.exists else { return }
        for label in ["Allow", "OK", "Continue", "Don’t Allow", "Don't Allow"] {
            let button = alert.buttons[label]
            if button.exists {
                button.tap()
                return
            }
        }
    }

    private func isVisible(_ target: XCUIElement, inside container: XCUIElement) -> Bool {
        guard container.exists else { return true }
        let frame = target.frame
        guard !frame.isEmpty else { return false }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard container.frame.contains(center) else { return false }

        let keyboard = app.keyboards.firstMatch
        if keyboard.exists && !keyboard.frame.isEmpty && frame.maxY >= keyboard.frame.minY - 72 {
            return false
        }
        return true
    }
}
