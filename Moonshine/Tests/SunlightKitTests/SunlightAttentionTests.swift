import XCTest
@testable import SunlightKit

/// install.attention for every download state (an install, a cancel, an
/// uninstall), the server's hint, and when the banner goes away.
final class SunlightAttentionTests: XCTestCase {
    private let clair = SunlightGameKey(provider: "steam", id: "1903340")

    /// The event Sunlight d7d4647 sends when Steam waits to remove a
    /// partial download (the iOS app cancelled it during a stream).
    static let cancelAttention = """
    {"id":"41","type":"install.attention","time":"2026-11-30T11:43:19Z","data":
     {"provider":"steam","id":"1903340","name":"Clair Obscur: Expedition 33","state":"uninstalling",
      "requested_at":"2026-11-30T11:30:02Z","updated_at":"2026-11-30T11:43:19Z",
      "hint":"Steam redémarre pour supprimer le jeu dès que plus rien ne tourne (un stream est en cours)."}}
    """

    private func attentionDownload() throws -> SunlightDownload {
        // Sunlight sends `data: {envelope}` without an `event:` line.
        let message = SSEMessage(event: "message", data: Self.cancelAttention.replacingOccurrences(of: "\n", with: ""), id: "41")
        guard case .installAttention(let d) = SunlightEvent.decode(message) else {
            XCTFail("not an attention event"); throw CancellationError()
        }
        return d
    }

    private func make(_ state: SunlightGameState?, hint: String? = nil, dependency: Bool? = nil,
                      id: String = "1903340", name: String = "Clair Obscur: Expedition 33", prompt: String? = nil) -> SunlightDownload {
        SunlightDownload(provider: "steam", id: id, name: name, state: state, progress: nil, requestedAt: nil,
                         updatedAt: nil, hint: hint, promptID: prompt, dependency: dependency, dependencyOf: nil)
    }

    func testDecodesAnUninstallingAttention() throws {
        let d = try attentionDownload()
        XCTAssertEqual(d.key, clair)
        XCTAssertEqual(d.state, .uninstalling)
        XCTAssertEqual(SunlightDownloads.hint(d), "Steam redémarre pour supprimer le jeu dès que plus rien ne tourne (un stream est en cours).")
    }

    func testEveryActiveStateCanNeedAttention() {
        for state: SunlightGameState in [.installRequested, .queued, .downloading, .paused, .uninstalling] {
            var a = SunlightAttention()
            a.attention(make(state))
            XCTAssertTrue(a.needsAttention(clair), "\(state)")
            let notices = SunlightDownloads.notices([make(state)], attention: a)
            XCTAssertEqual(notices.map(\.kind), [.attention], "\(state)")
            XCTAssertEqual(notices.first?.title, "Clair Obscur: Expedition 33 : action requise sur le PC")
        }
    }

    func testTheHintIsTheMessage() throws {
        var a = SunlightAttention()
        let d = try attentionDownload()
        a.attention(d)
        let notice = try XCTUnwrap(SunlightDownloads.notices([d], attention: a).first)
        XCTAssertEqual(notice.message, d.hint)
        XCTAssertTrue(notice.isAttention)
    }

    func testDefaultTextsWithoutHint() {
        let cancel = make(.uninstalling)
        XCTAssertEqual(SunlightDownloads.attentionText(cancel, installed: nil),
                       "Confirme l'annulation de Clair Obscur: Expedition 33 sur le PC.")
        XCTAssertEqual(SunlightDownloads.attentionText(cancel, installed: true),
                       "Confirme la désinstallation de Clair Obscur: Expedition 33 sur le PC.")
        XCTAssertEqual(SunlightDownloads.attentionText(make(.installRequested), installed: nil),
                       "Confirme l'installation de Clair Obscur: Expedition 33 sur le PC.")
        XCTAssertTrue(SunlightDownloads.attentionText(make(.paused), installed: nil).contains("confirmation"))
    }

    func testRuntimesNeverGetABanner() {
        var a = SunlightAttention()
        let runtime = make(.downloading, hint: "Steam attend", dependency: true, id: "1628350", name: "Runtime")
        a.attention(runtime)
        XCTAssertFalse(a.needsAttention(runtime.key))
        XCTAssertTrue(SunlightDownloads.notices([runtime], attention: a).isEmpty)
    }

