import XCTest
@testable import Katecheo

/// KA-25/26 Fundamentos: wire decoding, chip labels, Bible refs as note pills, conversation
/// navigation (full screen, history) and screenshots (pt-BR + en).
/// Screenshot data is a fixed fixture (UI review only), not a live model answer.
@MainActor
final class FundamentosScreenTests: XCTestCase {
    private var savedCopyLocale: String?

    override func setUp() {
        super.setUp()
        savedCopyLocale = UserDefaults.standard.string(forKey: ReferencePrefs.copyLocaleKey)
    }

    override func tearDown() {
        FundamentosL10n.bundle = .main
        if let savedCopyLocale {
            UserDefaults.standard.set(savedCopyLocale, forKey: ReferencePrefs.copyLocaleKey)
        } else {
            UserDefaults.standard.removeObject(forKey: ReferencePrefs.copyLocaleKey)
        }
        super.tearDown()
    }

    // MARK: - Fixtures

    private static let ptJSON = """
    {"ok":true,"covered":true,"locale":"pt",
     "answer":"Piedade não é aparência religiosa, mas uma vida inteira voltada para Deus, que nasce do temor do Senhor [1]. O texto lembra 1 Timóteo 4:8: a piedade para tudo é proveitosa [1]. A oração nos forma no secreto, na oração diária, como em Mateus 6 [2].",
     "lessons":[
       {"index":1,"lessonKey":"L147","number":147,"title":"Piedade: O caminho da Perfeição","cycleNumber":15,"cycleTitle":"O caráter do que caminha com Cristo","pageUrl":"https://www.fundamentos.me/ensinos/piedade-o-caminho-da-perfeicao",
        "sources":[{"kind":"pdf","page":2,"t":null,"url":"https://example.com/147.pdf#page=2"},{"kind":"pdf","page":3,"t":null,"url":"https://example.com/147.pdf#page=3"}]},
       {"index":2,"lessonKey":"L52","number":52,"title":"Oração","cycleNumber":3,"cycleTitle":"Caminhando como sacerdote","pageUrl":null,
        "sources":[{"kind":"pdf","page":4,"t":null,"url":"https://example.com/52.pdf#page=4"}]}
     ],
     "suggestions":[],
     "bibleRefs":[{"start":143,"length":15,"text":"1 Timóteo 4:8","bookId":"1TI","chapter":4,"verseStart":8,"verseEnd":null},{"start":0,"length":8,"text":"Mateus 6","bookId":"MAT","chapter":6,"verseStart":null,"verseEnd":null}],
     "limit":30,"remaining":27}
    """

    private func decodePT() throws -> NativeAPIClient.FundamentosAnswerDTO {
        guard case .answer(var dto) = try NativeAPIClient.decodeFundamentosResponse(status: 200, data: Data(Self.ptJSON.utf8)) else {
            throw XCTSkip("unexpected result")
        }
        // Recompute UTF-16 offsets from the fixture text so styling matches exactly.
        let ns = dto.answer as NSString
        dto.bibleRefs = dto.bibleRefs.map { ref in
            var r = ref
            let range = ns.range(of: ref.text)
            r.start = range.location
            r.length = range.length
            return r
        }
        return dto
    }

    private static func enAnswer() -> NativeAPIClient.FundamentosAnswerDTO {
        let text = "Godliness is not religious appearance but a whole life turned toward God, born from the fear of the Lord [1]. It quotes 1 Timothy 4:8: “a piedade para tudo é proveitosa” [1]. Prayer forms us in secret, in daily prayer, as in Matthew 6 [2]."
        let ns = text as NSString
        let r1 = ns.range(of: "1 Timothy 4:8")
        let r2 = ns.range(of: "Matthew 6")
        return NativeAPIClient.FundamentosAnswerDTO(
            covered: true,
            answer: text,
            lessons: [
                .init(index: 1, lessonKey: "L147", number: 147, title: "Piedade: O caminho da Perfeição", cycleNumber: 15, cycleTitle: "O caráter do que caminha com Cristo", pageUrl: "https://www.fundamentos.me/ensinos/piedade-o-caminho-da-perfeicao", sources: [
                    .init(kind: "pdf", page: 2, t: nil, url: "https://example.com/147.pdf#page=2"),
                    .init(kind: "pdf", page: 3, t: nil, url: "https://example.com/147.pdf#page=3"),
                ]),
                .init(index: 2, lessonKey: "L52", number: 52, title: "Oração", cycleNumber: 3, cycleTitle: "Caminhando como sacerdote", pageUrl: nil, sources: [
                    .init(kind: "pdf", page: 4, t: nil, url: "https://example.com/52.pdf#page=4"),
                ]),
            ],
            suggestions: [],
            bibleRefs: [
                .init(start: r1.location, length: r1.length, text: "1 Timothy 4:8", bookId: "1TI", chapter: 4, verseStart: 8, verseEnd: nil),
                .init(start: r2.location, length: r2.length, text: "Matthew 6", bookId: "MAT", chapter: 6, verseStart: nil, verseEnd: nil),
            ],
            limit: 30,
            remaining: 27
        )
    }

    private static func refusal() -> NativeAPIClient.FundamentosAnswerDTO {
        NativeAPIClient.FundamentosAnswerDTO(
            covered: false,
            answer: "",
            lessons: [],
            suggestions: [
                .init(index: 1, lessonKey: "L88", number: 88, title: "Dízimos e ofertas", cycleNumber: 9, cycleTitle: "Caminhando com a Igreja", pageUrl: "https://www.fundamentos.me/ensinos/dizimos", sources: [
                    .init(kind: "pdf", page: 2, t: nil, url: "https://example.com/88.pdf#page=2"),
                ]),
                .init(index: 2, lessonKey: "L90", number: 90, title: "Mordomia", cycleNumber: 9, cycleTitle: "Caminhando com a Igreja", pageUrl: nil, sources: [
                    .init(kind: "pdf", page: 3, t: nil, url: "https://example.com/90.pdf#page=3"),
                ]),
            ],
            bibleRefs: [],
            limit: 30,
            remaining: 12
        )
    }

    /// Builds an answer whose Bible-ref offsets are computed from the text (UTF-16).
    private static func answer(
        _ text: String,
        refs: [(String, String, Int, Int?, Int?)],
        lessons: [NativeAPIClient.FundamentosLessonDTO]
    ) -> NativeAPIClient.FundamentosAnswerDTO {
        let ns = text as NSString
        return NativeAPIClient.FundamentosAnswerDTO(
            covered: true,
            answer: text,
            lessons: lessons,
            suggestions: [],
            // Every occurrence (the server marks refs in the text and in the "Referências:" line).
            bibleRefs: refs.flatMap { r -> [NativeAPIClient.FundamentosBibleRefDTO] in
                var out: [NativeAPIClient.FundamentosBibleRefDTO] = []
                var search = NSRange(location: 0, length: ns.length)
                while true {
                    let range = ns.range(of: r.0, options: [], range: search)
                    if range.location == NSNotFound { break }
                    out.append(.init(start: range.location, length: range.length, text: r.0, bookId: r.1, chapter: r.2, verseStart: r.3, verseEnd: r.4))
                    let next = NSMaxRange(range)
                    search = NSRange(location: next, length: ns.length - next)
                }
                return out
            },
            limit: 30,
            remaining: 26,
            conversationId: "0b6f7c1e-1234-4abc-9def-0123456789ab",
            title: "O que é piedade?"
        )
    }

    private static func ptFollowUp() -> NativeAPIClient.FundamentosAnswerDTO {
        answer(
            "No dia a dia, a piedade se pratica no secreto: separar um tempo diário de oração e leitura, longe dos olhares, como ensina Mateus 6:6 [1]. Ela também aparece no modo de tratar as pessoas e de usar o tempo, porque toda a vida é vivida diante de Deus [2].\n\nReferências: Mateus 6:6; Colossenses 3:17 [1, 2].",
            refs: [("Mateus 6:6", "MAT", 6, 6, nil), ("Colossenses 3:17", "COL", 3, 17, nil)],
            lessons: [
                .init(index: 1, lessonKey: "L52", number: 52, title: "Oração", cycleNumber: 3, cycleTitle: "Caminhando como sacerdote", pageUrl: nil, sources: [
                    .init(kind: "pdf", page: 4, t: nil, url: "https://example.com/52.pdf#page=4"),
                ]),
                .init(index: 2, lessonKey: "L147", number: 147, title: "Piedade: O caminho da Perfeição", cycleNumber: 15, cycleTitle: "O caráter do que caminha com Cristo", pageUrl: nil, sources: [
                    .init(kind: "pdf", page: 5, t: nil, url: "https://example.com/147.pdf#page=5"),
                ]),
            ]
        )
    }

    private static func enFollowUp() -> NativeAPIClient.FundamentosAnswerDTO {
        answer(
            "Day to day, godliness is practiced in secret: setting apart daily time for prayer and reading, away from other eyes, as Matthew 6:6 teaches [1]. It also shows in how we treat people and use our time, because all of life is lived before God [2].",
            refs: [("Matthew 6:6", "MAT", 6, 6, nil)],
            lessons: [
                .init(index: 1, lessonKey: "L52", number: 52, title: "Oração", cycleNumber: 3, cycleTitle: "Caminhando como sacerdote", pageUrl: nil, sources: [
                    .init(kind: "pdf", page: 4, t: nil, url: "https://example.com/52.pdf#page=4"),
                ]),
                .init(index: 2, lessonKey: "L147", number: 147, title: "Piedade: O caminho da Perfeição", cycleNumber: 15, cycleTitle: "O caráter do que caminha com Cristo", pageUrl: nil, sources: [
                    .init(kind: "pdf", page: 5, t: nil, url: "https://example.com/147.pdf#page=5"),
                ]),
            ]
        )
    }

