import XCTest

final class SafariShareTests: XCTestCase {
    func testPrintLabelFromSafariAndCancel() throws {
        continueAfterFailure = false
        XCUIApplication().launch()

        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        let fixture = try XCTUnwrap(URL(string: "http://127.0.0.1:8096/item/00112233-4455-6677-8899-aabbccddeeff"))
        safari.open(fixture)
        openShareSheet(in: safari)
        choosePrintLabel(in: safari)

        let preview = safari.staticTexts["labelPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15), safari.debugDescription)
        let choosePrinter = safari.buttons["choosePrinter"]
        XCTAssertTrue(choosePrinter.isHittable)
        capture(safari, name: "Label preview")
        choosePrinter.tap()

        let printer = safari.staticTexts["Printer"].firstMatch
        let optionsTitles = ["Options", "Print Options"]
        let printOptions = safari.navigationBars.matching(
            NSPredicate(format: "identifier IN %@ OR label IN %@", optionsTitles, optionsTitles)
        ).firstMatch
        XCTAssertTrue(printer.waitForExistence(timeout: 6) || printOptions.exists, safari.debugDescription)
        capture(safari, name: "Print Options")

        let cancel = printOptions.buttons.matching(
            NSPredicate(format: "label IN %@", ["Cancel", "Close"])
        ).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 5) && cancel.isHittable, safari.debugDescription)
        cancel.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
    }

    private func openShareSheet(in safari: XCUIApplication) {
        let welcomeTip = safari.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "View Bookmarks, Share Menu")
        ).firstMatch
        if welcomeTip.exists {
            let dismissTip = safari.buttons.matching(
                NSPredicate(format: "label IN %@", ["Close", "Dismiss"])
            ).firstMatch
            if dismissTip.isHittable {
                dismissTip.tap()
            }
        }

        let share = safari.buttons.matching(NSPredicate(format: "label ==[c] %@", "Share")).firstMatch
        if !share.waitForExistence(timeout: 3) || !share.isHittable {
            let menu = safari.buttons.matching(NSPredicate(format: "label IN %@", ["More", "More Controls"])).firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 8), safari.debugDescription)
            menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        XCTAssertTrue(share.waitForExistence(timeout: 5), safari.debugDescription)
        share.tap()
    }

    private func choosePrintLabel(in safari: XCUIApplication) {
        let activities = safari.collectionViews["activityCollectionView"]
        XCTAssertTrue(activities.waitForExistence(timeout: 5), safari.debugDescription)
        let printLabel = activities.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Print Label")).firstMatch
        let moreApps = activities.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "More")).firstMatch
        for _ in 0..<5 {
            if printLabel.isHittable || moreApps.isHittable {
                break
            }
            activities.swipeLeft()
        }
        if !printLabel.isHittable && moreApps.isHittable {
            moreApps.tap()
            let listedExtension = safari.descendants(matching: .any)
                .matching(NSPredicate(format: "label == %@", "Print Label")).firstMatch
            XCTAssertTrue(listedExtension.waitForExistence(timeout: 8), safari.debugDescription)
            listedExtension.tap()
        } else {
            XCTAssertTrue(printLabel.isHittable, safari.debugDescription)
            printLabel.tap()
        }
    }

    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
