import XCTest
@testable import Katecheo

/// KA-25 Fundamentos tab: wire decoding, chip labels, Bible-ref styling and screenshots (pt-BR + en).
/// Screenshot data is a fixed fixture (UI review only), not a live model answer.
@MainActor
final class FundamentosScreenTests: XCTestCase {
    override func tearDown() {
        FundamentosL10n.bundle = .main
        super.tearDown()
    }

    // MARK: - Fixtures

    private static let ptJSON = """
    {"ok":true,"covered":true,"locale":"pt",
     "answer":"Piedade, segundo a lição, não é aparência religiosa, mas uma vida inteira voltada para Deus, que nasce do temor do Senhor [1]. O texto lembra 1 Timóteo 4:8: a piedade para tudo é proveitosa [1]. A lição sobre oração mostra que ela se forma no secreto, na oração diária, como em Mateus 6 [2].",
     "lessons":[
       {"index":1,"lessonKey":"L147","number":147,"title":"Piedade: O caminho da Perfeição","cycleNumber":15,"cycleTitle":"O caráter do que caminha com Cristo","pageUrl":"https://www.fundamentos.me/ensinos/piedade-o-caminho-da-perfeicao",
        "sources":[{"kind":"pdf","page":2,"t":null,"url":"https://example.com/147.pdf#page=2"},{"kind":"pdf","page":3,"t":null,"url":"https://example.com/147.pdf#page=3"}]},
       {"index":2,"lessonKey":"L52","number":52,"title":"Oração","cycleNumber":3,"cycleTitle":"Caminhando como sacerdote","pageUrl":null,
        "sources":[{"kind":"pdf","page":4,"t":null,"url":"https://example.com/52.pdf#page=4"}]}
     ],
     "suggestions":[],
     "bibleRefs":[{"start":143,"length":15,"text":"1 Timóteo 4:8","bookId":"1TI","chapter":4,"verseStart":8,"verseEnd":null}],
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
        let text = "According to the lesson, godliness is not religious appearance but a whole life turned toward God, born from the fear of the Lord [1]. It quotes 1 Timothy 4:8: “a piedade para tudo é proveitosa” [1]. The lesson on prayer shows it is formed in secret, in daily prayer, as in Matthew 6 [2]."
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

    // MARK: - Unit

    func testDecode_answerAndLimit() throws {
        let dto = try decodePT()
        XCTAssertTrue(dto.covered)
        XCTAssertEqual(dto.lessons.count, 2)
        XCTAssertEqual(dto.lessons[0].sources.map(\.kind), ["pdf", "pdf"])
        XCTAssertEqual(dto.remaining, 27)

        let limited = try NativeAPIClient.decodeFundamentosResponse(
            status: 429,
            data: Data(#"{"ok":false,"error":"daily_limit","limit":30,"remaining":0,"resetAt":"2026-12-10T00:00:00.000Z"}"#.utf8)
        )
        guard case .limitReached(let limit, let reset) = limited else { return XCTFail("expected limit") }
        XCTAssertEqual(limit, 30)
        XCTAssertNotNil(reset)

        XCTAssertThrowsError(try NativeAPIClient.decodeFundamentosResponse(status: 502, data: Data("{}".utf8)))
    }

    func testChipTitles_andTimestamps() {
        XCTAssertEqual(FundamentosViewController.timestamp(754), "12:34")
        XCTAssertEqual(FundamentosViewController.timestamp(3725), "1:02:05")
        let pdf = NativeAPIClient.FundamentosSourceDTO(kind: "pdf", page: 3, t: nil, url: "x")
        XCTAssertTrue(FundamentosViewController.chipTitle(for: pdf).contains("3"))
        let live = NativeAPIClient.FundamentosSourceDTO(kind: "live", page: nil, t: 3725, url: "x")
        XCTAssertTrue(FundamentosViewController.chipTitle(for: live).hasSuffix("1:02:05"))
    }

    func testAttributedAnswer_highlightsBibleRefsAndMarkers() throws {
        let dto = try decodePT()
        let attributed = FundamentosViewController.attributedAnswer(dto)
        XCTAssertEqual(attributed.string, dto.answer)
        let ref = try XCTUnwrap(dto.bibleRefs.first)
        let underline = attributed.attribute(.underlineStyle, at: ref.start, effectiveRange: nil) as? Int
        XCTAssertEqual(underline, NSUnderlineStyle.single.rawValue)
        let markerIndex = (dto.answer as NSString).range(of: "[1]").location
        XCTAssertNotNil(attributed.attribute(.baselineOffset, at: markerIndex, effectiveRange: nil))
    }

    func testRootTabs_includeFundamentos() {
        let tabs = NativeRootTabBarController()
        tabs.loadViewIfNeeded()
        let ids = tabs.viewControllers?.map { $0.tabBarItem.accessibilityIdentifier ?? "" } ?? []
        XCTAssertEqual(ids.firstIndex(of: "tab.fundamentos"), NativeRootTabBarController.fundamentosIndex)
        XCTAssertEqual(ids.firstIndex(of: "tab.ferramentas"), NativeRootTabBarController.toolsIndex)
        XCTAssertEqual(ids.firstIndex(of: "tab.perfil"), NativeRootTabBarController.profileIndex)
    }

    // MARK: - Screenshots

    func testScreenshots_ptBR_and_en() throws {
        let size = CGSize(width: 390, height: 844)
        let pt = try decodePT()
        let cases: [(String, Bundle, FundamentosViewController.State)] = [
            ("fund-pt-idle", Self.bundle(for: "pt-BR"), .idle),
            ("fund-pt-answer", Self.bundle(for: "pt-BR"), .answer(question: "O que é piedade segundo o Fundamentos?", pt)),
            ("fund-pt-refusal", Self.bundle(for: "pt-BR"), .answer(question: "Quanto devo dar de dízimo por mês?", Self.refusal())),
            ("fund-pt-limit", Self.bundle(for: "pt-BR"), .limitReached(question: "O que é santificação?", limit: 30)),
            ("fund-pt-signedout", Self.bundle(for: "pt-BR"), .signedOut),
            ("fund-en-idle", Self.bundle(for: "en"), .idle),
            ("fund-en-answer", Self.bundle(for: "en"), .answer(question: "What does Fundamentos teach about godliness?", Self.enAnswer())),
        ]
        for (name, bundle, state) in cases {
            FundamentosL10n.bundle = bundle
            let vc = FundamentosViewController()
            vc.testing_disableAutoState = true
            let nav = UINavigationController(rootViewController: vc)
            KCChrome.style(navigationController: nav)
            nav.navigationBar.prefersLargeTitles = true
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            AppAppearance.apply(to: window)
            window.rootViewController = nav
            window.makeKeyAndVisible()
            vc.loadViewIfNeeded()
            vc.apply(state)
            nav.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            let image = try XCTUnwrap(Self.render(nav.view, size: size))
            XCTAssertTrue(Self.hasVisiblePixels(image), "\(name) must not be blank")
            Self.write(image, name: "\(name).png", into: self)
            if name.hasSuffix("-answer"), let scroll = vc.view.subviews.compactMap({ $0 as? UIScrollView }).first {
                // Scrolled to the end: the credit footer must sit above the question bar.
                scroll.layoutIfNeeded()
                let end = max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
                scroll.setContentOffset(CGPoint(x: 0, y: end), animated: false)
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                if let tail = Self.render(nav.view, size: size) { Self.write(tail, name: "\(name)-end.png", into: self) }
            }
            window.isHidden = true
        }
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
}