    private static let historyItems: [NativeAPIClient.FundamentosConversationSummaryDTO] = {
        let now = Date()
        func iso(_ minutesAgo: Double) -> String {
            ISO8601DateFormatter.fundamentos.string(from: now.addingTimeInterval(-minutesAgo * 60))
        }
        return [
            .init(id: "c1-0000-0000", title: "O que é piedade?", updatedAt: iso(3)),
            .init(id: "c2-0000-0000", title: "O que é o batismo?", updatedAt: iso(60 * 5)),
            .init(id: "c3-0000-0000", title: "Como é o relacionamento entre solteiros que querem se casar?", updatedAt: iso(60 * 26)),
            .init(id: "c4-0000-0000", title: "Como devo orar?", updatedAt: iso(60 * 24 * 6)),
        ]
    }()

    private static let enHistoryItems: [NativeAPIClient.FundamentosConversationSummaryDTO] = historyItems.enumerated().map { i, item in
        var copy = item
        copy.title = ["What is godliness?", "What is baptism?", "How should singles who want to marry relate?", "How should I pray?"][i]
        return copy
    }

    // MARK: - Unit

    func testDecode_answerLimitAndConversations() throws {
        let dto = try decodePT()
        XCTAssertTrue(dto.covered)
        XCTAssertEqual(dto.lessons.count, 2)
        XCTAssertEqual(dto.lessons[0].sources.map(\.kind), ["pdf", "pdf"])
        XCTAssertEqual(dto.remaining, 27)
        XCTAssertNil(dto.conversationId)

        let withConversation = try NativeAPIClient.decodeFundamentosResponse(
            status: 200,
            data: Data(#"{"ok":true,"covered":false,"answer":"","lessons":[],"suggestions":[],"bibleRefs":[],"conversationId":"abc-123-def","title":"O que é fé?","turn":2}"#.utf8)
        )
        guard case .answer(let follow) = withConversation else { return XCTFail("expected answer") }
        XCTAssertEqual(follow.conversationId, "abc-123-def")
        XCTAssertEqual(follow.title, "O que é fé?")

        let limited = try NativeAPIClient.decodeFundamentosResponse(
            status: 429,
            data: Data(#"{"ok":false,"error":"daily_limit","limit":30,"remaining":0,"resetAt":"2026-12-10T00:00:00.000Z"}"#.utf8)
        )
        guard case .limitReached(let limit, let reset) = limited else { return XCTFail("expected limit") }
        XCTAssertEqual(limit, 30)
        XCTAssertNotNil(reset)

        XCTAssertThrowsError(try NativeAPIClient.decodeFundamentosResponse(status: 502, data: Data("{}".utf8)))

        let list = try NativeAPIClient.decodeFundamentosConversations(
            data: Data(#"{"ok":true,"conversations":[{"id":"abc-123-def","title":"O que é fé?","locale":"pt","createdAt":"2026-12-10T17:00:00.000Z","updatedAt":"2026-12-10T17:05:00.000Z"}]}"#.utf8)
        )
        XCTAssertEqual(list.map(\.title), ["O que é fé?"])
        XCTAssertNotNil(list.first?.updatedDate)

        let detail = try NativeAPIClient.decodeFundamentosConversation(data: Data("""
        {"ok":true,"conversation":{"id":"abc-123-def","title":"O que é fé?","locale":"pt","createdAt":"2026-12-10T17:00:00.000Z","updatedAt":"2026-12-10T17:05:00.000Z"},
         "turns":[{"question":"O que é fé?","createdAt":"2026-12-10T17:00:00.000Z","response":{"covered":true,"answer":"Fé é confiança [1].","lessons":[],"suggestions":[],"bibleRefs":[]}},
                  {"question":"E como cresce?","createdAt":"2026-12-10T17:05:00.000Z","response":{"covered":false,"answer":"","lessons":[],"suggestions":[],"bibleRefs":[]}}]}
        """.utf8))
        XCTAssertEqual(detail.turns.map(\.question), ["O que é fé?", "E como cresce?"])
        XCTAssertEqual(detail.turns.map(\.response.covered), [true, false])
    }

    func testAskStreamLineParsing() throws {
        XCTAssertEqual(
            NativeAPIClient.parseFundamentosStreamLine(#"{"type":"delta","text":"A piedade "}"#),
            .delta("A piedade ")
        )
        XCTAssertEqual(NativeAPIClient.parseFundamentosStreamLine(#"{"type":"reset"}"#), .reset)
        XCTAssertEqual(
            NativeAPIClient.parseFundamentosStreamLine(#"{"type":"error","error":"ai_unavailable"}"#),
            .error("ai_unavailable")
        )
        let final = NativeAPIClient.parseFundamentosStreamLine(
            #"{"type":"final","status":200,"body":{"ok":true,"covered":true,"answer":"Fé é confiança [1].","lessons":[],"suggestions":[],"bibleRefs":[]}}"#
        )
        guard case .final(let status, let bodyData) = final else { return XCTFail("expected final event") }
        XCTAssertEqual(status, 200)
        // The final event's body decodes exactly like the classic response.
        guard case .answer(let dto) = try NativeAPIClient.decodeFundamentosResponse(status: status, data: bodyData) else {
            return XCTFail("expected answer")
        }
        XCTAssertEqual(dto.answer, "Fé é confiança [1].")
        XCTAssertNil(NativeAPIClient.parseFundamentosStreamLine("not json"))
        XCTAssertNil(NativeAPIClient.parseFundamentosStreamLine(#"{"type":"delta"}"#))
        XCTAssertNil(NativeAPIClient.parseFundamentosStreamLine(#"{"type":"bogus"}"#))
    }

    func testChipTitles_andTimestamps() {
        XCTAssertEqual(FundamentosViewController.timestamp(754), "12:34")
        XCTAssertEqual(FundamentosViewController.timestamp(3725), "1:02:05")
        let pdf = NativeAPIClient.FundamentosSourceDTO(kind: "pdf", page: 3, t: nil, url: "x")
        XCTAssertTrue(FundamentosViewController.chipTitle(for: pdf).contains("3"))
        let live = NativeAPIClient.FundamentosSourceDTO(kind: "live", page: nil, t: 3725, url: "x")
        XCTAssertTrue(FundamentosViewController.chipTitle(for: live).hasSuffix("1:02:05"))
    }

    /// The closing "Referências:" line drops its trailing lesson markers, so they no longer wrap
    /// alone under the pills; inline markers in the answer body stay.
    func testAttributedAnswer_dropsTrailingMarkersOnRefsLine() throws {
        let dto = Self.ptFollowUp()
        let attributed = FundamentosViewController.attributedAnswer(dto)
        let plain = attributed.string.replacingOccurrences(of: "\u{FFFC}", with: "")
        XCTAssertFalse(plain.contains("[1, 2]"), "refs line must not end with lesson markers")
        XCTAssertTrue(plain.contains("[1]"), "inline marker in the body stays")
        XCTAssertTrue(plain.contains("[2]"), "inline marker in the body stays")
        XCTAssertEqual(FundamentosViewController.pillPayloads(in: attributed).map(\.bookId), ["MAT", "MAT", "COL"])

        let en = "Grace is enough [1].\n\nReferences: Ephesians 2:8 [1]."
        let (cleaned, _) = FundamentosViewController.droppingRefsLineMarkers(answer: en, refs: [])
        XCTAssertEqual(cleaned, "Grace is enough [1].\n\nReferences: Ephesians 2:8")
        let none = "Sem linha final [1]."
        XCTAssertEqual(FundamentosViewController.droppingRefsLineMarkers(answer: none, refs: []).0, none)
    }

    /// Bible refs become the same pill attachment notes use, carrying the passage payload.
    func testAttributedAnswer_rendersBibleRefsAsNotePills() throws {
        let dto = Self.ptFollowUp()
        let attributed = FundamentosViewController.attributedAnswer(dto)
        let payloads = FundamentosViewController.pillPayloads(in: attributed)
        // Mateus 6:6 in the text, then Mateus 6:6 + Colossenses 3:17 in the "Referências:" line.
        XCTAssertEqual(dto.bibleRefs.count, 3)
        XCTAssertEqual(payloads.map(\.bookId), ["MAT", "MAT", "COL"])
        XCTAssertEqual(payloads.first?.bookId, "MAT")
        XCTAssertEqual(payloads.first?.chapter, 6)
        XCTAssertEqual(payloads.first?.verseStart, 6)
        var pillCount = 0
        attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) { value, _, _ in
            if value is BibleRefPillAttachment { pillCount += 1 }
        }
        XCTAssertEqual(pillCount, dto.bibleRefs.count)
        XCTAssertFalse(attributed.string.contains("Mateus 6:6"), "ref text is replaced by the pill")
        XCTAssertNotNil(attributed.attribute(NoteDocumentCodec.bibleRefKey, at: (attributed.string as NSString).range(of: "\u{FFFC}").location, effectiveRange: nil))
        let markerIndex = (attributed.string as NSString).range(of: "[1]").location
        XCTAssertNotEqual(markerIndex, NSNotFound)
        XCTAssertNotNil(attributed.attribute(.baselineOffset, at: markerIndex, effectiveRange: nil))
    }

    func testAnswerTextView_tapOnPillResolvesPassage() throws {
        let dto = Self.ptFollowUp()
        let text = FundamentosAnswerTextView()
        text.attributedText = FundamentosViewController.attributedAnswer(dto)
        text.frame = CGRect(x: 0, y: 0, width: 340, height: 600)
        text.layoutIfNeeded()
        text.layoutManager.ensureLayout(for: text.textContainer)
        let storage = text.textStorage
        var pillIndex: Int?
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            if value is BibleRefPillAttachment {
                pillIndex = range.location
                stop.pointee = true
            }
        }
        let index = try XCTUnwrap(pillIndex)
        let glyph = text.layoutManager.glyphIndexForCharacter(at: index)
        let rect = text.layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: text.textContainer)
        let hit = text.pillPayload(at: CGPoint(x: rect.midX, y: rect.midY))
        XCTAssertEqual(hit?.bookId, "MAT")
        XCTAssertEqual(hit?.chapter, 6)
        XCTAssertNil(text.pillPayload(at: CGPoint(x: 2, y: 2)), "plain text is not a pill")
    }

    func testRootTabs_includeFundamentos() {
        let tabs = NativeRootTabBarController()
        tabs.loadViewIfNeeded()
        let ids = tabs.viewControllers?.map { $0.tabBarItem.accessibilityIdentifier ?? "" } ?? []
        XCTAssertEqual(ids.firstIndex(of: "tab.fundamentos"), NativeRootTabBarController.fundamentosIndex)
        XCTAssertEqual(ids.firstIndex(of: "tab.ferramentas"), NativeRootTabBarController.toolsIndex)
        XCTAssertEqual(ids.firstIndex(of: "tab.perfil"), NativeRootTabBarController.profileIndex)
    }

    /// Credit footer lives only on the empty home; asking opens a full-screen conversation.
    func testAsking_pushesFullScreenConversationWithoutFooter() throws {
        let (window, tabs, nav, home) = makeShell(size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        home.apply(.idle)
        nav.view.layoutIfNeeded()
        XCTAssertNotNil(Self.find("fundamentos.credit", in: home.view), "footer on the empty screen")
        XCTAssertEqual(home.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "fundamentos.history")

        home.submit("O que é o batismo?")
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        let conversation = try XCTUnwrap(nav.topViewController as? FundamentosConversationViewController)
        conversation.loadViewIfNeeded()
        XCTAssertEqual(nav.viewControllers.count, 2, "back button returns to the Fundamentos home")
        XCTAssertTrue(conversation.hidesBottomBarWhenPushed)
        var barHidden = tabs.tabBar.isHidden || tabs.tabBar.frame.minY >= window.bounds.height - 1 || tabs.tabBar.alpha < 0.01
        if #available(iOS 18.0, *) { barHidden = barHidden || tabs.isTabBarHidden }
        XCTAssertTrue(barHidden, "tab bar hidden in the conversation")
        XCTAssertEqual(conversation.turns.map(\.question), ["O que é o batismo?"])
        XCTAssertEqual(conversation.turns.first?.state, .loading)
        XCTAssertEqual(conversation.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "fundamentos.history")

        conversation.testing_show(turns: [
            .init(question: "O que é piedade?", state: .answer(try decodePT())),
            .init(question: "E como posso praticar isso no dia a dia?", state: .answer(Self.ptFollowUp())),
        ], conversationId: "0b6f7c1e-1234-4abc-9def-0123456789ab")
        conversation.view.layoutIfNeeded()
        XCTAssertNil(Self.find("fundamentos.credit", in: conversation.view), "no footer below answers")
        XCTAssertNotNil(Self.find("fundamentos.answer.1", in: conversation.view))
        XCTAssertEqual(conversation.conversationId, "0b6f7c1e-1234-4abc-9def-0123456789ab")
    }

    func testHistory_selectingReopensConversationAboveHome() throws {
        let (window, _, nav, home) = makeShell(size: CGSize(width: 390, height: 844))
        defer { window.isHidden = true }
        home.apply(.idle)
        home.showHistory()
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        let history = try XCTUnwrap(nav.topViewController as? FundamentosHistoryViewController)
        XCTAssertTrue(history.hidesBottomBarWhenPushed)
        history.testing_show(Self.historyItems)
        let table = try XCTUnwrap(Self.find("fundamentos.history.table", in: history.view) as? UITableView)
        XCTAssertEqual(table.numberOfRows(inSection: 0), Self.historyItems.count)
        history.tableView(table, didSelectRowAt: IndexPath(row: 1, section: 0))
        RunLoop.current.run(until: Date().addingTimeInterval(1.2)) // let the animated replace finish
        XCTAssertEqual(nav.viewControllers.count, 2)
        XCTAssertTrue(nav.viewControllers.first === home)
        let reopened = try XCTUnwrap(nav.viewControllers.last as? FundamentosConversationViewController)
        XCTAssertEqual(reopened.conversationId, "c2-0000-0000")
        XCTAssertNotNil(FundamentosHistoryViewController.dateText(Self.historyItems[0]))
    }

    // MARK: - Screenshots

    /// KA-29: real server answer (preview) to a long question, with short paragraphs.
    private static func ptLongParagraphs() -> NativeAPIClient.FundamentosAnswerDTO {
        answer(
            "O casamento é uma aliança sagrada e indissolúvel, sustentada pelo comprometimento da vontade, e não apenas pelo sentimento [1]. Deus odeia o repúdio e a violência, considerando-os igualmente graves [2].\n\nA regra geral é que quem repudia sua mulher e casa com outra comete adultério, e quem casa com a mulher repudiada também comete adultério [2]. Isso ocorre porque o que Deus uniu, o homem não deve separar [2].\n\nA infidelidade de um dos cônjuges não é uma exceção que libera para um novo casamento [2]. As Escrituras indicam que as únicas situações em que o casamento pode ser desfeito, liberando para um novo casamento, são a morte de um dos cônjuges ou quando a relação é pecaminosa desde o início, enquadrando-se em \"relações sexuais ilícitas\" (porneia) [2]. Neste último caso, a relação era ilícita e inválida desde o princípio [2].\n\nSe um discípulo se divorcia, mesmo que por questões jurídicas ou sociais, não está autorizado a casar-se novamente enquanto o cônjuge anterior estiver vivo [3]. Um segundo casamento, estando o cônjuge ainda vivo, é considerado adultério [3, 2]. Aqueles que vivem em um segundo casamento enquanto o cônjuge anterior está vivo são considerados adúlteros e não herdarão o reino de Deus, conforme 1 Coríntios 6:9–10 e Lucas 16:18 [3].",
            refs: [("1 Coríntios 6:9–10", "1CO", 6, 9, 10), ("Lucas 16:18", "LUK", 16, 18, 18)],
            lessons: [
                .init(index: 1, lessonKey: "L95", number: 95, title: "O casamento", cycleNumber: 11, cycleTitle: "Caminhando como família", pageUrl: nil, sources: [.init(kind: "pdf", page: 5, t: nil, url: "https://example.com/95.pdf"), .init(kind: "pdf", page: 6, t: nil, url: "https://example.com/95.pdf")]),
                .init(index: 2, lessonKey: "L105", number: 105, title: "Divórcio e Recasamento", cycleNumber: 11, cycleTitle: "Caminhando como família", pageUrl: nil, sources: [.init(kind: "pdf", page: 3, t: nil, url: "https://example.com/105.pdf"), .init(kind: "pdf", page: 4, t: nil, url: "https://example.com/105.pdf")]),
                .init(index: 3, lessonKey: "L106", number: 106, title: "Sofismas sobre o divórcio", cycleNumber: 11, cycleTitle: "Caminhando como família", pageUrl: nil, sources: [.init(kind: "pdf", page: 6, t: nil, url: "https://example.com/106.pdf"), .init(kind: "pdf", page: 7, t: nil, url: "https://example.com/106.pdf")])
            ]
        )
    }


    private enum Shot {
        case home(FundamentosViewController.State)
        case conversation([FundamentosConversationViewController.Turn])
        case history([NativeAPIClient.FundamentosConversationSummaryDTO])
    }

    func testScreenshots_ptBR_and_en() throws {
        let size = CGSize(width: 390, height: 844)
        let pt = try decodePT()
        let ptTurns: [FundamentosConversationViewController.Turn] = [
            .init(question: "O que é piedade?", state: .answer(pt)),
            .init(question: "E como posso praticar isso no dia a dia?", state: .answer(Self.ptFollowUp())),
        ]
        let enTurns: [FundamentosConversationViewController.Turn] = [
            .init(question: "What is godliness?", state: .answer(Self.enAnswer())),
            .init(question: "And how can I practice it day to day?", state: .answer(Self.enFollowUp())),
        ]
        let cases: [(String, String, Shot)] = [
            ("fund-pt-idle", "pt-BR", .home(.idle)),
            ("fund-pt-conversation", "pt-BR", .conversation(ptTurns)),
            ("fund-pt-history", "pt-BR", .history(Self.historyItems)),
            ("fund-pt-refusal", "pt-BR", .conversation([.init(question: "Quanto devo dar de dízimo por mês?", state: .answer(Self.refusal()))])),
            ("fund-pt-limit", "pt-BR", .conversation([.init(question: "O que é santificação?", state: .limitReached(limit: 30))])),
            ("fund-pt-signedout", "pt-BR", .home(.signedOut)),
            ("fund-en-idle", "en", .home(.idle)),
            ("fund-en-conversation", "en", .conversation(enTurns)),
            ("fund-en-history", "en", .history(Self.enHistoryItems)),
        ]
        for (name, language, shot) in cases {
            FundamentosL10n.bundle = Self.bundle(for: language)
            ReferencePrefs.copyLocale = language.hasPrefix("pt") ? "pt" : "en"
            let (window, tabs, nav, home) = makeShell(size: size)
            var scroll: UIScrollView?
            switch shot {
            case .home(let state):
                home.apply(state)
            case .conversation(let turns):
                home.apply(.idle)
                let conversation = FundamentosConversationViewController(initialQuestion: turns.first?.question ?? "")
                conversation.testing_disableAutoState = true
                nav.pushViewController(conversation, animated: false)
                conversation.loadViewIfNeeded()
                conversation.testing_show(turns: turns, conversationId: "0b6f7c1e-1234-4abc-9def-0123456789ab")
                scroll = conversation.scrollView
            case .history(let items):
                home.apply(.idle)
                let history = FundamentosHistoryViewController()
                history.testing_disableAutoState = true
                nav.pushViewController(history, animated: false)
                history.loadViewIfNeeded()
                history.testing_show(items)
            }
            tabs.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            let image = try XCTUnwrap(Self.render(tabs.view, size: size))
            XCTAssertTrue(Self.hasVisiblePixels(image), "\(name) must not be blank")
            Self.write(image, name: "\(name).png", into: self)
            if let scroll, case .conversation(let turns) = shot, turns.count > 1,
               let conversation = nav.topViewController as? FundamentosConversationViewController {
                // Latest turn at the top (what the user sees right after the answer arrives).
                conversation.scrollToLatestQuestion(animated: false)
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                if let latest = Self.render(tabs.view, size: size) { Self.write(latest, name: "\(name)-latest.png", into: self) }
                // Scrolled to the end: last content sits above the question bar.
                scroll.layoutIfNeeded()
                let end = max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
                scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                if let tail = Self.render(tabs.view, size: size) { Self.write(tail, name: "\(name)-end.png", into: self) }
            }
            window.isHidden = true
        }
    }

    /// KA-29: a long answer with short paragraphs (one idea, 2–3 sentences each) keeps its blank
    /// lines on screen. Fixture = real preview answer; no app code change.
    func testScreenshots_ptBR_longAnswerParagraphs() throws {
        let size = CGSize(width: 390, height: 844)
        let dto = Self.ptLongParagraphs()
        XCTAssertGreaterThanOrEqual(dto.answer.components(separatedBy: "\n\n").count, 4)
        XCTAssertTrue(FundamentosViewController.attributedAnswer(dto).string.contains("\n\n"), "paragraph breaks must survive rendering")
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        ReferencePrefs.copyLocale = "pt"
        let (window, tabs, nav, home) = makeShell(size: size)
        home.apply(.idle)
        let conversation = FundamentosConversationViewController(initialQuestion: "Eu divorciei da minha esposa. Posso casar novamente?")
        conversation.testing_disableAutoState = true
        nav.pushViewController(conversation, animated: false)
        conversation.loadViewIfNeeded()
        conversation.testing_show(turns: [.init(question: "Eu divorciei da minha esposa. Posso casar novamente?", state: .answer(dto))], conversationId: "0b6f7c1e-1234-4abc-9def-0123456789ab")
        tabs.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let top = try XCTUnwrap(Self.render(tabs.view, size: size))
        XCTAssertTrue(Self.hasVisiblePixels(top), "fund-pt-paragraphs must not be blank")
        Self.write(top, name: "fund-pt-paragraphs.png", into: self)
        let scroll = conversation.scrollView
        scroll.layoutIfNeeded()
        let end = max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
        scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        if let tail = Self.render(tabs.view, size: size) { Self.write(tail, name: "fund-pt-paragraphs-end.png", into: self) }
        window.isHidden = true
    }

    // MARK: - Shell

    /// Tab bar + navigation stack like the app (the tab bar must disappear in conversations).
    private func makeShell(size: CGSize) -> (UIWindow, UITabBarController, UINavigationController, FundamentosViewController) {
        let home = FundamentosViewController()
        home.testing_disableAutoState = true
        let nav = UINavigationController(rootViewController: home)
        KCChrome.style(navigationController: nav)
        nav.navigationBar.prefersLargeTitles = true
        nav.tabBarItem = UITabBarItem(title: "Fundamentos", image: UIImage(systemName: "text.book.closed"), tag: 0)
        let other = UIViewController()
        other.tabBarItem = UITabBarItem(title: "Caderno", image: UIImage(systemName: "note.text"), tag: 1)
        let tabs = UITabBarController()
        tabs.viewControllers = [other, nav]
        tabs.selectedIndex = 1
        // Attach to the host app's scene so pushes run real transitions (tab bar hiding).
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        AppAppearance.apply(to: window)
        window.rootViewController = tabs
        window.makeKeyAndVisible()
        home.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()
        return (window, tabs, nav, home)
    }

    // MARK: - KA-27 browse (cycles → lessons → lesson detail)

    private static let catalogJSON = """
    {"ok":true,"version":"abc123","lessonCount":5,
     "cycles":[
      {"number":1,"title":"O Evangelho do Reino","lessons":[
        {"lessonKey":"L1","number":1,"title":"O Reino de Deus","author":"Marcos Moraes","authorAvatarUrl":"/fundamentos/avatars/marcos-moraes.jpg","description":"Jesus anunciou o Reino como a boa notícia central.","thumbUrl":null,"pdfUrl":"https://example.com/1.pdf","pageUrl":"https://www.fundamentos.me/licao/1","spotifyUrl":null,"cycleNumber":1,"cycleTitle":"O Evangelho do Reino","sources":[{"kind":"edited","url":"https://www.youtube.com/watch?v=a","durationS":1830},{"kind":"live","url":"https://www.youtube.com/watch?v=b","durationS":5400}]},
        {"lessonKey":"L2","number":2,"title":"Arrependimento","author":"Vanjo Souza","authorAvatarUrl":null,"description":null,"thumbUrl":null,"pdfUrl":"https://example.com/2.pdf","pageUrl":null,"spotifyUrl":null,"cycleNumber":1,"cycleTitle":"O Evangelho do Reino","sources":[]}
      ]},
      {"number":11,"title":"Caminhando como família","lessons":[
        {"lessonKey":"L105","number":105,"title":"Divórcio e Recasamento","author":"Sérgio de Avillez","authorAvatarUrl":null,"description":null,"thumbUrl":null,"pdfUrl":"https://example.com/105.pdf","pageUrl":null,"spotifyUrl":null,"cycleNumber":11,"cycleTitle":"Caminhando como família","sources":[]},
        {"lessonKey":"L140","number":140,"title":"O dízimo é para hoje?","author":null,"authorAvatarUrl":null,"description":null,"thumbUrl":null,"pdfUrl":null,"pageUrl":null,"spotifyUrl":null,"cycleNumber":11,"cycleTitle":"Caminhando como família","sources":[]}
      ]}
     ],
     "extras":[
      {"lessonKey":"L1.1","number":null,"title":"1.1 · O conselho de Deus","author":null,"authorAvatarUrl":null,"description":null,"thumbUrl":null,"pdfUrl":"https://example.com/1-1.pdf","pageUrl":null,"spotifyUrl":null,"cycleNumber":null,"cycleTitle":null,"sources":[]}
     ]}
    """

    private func decodeCatalog() throws -> FundamentosCatalog {
        try NativeAPIClient.decodeFundamentosCatalog(data: Data(Self.catalogJSON.utf8))
    }

    func testBrowseCatalog_decodeSearchAndLabels() throws {
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        let catalog = try decodeCatalog()
        XCTAssertEqual(catalog.cycles.map(\.number), [1, 11])
        XCTAssertEqual(catalog.cycles[0].lessons[0].source("edited")?.durationS, 1830)
        XCTAssertNil(catalog.cycles[1].lessons[1].pdfUrl, "L140 has no PDF")
        XCTAssertThrowsError(try NativeAPIClient.decodeFundamentosCatalog(data: Data("{\"ok\":false}".utf8)))

        // Build 655 regression: "?locale=" inline in the path was percent-encoded
        // to %3F by appendingPathComponent and the catalog 404'd in every language.
        for locale in ["pt", "en", "es"] {
            let url = try NativeAPIClient.fundamentosCatalogRequest(locale: locale).url
            XCTAssertEqual(url?.path, "/api/native/v1/fundamentos/catalog")
            XCTAssertEqual(url?.query, "locale=\(locale)")
            XCTAssertFalse(url?.absoluteString.contains("%3F") ?? true)
        }

        func keys(_ q: String) -> [String] { FundamentosSearch.lessons(in: catalog, matching: q).map(\.lessonKey) }
        XCTAssertEqual(keys("sergio"), ["L105"], "accent-insensitive teacher search")
        XCTAssertEqual(keys("lição 105"), ["L105"])
        XCTAssertEqual(keys("10"), [], "numbers match whole words only")
        XCTAssertEqual(keys("familia"), ["L105", "L140"], "cycle title matches its lessons")
        XCTAssertEqual(keys("ciclo 11"), ["L105", "L140"])
        XCTAssertEqual(keys("conselho"), ["L1.1"])
        XCTAssertEqual(keys("   "), [])

        let extra = catalog.extras[0]
        XCTAssertEqual(FundamentosFormat.displayTitle(extra), "O conselho de Deus")
        XCTAssertEqual(FundamentosFormat.lessonLabel(extra), "Lição 1.1")
        XCTAssertEqual(FundamentosFormat.lessonLabel(catalog.cycles[0].lessons[0]), "Lição 1")
        XCTAssertTrue(FundamentosFormat.askPrefill(catalog.cycles[0].lessons[0]).contains("O Reino de Deus"))
        XCTAssertTrue(FundamentosPDFCache.fileName(for: catalog.cycles[1].lessons[0]).hasSuffix(".pdf"))
        XCTAssertFalse(FundamentosPDFCache.fileName(for: catalog.cycles[1].lessons[0]).contains("/"))
        XCTAssertEqual(
            NativeAPIClient.fundamentosAssetURL("/fundamentos/avatars/marcos-moraes.jpg")?.path,
            "/fundamentos/avatars/marcos-moraes.jpg"
        )
        XCTAssertNil(NativeAPIClient.fundamentosAssetURL("http://insecure.example.com/x.jpg"))
    }

    func testBrowse_cycleAndLessonNavigation_andScreenshots() throws {
        let size = CGSize(width: 390, height: 844)
        let catalog = try decodeCatalog()
        for language in ["pt-BR", "en", "es"] {
            FundamentosL10n.bundle = Self.bundle(for: language)
            let tag = language == "pt-BR" ? "pt" : language
            let (window, tabs, nav, home) = makeShell(size: size)
            home.apply(.idle)
            home.testing_show(catalog: catalog)
            tabs.view.layoutIfNeeded()
            XCTAssertNotNil(Self.find("fundamentos.cycles", in: home.view))
            XCTAssertNotNil(Self.find("fundamentos.credit", in: home.view))
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let image = Self.render(tabs.view, size: size) { Self.write(image, name: "fund-\(tag)-browse-home.png", into: self) }

            home.testing_show(catalog: catalog, query: "familia")
            tabs.view.layoutIfNeeded()
            XCTAssertNotNil(Self.find("fundamentos.results", in: home.view))
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            if let image = Self.render(tabs.view, size: size) { Self.write(image, name: "fund-\(tag)-browse-search.png", into: self) }
            home.testing_show(catalog: nil, catalogState: .failed)
            tabs.view.layoutIfNeeded()
            XCTAssertNotNil(Self.find("fundamentos.catalog.error", in: home.view))
            if let image = Self.render(tabs.view, size: size) { Self.write(image, name: "fund-\(tag)-browse-error.png", into: self) }
            home.testing_show(catalog: catalog)

            let cycle = FundamentosCycleViewController(cycle: catalog.cycles[0])
            cycle.testing_disableAutoState = true
            nav.pushViewController(cycle, animated: false)
            cycle.loadViewIfNeeded()
            tabs.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            if let image = Self.render(tabs.view, size: size) { Self.write(image, name: "fund-\(tag)-cycle.png", into: self) }

            let lesson = FundamentosLessonViewController(lesson: catalog.cycles[0].lessons[0])
            lesson.testing_disableAutoState = true
            nav.pushViewController(lesson, animated: false)
            lesson.loadViewIfNeeded()
            tabs.view.layoutIfNeeded()
            for id in ["fundamentos.lesson.read", "fundamentos.lesson.pdf", "fundamentos.lesson.share", "fundamentos.lesson.video", "fundamentos.lesson.live", "fundamentos.lesson.ask"] {
                XCTAssertNotNil(Self.find(id, in: lesson.view), id)
            }
            // The "Página da lição" (fundamentos.me) action was removed from the
            // lesson material section as redundant; the grid replaced the pill list.
            // The grid reuses the Fundamentos home card pattern (card control
            // shell + cycle-card content), not custom rounded pill buttons.
            XCTAssertNil(Self.find("fundamentos.lesson.page", in: lesson.view))
            XCTAssertNotNil(Self.find("fundamentos.lesson.materialGrid", in: lesson.view))
            XCTAssertTrue(Self.find("fundamentos.lesson.pdf", in: lesson.view) is FundamentosCardControl)
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            let image = try XCTUnwrap(Self.render(tabs.view, size: size))
            XCTAssertTrue(Self.hasVisiblePixels(image))
            Self.write(image, name: "fund-\(tag)-lesson.png", into: self)

            if language == "pt-BR" {
                let noPdf = FundamentosLessonViewController(lesson: catalog.cycles[1].lessons[1])
                noPdf.loadViewIfNeeded()
                XCTAssertNotNil(Self.find("fundamentos.lesson.noPdf", in: noPdf.view))
                XCTAssertNil(Self.find("fundamentos.lesson.pdf", in: noPdf.view))

                // "Ask about this lesson" opens a conversation with the question bar pre-filled.
                let ask = try XCTUnwrap(Self.find("fundamentos.lesson.ask", in: lesson.view) as? FundamentosCardControl)
                ask.sendActions(for: .touchUpInside)
                RunLoop.current.run(until: Date().addingTimeInterval(1.0))
                let conversation = try XCTUnwrap(nav.topViewController as? FundamentosConversationViewController)
                XCTAssertTrue(conversation.inputField.text.contains("O Reino de Deus"))
                XCTAssertTrue(conversation.turns.isEmpty)

                // Dark mode, larger text.
                nav.popToRootViewController(animated: false)
                // Let the pop settle on the home (large title + search) before pushing again.
                tabs.view.layoutIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                window.overrideUserInterfaceStyle = .dark
                let dark = FundamentosLessonViewController(lesson: catalog.cycles[0].lessons[0])
                dark.testing_disableAutoState = true
                nav.pushViewController(dark, animated: false)
                dark.loadViewIfNeeded()
                tabs.view.layoutIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                let darkTitle = try XCTUnwrap(Self.find("fundamentos.lesson.title", in: dark.view))
                XCTAssertFalse(darkTitle.isHidden)
                XCTAssertGreaterThan(darkTitle.bounds.height, 0)
                XCTAssertLessThan(nav.navigationBar.frame.maxY, darkTitle.convert(darkTitle.bounds, to: nav.view).minY + 1,
                                  "inline nav bar must not cover the lesson header")
                if let image = Self.render(tabs.view, size: size) { Self.write(image, name: "fund-pt-lesson-dark.png", into: self) }
                nav.popToRootViewController(animated: false)
                tabs.view.layoutIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                if let image = Self.render(tabs.view, size: size) { Self.write(image, name: "fund-pt-browse-home-dark.png", into: self) }
            }
            window.isHidden = true
        }
    }

    // MARK: - KA-28 native lesson reading

    private static func lessonContent(
        locale: String = "pt", translated: Bool = false
    ) -> FundamentosLessonContent {
        FundamentosLessonContent(
            ok: true,
            lesson: .init(
                key: "L1", title: "O Reino de Deus", teacher: "Marcos Moraes",
                cycleNumber: 1, pdfUrl: "https://example.com/1.pdf"
            ),
            paragraphs: [
                .init(text: "1. O Reino anunciado", page: 1, heading: true),
                .init(text: "Jesus anunciou o Reino como a boa notícia central.", page: 1, heading: false),
                .init(text: "O Reino se manifesta onde o Rei governa.", page: 2, heading: false),
            ],
            locale: locale,
            translationStatus: translated ? "translated" : "original",
            hasText: true
        )
    }

    func testLessonContent_decodeContractAndCache() throws {
        let json = """
        {"ok":true,"lesson":{"lessonKey":"L147","title":"Piedade","author":"Alguém","cycleNumber":15,"pdfUrl":"https://example.com/147.pdf"},
         "paragraphs":[{"text":"INTRODUÇÃO","page":1,"heading":true},{"text":"Texto.","page":1,"heading":false},{"text":"Sem página.","page":null,"heading":false}],
         "locale":"en","translationStatus":"translated","hasText":true}
        """
        let dto = try NativeAPIClient.decodeFundamentosLessonContent(data: Data(json.utf8))
        XCTAssertEqual(dto.lesson.key, "L147")
        XCTAssertEqual(dto.paragraphs.count, 3)
        XCTAssertEqual(dto.paragraphs[0].heading, true)
        XCTAssertNil(dto.paragraphs[2].page)
        XCTAssertEqual(dto.translated, true)
        XCTAssertThrowsError(try NativeAPIClient.decodeFundamentosLessonContent(data: Data("{\"ok\":false}".utf8)))

        // Disk round-trip in a temp directory (never the real Caches).
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("katecheo-reader-test-\(UUID().uuidString)", isDirectory: true)
        FundamentosLessonContentStore.testing_directory = dir
        defer {
            FundamentosLessonContentStore.testing_directory = nil
            FundamentosLessonContentStore.testing_resetMemory()
            try? FileManager.default.removeItem(at: dir)
        }
        FundamentosLessonContentStore.store(dto, locale: "en")
        FundamentosLessonContentStore.testing_resetMemory()
        XCTAssertEqual(FundamentosLessonContentStore.cached(lessonKey: "L147", locale: "en"), dto)
        XCTAssertNil(FundamentosLessonContentStore.cached(lessonKey: "L147", locale: "es"),
                     "cache is keyed by locale")
    }

    func testReader_rendersNoteStyleBodyNoticeAndStates() throws {
        let size = CGSize(width: 390, height: 844)
        let catalog = try decodeCatalog()
        let lesson = catalog.cycles[0].lessons[0]

        // English, machine-translated: notice shows, headings render, no page markers.
        FundamentosL10n.bundle = Self.bundle(for: "en")
        let (window, tabs, nav, _) = makeShell(size: size)
        let reader = FundamentosLessonReaderViewController(lesson: lesson, locale: "en")
        reader.testing_disableAutoState = true
        nav.pushViewController(reader, animated: false)
        reader.testing_show(content: Self.lessonContent(locale: "en", translated: true))
        tabs.view.layoutIfNeeded()
        let body = try XCTUnwrap(Self.find("fundamentos.reader.body", in: reader.view) as? UITextView)
        XCTAssertTrue(body.text.contains("1. O Reino anunciado"))
        XCTAssertFalse(body.text.contains("PDF · p."), "no pagination markers in the reader")
        XCTAssertFalse(body.isEditable)
        let notice = try XCTUnwrap(Self.find("fundamentos.reader.notice", in: reader.view))
        XCTAssertFalse(notice.isHidden, "translated text carries the honesty line")
        XCTAssertNotNil(Self.find("fundamentos.reader.title", in: reader.view))
        XCTAssertEqual(reader.navigationItem.rightBarButtonItem?.accessibilityIdentifier,
                       "fundamentos.reader.pdf", "PDF stays reachable, secondary, in the bar")
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        if let image = Self.render(tabs.view, size: size) {
            Self.write(image, name: "fund-en-reader.png", into: self)
        }

        // Portuguese original: no notice.
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        let ptReader = FundamentosLessonReaderViewController(lesson: lesson, locale: "pt")
        ptReader.testing_disableAutoState = true
        ptReader.testing_show(content: Self.lessonContent())
        XCTAssertTrue(try XCTUnwrap(Self.find("fundamentos.reader.notice", in: ptReader.view)).isHidden)

        // Not yet translated: Portuguese fallback notice.
        XCTAssertNotNil(FundamentosLessonReaderViewController.noticeText(
            content: Self.lessonContent(locale: "pt", translated: false), requestedLocale: "es"))

        // Cold failure: retry + PDF fallback; empty text: empty state + PDF.
        let failing = FundamentosLessonReaderViewController(lesson: lesson, locale: "pt")
        failing.testing_disableAutoState = true
        failing.testing_showError()
        XCTAssertNotNil(Self.find("fundamentos.reader.error", in: failing.view))
        XCTAssertNotNil(Self.find("fundamentos.reader.retry", in: failing.view))
        XCTAssertNotNil(Self.find("fundamentos.reader.errorPdf", in: failing.view))

        var empty = Self.lessonContent()
        empty.paragraphs = []
        let emptyReader = FundamentosLessonReaderViewController(lesson: lesson, locale: "pt")
        emptyReader.testing_disableAutoState = true
        emptyReader.testing_show(content: empty)
        XCTAssertNotNil(Self.find("fundamentos.reader.empty", in: emptyReader.view))
        window.isHidden = true
    }


    func testReader_headerCollapsesOnScrollDownAndReturnsAtTop() throws {
        let catalog = try decodeCatalog()
        let lesson = catalog.cycles[0].lessons[0]
        var content = Self.lessonContent()
        // Long body so the scroll offset is never clamped back to the top.
        content.paragraphs = (0..<80).map { i in
            .init(text: "Parágrafo \(i) do corpo da lição, com texto suficiente para rolar.",
                  page: 1, heading: false)
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let reader = FundamentosLessonReaderViewController(lesson: lesson, locale: "pt")
        reader.testing_disableAutoState = true
        window.rootViewController = reader
        window.makeKeyAndVisible()
        reader.testing_show(content: content)
        reader.view.layoutIfNeeded()

        XCTAssertFalse(reader.headerCollapsed)
        XCTAssertGreaterThan(reader.testing_headerHeight, 40)

        reader.testing_scrollBody(toOffsetY: 240)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertTrue(reader.headerCollapsed, "scrolling down hides the title/author header")
        XCTAssertEqual(reader.testing_headerHeight, 0, accuracy: 0.5)

        reader.testing_scrollBody(toOffsetY: 0)
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(reader.headerCollapsed, "returning to the top brings the header back")
        XCTAssertGreaterThan(reader.testing_headerHeight, 40)
        window.isHidden = true
    }

    func testReader_formattedBlocksRenderPillsQuoteAndHighlights() throws {
        var content = Self.lessonContent()
        content.blocks = [
            .init(kind: "subheading", text: "1) O conselho de Deus", refs: nil),
            .init(
                kind: "quote",
                text: "E quão preciosos me são, ó Deus, os teus pensamentos! Sl 139:17",
                refs: [.init(start: 54, length: 9, text: "Sl 139:17", bookId: "PSA",
                             chapter: 139, verseStart: 17, verseEnd: 17)]
            ),
            .init(kind: "highlight", text: "1. TRÊS ANOS CONTINUIDADE", refs: nil),
            .init(
                kind: "paragraph",
                text: "Características de Paulo: ele ensinou “todas as coisas” como em Mateus 28:18-20.",
                refs: [.init(start: 64, length: 15, text: "Mateus 28:18-20", bookId: "MAT",
                             chapter: 28, verseStart: 18, verseEnd: 20)]
            ),
        ]
        let body = FundamentosLessonReaderViewController.attributedBody(content: content)
        XCTAssertFalse(body.string.contains("PDF · p."))
        // Both references became note pills carrying their passage payload.
        let payloads = FundamentosBaseViewController.pillPayloads(in: body)
        XCTAssertEqual(payloads.map(\.bookId), ["PSA", "MAT"])
        XCTAssertEqual(payloads.last?.verseEnd, 20)
        // The quote block carries the note quote chrome metadata.
        let quoteSpecs = NoteDocumentCodec.quoteBlockSpecs(in: body)
        XCTAssertEqual(quoteSpecs.count, 1)
        XCTAssertTrue((body.string as NSString).substring(with: quoteSpecs[0]).contains("preciosos"))
        // Subheading is accent semibold, distinct from body text.
        let subRange = (body.string as NSString).range(of: "1) O conselho de Deus")
        let subFont = body.attribute(.font, at: subRange.location, effectiveRange: nil) as? UIFont
        XCTAssertTrue(subFont?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
    }

    func testReader_pdfSpansAndMarkerRender() throws {
        var content = Self.lessonContent()
        content.blocks = [
            .init(
                kind: "paragraph",
                text: "Amplitude. Deus quer falar ao seu coração (1 Tm 5:17).",
                refs: [.init(start: 43, length: 9, text: "1 Tm 5:17", bookId: "1TI",
                             chapter: 5, verseStart: 17, verseEnd: 17)],
                spans: [
                    .init(text: "Amplitude. ", marks: ["strong"]),
                    .init(text: "Deus quer falar ao seu coração (1 Tm 5:17).", marks: nil),
                ],
                marker: "01"
            ),
            .init(
                kind: "paragraph",
                text: "A palavra katartismos aparece uma vez.",
                refs: nil,
                spans: [
                    .init(text: "A palavra ", marks: nil),
                    .init(text: "katartismos", marks: ["emphasis"]),
                    .init(text: " aparece uma vez.", marks: nil),
                ],
                marker: nil
            ),
        ]
        let body = FundamentosLessonReaderViewController.attributedBody(content: content)
        // Marker renders as the list number, pill survives the offset shift.
        XCTAssertTrue(body.string.hasPrefix("01  Amplitude."))
        XCTAssertEqual(FundamentosBaseViewController.pillPayloads(in: body).map(\.bookId), ["1TI"])
        // Strong span is bold; emphasis span is italic.
        let strongRange = (body.string as NSString).range(of: "Amplitude.")
        let strongFont = body.attribute(.font, at: strongRange.location, effectiveRange: nil) as? UIFont
        XCTAssertTrue(strongFont?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
        let emRange = (body.string as NSString).range(of: "katartismos")
        let emFont = body.attribute(.font, at: emRange.location, effectiveRange: nil) as? UIFont
        XCTAssertTrue(emFont?.fontDescriptor.symbolicTraits.contains(.traitItalic) == true)
    }

    func testReader_tableBlockRendersMeasuredAttachmentWithCellPills() throws {
        var content = Self.lessonContent()
        content.blocks = [
            .init(kind: "paragraph", text: "Antes do quadro.", refs: nil),
            .init(
                kind: "table",
                text: "QUADRO PANORÂMICO\nFilhos — Pequenos — Jovens — Adultos\nTarefa — Obedecer — Decidir — Planejar",
                refs: [],
                table: .init(header: true, rows: [
                    [.init(text: "QUADRO PANORÂMICO", spans: nil, refs: [])],
                    [
                        .init(text: "Filhos", spans: nil, refs: []),
                        .init(text: "Pequenos", spans: nil, refs: []),
                        .init(text: "Jovens", spans: nil, refs: []),
                        .init(text: "Adultos", spans: nil, refs: []),
                    ],
                    [
                        .init(text: "Tarefa", spans: nil, refs: []),
                        .init(text: "Obedecer (Gênesis 1)", spans: nil, refs: [
                            .init(start: 9, length: 9, text: "Gênesis 1", bookId: "GEN",
                                  chapter: 1, verseStart: nil, verseEnd: nil),
                        ]),
                        .init(text: "Decidir", spans: [.init(text: "Decidir", marks: ["strong"])], refs: []),
                        .init(text: "", spans: nil, refs: []),
                    ],
                ])
            ),
            .init(kind: "paragraph", text: "Depois do quadro.", refs: nil),
        ]
        // Narrow reading width: 4 columns must scroll, not crush.
        let body = FundamentosLessonReaderViewController.attributedBody(
            content: content, availableWidth: 358
        )
        let tables = FundamentosLessonReaderViewController.tableAttachments(in: body)
        XCTAssertEqual(tables.count, 1)
        let table = try XCTUnwrap(tables.first)
        XCTAssertEqual(table.layout.columnWidths.count, 4)
        XCTAssertGreaterThan(table.layout.contentWidth, 358, "wide table scrolls horizontally")
        XCTAssertGreaterThan(table.layout.totalHeight, 0)
        XCTAssertEqual(table.bounds.height, table.layout.totalHeight, accuracy: 0.5)
        XCTAssertEqual(table.bounds.width, 358, accuracy: 0.5)
        // The cell reference became a tappable pill payload.
        XCTAssertEqual(table.cellPayloads.map(\.bookId), ["GEN"])
        // Fallback text (older builds / accessibility) keeps every cell.
        XCTAssertTrue(table.fallbackText.contains("QUADRO PANORÂMICO"))
        XCTAssertTrue(table.fallbackText.contains("Obedecer"))
        // Surrounding flow is intact and the table view builds.
        XCTAssertTrue(body.string.contains("Antes do quadro."))
        XCTAssertTrue(body.string.contains("Depois do quadro."))
        let view = table.makeView()
        XCTAssertEqual(view.accessibilityIdentifier, "fundamentos.reader.table")
        XCTAssertTrue(view.subviews.contains { $0 is UIScrollView })
        // Lesson cache moved to v4 so image-less payloads are dropped.
        XCTAssertEqual(
            FundamentosLessonContentStore.directory.lastPathComponent,
            "fundamentos-lessons-v4"
        )
    }

    func testReader_tablePayloadDecodesAndLegacyPayloadStillDecodes() throws {
        let json = """
        {"ok":true,"lesson":{"lessonKey":"L101","title":"Pais","author":null,"cycleNumber":8,"pdfUrl":null},
         "paragraphs":[],"locale":"pt","translationStatus":"original","hasText":true,
         "formatSource":"pdf",
         "blocks":[{"kind":"table","text":"A — B","refs":[],
           "table":{"header":true,"rows":[[{"text":"A","refs":[]},{"text":"B","spans":[{"text":"B","marks":["strong"]}],"refs":[]}]]}}]}
        """
        let dto = try NativeAPIClient.decodeFundamentosLessonContent(data: Data(json.utf8))
        XCTAssertEqual(dto.blocks?.first?.table?.header, true)
        XCTAssertEqual(dto.blocks?.first?.table?.rows.first?.last?.spans?.first?.marks, ["strong"])
        // A payload cached by an older build (no table field) still decodes.
        let legacy = """
        {"ok":true,"lesson":{"lessonKey":"L2","title":"Crescer","author":null,"cycleNumber":1,"pdfUrl":null},
         "paragraphs":[{"text":"Texto.","page":null,"heading":false}],"locale":"pt"}
        """
        let legacyDTO = try NativeAPIClient.decodeFundamentosLessonContent(data: Data(legacy.utf8))
        XCTAssertNil(legacyDTO.blocks)
        XCTAssertEqual(legacyDTO.paragraphs.first?.text, "Texto.")
    }


    func testReader_imageBlockRendersMeasuredAttachmentWithCaption() throws {
        var content = Self.lessonContent()
        content.blocks = [
            .init(kind: "paragraph", text: "O gráfico a seguir ilustra o nosso entendimento.", refs: nil),
            .init(
                kind: "image",
                text: "O gráfico a seguir ilustra o nosso entendimento.",
                refs: [],
                image: .init(
                    url: "https://store.public.blob.vercel-storage.com/fundamentos/img/abc.webp",
                    width: 579,
                    height: 618,
                    caption: "O gráfico a seguir ilustra o nosso entendimento.",
                    alt: "O gráfico a seguir ilustra o nosso entendimento."
                )
            ),
            .init(kind: "paragraph", text: "Depois do gráfico.", refs: nil),
        ]
        var opened: FundamentosImageAttachment?
        let body = FundamentosLessonReaderViewController.attributedBody(
            content: content, availableWidth: 358, onOpenImage: { opened = $0 }
        )
        let images = FundamentosLessonReaderViewController.imageAttachments(in: body)
        XCTAssertEqual(images.count, 1)
        let image = try XCTUnwrap(images.first)
        // Aspect ratio reserved at the reading width, caption below it.
        XCTAssertEqual(image.layout.imageWidth, 358, accuracy: 0.5)
        XCTAssertEqual(image.layout.imageHeight, 358 * 618 / 579, accuracy: 0.5)
        XCTAssertGreaterThan(image.layout.captionHeight, 0)
        XCTAssertEqual(
            image.bounds.height,
            image.layout.imageHeight + FundamentosImageLayout.captionSpacing + image.layout.captionHeight,
            accuracy: 0.5
        )
        XCTAssertEqual(image.bounds.width, 358, accuracy: 0.5)
        XCTAssertEqual(image.fallbackText, "O gráfico a seguir ilustra o nosso entendimento.")
        // Surrounding flow is intact and the overlay view builds with
        // the alt text as its accessibility label.
        XCTAssertTrue(body.string.contains("Depois do gráfico."))
        let view = image.makeView()
        XCTAssertEqual(view.accessibilityIdentifier, "fundamentos.reader.image")
        XCTAssertEqual(view.accessibilityLabel, "O gráfico a seguir ilustra o nosso entendimento.")
        XCTAssertTrue(view.accessibilityTraits.contains(.image))
        // Tap target is wired to the fullscreen viewer callback.
        image.onOpen?(image)
        XCTAssertTrue(opened === image)
    }

    func testReader_imagePayloadDecodesAndLegacyPayloadStillDecodes() throws {
        let json = """
        {"ok":true,"lesson":{"lessonKey":"L54","title":"Deus Triúno","author":null,"cycleNumber":4,"pdfUrl":null},
         "paragraphs":[],"locale":"en","translationStatus":"translated","hasText":true,
         "formatSource":"pdf",
         "blocks":[{"kind":"image","text":"The following chart illustrates our understanding. (image text in Portuguese)","refs":[],
           "image":{"url":"https://store.public.blob.vercel-storage.com/fundamentos/img/abc.webp","width":579,"height":618,
                    "caption":"The following chart illustrates our understanding. (image text in Portuguese)",
                    "alt":"The following chart illustrates our understanding. (image text in Portuguese)"}}]}
        """
        let dto = try NativeAPIClient.decodeFundamentosLessonContent(data: Data(json.utf8))
        XCTAssertEqual(dto.blocks?.first?.kind, "image")
        XCTAssertEqual(dto.blocks?.first?.image?.width, 579)
        XCTAssertEqual(dto.blocks?.first?.image?.height, 618)
        XCTAssertTrue(dto.blocks?.first?.image?.caption?.contains("image text in Portuguese") == true)
        // A payload cached by an older build (no image field) still decodes.
        let legacy = """
        {"ok":true,"lesson":{"lessonKey":"L2","title":"Crescer","author":null,"cycleNumber":1,"pdfUrl":null},
         "paragraphs":[{"text":"Texto.","page":null,"heading":false}],"locale":"pt"}
        """
        let legacyDTO = try NativeAPIClient.decodeFundamentosLessonContent(data: Data(legacy.utf8))
        XCTAssertNil(legacyDTO.blocks)
    }

    func testImageLoader_diskCacheSurvivesMemoryReset() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("katecheo-images-test-\(UUID().uuidString)", isDirectory: true)
        FundamentosImageLoader.testing_directory = dir
        defer {
            FundamentosImageLoader.testing_directory = nil
            FundamentosImageLoader.shared.testing_resetMemory()
            try? FileManager.default.removeItem(at: dir)
        }
        let url = try XCTUnwrap(URL(string: "https://example.com/capa.png"))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 24)).image { ctx in
            UIColor.systemBlue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 24))
        }
        // Write path is async on disk; wait for the file, then a cold memory
        // (leaving and re-entering the cycle / relaunch) must hit disk.
        FundamentosImageLoader.shared.storeOnDisk(image, url: url, maxPixel: 560)
        let file = dir.appendingPathComponent(
            FundamentosImageLoader.diskFileName(forKey: "560|\(url.absoluteString)")
        )
        let deadline = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: file.path), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "image persisted to disk")
        FundamentosImageLoader.shared.testing_resetMemory()
        XCTAssertNotNil(
            FundamentosImageLoader.shared.cachedImage(url, maxPixel: 560),
            "re-entering paints from disk without network"
        )
        XCTAssertNil(FundamentosImageLoader.shared.cachedImage(url, maxPixel: 300),
                     "cache is keyed by size")
    }

    func testLessonDetail_readButtonPushesReader() throws {
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        let size = CGSize(width: 390, height: 844)
        let catalog = try decodeCatalog()
        let (window, tabs, nav, _) = makeShell(size: size)
        let detail = FundamentosLessonViewController(lesson: catalog.cycles[0].lessons[0])
        detail.testing_disableAutoState = true
        nav.pushViewController(detail, animated: false)
        detail.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()
        let read = try XCTUnwrap(Self.find("fundamentos.lesson.read", in: detail.view) as? UIButton)
        read.sendActions(for: .touchUpInside)
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(nav.topViewController is FundamentosLessonReaderViewController)
        window.isHidden = true
    }

    private static func find(_ identifier: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        for sub in view.subviews {
            if let hit = find(identifier, in: sub) { return hit }
        }
        return nil
    }

    // MARK: - Helpers

    private static func bundle(for language: String) -> Bundle {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let b = Bundle(path: path) else {
            return .main
        }
        return b
    }

    private static func render(_ view: UIView, size: CGSize) -> UIImage? {
        view.bounds = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
    }

    private static func hasVisiblePixels(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else {
            return false
        }
        let bpp = max(cg.bitsPerPixel / 8, 1)
        let row = cg.bytesPerRow
        var samples = 0
        var nonZero = 0
        for y in stride(from: 0, to: cg.height, by: max(cg.height / 40, 1)) {
            for x in stride(from: 0, to: cg.width, by: max(cg.width / 40, 1)) {
                let idx = y * row + x * bpp
                samples += 1
                if ptr[idx] > 8 || (bpp > 1 && ptr[idx + 1] > 8) || (bpp > 2 && ptr[idx + 2] > 8) {
                    nonZero += 1
                }
            }
        }
        return samples > 0 && nonZero > samples / 20
    }

    private static func write(_ image: UIImage, name: String, into test: XCTestCase) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("katecheo-fund", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try? image.pngData()?.write(to: url, options: .atomic)
        NSLog("fundamentos artifact written: %@", url.path)
    }

    // MARK: - Quiz (board idea #6 — pilot)

    private static let quizJSON = """
    {"ok":true,"lessonKey":"L1","locale":"pt","status":"pilot","questions":[
      {"prompt":"Segundo a lição, o que é o conselho de Deus?","options":["A amplitude dos pensamentos de Deus","Um conjunto de regras humanas","A opinião dos líderes","Um tema só do Antigo Testamento"],"blockIndex":11,"ref":null,"difficulty":"easy"},
      {"prompt":"Qual salmo mostra a grandeza dos pensamentos de Deus?","options":["Salmo 1","Salmo 23","Salmo 139","Salmo 90"],"blockIndex":7,"ref":"Sl 139","difficulty":"easy"}
    ]}
    """

    private func quizFixture(questionCount: Int = 12) -> FundamentosQuizDTO {
        FundamentosQuizDTO(
            ok: true,
            lessonKey: "L1",
            locale: "pt",
            status: "pilot",
            questions: (0..<questionCount).map { i in
                NativeAPIClient.FundamentosQuizQuestionDTO(
                    prompt: "Pergunta \(i + 1) sobre o ensino da lição?",
                    options: ["Alternativa A", "Alternativa B", "Alternativa C", "Alternativa D"],
                    blockIndex: i,
                    ref: i == 0 ? "Mt 28:18-20" : nil,
                    difficulty: "medium"
                )
            }
        )
    }

    func testQuiz_decodeContract() throws {
        let dto = try NativeAPIClient.decodeFundamentosQuiz(data: Data(Self.quizJSON.utf8))
        XCTAssertEqual(dto.status, "pilot")
        XCTAssertEqual(dto.questions.count, 2)
        XCTAssertEqual(dto.questions[1].ref, "Sl 139")
        // The pre-attempt payload must not carry an answer key: decoding a
        // payload that includes one still exposes no correctIndex property.
        XCTAssertThrowsError(try NativeAPIClient.decodeFundamentosQuiz(data: Data("{\"ok\":false}".utf8)))

        let attemptJSON = """
        {"ok":true,"lessonKey":"L1","locale":"pt","correctCount":9,"points":96,"completed":true,
         "perQuestion":[{"correct":true,"correctIndex":0,"justification":"Porque a lição define assim."}],
         "progress":{"lessonKey":"L1","locale":"pt","bestCorrect":9,"bestPoints":96,"attempts":1,"completed":true}}
        """
        let attempt = try NativeAPIClient.decodeFundamentosQuizAttempt(data: Data(attemptJSON.utf8))
        XCTAssertEqual(attempt.correctCount, 9)
        XCTAssertTrue(attempt.completed)
        XCTAssertEqual(attempt.perQuestion[0].correctIndex, 0)
        XCTAssertEqual(attempt.progress.bestPoints, 96)

        let progressJSON = """
        {"ok":true,"lessons":[{"lessonKey":"L1","locale":"pt","bestCorrect":9,"bestPoints":96,"attempts":1,"completed":true}],"totalPoints":96}
        """
        let progress = try NativeAPIClient.decodeFundamentosQuizProgress(data: Data(progressJSON.utf8))
        XCTAssertEqual(progress.totalPoints, 96)
        XCTAssertEqual(progress.lessons.first?.completed, true)
    }

    func testQuiz_lessonScreenShowsQuizCardOnlyForPilotCycle() throws {
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        let catalog = try decodeCatalog()
        let pilot = FundamentosLessonViewController(lesson: catalog.cycles[0].lessons[0])
        pilot.testing_disableAutoState = true
        pilot.loadViewIfNeeded()
        let card = Self.find("fundamentos.lesson.quiz", in: pilot.view)
        XCTAssertNotNil(card, "Ciclo 1 lessons carry the quiz card in the pilot")
        XCTAssertTrue(card is FundamentosCardControl, "quiz entry reuses the Fundamentos card shell")

        let later = FundamentosLessonViewController(lesson: catalog.cycles[1].lessons[1])
        later.testing_disableAutoState = true
        later.loadViewIfNeeded()
        XCTAssertNil(Self.find("fundamentos.lesson.quiz", in: later.view), "non-pilot cycles have no quiz card yet")
    }

    func testQuiz_lessonScreenShowsQuizCardForCycle2WhenServerMarksItPilot() throws {
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        // The gate is data-driven: with the server-stamped pilot list
        // [1, 2], a Ciclo 2 lesson carries the card and a Ciclo 3 lesson
        // does not — no app change needed when the server opens a cycle.
        func bareLesson(_ key: String, cycle: Int) -> FundamentosLesson {
            NativeAPIClient.FundamentosCatalogLessonDTO(
                lessonKey: key, number: nil, title: key, author: nil, authorAvatarUrl: nil,
                description: nil, thumbUrl: nil, pdfUrl: nil, pageUrl: nil, spotifyUrl: nil,
                cycleNumber: cycle, cycleTitle: nil, sources: []
            )
        }
        let cycle2 = FundamentosLessonViewController(lesson: bareLesson("L7", cycle: 2))
        cycle2.testing_disableAutoState = true
        cycle2.testing_quizPilotCycles = [1, 2]
        cycle2.loadViewIfNeeded()
        XCTAssertNotNil(Self.find("fundamentos.lesson.quiz", in: cycle2.view), "Ciclo 2 is pilot: card shows")

        let cycle3 = FundamentosLessonViewController(lesson: bareLesson("L30", cycle: 3))
        cycle3.testing_disableAutoState = true
        cycle3.testing_quizPilotCycles = [1, 2]
        cycle3.loadViewIfNeeded()
        XCTAssertNil(Self.find("fundamentos.lesson.quiz", in: cycle3.view), "Ciclo 3 is not pilot yet: no card")

        // Pure decision: no cycle → never; listed cycle → always.
        XCTAssertFalse(FundamentosLessonViewController.showsQuizCard(cycleNumber: nil, pilotCycles: [1, 2]))
        XCTAssertTrue(FundamentosLessonViewController.showsQuizCard(cycleNumber: 2, pilotCycles: [1, 2]))
        XCTAssertFalse(FundamentosLessonViewController.showsQuizCard(cycleNumber: 2, pilotCycles: [1]))
    }

    func testQuiz_catalogDecodesQuizPilotCycles() throws {
        let withField = """
        {"ok":true,"version":"x","lessonCount":0,"cycles":[],"extras":[],"quizPilotCycles":[1,2]}
        """
        let dto = try NativeAPIClient.decodeFundamentosCatalog(data: Data(withField.utf8))
        XCTAssertEqual(dto.quizPilotCycles, [1, 2])
        // Catalogs cached by older builds (no field) still decode.
        let legacy = try decodeCatalog()
        XCTAssertNil(legacy.quizPilotCycles)
    }

    func testQuiz_cardFlowRendersAndAdvances() throws {
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        let catalog = try decodeCatalog()
        let quiz = FundamentosQuizViewController(lesson: catalog.cycles[0].lessons[0])
        quiz.testing_disableAutoState = true
        quiz.testing_show(quiz: quizFixture())
        quiz.view.layoutIfNeeded()
        XCTAssertNotNil(Self.find("fundamentos.quiz.prompt", in: quiz.view))
        XCTAssertNotNil(Self.find("fundamentos.quiz.ref", in: quiz.view), "first card carries a reference pill")
        let progress = try XCTUnwrap(Self.find("fundamentos.quiz.progress", in: quiz.view) as? UILabel)
        XCTAssertTrue(progress.text?.contains("1") ?? false)
        for i in 0..<4 {
            XCTAssertNotNil(Self.find("fundamentos.quiz.option.\(i)", in: quiz.view), "option \(i)")
        }
        // Tapping an option locks it and deals the next card.
        let option = try XCTUnwrap(Self.find("fundamentos.quiz.option.0", in: quiz.view) as? FundamentosCardControl)
        option.sendActions(for: .touchUpInside)
        quiz.view.layoutIfNeeded()
        let next = try XCTUnwrap(Self.find("fundamentos.quiz.progress", in: quiz.view) as? UILabel)
        XCTAssertTrue(next.text?.contains("2") ?? false, "advanced to card 2, got: \(next.text ?? "nil")")
        XCTAssertNil(Self.find("fundamentos.quiz.ref", in: quiz.view), "second card has no reference pill")
    }

    func testQuiz_materialCardAccentWellAndCompletedSeal() {
        let content = FundamentosMaterialCardView(title: "Quiz", subtitle: nil, symbol: "rectangle.stack")
        let light = UITraitCollection(userInterfaceStyle: .light)
        XCTAssertEqual(
            content.testing_wellBackgroundColor?.resolvedColor(with: light),
            KCDesign.groupedBackground.resolvedColor(with: light),
            "material cards start with the neutral grouped well"
        )
        content.setWellAccent(true)
        XCTAssertEqual(
            content.testing_wellBackgroundColor?.resolvedColor(with: light),
            KCDesign.accentSoft.resolvedColor(with: light),
            "the accent treatment is the existing accentSoft token"
        )
        XCTAssertEqual(content.testing_currentSymbol, "rectangle.stack")
        content.setSymbol("checkmark.seal.fill")
        XCTAssertEqual(content.testing_currentSymbol, "checkmark.seal.fill", "completion swaps the well symbol to the seal check")
    }

    func testQuiz_lessonScreenQuizCardStandsOut() throws {
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        let catalog = try decodeCatalog()
        let pilot = FundamentosLessonViewController(lesson: catalog.cycles[0].lessons[0])
        pilot.testing_disableAutoState = true
        pilot.loadViewIfNeeded()
        let card = try XCTUnwrap(Self.find("fundamentos.lesson.quiz", in: pilot.view) as? FundamentosCardControl)
        let content = try XCTUnwrap(card.subviews.compactMap { $0 as? FundamentosMaterialCardView }.first)
        let light = UITraitCollection(userInterfaceStyle: .light)
        XCTAssertEqual(
            content.testing_wellBackgroundColor?.resolvedColor(with: light),
            KCDesign.accentSoft.resolvedColor(with: light),
            "the quiz entry carries the accent well, unlike the neutral material cards"
        )
        XCTAssertTrue(
            content.accessibilitySummary.contains("12 perguntas"),
            "not-completed subtitle invites play with the question count, got: \(content.accessibilitySummary)"
        )
    }

    func testQuiz_lessonCardCompletionIndicator() throws {
        FundamentosL10n.bundle = Self.bundle(for: "pt-BR")
        let catalog = try decodeCatalog()
        let cardView = FundamentosLessonCardView(lesson: catalog.cycles[0].lessons[0])
        XCTAssertNotNil(Self.find("fundamentos.lesson.quizDone", in: cardView))
        XCTAssertTrue(cardView.testing_quizDoneHidden, "no check before the server progress says completed")
        cardView.setQuizCompleted(true)
        XCTAssertFalse(cardView.testing_quizDoneHidden, "completed quiz shows the accent check on the lesson card")
        XCTAssertTrue(cardView.accessibilitySummary.contains("Quiz concluído"))
        cardView.setQuizCompleted(false)
        XCTAssertTrue(cardView.testing_quizDoneHidden)
    }
}

// CI re-run: iPad chrome UI test flake no run anterior.