    func testClearsWhenTheStateChanges() {
        var a = SunlightAttention()
        a.attention(make(.installRequested))
        a.stateChanged(clair, to: .installRequested)
        XCTAssertTrue(a.needsAttention(clair), "same state: still waiting")
        a.stateChanged(clair, to: .downloading)
        XCTAssertFalse(a.needsAttention(clair))

        a.attention(make(.downloading))
        a.update(make(.downloading))
        XCTAssertTrue(a.needsAttention(clair), "progress in the same state")
        a.update(make(nil))
        XCTAssertTrue(a.needsAttention(clair), "no state: unknown, kept")
        a.update(make(.paused))
        XCTAssertFalse(a.needsAttention(clair))
    }

    func testClearsWhenTheDownloadGoes() {
        var a = SunlightAttention()
        a.attention(make(.uninstalling))
        a.gone(clair)
        XCTAssertFalse(a.needsAttention(clair), "uninstall.finished / install.cancelled")

        a.attention(make(.uninstalling))
        a.sync([clair: make(.uninstalling)])
        XCTAssertTrue(a.needsAttention(clair), "still listed, same state")
        a.sync([:])
        XCTAssertFalse(a.needsAttention(clair), "gone from GET /v1/downloads")

        a.attention(make(.uninstalling))
        a.sync([clair: make(.installed)])
        XCTAssertFalse(a.needsAttention(clair), "no longer an active download")

        a.attention(make(.installRequested))
        a.sync([clair: make(.queued)])
        XCTAssertFalse(a.needsAttention(clair), "moved on")

        a.attention(make(.paused))
        a.clear()
        XCTAssertFalse(a.needsAttention(clair))
    }

    func testHintsWithoutAttentionAreWaits() {
        let a = SunlightAttention()
        let removing = make(.uninstalling, hint: "  Steam redémarre pour supprimer le jeu.  ")
        let notice = SunlightDownloads.notices([removing], attention: a, installed: { _ in true }).first
        XCTAssertEqual(notice?.kind, .waiting)
        XCTAssertEqual(notice?.title, "Désinstallation de Clair Obscur: Expedition 33")
        XCTAssertEqual(notice?.message, "Steam redémarre pour supprimer le jeu.")
        XCTAssertEqual(notice?.isAttention, false)

        let cancelling = SunlightDownloads.notices([removing], attention: a).first
        XCTAssertEqual(cancelling?.title, "Annulation de Clair Obscur: Expedition 33")

        XCTAssertTrue(SunlightDownloads.notices([make(.downloading), make(.uninstalling, hint: "  ")], attention: a).isEmpty,
                      "no hint, no attention: nothing to say")
    }

    private func question(_ id: String, game: String?, name: String? = nil, title: String) -> SunlightPrompt {
        SunlightPrompt(id: id, provider: "steam", gameID: game, gameName: name, title: title,
                       options: [SunlightPromptOption(id: "a", label: "A", detail: nil, recommended: nil, disabled: nil, disabledReason: nil)])
    }

    func testOrderAttentionThenPromptsThenWaits() {
        var a = SunlightAttention()
        let wait = make(.queued, hint: "Steam installe d'abord des composants.", id: "1", name: "Silksong")
        let prompt = make(.installRequested, hint: "Choisis l'emplacement", id: "2", name: "Celeste", prompt: "p1")
        let alert = make(.uninstalling, id: "3", name: "Hades")
        let inactive = make(.installed, hint: "old", id: "4", name: "Old")
        a.attention(alert)
        let notices = SunlightDownloads.notices([wait, prompt, alert, inactive], attention: a,
                                                prompts: [question("p1", game: "2", title: "Où installer Celeste ?")])
        XCTAssertEqual(notices.map { $0.key?.id }, ["3", "2", "1"])
        XCTAssertEqual(notices[1].kind, .prompt(id: "p1"))
        XCTAssertEqual(notices[1].promptID, "p1")
        XCTAssertEqual(notices[1].message, "Où installer Celeste ?")
        XCTAssertEqual(notices[1].title, "Celeste")

        // A prompt already answered (gone from the queue) falls back to the hint.
        let none = SunlightDownloads.notices([make(.installRequested, hint: "Steam attend", prompt: "gone")], attention: SunlightAttention())
        XCTAssertEqual(none.first?.kind, .waiting)
    }

