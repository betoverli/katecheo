import XCTest
@testable import Katecheo

/// Regression: after background snapshots / Bible-app return, title + speaker header colors
/// must re-resolve for the live `userInterfaceStyle` (never keep a once-resolved CGColor).
@MainActor
final class NativeNoteEditorTitleAppearanceTests: XCTestCase {
    private var editor: NativeNoteEditorView!
    private var hostWindow: UIWindow?
    private let speakers = [
        NativeAPIClient.SpeakerDTO(
            id: "sp1",
            name: "João Bium",
            color: "#C4A574",
            updatedAt: "2026-01-01T00:00:00Z"
        ),
    ]

    override func setUp() async throws {
        try await super.setUp()
        editor = NativeNoteEditorView(frame: CGRect(x: 0, y: 0, width: 390, height: 720))
        let host = UIViewController()
        host.view.backgroundColor = KCDesign.canvas
        host.view.addSubview(editor)
        editor.frame = host.view.bounds
        editor.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        hostWindow = window
        editor.testing_prepare(size: CGSize(width: 390, height: 720))
    }

    override func tearDown() async throws {
        AppAppearance.setTheme("system")
        hostWindow?.isHidden = true
        hostWindow = nil
        editor = nil
        try await super.tearDown()
    }

    private func noteWithTitleAndSpeaker() -> NativeAPIClient.NoteDocument {
        var note = NativeAPIClient.emptyNote(id: "note-title-appearance")
        note.title = "Encontro Inglaterra"
        note.body.blocks = [
            NativeAPIClient.LineBlock(
                id: "sec1",
                type: "speakerSection",
                spans: nil,
                speakerId: "sp1",
                title: "João Bium",
                collapsed: nil,
                checked: nil,
                blocks: [
                    NativeAPIClient.LineBlock(
                        id: "body1",
                        type: "paragraph",
                        spans: [.init(type: "text", text: "nota", marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)],
                        speakerId: nil,
                        title: nil,
                        collapsed: nil,
                        checked: nil,
                        blocks: nil
                    ),
                ]
            ),
        ]
        return note
    }

