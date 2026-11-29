import XCTest
@testable import Katecheo

/// Light notes (app Dark + "keep notes light"): the note, its nav bar and its pills must be
/// Light from the first moment of the push to the last frame of the pop. These tests assert
/// the override at `willMove` / `viewWillAppear` / `viewWillDisappear` (the hooks where it was
/// previously applied late and cleared early) and mid-transition.
@MainActor
final class NoteTransitionLightTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        AppAppearance.setKeepEditorInLightMode(false)
        AppAppearance.setTheme("system")
        // Popping a note flushes it through `persist()` asynchronously — let that land, then
        // wipe the cache so later suites (row 0 of Caderno) never see this suite's notes.
        spin(0.5)
        LocalNoteCache.saveNotes([])
        try await super.tearDown()
    }

    private struct Sample {
        let phase: String
        let detail: UIUserInterfaceStyle
        let editor: UIUserInterfaceStyle
        let navBar: UIUserInterfaceStyle
        let nav: UIUserInterfaceStyle
    }

    private func luma(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private func makeNote(_ id: String) -> NativeAPIClient.NoteDocument {
        var note = NativeAPIClient.emptyNote(id: id)
        note.title = "Título"
        note.body.blocks = [
            NativeAPIClient.LineBlock(
                id: "p1", type: "paragraph",
                spans: [.init(type: "text", text: "Corpo da nota", marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)],
                speakerId: nil, title: nil, collapsed: nil, checked: nil, blocks: nil
            ),
        ]
        return note
    }

    /// App-Dark host: scene window + root nav with Dark override, a Dark list underneath.
    private func makeHost() -> (nav: UINavigationController, list: UIViewController) {
        AppAppearance.setTheme("dark")
        let list = UIViewController()
        list.view.backgroundColor = KCDesign.screenBackground
        let nav = UINavigationController(rootViewController: list)
        KCChrome.style(navigationController: nav)
        nav.overrideUserInterfaceStyle = .dark
        let size = CGSize(width: 390, height: 844)
        let w: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            w = UIWindow(windowScene: scene)
            w.frame = CGRect(origin: .zero, size: size)
        } else {
            w = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        w.overrideUserInterfaceStyle = .dark
        w.rootViewController = nav
        w.makeKeyAndVisible()
        window = w
        return (nav, list)
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Appearance callbacks can land a runloop turn after the push/pop call returns.
    private func waitUntil(_ timeout: TimeInterval = 2, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { spin(0.01) }
    }

    func testLightNotes_noteStaysLight_listAndBarStayDark_pushAndPop() throws {
        AppAppearance.setKeepEditorInLightMode(true)
        let (nav, list) = makeHost()
        spin(0.2)
        let darkPropagated = list.view.traitCollection.userInterfaceStyle == .dark
        let barBg = nav.navigationBar.standardAppearance.backgroundColor
        let navBgBefore = nav.view.backgroundColor

        let seed = makeNote("note-transition-light")
        LocalNoteCache.saveNotes([seed]) // on disk already: popping must not restamp/rewrite it
        let detail = NoteDetailViewController(noteId: seed.id, initial: seed)
        XCTAssertEqual(detail.overrideUserInterfaceStyle, .light, "override is set in init — before the push")

        var samples: [Sample] = []
        detail.testing_lifecycleProbe = { [unowned detail, unowned nav] phase in
            samples.append(Sample(
                phase: phase,
                detail: detail.overrideUserInterfaceStyle,
                editor: detail.testing_editor.overrideUserInterfaceStyle,
                navBar: nav.navigationBar.overrideUserInterfaceStyle,
                nav: nav.overrideUserInterfaceStyle
            ))
        }

        /// The note is Light; the list, the shared nav + bar (and so the list's large title) are
        /// untouched: never overridden and, when the app Dark override propagates, resolving Dark.
        func assertState(_ context: String, noteOnScreen: Bool) {
            XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .unspecified, "\(context): shared bar is never overridden")
            XCTAssertEqual(nav.overrideUserInterfaceStyle, .dark, "\(context): nav keeps the app theme (no Light override)")
            XCTAssertEqual(list.overrideUserInterfaceStyle, .unspecified, "\(context): list VC never overridden")
            XCTAssertEqual(nav.navigationBar.standardAppearance.backgroundColor, barBg, "\(context): shared bar appearance untouched")
            XCTAssertEqual(nav.view.backgroundColor, navBgBefore, "\(context): nav background untouched")
            if darkPropagated {
                XCTAssertEqual(list.view.traitCollection.userInterfaceStyle, .dark, "\(context): list body resolves Dark")
                XCTAssertEqual(nav.navigationBar.traitCollection.userInterfaceStyle, .dark, "\(context): bar / list title resolve Dark")
                XCTAssertEqual(nav.traitCollection.userInterfaceStyle, .dark, "\(context): nav resolves Dark")
            }
            guard noteOnScreen else {
                XCTAssertNil(list.navigationItem.standardAppearance, "\(context): list item appearance restored (unset)")
                XCTAssertNil(list.navigationItem.scrollEdgeAppearance, "\(context): list item scroll-edge appearance restored (unset)")
                return
            }
            // While the note is up the list's own item is transparent too, so the bar UIKit
            // switches to at pop start can't cover the note's top with an opaque dark band.
            let below = list.navigationItem.standardAppearance
            XCTAssertNotNil(below, "\(context): list item carries the transparent appearance")
            XCTAssertNil(below?.backgroundColor, "\(context): …with no fill")
            XCTAssertEqual(detail.overrideUserInterfaceStyle, .light, "\(context): note VC Light")
            XCTAssertEqual(detail.testing_editor.overrideUserInterfaceStyle, .light, "\(context): editor Light")
            if darkPropagated, detail.isViewLoaded {
                XCTAssertEqual(detail.view.traitCollection.userInterfaceStyle, .light, "\(context): note view resolves Light")
                let textView = detail.testing_editor.testing_textView
                XCTAssertEqual(textView.traitCollection.userInterfaceStyle, .light, "\(context): text view resolves Light")
                let storage = textView.textStorage
                let idx = (storage.string as NSString).range(of: "Corpo").location
                if idx != NSNotFound, let fg = storage.attribute(.foregroundColor, at: idx, effectiveRange: nil) as? UIColor {
                    XCTAssertLessThan(luma(fg.resolvedColor(with: textView.traitCollection)), 0.45, "\(context): body ink is dark-on-light")
                }
            }
        }

        assertState("before", noteOnScreen: false)

        // PUSH
        nav.pushViewController(detail, animated: true)
        assertState("push, first frame", noteOnScreen: true)
        spin(0.05)
        NSLog("KC_TRANSITION push-mid coordinator=\(nav.transitionCoordinator != nil)")
        assertState("push, mid transition", noteOnScreen: true)
        spin(0.8)
        assertState("push, settled", noteOnScreen: true)

        // The note's own item carries the transparent per-item appearance (note canvas shows
        // under the glass bar) — the shared bar's appearance stays the list's.
        let itemAppearance = try XCTUnwrap(detail.navigationItem.standardAppearance)
        XCTAssertNil(itemAppearance.backgroundColor, "note bar item is transparent (no fill)")
        XCTAssertTrue(detail.extendedLayoutIncludesOpaqueBars, "note canvas extends under the bar")

        // POP (animated, as with the back button)
        samples.removeAll()
        nav.popViewController(animated: true)
        waitUntil { samples.contains { $0.phase == "viewWillDisappear" } }
        let willDisappear = try XCTUnwrap(samples.first { $0.phase == "viewWillDisappear" }, "viewWillDisappear ran")
        XCTAssertEqual(willDisappear.detail, .light, "viewWillDisappear: note override kept")
        XCTAssertEqual(willDisappear.editor, .light, "viewWillDisappear: editor override kept")
        XCTAssertEqual(willDisappear.navBar, .unspecified, "viewWillDisappear: shared bar not overridden")
        XCTAssertEqual(willDisappear.nav, .dark, "viewWillDisappear: nav not overridden to Light")
        assertState("pop, first frame", noteOnScreen: true)
        spin(0.05)
        NSLog("KC_TRANSITION pop-mid coordinator=\(nav.transitionCoordinator != nil)")
        assertState("pop, mid transition", noteOnScreen: true)
        spin(0.9)
        XCTAssertNil(detail.parent, "pop completed")
        assertState("after pop", noteOnScreen: false)
    }

    func testLightNotes_overrideAppliedAtWillMoveAndViewWillAppear() throws {
        AppAppearance.setKeepEditorInLightMode(true)
        let (nav, _) = makeHost()
        spin(0.1)
        let seed = makeNote("note-transition-probe")
        LocalNoteCache.saveNotes([seed])
        let detail = NoteDetailViewController(noteId: seed.id, initial: seed)
        var samples: [Sample] = []
        detail.testing_lifecycleProbe = { [unowned detail, unowned nav] phase in
            samples.append(Sample(phase: phase, detail: detail.overrideUserInterfaceStyle, editor: detail.testing_editor.overrideUserInterfaceStyle, navBar: nav.navigationBar.overrideUserInterfaceStyle, nav: nav.overrideUserInterfaceStyle))
        }
        nav.pushViewController(detail, animated: false)
        waitUntil { samples.contains { $0.phase == "viewWillAppear" } }
        let phases = samples.map(\.phase)
        XCTAssertEqual(phases.first, "willMove", "willMove precedes viewWillAppear")
        XCTAssertTrue(phases.contains("viewWillAppear"))
        for s in samples {
            XCTAssertEqual(s.detail, .light, "\(s.phase): note VC Light")
            XCTAssertEqual(s.editor, .light, "\(s.phase): editor Light")
            XCTAssertEqual(s.navBar, .unspecified, "\(s.phase): shared bar not overridden")
            XCTAssertEqual(s.nav, .dark, "\(s.phase): nav not overridden")
        }
    }

    func testLightNotesOff_neverOverrides() throws {
        AppAppearance.setKeepEditorInLightMode(false)
        let (nav, _) = makeHost()
        spin(0.1)
        let detail = NoteDetailViewController(noteId: "note-transition-off", initial: makeNote("note-transition-off"))
        XCTAssertEqual(detail.overrideUserInterfaceStyle, .unspecified)
        nav.pushViewController(detail, animated: false)
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(nav.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(detail.testing_editor.overrideUserInterfaceStyle, .unspecified)
    }
}
