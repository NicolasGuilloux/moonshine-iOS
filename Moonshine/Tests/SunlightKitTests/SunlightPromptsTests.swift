import XCTest
@testable import SunlightKit

/// Provider prompts ("prompts"): decoding, what the sheet shows, answers,
/// cancels, closing, errors, and nothing without the feature.
final class SunlightPromptsTests: XCTestCase {
    static let promptJSON = """
    {"id":"p1","provider":"steam","game_id":"1145360","game_name":"Hades",
     "kind":"choice","title":"Où installer Hades ?","message":"Choisis un disque",
     "options":[
       {"id":"/mnt/games/SteamLibrary","label":"Jeux (D:)","detail":"412 Go libres","recommended":true},
       {"id":"/home/steam/.local/share/Steam","label":"Système","detail":"3 Go libres","disabled":true,
        "disabled_reason":"Pas assez de place (15 Go nécessaires)"},
       {"id":"/mnt/ssd","label":"SSD","detail":"120 Go libres"}],
     "created_at":"2026-11-29T10:00:00.123456789Z","expires_at":"2026-11-29T10:10:00Z","state":"open"}
    """

    private func prompt(_ id: String = "p1", game: String? = "1145360", kind: String = "choice",
                        created: TimeInterval = 0, expires: Date? = nil,
                        options: [SunlightPromptOption]? = nil) -> SunlightPrompt {
        SunlightPrompt(id: id, provider: "steam", gameID: game, gameName: "Hades", kind: kind, title: "Où installer Hades ?",
                       options: options ?? [
                        SunlightPromptOption(id: "d", label: "D:", detail: "412 Go libres", recommended: true),
                        SunlightPromptOption(id: "c", label: "C:", detail: "3 Go libres", disabled: true, disabledReason: "Pas assez de place"),
                        SunlightPromptOption(id: "e", label: "E:")],
                       createdAt: Date(timeIntervalSince1970: 1_800_000_000 + created), expiresAt: expires)
    }

