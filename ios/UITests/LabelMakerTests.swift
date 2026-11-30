import XCTest

final class LabelMakerTests: XCTestCase {
    func testTypedLabelStockAndCancelledPrint() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let editor = app.textViews["labelText"]
        let printButton = app.buttons["printTypedLabel"]
        let image = app.images["typedLabelImage"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(printButton.isEnabled)

        let example = "Workshop\nShelf B"
        editor.tap()
        editor.typeText(example)
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertTrue(printButton.isEnabled && printButton.isHittable)
        XCTAssertTrue(app.buttons["typedLabelStock"].isHittable)
        capture(app, name: "Typed label while editing")
        selectStock("50 × 30 mm", in: app)
        if app.buttons["Done"].isHittable {
            app.buttons["Done"].tap()
        }
        assertAspectRatio(50.0 / 30.0, image: image)

        selectStock("50 × 80 mm", in: app)
        assertAspectRatio(50.0 / 80.0, image: image)
        selectStock("40 × 30 mm", in: app)
        assertAspectRatio(40.0 / 30.0, image: image)
        capture(app, name: "Typed workshop label")

        editor.tap()
        XCTAssertTrue(printButton.isHittable)
        printButton.tap()
        cancelNativePrint(in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, example)
        XCTAssertTrue(printButton.isEnabled)
    }

    private func selectStock(_ title: String, in app: XCUIApplication) {
        app.buttons["typedLabelStock"].tap()
        app.buttons[title].tap()
    }

    private func assertAspectRatio(_ ratio: Double, image: XCUIElement) {
        XCTAssertTrue(image.waitForExistence(timeout: 5))
        XCTAssertEqual(image.frame.width / image.frame.height, ratio, accuracy: 0.02)
    }

    private func cancelNativePrint(in app: XCUIApplication) {
        let headings = ["Options", "Print Options"]
        let printOptions = app.navigationBars.matching(
            NSPredicate(format: "identifier IN %@ OR label IN %@", headings, headings)
        ).firstMatch
        XCTAssertTrue(printOptions.waitForExistence(timeout: 6), app.debugDescription)
        capture(app, name: "Typed label Print Options")
        let cancel = printOptions.buttons.matching(
            NSPredicate(format: "label IN %@", ["Cancel", "Close"])
        ).firstMatch
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
    }

    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
