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
        verifyStockChange(in: safari)
        verifyLayoutPreferences(in: safari)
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
        safari.navigationBars["Print Label"].buttons["Cancel"].tap()
    }

    private func verifyLayoutPreferences(in safari: XCUIApplication) {
        let fit = safari.switches["fitToLabel"]
        let rearrange = safari.switches["rearrangeLabel"]
        let fallback = safari.staticTexts["rearrangeStatus"]
        let image = safari.images["labelImage"]
        XCTAssertTrue(fit.waitForExistence(timeout: 5), safari.debugDescription)
        XCTAssertTrue(rearrange.waitForExistence(timeout: 5))
        setSwitch(fit, on: true)
        setSwitch(rearrange, on: false)
        let fitted = previewPixels(image)
        setSwitch(fit, on: false)
        let original = previewPixels(image)
        XCTAssertNotEqual(fitted, original, "Fit to label should enlarge the source artwork.")
        setSwitch(rearrange, on: true)
        let rearranged = previewPixels(image)
        XCTAssertFalse(fallback.exists)
        setSwitch(fit, on: true)
        let fittedAndRearranged = previewPixels(image)
        XCTAssertFalse(fallback.exists)
        XCTAssertNotEqual(rearranged, fittedAndRearranged, "Fit should also affect the stacked artwork.")
        XCTAssertEqual(Set([fitted, original, rearranged, fittedAndRearranged]).count, 4)
        capture(safari, name: "QR above text")

        setSwitch(fit, on: false)
        safari.navigationBars["Print Label"].buttons["Cancel"].tap()
        if !safari.collectionViews["activityCollectionView"].exists {
            openShareSheet(in: safari)
        }
        choosePrintLabel(in: safari)
        XCTAssertTrue(fit.waitForExistence(timeout: 10))
        XCTAssertEqual(fit.value as? String, "0")
        XCTAssertEqual(rearrange.value as? String, "1")
        setSwitch(rearrange, on: false)
        setSwitch(fit, on: true)
    }

    func testRearrangeKeepsAmbiguousLabelLayout() throws {
        continueAfterFailure = false
        XCUIApplication().launch()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        let fixture = try XCTUnwrap(
            URL(string: "http://127.0.0.1:8096/item/00112233-4455-6677-8899-aabbccddeeff?ambiguous")
        )
        safari.open(fixture)
        openShareSheet(in: safari)
        choosePrintLabel(in: safari)

        let rearrange = safari.switches["rearrangeLabel"]
        let image = safari.images["labelImage"]
        XCTAssertTrue(rearrange.waitForExistence(timeout: 10))
        setSwitch(rearrange, on: false)
        let original = previewPixels(image)
        setSwitch(rearrange, on: true)
        let fallback = safari.staticTexts["rearrangeStatus"]
        XCTAssertTrue(fallback.waitForExistence(timeout: 5), safari.debugDescription)
        XCTAssertEqual(fallback.label, "Original layout kept for this label.")
        XCTAssertEqual(original, previewPixels(image))
        setSwitch(rearrange, on: false)
        safari.navigationBars["Print Label"].buttons["Cancel"].tap()
    }

    private func setSwitch(_ element: XCUIElement, on isOn: Bool) {
        let value = isOn ? "1" : "0"
        if element.value as? String != value { element.tap() }
        XCTAssertEqual(element.value as? String, value)
    }

    private func previewPixels(_ image: XCUIElement) -> Data {
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        return image.screenshot().pngRepresentation
    }

    private func verifyStockChange(in safari: XCUIApplication) {
        let image = safari.images["labelImage"]
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        let original = image.screenshot().pngRepresentation

        safari.buttons["labelStock"].tap()
        safari.buttons["50 × 80 mm"].tap()
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertNotEqual(original, image.screenshot().pngRepresentation)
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
            // On first launch Safari can consume the first tap to dismiss its toolbar tip.
            for _ in 0..<2 where !share.isHittable {
                menu.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                if share.waitForExistence(timeout: 2), share.isHittable { break }
            }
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