    private func luma(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    func testTitleColor_resolvesCorrectlyWhenUserInterfaceStyleToggles() {
        let note = noteWithTitleAndSpeaker()
        hostWindow?.overrideUserInterfaceStyle = .light
        editor.overrideUserInterfaceStyle = .light
        editor.pushNote(note, speakers: speakers)
        editor.testing_refreshAppearanceForCurrentTraits()

        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        guard let lightTitle = editor.testing_titleForegroundColor(traits: lightTraits) else {
            return XCTFail("missing title foreground in light")
        }
        let lightLuma = luma(lightTitle)
        XCTAssertLessThan(lightLuma, 0.45, "light mode title must resolve dark (luma=\(lightLuma))")

        // Simulate the background snapshot flip to dark, then return.
        hostWindow?.overrideUserInterfaceStyle = .dark
        editor.overrideUserInterfaceStyle = .dark
        editor.testing_refreshAppearanceForCurrentTraits()

        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        guard let darkTitle = editor.testing_titleForegroundColor(traits: darkTraits) else {
            return XCTFail("missing title foreground in dark")
        }
        let darkLuma = luma(darkTitle)
        XCTAssertGreaterThan(darkLuma, 0.55, "dark mode title must resolve light (luma=\(darkLuma))")
        XCTAssertGreaterThan(darkLuma - lightLuma, 0.2, "title contrast must flip with style")

        // Return to light (Bible-app round-trip) — must not keep the dark-resolved color.
        hostWindow?.overrideUserInterfaceStyle = .light
        editor.overrideUserInterfaceStyle = .light
        editor.testing_refreshAppearanceForCurrentTraits()

        guard let restored = editor.testing_titleForegroundColor(traits: lightTraits) else {
            return XCTFail("missing title foreground after restore")
        }
        let restoredLuma = luma(restored)
        XCTAssertLessThan(restoredLuma, 0.45, "after returning to light, title must be dark again (luma=\(restoredLuma))")

        // Speaker header bake must also follow the final light style.
        guard let headerRange = SpeakerSectionEditing.findSpeakerHeaderRange(in: editor.testing_textStorage()),
              let header = editor.testing_headerAttachment(at: headerRange.location),
              let headerLuma = header.testing_namePixelLuminance()
        else {
            return XCTFail("missing speaker header after style restore")
        }
        XCTAssertEqual(header.renderedInterfaceStyle, .light)
        XCTAssertLessThan(headerLuma, 0.45, "speaker header name must be readable on light canvas (luma=\(headerLuma))")
    }

    /// Inserting a speaker while already in dark mode must bake a light name immediately
    /// (not wait for leave/reopen → pushNote refresh).
    func testInsertSpeaker_inDarkMode_bakesLightNameImmediately() {
        // Real device path: system Appearance + Dark override on the window/view hierarchy
        // (not AppAppearance.setTheme("dark") — that would hide trait-propagation bugs).
        AppAppearance.setTheme("system")
        let host = hostWindow?.rootViewController
        hostWindow?.overrideUserInterfaceStyle = .dark
        host?.overrideUserInterfaceStyle = .dark
        editor.overrideUserInterfaceStyle = .dark
        hostWindow?.layoutIfNeeded()
        editor.layoutIfNeeded()

        XCTAssertEqual(
            editor.testing_effectiveUserInterfaceStyle(),
            .dark,
            "precondition: editor must resolve Dark from the window/view hierarchy"
        )

        var blank = NativeAPIClient.emptyNote(id: "note-insert-dark-speaker")
        blank.title = "Culto"
        blank.body.blocks = [
            NativeAPIClient.LineBlock(
                id: "p1",
                type: "paragraph",
                spans: [],
                speakerId: nil,
                title: nil,
                collapsed: nil,
                checked: nil,
                blocks: nil
            ),
        ]
        editor.pushNote(blank, speakers: speakers)
        editor.testing_refreshAppearanceForCurrentTraits()

        let storage = editor.testing_textStorage()
        editor.testing_setSelectedRange(NSRange(location: storage.length, length: 0))
        editor.insertSpeakerSection(speakerId: "sp1", name: "João Bium")

        guard let headerRange = SpeakerSectionEditing.findSpeakerHeaderRange(in: editor.testing_textStorage()),
              let header = editor.testing_headerAttachment(at: headerRange.location),
              let luma = header.testing_namePixelLuminance()
        else {
            return XCTFail("missing speaker header right after insert")
        }
        XCTAssertEqual(header.renderedInterfaceStyle, .dark)
        XCTAssertGreaterThan(luma, 0.55, "inserted speaker name must be light in dark mode (luma=\(luma))")
    }

    /// Format toolbar must stay hidden for the title field even after deleting all title text.
    func testFormattingToolbar_hiddenForTitleEvenAfterClearing() {
        var note = NativeAPIClient.emptyNote(id: "note-title-toolbar")
        note.title = ""
        note.body.blocks = [
            NativeAPIClient.LineBlock(
                id: "p1",
                type: "paragraph",
                spans: [.init(type: "text", text: "corpo", marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)],
                speakerId: nil,
                title: nil,
                collapsed: nil,
                checked: nil,
                blocks: nil
            ),
        ]
        editor.pushNote(note, speakers: speakers)
        XCTAssertTrue(editor.testing_becomeFirstResponder())

        editor.testing_setSelectedRange(NSRange(location: 0, length: 0))
        // Selection change refreshes chrome — title must never show the format bar.
        XCTAssertFalse(
            editor.testing_isFormattingToolbarVisible(),
            "empty title on focus must hide the formatting toolbar"
        )

        editor.testing_insertText("Culto")
        XCTAssertFalse(
            editor.testing_isFormattingToolbarVisible(),
            "typed title must keep the formatting toolbar hidden"
        )

        // Delete every title character (including any ZWSP seed).
        for _ in 0..<12 {
            let storage = editor.testing_textStorage()
            let titlePara = (storage.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
            let terminator: Int = {
                guard titlePara.length > 0 else { return 0 }
                let last = (storage.string as NSString).substring(
                    with: NSRange(location: NSMaxRange(titlePara) - 1, length: 1)
                )
                return (last == "\n" || last == "\r") ? 1 : 0
            }()
            let contentLen = titlePara.length - terminator
            guard contentLen > 0 else { break }
            editor.testing_setSelectedRange(NSRange(location: contentLen, length: 0))
            editor.testing_deleteBackward()
        }

        XCTAssertTrue(editor.testing_titlePlaceholderVisible())
        XCTAssertFalse(
            editor.testing_isFormattingToolbarVisible(),
            "cleared title must still hide the formatting toolbar"
        )

        // Body still shows the toolbar.
        let storage = editor.testing_textStorage()
        editor.testing_setSelectedRange(NSRange(location: storage.length, length: 0))
        XCTAssertTrue(
            editor.testing_isFormattingToolbarVisible(),
            "body caret must still show the formatting toolbar"
        )
    }

    /// Live light→dark flip (window style only — no manual refresh, no note switch):
    /// body ink must already resolve light for the text view's current traits.
    func testBodyInk_followsLiveUserInterfaceStyleWithoutReload() throws {
        var note = NativeAPIClient.emptyNote(id: "note-live-ink")
        note.title = "Título"
        note.body.blocks = [
            NativeAPIClient.LineBlock(
                id: "p1",
                type: "paragraph",
                spans: [.init(type: "text", text: "Corpo da nota", marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)],
                speakerId: nil, title: nil, collapsed: nil, checked: nil, blocks: nil
            ),
        ]
        hostWindow?.overrideUserInterfaceStyle = .light
        editor.pushNote(note, speakers: [])
        let storage = editor.testing_textView.textStorage
        let bodyIndex = (storage.string as NSString).range(of: "Corpo").location
        XCTAssertNotEqual(bodyIndex, NSNotFound)

        func bodyLuma() throws -> CGFloat {
            let fg = try XCTUnwrap(storage.attribute(.foregroundColor, at: bodyIndex, effectiveRange: nil) as? UIColor)
            return luma(fg.resolvedColor(with: editor.testing_textView.traitCollection))
        }
        XCTAssertLessThan(try bodyLuma(), 0.45, "light mode body ink must be dark")

        // Trait flip only (as the system / app theme does) — no refresh call, no note reload.
        hostWindow?.overrideUserInterfaceStyle = .dark
        editor.overrideUserInterfaceStyle = .dark
        editor.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertGreaterThan(try bodyLuma(), 0.55, "dark mode body ink must be light immediately (no note switch)")

        hostWindow?.overrideUserInterfaceStyle = .light
        editor.overrideUserInterfaceStyle = .light
        editor.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let backToLight = try bodyLuma()
        XCTAssertLessThan(backToLight, 0.45, "back to light must be dark again (luma=\(backToLight))")
    }

    /// "Light notes" toggled while a note is open (app Dark): the open editor must flip
    /// light immediately — background, text view, ink — and back to dark when switched off.
    func testLightNotesSetting_appliesLiveToOpenNote() throws {
        let key = AppAppearance.keepEditorLightKey
        let previous = UserDefaults.standard.object(forKey: key)
        defer {
            if let previous { UserDefaults.standard.set(previous, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        AppAppearance.keepEditorInLightMode = false

        var note = NativeAPIClient.emptyNote(id: "note-live-light-setting")
        note.title = "Título"
        note.body.blocks = [
            NativeAPIClient.LineBlock(
                id: "p1", type: "paragraph",
                spans: [.init(type: "text", text: "Corpo da nota", marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)],
                speakerId: nil, title: nil, collapsed: nil, checked: nil, blocks: nil
            ),
        ]
        let detail = NoteDetailViewController(noteId: note.id, initial: note)
        let nav = UINavigationController(rootViewController: detail)
        // Mirror `AppAppearance.apply`: the app theme is an override on the window AND its
        // root VC (the tab controller in the app) — the note's nav sits below that root.
        let root = UIViewController()
        root.overrideUserInterfaceStyle = .dark
        root.addChild(nav)
        nav.view.frame = root.view.bounds
        nav.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.view.addSubview(nav.view)
        nav.didMove(toParent: root)
        // Scene-attached window (like the real app) so the app-level Dark override propagates.
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 820, height: 1000)
        } else {
            window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 1000))
        }
        window.overrideUserInterfaceStyle = .dark // app is Dark
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        detail.loadViewIfNeeded()
        detail.view.layoutIfNeeded()
        let editor = detail.testing_editor
        let textView = editor.testing_textView
        let storage = textView.textStorage
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try XCTSkipUnless(
            textView.traitCollection.userInterfaceStyle == .dark,
            "host has no window scene to propagate the app-level Dark override (covered by the screenshot tests)"
        )
        let bodyIndex = (storage.string as NSString).range(of: "Corpo").location
        XCTAssertNotEqual(bodyIndex, NSNotFound)

        func snapshot() throws -> (style: UIUserInterfaceStyle, inkLuma: CGFloat, canvasLuma: CGFloat, tvCanvasLuma: CGFloat) {
            let fg = try XCTUnwrap(storage.attribute(.foregroundColor, at: bodyIndex, effectiveRange: nil) as? UIColor)
            let tv = textView.traitCollection
            return (
                tv.userInterfaceStyle,
                luma(fg.resolvedColor(with: tv)),
                luma(try XCTUnwrap(editor.backgroundColor).resolvedColor(with: editor.traitCollection)),
                luma(try XCTUnwrap(textView.backgroundColor).resolvedColor(with: tv))
            )
        }

        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let baselineInset = textView.textContainerInset
        func assertMarginsUnchanged(_ context: String) {
            let inset = textView.textContainerInset
            XCTAssertEqual(inset.left, inset.right, accuracy: 0.01, "\(context): margins equal")
            XCTAssertEqual(inset.left, baselineInset.left, accuracy: 0.01, "\(context): margin unchanged by appearance")
        }
        let dark = try snapshot()
        XCTAssertEqual(dark.style, .dark, "baseline: app Dark, setting off")
        XCTAssertGreaterThan(dark.inkLuma, 0.55, "baseline dark ink is light")
        XCTAssertLessThan(dark.canvasLuma, 0.3, "baseline dark canvas")

        // Toggle ON while the note is open — no navigation, no reopen.
        AppAppearance.setKeepEditorInLightMode(true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let light = try snapshot()
        XCTAssertEqual(light.style, .light, "open editor must go Light immediately")
        XCTAssertLessThan(light.inkLuma, 0.45, "ink must be dark on the light note")
        XCTAssertGreaterThan(light.canvasLuma, 0.7, "editor background must be light")
        XCTAssertGreaterThan(light.tvCanvasLuma, 0.7, "text view background must be light")
        XCTAssertEqual(detail.view.traitCollection.userInterfaceStyle, .light, "note view follows the override")
        assertMarginsUnchanged("after toggling light notes ON")

        // Toggle OFF — back to the app's Dark, again live.
        AppAppearance.setKeepEditorInLightMode(false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        let back = try snapshot()
        XCTAssertEqual(back.style, .dark, "clearing the setting returns the open note to Dark")
        XCTAssertGreaterThan(back.inkLuma, 0.55)
        XCTAssertLessThan(back.canvasLuma, 0.3)
        assertMarginsUnchanged("after toggling light notes OFF")
    }

    /// Margins are a pure function of the editor's own width: equal left/right and stable
    /// across widths (columns shown/hidden, Split View, rotation, resize) and repeated
    /// light/dark flips — in both directions.
    func testEditorMargins_equalAndStableAcrossWidthsAndAppearanceFlips() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1400, height: 900))
        let host = UIViewController()
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let editor = NativeNoteEditorView(frame: CGRect(x: 0, y: 0, width: 805, height: 800))
        host.view.addSubview(editor)
        var note = NativeAPIClient.emptyNote(id: "margins")
        note.title = "Título"
        editor.pushNote(note, speakers: [])
        editor.applyPadReadingInsets(true)

        func assertMargins(width: CGFloat, _ context: String) {
            let inset = editor.testing_textView.textContainerInset
            XCTAssertEqual(inset.left, inset.right, accuracy: 0.01, "\(context): left == right")
            XCTAssertEqual(
                inset.left, PadChrome.editorHorizontalInset(forWidth: width), accuracy: 0.5,
                "\(context): margin comes from the editor width only"
            )
        }

        // Widths: Slide Over-ish, half split, list+note, full width, wide, back to narrow.
        for width in [507, 678, 805, 1024, 1180, 1366, 805, 507, 1180] as [CGFloat] {
            editor.frame = CGRect(x: 0, y: 0, width: width, height: 800)
            editor.setNeedsLayout()
            editor.layoutIfNeeded()
            assertMargins(width: width, "width \(width)")
            // Several appearance flips at this width must not move the margins.
            for style in [UIUserInterfaceStyle.dark, .light, .dark, .light] {
                editor.overrideUserInterfaceStyle = style
                editor.layoutIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                editor.layoutIfNeeded()
                assertMargins(width: width, "width \(width) \(style == .dark ? "dark" : "light")")
            }
        }
    }
}