    private func message(_ type: String, _ data: String) -> SSEMessage {
        SSEMessage(event: type, data: #"{"id":7,"type":"\#(type)","data":\#(data)}"#, id: "7")
    }

    // MARK: Decoding

    func testDecodesAPrompt() throws {
        let p = try SunlightJSON.decoder().decode(SunlightPrompt.self, from: Data(Self.promptJSON.utf8))
        XCTAssertEqual(p.id, "p1")
        XCTAssertEqual(p.gameKey, SunlightGameKey(provider: "steam", id: "1145360"))
        XCTAssertEqual(p.gameName, "Hades")
        XCTAssertFalse(p.isConfirm)
        XCTAssertTrue(p.isOpen)
        XCTAssertEqual(p.options.count, 3)
        XCTAssertEqual(p.options[0].detail, "412 Go libres")
        XCTAssertTrue(p.options[0].isRecommended)
        XCTAssertFalse(p.options[1].isEnabled)
        XCTAssertEqual(p.options[1].disabledReason, "Pas assez de place (15 Go nécessaires)")
        XCTAssertTrue(p.options[2].isEnabled)
        XCTAssertNotNil(p.createdAt)
        XCTAssertEqual(p.expiresAt, SunlightJSON.date(from: "2026-11-29T10:10:00Z"))
    }

    func testDecodesAConfirmWithoutGameAndUnknownFields() throws {
        let json = #"{"id":"c1","provider":"lichii","kind":"confirm","title":"Continuer ?","extra":1,"#
            + #""options":[{"id":"ok","label":"OK"},{"id":"cancel","label":"Annuler"}],"state":"open"}"#
        let p = try SunlightJSON.decoder().decode(SunlightPrompt.self, from: Data(json.utf8))
        XCTAssertTrue(p.isConfirm)
        XCTAssertNil(p.gameKey)
        XCTAssertNil(p.expiresAt)
        // A confirm has its own "cancel" option: no extra Cancel row.
        XCTAssertFalse(p.hasCancelRow)
        XCTAssertEqual(p.rowCount, 2)
    }

    func testDecodesTheList() throws {
        let list = try SunlightJSON.decoder().decode(SunlightPromptsResponse.self, from: Data(#"{"prompts":[\#(Self.promptJSON)]}"#.utf8))
        XCTAssertEqual(list.prompts.map(\.id), ["p1"])
    }

    func testDecodesThePromptEvents() {
        guard case .promptCreated(let p) = SunlightEvent.decode(message("prompt.created", #"{"prompt":\#(Self.promptJSON)}"#)) else {
            return XCTFail("prompt.created")
        }
        XCTAssertEqual(p.title, "Où installer Hades ?")
        XCTAssertEqual(SunlightEvent.decode(message("prompt.closed", #"{"id":"p1","state":"answered","answer":"/mnt/ssd"}"#)),
                       .promptClosed(SunlightPromptClosed(id: "p1", state: "answered", answer: "/mnt/ssd")))
        XCTAssertEqual(SunlightEvent.decode(message("prompt.closed", #"{"id":"p1","state":"expired"}"#)),
                       .promptClosed(SunlightPromptClosed(id: "p1", state: "expired")))
        // Also through the generic "message" event with the type inside.
        let generic = SSEMessage(event: "message", data: #"{"type":"prompt.closed","data":{"id":"p2","state":"cancelled"}}"#, id: nil)
        XCTAssertEqual(SunlightEvent.decode(generic), .promptClosed(SunlightPromptClosed(id: "p2", state: "cancelled")))
        // Unreadable: ignored like any unknown event.
        XCTAssertEqual(SunlightEvent.decode(message("prompt.created", #"{"nope":1}"#)), .other(type: "prompt.created"))
    }

    func testADownloadNamesItsPrompt() throws {
        let json = #"{"provider":"steam","id":"1145360","name":"Hades","state":"install_requested","prompt_id":"p1"}"#
        let d = try SunlightJSON.decoder().decode(SunlightDownload.self, from: Data(json.utf8))
        XCTAssertEqual(d.promptID, "p1")
        XCTAssertEqual(d.state, .installRequested)
        let old = try SunlightJSON.decoder().decode(SunlightDownload.self, from: Data(#"{"provider":"steam","id":"1"}"#.utf8))
        XCTAssertNil(old.promptID)
    }

    // MARK: The sheet

    func testTheSheetShowsOnConnect() {
        var queue = SunlightPromptQueue()
        XCTAssertNil(queue.presented)
        queue.load([prompt("b", created: 5), prompt("a", created: 1)])
        // The oldest first.
        XCTAssertEqual(queue.presented?.id, "a")
        XCTAssertEqual(queue.open.map(\.id), ["a", "b"])
        // Closed ones in a list are not shown.
        var closed = prompt("x")
        closed.state = "answered"
        queue.load([closed])
        XCTAssertNil(queue.presented)
    }

    func testTheSheetShowsOnPromptCreated() {
        var queue = SunlightPromptQueue()
        queue.load([])
        XCTAssertNil(queue.handle(.promptCreated(prompt()), enabled: true))
        XCTAssertEqual(queue.presented?.id, "p1")
        // The same prompt again (a replay after reconnecting) is not doubled.
        queue.handle(.promptCreated(prompt()), enabled: true)
        XCTAssertEqual(queue.open.count, 1)
    }

    func testLaterHidesUntilReopenedOrReconnected() {
        var queue = SunlightPromptQueue()
        queue.load([prompt("a", created: 1), prompt("b", game: "2", created: 2)])
        queue.later("a")
        XCTAssertEqual(queue.presented?.id, "b")
        queue.later("b")
        XCTAssertNil(queue.presented)
        // Still listed for its game page and download card.
        XCTAssertEqual(queue.prompt(for: SunlightGameKey(provider: "steam", id: "1145360"))?.id, "a")
        // "Choisir l'emplacement".
        queue.reopen("b")
        XCTAssertEqual(queue.presented?.id, "b")
        // Every connection shows them all again.
        queue.load(queue.open)
        XCTAssertEqual(queue.presented?.id, "a")
    }

    func testRecommendedOptionIsFocusedAndDisabledOnesAreSkipped() {
        let p = prompt()
        XCTAssertEqual(p.initialRow, 0)
        XCTAssertEqual(p.rowCount, 4, "three options and Cancel")
        // Down from D: skips the disabled C, lands on E, then Cancel, then stays.
        XCTAssertEqual(p.row(after: 0, step: 1), 2)
        XCTAssertEqual(p.row(after: 2, step: 1), 3)
        XCTAssertEqual(p.row(after: 3, step: 1), 3)
        XCTAssertEqual(p.row(after: 2, step: -1), 0)
        XCTAssertEqual(p.row(after: 0, step: -1), 0)
        XCTAssertFalse(p.isSelectable(row: 1))
        // A disabled recommendation: the first option that can be chosen.
        let other = prompt(options: [SunlightPromptOption(id: "c", label: "C:", recommended: true, disabled: true),
                                     SunlightPromptOption(id: "e", label: "E:")])
        XCTAssertEqual(other.initialRow, 1)
        // No recommendation: the first.
        let plain = prompt(options: [SunlightPromptOption(id: "x", label: "X"), SunlightPromptOption(id: "y", label: "Y")])
        XCTAssertEqual(plain.initialRow, 0)
    }

    // MARK: Answers

    func testADisabledOptionCannotBeChosen() {
        var queue = SunlightPromptQueue()
        queue.load([prompt()])
        XCTAssertFalse(queue.beginAnswer("p1", option: "c"), "disabled")
        XCTAssertFalse(queue.beginAnswer("p1", option: "nope"), "unknown")
        XCTAssertFalse(queue.beginAnswer("other", option: "d"), "no such prompt")
        XCTAssertFalse(queue.isPending("p1"))
        XCTAssertTrue(queue.beginAnswer("p1", option: "d"))
        XCTAssertFalse(queue.beginAnswer("p1", option: "e"), "one answer at a time")
        XCTAssertFalse(queue.beginCancel("p1"))
    }

    func testAnswerClosesTheSheetQuietly() {
        var queue = SunlightPromptQueue()
        queue.load([prompt()])
        XCTAssertTrue(queue.beginAnswer("p1", option: "d"))
        XCTAssertEqual(queue.pending["p1"], .answer("d"))
        XCTAssertNil(queue.finish("p1", error: nil))
        XCTAssertNil(queue.presented)
        // Then the event of our own answer: no note.
        XCTAssertNil(queue.handle(.promptClosed(SunlightPromptClosed(id: "p1", state: "answered", answer: "d")), enabled: true))
    }

    func testOwnAnswerWhoseEventArrivesFirstIsQuiet() {
        var queue = SunlightPromptQueue()
        queue.load([prompt()])
        XCTAssertTrue(queue.beginAnswer("p1", option: "d"))
        XCTAssertNil(queue.closed(SunlightPromptClosed(id: "p1", state: "answered", answer: "d")))
        XCTAssertNil(queue.presented)
        XCTAssertNil(queue.finish("p1", error: nil))
    }

    func testCancel() {
        var queue = SunlightPromptQueue()
        queue.load([prompt()])
        XCTAssertTrue(queue.beginCancel("p1"))
        XCTAssertEqual(queue.pending["p1"], .cancel)
        XCTAssertNil(queue.closed(SunlightPromptClosed(id: "p1", state: "cancelled")))
        XCTAssertNil(queue.finish("p1", error: nil))
        XCTAssertTrue(queue.open.isEmpty)
    }

    // MARK: Closed elsewhere

    func testAnsweredElsewhereClosesWithANote() {
        var queue = SunlightPromptQueue()
        queue.load([prompt()])
        XCTAssertEqual(queue.handle(.promptClosed(SunlightPromptClosed(id: "p1", state: "answered", answer: "e")), enabled: true),
                       .answeredElsewhere)
        XCTAssertNil(queue.presented)
        XCTAssertEqual(SunlightPromptText(languages: ["fr"]).note(.answeredElsewhere), "Réponse déjà donnée sur un autre appareil")
        XCTAssertEqual(SunlightPromptText(languages: ["en"]).note(.answeredElsewhere), "Already answered on another device")
    }

    func testCancelledOrExpiredElsewhere() {
        var queue = SunlightPromptQueue()
        queue.load([prompt("a", created: 1), prompt("b", created: 2)])
        XCTAssertEqual(queue.closed(SunlightPromptClosed(id: "a", state: "expired")), .expired)
        XCTAssertEqual(queue.closed(SunlightPromptClosed(id: "b", state: "cancelled")), .cancelledElsewhere)
        XCTAssertTrue(queue.open.isEmpty)
        // Unknown id: nothing.
        XCTAssertNil(queue.closed(SunlightPromptClosed(id: "zz", state: "answered")))
    }

    func testAHiddenPromptClosesWithoutANote() {
        var queue = SunlightPromptQueue()
        queue.load([prompt("a", created: 1), prompt("b", created: 2)])
        // "b" is behind "a": the user never saw it.
        XCTAssertNil(queue.closed(SunlightPromptClosed(id: "b", state: "answered")))
        queue.later("a")
        XCTAssertNil(queue.closed(SunlightPromptClosed(id: "a", state: "answered")))
        XCTAssertTrue(queue.open.isEmpty)
    }

    func testPastExpiryIsDropped() {
        var queue = SunlightPromptQueue()
        let now = Date()
        queue.load([prompt("old", expires: now.addingTimeInterval(-1)), prompt("new", created: 1, expires: now.addingTimeInterval(600))])
        queue.expire(now: now)
        XCTAssertEqual(queue.open.map(\.id), ["new"])
    }

    // MARK: Errors

    func test409MeansSomeoneElseAnswered() {
        var queue = SunlightPromptQueue()
        queue.load([prompt()])
        XCTAssertTrue(queue.beginAnswer("p1", option: "d"))
        let note = queue.finish("p1", error: SunlightError.http(status: 409, code: "prompt_closed", message: "closed"))
        XCTAssertEqual(note, .answeredElsewhere)
        XCTAssertNil(queue.presented, "the sheet closes")
        XCTAssertFalse(queue.isPending("p1"))
        // A cancel that comes too late: quiet.
        queue.load([prompt()])
        XCTAssertTrue(queue.beginCancel("p1"))
        XCTAssertNil(queue.finish("p1", error: SunlightError.http(status: 409, code: "prompt_closed", message: nil)))
        XCTAssertTrue(queue.open.isEmpty)
    }

    func test404AndInvalidOptionAndOtherErrors() {
        var queue = SunlightPromptQueue()
        queue.load([prompt()])
        XCTAssertTrue(queue.beginAnswer("p1", option: "d"))
        XCTAssertEqual(queue.finish("p1", error: SunlightError.http(status: 400, code: "invalid_option", message: nil)), .invalidOption)
        XCTAssertEqual(queue.presented?.id, "p1", "stays open to choose again")
        XCTAssertFalse(queue.isPending("p1"))
        // The server now says D does not fit: the new options replace the old.
        var updated = prompt()
        updated.options[0].disabled = true
        queue.replace(updated)
        XCTAssertFalse(queue.beginAnswer("p1", option: "d"))

        XCTAssertTrue(queue.beginAnswer("p1", option: "e"))
        XCTAssertEqual(queue.finish("p1", error: SunlightError.transport("Hors ligne")), .failed("Hors ligne"))
        XCTAssertEqual(queue.presented?.id, "p1")

        XCTAssertTrue(queue.beginAnswer("p1", option: "e"))
        XCTAssertEqual(queue.finish("p1", error: SunlightError.http(status: 404, code: "prompt_not_found", message: nil)), .expired)
        XCTAssertNil(queue.presented)
    }

    // MARK: Without the feature

    func testNothingChangesWithoutTheFeature() {
        XCTAssertFalse(SunlightPrompts.enabled(features: ["cancel", "shortcuts"]))
        XCTAssertFalse(SunlightPrompts.enabled(features: nil))
        XCTAssertTrue(SunlightPrompts.enabled(features: ["prompts"]))
        var queue = SunlightPromptQueue()
        XCTAssertNil(queue.handle(.promptCreated(prompt()), enabled: false))
        XCTAssertNil(queue.presented)
        XCTAssertEqual(queue, SunlightPromptQueue())
        queue.load([prompt()])
        let before = queue
        XCTAssertNil(queue.handle(.promptClosed(SunlightPromptClosed(id: "p1", state: "answered")), enabled: false))
        XCTAssertEqual(queue, before)
        // Other events never touch it.
        XCTAssertNil(queue.handle(.libraryChanged, enabled: true))
        XCTAssertEqual(queue, before)
    }
}
