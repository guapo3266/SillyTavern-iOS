import XCTest

final class NativeSmokeTests: XCTestCase {
    @MainActor private func launch(_ mode: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["ST_NATIVE_SMOKE"] = mode
        app.launch()
        return app
    }

    @MainActor private func send(_ text: String, in app: XCUIApplication) {
        let character = app.buttons["character.default_Seraphina.png"]
        XCTAssertTrue(character.waitForExistence(timeout: 20))
        character.tap()
        let composer = app.descendants(matching: .any).matching(identifier: "chat.composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        composer.tap()
        composer.typeText(text)
        app.buttons["chat.send"].tap()
    }

    @MainActor func testOpenAISelectionStaysSelectedAfterGo() {
        let app = launch("selector")
        let settings = app.buttons["Ajustes"]
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let openAI = app.buttons["OpenAI"]
        XCTAssertTrue(openAI.waitForExistence(timeout: 10))
        openAI.tap()
        let url = app.textFields["connection.url"]
        XCTAssertTrue(url.waitForExistence(timeout: 5))
        XCTAssertEqual(url.value as? String, "https://api.openai.com/v1")
        app.buttons["OpenCode Go"].tap()
        XCTAssertFalse(url.exists)
        openAI.tap()
        XCTAssertTrue(url.waitForExistence(timeout: 5))
    }

    @MainActor func testRejectedDeepSeekSendStaysOpen() { assertRejectedSend(mode: "deepseek-error") }
    @MainActor func testRejectedGoSendStaysOpen() { assertRejectedSend(mode: "go-error") }

    @MainActor private func assertRejectedSend(mode: String) {
        let app = launch(mode)
        send("Klk", in: app)
        let alert = app.alerts["Error"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "401")).firstMatch.exists)
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Klk"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor func testMissingKeyKeepsDraftAndDoesNotCloseApp() {
        let app = launch("missing-key")
        send("Conservar", in: app)
        let alert = app.alerts["Error"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "clave de API")).firstMatch.exists)
        alert.buttons["OK"].tap()
        let composer = app.descendants(matching: .any).matching(identifier: "chat.composer").firstMatch
        XCTAssertEqual(composer.value as? String, "Conservar")
        XCTAssertEqual(app.state, .runningForeground)
    }

    @MainActor func testStreamingReplyAppearsInChat() { assertReply(mode: "stream") }
    @MainActor func testCompleteReplyAppearsInChat() { assertReply(mode: "complete") }

    @MainActor private func assertReply(mode: String) {
        let app = launch(mode)
        send("Hola", in: app)
        XCTAssertTrue(app.staticTexts["Respuesta de prueba."].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Hola"].exists)
        XCTAssertEqual(app.state, .runningForeground)
    }
}