    func testPromptsAreSurfacedWithoutADownload() {
        // GET /v1/prompts or prompt.created: a question about a game that
        // is not downloading (yet), and one about no game.
        let prompts = [question("p1", game: "1145360", name: "Hades", title: "Où installer Hades ?"),
                       question("p2", game: nil, title: "Steam demande une confirmation")]
        let notices = SunlightDownloads.notices([], attention: SunlightAttention(), prompts: prompts)
        XCTAssertEqual(notices.map(\.id), ["prompt:p1", "prompt:p2"])
        XCTAssertEqual(notices[0].title, "Hades")
        XCTAssertEqual(notices[0].key, SunlightGameKey(provider: "steam", id: "1145360"))
        XCTAssertEqual(notices[1].title, "Sunlight")
        XCTAssertNil(notices[1].key)

        // Matched by game when the download names no prompt; one notice.
        let download = make(.installRequested, id: "1145360", name: "Hades")
        let matched = SunlightDownloads.notices([download], attention: SunlightAttention(), prompts: prompts)
        XCTAssertEqual(matched.map(\.id), ["prompt:p1", "prompt:p2"])

        // Closed prompts never show.
        var closed = prompts[1]
        closed.state = "answered"
        XCTAssertTrue(SunlightDownloads.notices([], attention: SunlightAttention(), prompts: [closed]).isEmpty)
    }

    func testRemovalWord() {
        XCTAssertEqual(SunlightDownloads.removalWord(installed: true), "Désinstallation")
        XCTAssertEqual(SunlightDownloads.removalWord(installed: false), "Annulation")
        XCTAssertEqual(SunlightDownloads.removalWord(installed: nil), "Annulation")
    }

    // MARK: POST .../cancel

    func testCancelKeepsAPartialDownloadBeingRemoved() throws {
        // 202 from Sunlight d7d4647: Steam removes it once the stream ends.
        let body = #"{"provider":"steam","id":"1903340","state":"uninstalling","hint":"Steam redémarre pour supprimer le jeu (un stream est en cours)."}"#
        let answer = try SunlightJSON.decoder().decode(SunlightDownload.self, from: Data(body.utf8))
        let current = make(.downloading)
        let after = try XCTUnwrap(SunlightDownloads.afterCancel(current, answer: answer))
        XCTAssertEqual(after.state, .uninstalling)
        XCTAssertEqual(after.name, "Clair Obscur: Expedition 33", "name kept from the list")
        XCTAssertEqual(after.hint, "Steam redémarre pour supprimer le jeu (un stream est en cours).")
        let notice = SunlightDownloads.notices([after], attention: SunlightAttention()).first
        XCTAssertEqual(notice?.title, "Annulation de Clair Obscur: Expedition 33")
    }

    func testCancelDropsARequestNeverPickedUp() throws {
        let body = #"{"provider":"steam","id":"1903340","state":"not_installed"}"#
        let answer = try SunlightJSON.decoder().decode(SunlightDownload.self, from: Data(body.utf8))
        XCTAssertNil(SunlightDownloads.afterCancel(make(.installRequested), answer: answer))
    }

    func testCancelWithoutAnswer() {
        // An older server answers without the download.
        XCTAssertNil(SunlightDownloads.afterCancel(make(.installRequested, hint: "Confirme"), answer: nil))
        XCTAssertNil(SunlightDownloads.afterCancel(nil, answer: nil))
        for state: SunlightGameState in [.queued, .downloading, .paused] {
            let after = SunlightDownloads.afterCancel(make(state, hint: "old"), answer: nil)
            XCTAssertEqual(after?.state, .uninstalling, "\(state)")
            XCTAssertNil(after?.hint, "the old hint was about the download")
        }
        let removing = make(.uninstalling, hint: "Steam redémarre")
        XCTAssertEqual(SunlightDownloads.afterCancel(removing, answer: nil), removing, "idempotent")
    }

    func testAttentionClearsWhenCancelMovesOn() throws {
        var a = SunlightAttention()
        a.attention(make(.downloading))
        let after = try XCTUnwrap(SunlightDownloads.afterCancel(make(.downloading), answer: nil))
        a.stateChanged(after.key, to: after.state!)
        XCTAssertFalse(a.needsAttention(clair))
        // Sunlight then flags the removal itself.
        a.attention(after)
        XCTAssertTrue(a.needsAttention(clair))
        a.gone(clair) // install.cancelled
        XCTAssertFalse(a.needsAttention(clair))
    }
}
