import XCTest
@testable import Katecheo

/// Captures iPad landscape + portrait screenshots of Caderno (note open with text),
/// Grupos 2-column, and the main-menu sidebar — plain PNGs (no burn-in).
/// Plus iPhone Caderno/Grupos shots on phone destinations.
@MainActor
final class IPadScreenshotTests: XCTestCase {
    private var hostWindow: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        LocalNoteCache.saveNotes([])
        LocalSessionCache.clearGroups()
        LocalGroupNotesCache.clearAll()
        OnboardingStore.markSettingsGuideSeen()
    }

    override func tearDown() async throws {
        hostWindow?.rootViewController?.dismiss(animated: false)
        hostWindow?.rootViewController = nil
        hostWindow?.isHidden = true
        hostWindow = nil
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        LocalNoteCache.saveNotes([])
        LocalSessionCache.clearGroups()
        LocalGroupNotesCache.clearAll()
        UserDefaults.standard.removeObject(forKey: "katecheo.ferramentas.lastTool")
        try await super.tearDown()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testCapture_iPadChrome_landscapeAndPortrait() throws {
        try XCTSkipUnless(isPad, "Screenshot suite runs on iPad Simulator in CI")

        let titled = Self.sampleNote(
            id: "pad-shot-caderno",
            title: "Nota iPad",
            body: "Texto do corpo da nota aberto no detalhe."
        )
        // Wipe then seed — prior NoteDetail autosaves must not win row 0.
        LocalNoteCache.saveNotes([])
        LocalNoteCache.saveNotes([titled])

        let group = Self.sampleGroup()
        LocalSessionCache.saveGroups([group])
        let groupNote = Self.sampleNote(
            title: "Nota do grupo",
            body: "Conteúdo publicado no grupo de estudo."
        )
        let card = NativeAPIClient.GroupNoteCardDTO(
            note: .init(
                id: groupNote.id,
                title: groupNote.title,
                happenedAt: groupNote.happenedAt,
                updatedAt: groupNote.updatedAt
            ),
            author: .init(userId: "u1", handle: "ana", firstName: "Ana", lastName: ""),
            owned: true,
            document: groupNote
        )

        let sizes: [(String, CGSize)] = [
            ("landscape", CGSize(width: 1180, height: 820)),
            ("portrait", CGSize(width: 820, height: 1180)),
        ]

        for (orientation, size) in sizes {
            let isLandscape = size.width > size.height
            let tabs = NativeRootTabBarController()
            let window = attachWindow(root: tabs, size: size)
            tabs.loadViewIfNeeded()
            tabs.view.layoutIfNeeded()

            // 1) Caderno — open the seeded note explicitly (avoid stale autosaved siblings).
            let split = try XCTUnwrap(tabs.viewControllers?.first as? NotebookSplitViewController)
            let list = split.listViewController
            list.loadViewIfNeeded()
            list.beginAppearanceTransition(true, animated: false)
            list.endAppearanceTransition()
            list.view.layoutIfNeeded()
            XCTAssertGreaterThan(list.testing_filteredRowCount, 0, "Caderno list must show cached note")
            split.showNote(NoteDetailViewController(noteId: titled.id, initial: titled), animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            PadChrome.ensureSecondaryContentClearsPrimary(on: split)
            tabs.view.layoutIfNeeded()

            let detail = try XCTUnwrap(
                (split.viewController(for: .secondary) as? UINavigationController)?
                    .topViewController as? NoteDetailViewController,
                "Opening a Caderno note must place NoteDetail in the secondary column"
            )
            detail.ensureEditorContentVisible()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            PadChrome.ensureSecondaryContentClearsPrimary(on: split)
            tabs.view.layoutIfNeeded()
            detail.view.layoutIfNeeded()

            let editorText = detail.testing_editor.testing_plainText
            XCTAssertTrue(
                editorText.contains("Nota iPad"),
                "Caderno detail must show note title; got: \(editorText.prefix(80))"
            )
            XCTAssertTrue(
                editorText.contains("Texto do corpo"),
                "Caderno detail must show note body; got: \(editorText.prefix(120))"
            )
            XCTAssertGreaterThan(
                detail.testing_editor.testing_textContainerWidth,
                100,
                "Caderno TextKit container must have real width (was 0 → empty detail)"
            )
            XCTAssertGreaterThan(
                detail.testing_editor.testing_glyphCount,
                10,
                "Caderno editor must lay out glyphs for title/body (not string-only)"
            )
            XCTAssertGreaterThan(
                detail.testing_editor.testing_usedTextHeight,
                40,
                "Caderno editor usedRect must include title+body height"
            )
            XCTAssertGreaterThan(
                detail.testing_editor.testing_tagsStripFrame().minY,
                40,
                "Tags strip must sit below the title line (not cover title ink)"
            )
            XCTAssertEqual(
                detail.testing_editor.testing_contentOffsetY,
                0,
                accuracy: 1,
                "Open note must not be scrolled — title/body would leave the viewport"
            )
            XCTAssertNil(detail.navigationItem.leftBarButtonItem, "No ghost displayMode button")
            XCTAssertEqual(list.testing_highlightedNoteId, titled.id, "Open note row must stay highlighted")
            XCTAssertTrue(list.testing_hasSelectedRow, "UITableView selection must survive reload — \(list.testing_selectionDebug)")

            // Real frame tile: editor clears the Caderno list container.
            XCTAssertEqual(split.preferredDisplayMode, .oneBesideSecondary)
            if #available(iOS 16.0, *) {
                XCTAssertEqual(split.preferredSplitBehavior, .tile)
            }
            assertEditorClearsList(list: list, detail: detail, context: "\(orientation) caderno-note")
            assertEditorMarginsSymmetric(detail: detail, context: "\(orientation) caderno-note")
            if isLandscape {
                // Mail-like list column (system default width range for a split list).
                let listWidth = list.view.convert(list.view.bounds, to: nil).width
                XCTAssertGreaterThanOrEqual(listWidth, PadChrome.notebookPrimaryMin - 1, "\(orientation) list column too narrow")
            }
            assertSystemBarItems(list.navigationItem.rightBarButtonItems, context: "\(orientation) caderno list")
            assertSystemBarItems(detail.navigationItem.rightBarButtonItems, context: "\(orientation) caderno editor")

            list.testing_scrollToTopForLargeTitle()
            tabs.view.layoutIfNeeded()
            assertCadernoLargeTitleVisible(on: list, context: "\(orientation) caderno-note")
            let cadernoShot = render(tabs.view, size: size, priming: detail)
            write(cadernoShot, name: "ipad-\(orientation)-caderno-note")
            // Top tab bar (sidebar collapsed) — titles must contrast on cream.
            write(cadernoShot, name: "ipad-\(orientation)-top-tabbar")
            if isLandscape {
                // Same screen in Dark Mode — chrome must stay legible in both appearances.
                window.overrideUserInterfaceStyle = .dark
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                tabs.view.layoutIfNeeded()
                write(render(tabs.view, size: size, priming: detail), name: "ipad-\(orientation)-caderno-note-dark")
                // App Dark + "light notes" switched ON while this note is open: it flips live.
                AppAppearance.setKeepEditorInLightMode(true)
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                tabs.view.layoutIfNeeded()
                XCTAssertEqual(
                    detail.testing_editor.testing_textView.traitCollection.userInterfaceStyle, .light,
                    "light-notes toggle must apply to the open iPad note without reopening"
                )
                write(render(tabs.view, size: size, priming: detail), name: "ipad-\(orientation)-note-light-in-dark-app")
                AppAppearance.setKeepEditorInLightMode(false)
                window.overrideUserInterfaceStyle = .unspecified
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                tabs.view.layoutIfNeeded()
            }

            // Edit mode with Katecheo format toolbar (docked hardware-keyboard path).
            if isLandscape {
                detail.testing_editor.testing_forcePadDockedToolbar()
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                tabs.view.layoutIfNeeded()
                XCTAssertTrue(
                    detail.testing_editor.testing_isFormattingToolbarVisible(),
                    "iPad edit screenshot must show Katecheo format toolbar"
                )
                write(
                    render(tabs.view, size: size, priming: detail),
                    name: "ipad-\(orientation)-note-edit-toolbar"
                )
            }

            // Landscape: expanded main-menu tabSidebar (Apple default). Portrait: overlay
            // with opaque list over a fully laid-out editor.
            if #available(iOS 18.0, *) {
                tabs.applyTabSidebarForScreenshotsIfNeeded(sidebarHidden: !isLandscape)
                PadChrome.ensureSecondaryContentClearsPrimary(on: split)
                tabs.view.layoutIfNeeded()
                list.testing_scrollToTopForLargeTitle()
                detail.ensureEditorContentVisible()
                RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                tabs.view.layoutIfNeeded()
                let sidebarShot = render(tabs.view, size: size, priming: detail)
                write(sidebarShot, name: "ipad-\(orientation)-sidebar-menu")
                if !isLandscape {
                    // Opaque overlay shot — list covers leading edge; editor stays full layout.
                    write(sidebarShot, name: "ipad-\(orientation)-sidebar-overlay")
                }
                // Columns shown / hidden x light / dark: the note's margins come from the
                // editor's own width, so they stay equal left/right at every width.
                if isLandscape {
                    for style in [UIUserInterfaceStyle.light, .dark] {
                        window.overrideUserInterfaceStyle = style
                        for hidden in [false, true] {
                            tabs.applyTabSidebarForScreenshotsIfNeeded(sidebarHidden: hidden)
                            PadChrome.ensureSecondaryContentClearsPrimary(on: split)
                            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                            tabs.view.layoutIfNeeded()
                            detail.ensureEditorContentVisible()
                            assertEditorMarginsSymmetric(detail: detail, context: "columns \(hidden ? "hidden" : "shown") \(style == .dark ? "dark" : "light")")
                            let inset = detail.testing_editor.testing_textView.textContainerInset
                            let width = detail.testing_editor.bounds.width
                            XCTAssertEqual(inset.left, PadChrome.editorHorizontalInset(forWidth: width), accuracy: 0.5, "margin derives from editor width \(width)")
                            write(
                                render(tabs.view, size: size, priming: detail),
                                name: "ipad-landscape-columns-\(hidden ? "hidden" : "shown")-\(style == .dark ? "dark" : "light")"
                            )
                        }
                    }
                    window.overrideUserInterfaceStyle = .unspecified
                    tabs.applyTabSidebarForScreenshotsIfNeeded(sidebarHidden: false)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                    tabs.view.layoutIfNeeded()
                }
                // Restore top-tab shell for Grupos / sheet captures (avoids lingering sidebar).
                tabs.sidebar.isHidden = true
                tabs.view.layoutIfNeeded()
            } else {
                write(cadernoShot, name: "ipad-\(orientation)-sidebar-menu")
                if !isLandscape {
                    write(cadernoShot, name: "ipad-\(orientation)-sidebar-overlay")
                }
            }

            // Profile + Tools — real form sheets over the dimmed Caderno host (app appearance).
            if isLandscape {
                write(
                    captureUtilitySheetOverHost(kind: .tools, host: tabs, size: size),
                    name: "ipad-\(orientation)-tools-panel"
                )
                write(
                    captureUtilitySheetOverHost(kind: .profile, host: tabs, size: size),
                    name: "ipad-\(orientation)-profile-panel"
                )
            }

            // 2a) Grupos list (empty detail)
            tabs.selectedIndex = 1
            let groupsSplit = try XCTUnwrap(tabs.viewControllers?[1] as? GroupsSplitViewController)
            XCTAssertEqual(groupsSplit.style, .doubleColumn)
            groupsSplit.groupsListViewController.loadViewIfNeeded()
            groupsSplit.groupsListViewController.testing_replaceGroups([group])
            groupsSplit.popToGroupsList(animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
            tabs.view.layoutIfNeeded()
            write(render(tabs.view, size: size), name: "ipad-\(orientation)-grupos-list")

            // 2b) After tapping a group: notes list in the same column + a note open in detail.
            groupsSplit.showGroup(group, animated: false)
            let groupList = try XCTUnwrap(groupsSplit.openGroupNotesList)
            groupList.loadViewIfNeeded()
            groupList.testing_replaceGroupCards([card])
            groupList.testing_selectRow(at: 0)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            tabs.view.layoutIfNeeded()

            let groupDetail = try XCTUnwrap(
                (groupsSplit.viewController(for: .secondary) as? UINavigationController)?
                    .topViewController as? NoteDetailViewController,
                "Selecting a group note must open NoteDetail in the secondary column"
            )
            groupDetail.ensureEditorContentVisible()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            PadChrome.ensureSecondaryContentClearsPrimary(on: groupsSplit)
            tabs.view.layoutIfNeeded()
            groupDetail.view.layoutIfNeeded()

            let groupEditorText = groupDetail.testing_editor.testing_plainText
            XCTAssertTrue(
                groupEditorText.contains("Nota do grupo"),
                "Group detail must show note title; got: \(groupEditorText.prefix(80))"
            )
            XCTAssertGreaterThan(groupDetail.testing_editor.testing_glyphCount, 10)
            XCTAssertNil(groupDetail.navigationItem.leftBarButtonItem, "No ghost displayMode button")
            XCTAssertEqual(groupList.testing_highlightedNoteId, groupNote.id)
            assertEditorClearsList(list: groupList, detail: groupDetail, context: "\(orientation) grupos-group-notes")

            let groupShot = render(tabs.view, size: size, priming: groupDetail)
            write(groupShot, name: "ipad-\(orientation)-grupos-group-notes")

            window.isHidden = true
            hostWindow = nil

            // Legacy always-on menu (iOS 15–17 shell) — separate window to avoid
            // unbalanced appearance transitions from swapping mid-test.
            let legacy = PadLegacySidebarShell()
            let legacyWindow = attachWindow(root: legacy, size: size)
            legacy.loadViewIfNeeded()
            legacy.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            write(render(legacy.view, size: size), name: "ipad-\(orientation)-sidebar-legacy")
            legacyWindow.isHidden = true
            hostWindow = nil
        }
    }

    func testCapture_iPhone_cadernoAndGrupos() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone screenshot")

        let titled = Self.sampleNote(title: "Nota iPhone", body: "Corpo no Caderno.")
        LocalNoteCache.saveNotes([titled])
        let group = Self.sampleGroup()
        LocalSessionCache.saveGroups([group])

        let size = CGSize(width: 390, height: 844)
        let tabs = NativeRootTabBarController()
        let window = attachWindow(root: tabs, size: size)
        tabs.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()
        write(render(tabs.view, size: size), name: "iphone-caderno")
        window.overrideUserInterfaceStyle = .dark
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        tabs.view.layoutIfNeeded()
        write(render(tabs.view, size: size), name: "iphone-caderno-dark")
        window.overrideUserInterfaceStyle = .unspecified
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        tabs.view.layoutIfNeeded()

        // Note editor — pre-#136 horizontal margins (also harvested into ipad-chrome artifact).
        if let nav = tabs.viewControllers?.first as? UINavigationController,
           let list = nav.viewControllers.first as? NotebookListViewController
        {
            list.loadViewIfNeeded()
            list.viewWillAppear(false)
            list.view.layoutIfNeeded()
            if list.testing_filteredRowCount > 0 {
                list.testing_selectRow(at: 0)
                RunLoop.current.run(until: Date().addingTimeInterval(0.35))
                tabs.view.layoutIfNeeded()
                if let detail = nav.topViewController as? NoteDetailViewController {
                    detail.ensureEditorContentVisible()
                    let inset = detail.testing_editor.testing_textView.textContainerInset.left
                    XCTAssertEqual(inset, PadChrome.phoneEditorHorizontalInset, accuracy: 0.5)
                    write(render(tabs.view, size: size, priming: detail), name: "iphone-note-editor")
                    // App Dark + "light notes" ON while the note is open → flips live.
                    window.overrideUserInterfaceStyle = .dark
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                    AppAppearance.setKeepEditorInLightMode(true)
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                    tabs.view.layoutIfNeeded()
                    XCTAssertEqual(
                        detail.testing_editor.testing_textView.traitCollection.userInterfaceStyle, .light,
                        "light-notes toggle must apply to the open iPhone note without reopening"
                    )
                    write(render(tabs.view, size: size, priming: detail), name: "iphone-note-light-in-dark-app")
                    AppAppearance.setKeepEditorInLightMode(false)
                    window.overrideUserInterfaceStyle = .unspecified
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                    tabs.view.layoutIfNeeded()
                    // Also under the ipad-chrome artifact name pattern requested for the PR.
                    write(render(tabs.view, size: size, priming: detail), name: "ipad-iphone-note-editor")
                }
            }
        }

        tabs.selectedIndex = 1
        if let nav = tabs.viewControllers?[1] as? UINavigationController,
           let groups = nav.viewControllers.first as? GroupsListViewController
        {
            groups.loadViewIfNeeded()
            groups.testing_replaceGroups([group])
        }
        tabs.view.layoutIfNeeded()
        write(render(tabs.view, size: size), name: "iphone-grupos")

        // Perfil tab (iPhone keeps Tools / Profile as tab roots).
        tabs.selectedIndex = NativeRootTabBarController.profileIndex
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        tabs.view.layoutIfNeeded()
        write(render(tabs.view, size: size), name: "iphone-profile")
        window.isHidden = true
        hostWindow = nil
    }

    /// TRUE full-width note: a real `UISplitViewController` showing only the secondary
    /// column (`.secondaryOnly`), no list / sidebar. Margins come from the editor's own
    /// width, so left and right must be equal and match the width-only formula.
    func testCapture_iPad_fullWidthNote_columnsHidden() throws {
        try XCTSkipUnless(isPad, "iPad full-width screenshot")
        let note = Self.sampleNote(id: "pad-fullwidth", title: "Nota iPad", body: "Texto do corpo da nota aberto em largura total.")
        LocalNoteCache.saveNotes([note])
        let size = CGSize(width: 1180, height: 820)

        let split = UISplitViewController(style: .doubleColumn)
        let primary = UIViewController()
        primary.view.backgroundColor = KCDesign.screenBackground
        let detail = NoteDetailViewController(noteId: note.id, initial: note)
        let secondary = UINavigationController(rootViewController: detail)
        split.setViewController(primary, for: .primary)
        split.setViewController(secondary, for: .secondary)
        split.preferredSplitBehavior = .tile
        split.preferredDisplayMode = .secondaryOnly
        let window = attachWindow(root: split, size: size)
        split.loadViewIfNeeded()
        split.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        split.view.layoutIfNeeded()
        detail.ensureEditorContentVisible()
        XCTAssertEqual(split.displayMode, .secondaryOnly, "only the detail column is shown")

        for (style, name) in [(UIUserInterfaceStyle.light, "ipad-fullwidth-light"), (.dark, "ipad-fullwidth-dark")] {
            window.overrideUserInterfaceStyle = style
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            split.view.layoutIfNeeded()
            detail.view.layoutIfNeeded()
            let editor = detail.testing_editor
            let inset = editor.testing_textView.textContainerInset
            let frame = editor.convert(editor.bounds, to: nil)
            let leftMargin = frame.minX + inset.left
            let rightMargin = window.bounds.width - (frame.maxX - inset.right)
            NSLog("KC_FULLWIDTH \(name) editorWidth=\(editor.bounds.width) insetLeft=\(inset.left) insetRight=\(inset.right) windowLeftMargin=\(leftMargin) windowRightMargin=\(rightMargin)")
            XCTAssertGreaterThan(editor.bounds.width, size.width - 60, "\(name): note spans the full width")
            XCTAssertEqual(inset.left, inset.right, accuracy: 0.01, "\(name): inset left == right")
            XCTAssertEqual(leftMargin, rightMargin, accuracy: 1, "\(name): on-screen left == right margin")
            XCTAssertEqual(inset.left, PadChrome.editorHorizontalInset(forWidth: editor.bounds.width), accuracy: 0.5, "\(name): width-only formula")
            write(render(split.view, size: size, priming: detail), name: name)
        }
        window.isHidden = true
        hostWindow = nil
    }

    /// App Dark + light notes: capture the note (and its nav bar) right before the push,
    /// early and mid push, settled, early and mid pop, and after the pop. Everything that
    /// belongs to the note must be Light in every frame.
    func testCapture_noteTransition_lightNotesInDarkApp() throws {
        let prefix = isPad ? "ipad" : "iphone"
        let size = isPad ? CGSize(width: 820, height: 1000) : CGSize(width: 390, height: 844)
        AppAppearance.setTheme("dark")
        AppAppearance.setKeepEditorInLightMode(true)
        defer {
            AppAppearance.setKeepEditorInLightMode(false)
            AppAppearance.setTheme("system")
        }
        let note = Self.sampleNote(id: "transition-shot", title: "Nota de teste", body: "Texto do corpo para ver a transição de entrada e saída da nota.")
        LocalNoteCache.saveNotes([note])

        let list = UIViewController()
        list.view.backgroundColor = KCDesign.screenBackground
        list.title = "Caderno"
        let nav = UINavigationController(rootViewController: list)
        KCChrome.style(navigationController: nav)
        nav.overrideUserInterfaceStyle = .dark
        let window = attachWindow(root: nav, size: size)
        window.overrideUserInterfaceStyle = .dark
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let darkPropagated = list.view.traitCollection.userInterfaceStyle == .dark

        let detail = NoteDetailViewController(noteId: note.id, initial: note)
        // PNG encode + attachment writes take longer than the 0.35s transition, so grab the
        // frames in memory back-to-back and write them to disk only at the end.
        var pending: [(String, UIImage)] = []
        func grab(_ name: String) {
            pending.append((name, snapshotWindow(window, size: size)))
        }
        let barBg = nav.navigationBar.standardAppearance.backgroundColor
        func assertLight(_ context: String, bar expectedBar: UIUserInterfaceStyle? = nil) {
            NSLog("KC_TRANSITION \(context): in flight=\(nav.transitionCoordinator != nil)")
            // The shared bar's appearance is never restyled; its STYLE is Light only while the note
            // is settled on top (light glass pills).
            if let expectedBar {
                XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, expectedBar, "\(context): bar style")
                if darkPropagated {
                    XCTAssertEqual(nav.navigationBar.traitCollection.userInterfaceStyle, expectedBar == .light ? .light : .dark, "\(context): bar resolves")
                }
            }
            // The list's title colour is fixed (white in dark) whatever the bar's style is.
            if let below = list.navigationItem.standardAppearance, darkPropagated {
                for attrs in [below.titleTextAttributes, below.largeTitleTextAttributes] {
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    let ink = (attrs[.foregroundColor] as? UIColor)?.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
                    XCTAssertNotNil(ink, "\(context): list title colour explicit")
                    ink?.getRed(&r, green: &g, blue: &b, alpha: &a)
                    XCTAssertGreaterThan(0.2126 * r + 0.7152 * g + 0.0722 * b, 0.7, "\(context): list title white")
                }
            }
            XCTAssertEqual(nav.navigationBar.standardAppearance.backgroundColor, barBg, "\(context): bar appearance untouched")
            XCTAssertEqual(detail.overrideUserInterfaceStyle, .light, "\(context): note Light")
            if darkPropagated {
                XCTAssertEqual(list.view.traitCollection.userInterfaceStyle, .dark, "\(context): list Dark")
                if detail.isViewLoaded {
                    XCTAssertEqual(detail.view.traitCollection.userInterfaceStyle, .light, "\(context): note view Light")
                }
            }
        }
        grab("\(prefix)-transition-1-before-push")

        nav.pushViewController(detail, animated: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        assertLight("push early")
        grab("\(prefix)-transition-2-push-early")
        assertLight("push mid")
        grab("\(prefix)-transition-3-push-mid")
        assertLight("push late")
        grab("\(prefix)-transition-3b-push-late")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        assertLight("push settled", bar: .light)
        detail.ensureEditorContentVisible()
        grab("\(prefix)-transition-4-push-end")

        nav.popViewController(animated: true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        assertLight("pop early")
        grab("\(prefix)-transition-5-pop-early")
        assertLight("pop mid")
        grab("\(prefix)-transition-6-pop-mid")
        assertLight("pop late")
        grab("\(prefix)-transition-6b-pop-late")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(nav.navigationBar.overrideUserInterfaceStyle, .unspecified, "after pop: bar back to the app style")
        XCTAssertNil(list.navigationItem.standardAppearance, "after pop: list item appearance restored")
        grab("\(prefix)-transition-7-after-pop")
        for (name, image) in pending { write(image, name: name) }
        // Let the pop's async persist land before tearDown wipes the note cache.
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        window.isHidden = true
        hostWindow = nil
    }

    /// iPhone format toolbar as it appears in the keyboard window (no app-window tint):
    /// icons must match the iPad bar's accent, light and dark.
    func testCapture_iPhone_formatToolbar() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone screenshot")
        let size = CGSize(width: 390, height: 220)
        // Scene-attached (an unattached window drawHierarchy-renders black).
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        // Deliberately NOT setting window.tintColor — the keyboard window is untinted.
        let host = UIViewController()
        host.view.backgroundColor = KCDesign.screenBackground
        window.rootViewController = host
        window.makeKeyAndVisible()
        hostWindow = window
        let bar = NoteEditorAccessoryBar()
        bar.frame = CGRect(x: 0, y: size.height - bar.intrinsicContentSize.height - 20, width: size.width, height: bar.intrinsicContentSize.height)
        host.view.addSubview(bar)
        bar.layoutIfNeeded()
        for (style, name) in [(UIUserInterfaceStyle.light, "iphone-note-toolbar"), (.dark, "iphone-note-toolbar-dark")] {
            window.overrideUserInterfaceStyle = style
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            host.view.layoutIfNeeded()
            let traits = UITraitCollection(userInterfaceStyle: style)
            for button in bar.testing_buttons {
                XCTAssertEqual(button.tintColor.resolvedColor(with: traits), KCDesign.accent.resolvedColor(with: traits), "\(name): accent tint")
            }
            write(snapshotWindow(window, size: size), name: name)
        }
        window.isHidden = true
        hostWindow = nil
    }

    // MARK: - Helpers

    private enum UtilitySheetKind { case tools, profile }

    /// Present Tools/Profile as a real form sheet over the Caderno host and snapshot
    /// the full window (dimmed app + panel) in the app's appearance — never a blank
    /// isolated sheet window / forced light.
    private func captureUtilitySheetOverHost(
        kind: UtilitySheetKind,
        host: NativeRootTabBarController,
        size: CGSize
    ) -> UIImage {
        if host.presentedViewController != nil {
            host.dismiss(animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        switch kind {
        case .tools:
            host.presentToolsSheet(animated: false)
        case .profile:
            host.presentProfileSheet(animated: false)
        }
        // Wait for *this* sheet to be on screen (not a lingering previous one), then let
        // the render server commit it — drawHierarchy(afterScreenUpdates:false) shows
        // the last committed frame.
        let expectedId = kind == .tools ? "pad.sheet.tools" : "pad.sheet.profile"
        let deadline = Date().addingTimeInterval(3.0)
        while Date() < deadline {
            if let presented = host.presentedViewController,
               presented.view.accessibilityIdentifier == expectedId,
               presented.view.window != nil,
               !presented.isBeingPresented
            {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(
            host.presentedViewController?.view.accessibilityIdentifier,
            expectedId,
            "Utility sheet must be presented before capture"
        )
        CATransaction.flush()
        RunLoop.current.run(until: Date().addingTimeInterval(0.7))
        host.view.layoutIfNeeded()
        host.presentedViewController?.view.layoutIfNeeded()
        let window = hostWindow ?? host.view.window
        let image: UIImage
        if let window {
            // drawHierarchy includes the presented form sheet + dimming; layer.render
            // on the tab root alone misses the sheet (blank / black panel shots).
            image = snapshotWindow(window, size: size)
        } else {
            image = snapshot(host.view, size: size)
        }
        host.dismiss(animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        return image
    }

    private func snapshotWindow(_ window: UIWindow, size: CGSize) -> UIImage {
        window.bounds = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        CATransaction.flush()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            // afterScreenUpdates:false — true hangs the iPad XCTest host with tab chrome.
            _ = window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)
        }
    }

    /// Bar items stay native: template SF Symbols, no per-item tint / recolor hacks.
    private func assertSystemBarItems(_ items: [UIBarButtonItem]?, context: String) {
        let items = items ?? []
        XCTAssertFalse(items.isEmpty, "\(context): expected trailing bar items")
        for item in items {
            let label = item.accessibilityLabel ?? item.customView?.accessibilityLabel ?? "?"
            XCTAssertNil(item.tintColor, "\(context): \(label) must keep the system bar tint")
            if let image = item.image {
                XCTAssertNotEqual(
                    image.renderingMode,
                    .alwaysOriginal,
                    "\(context): \(label) must be a template SF Symbol"
                )
            }
        }
    }

    /// Honest tile geometry: note.editor window frame clears the Caderno list container.
    private func assertEditorClearsList(
        list: NotebookListViewController,
        detail: NoteDetailViewController,
        context: String
    ) {
        let listView = list.view!
        listView.layoutIfNeeded()
        let listFrame = listView.convert(listView.bounds, to: nil)
        let textView = detail.testing_editor.testing_textView
        textView.layoutIfNeeded()
        let editorFrame = textView.convert(textView.bounds, to: nil)
        XCTAssertFalse(listFrame.isEmpty, "\(context): list frame")
        XCTAssertFalse(editorFrame.isEmpty, "\(context): editor frame")
        XCTAssertGreaterThanOrEqual(
            editorFrame.minX,
            listFrame.maxX - 2,
            "\(context): editor.minX (\(editorFrame.minX)) must be >= list.maxX (\(listFrame.maxX))"
        )
    }

    /// iPad editor: equal left/right text insets and the editor reaches the column's trailing edge.
    private func assertEditorMarginsSymmetric(detail: NoteDetailViewController, context: String) {
        let textView = detail.testing_editor.testing_textView
        detail.view.layoutIfNeeded()
        let inset = textView.textContainerInset
        XCTAssertEqual(inset.left, inset.right, accuracy: 0.5, "\(context): text insets must be symmetric")
        XCTAssertGreaterThanOrEqual(inset.left, PadChrome.editorHorizontalInset - 0.5, "\(context): margin")
        let editorFrame = textView.convert(textView.bounds, to: detail.view)
        XCTAssertEqual(
            editorFrame.maxX,
            detail.view.bounds.maxX - detail.view.safeAreaInsets.right,
            accuracy: 1,
            "\(context): editor must fill the column (no pinned-left max width)"
        )
    }

    /// Large title must be expanded on the Caderno list (collapses on scroll).
    private func assertCadernoLargeTitleVisible(on list: NotebookListViewController, context: String) {
        list.testing_scrollToTopForLargeTitle()
        XCTAssertTrue(
            list.navigationController?.navigationBar.prefersLargeTitles == true,
            "\(context): Caderno nav prefersLargeTitles"
        )
        XCTAssertEqual(
            list.navigationItem.largeTitleDisplayMode,
            .always,
            "\(context): Caderno largeTitleDisplayMode must be .always"
        )
        XCTAssertGreaterThan(
            list.testing_navigationBarHeight,
            52,
            "\(context): Caderno large-title nav bar must be expanded (height \(list.testing_navigationBarHeight))"
        )
    }

    private func attachWindow(root: UIViewController, size: CGSize) -> UIWindow {
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: size)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        // Mirror SceneDelegate: the app accent is the window tint (no appearance proxies).
        window.tintColor = KCDesign.accent
        window.rootViewController = root
        window.makeKeyAndVisible()
        hostWindow = window
        return window
    }

    private func render(_ view: UIView, size: CGSize, priming: NoteDetailViewController? = nil) -> UIImage {
        view.bounds = CGRect(origin: .zero, size: size)
        view.layoutIfNeeded()
        if let priming {
            priming.ensureEditorContentVisible()
            CATransaction.flush()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            view.layoutIfNeeded()
        }
        // Honest capture: the composited window (Liquid Glass, vibrancy, tab titles)
        // via drawHierarchy. `layer.render` cannot draw iOS 26 glass and produced
        // white / duplicated labels that do not exist on device.
        if let window = view.window {
            CATransaction.flush()
            // Let glass / layout transitions settle and commit before capturing.
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            return snapshotWindow(window, size: size)
        }
        return snapshot(view, size: size)
    }

    private func snapshot(_ view: UIView, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        // Prefer layer.render — drawHierarchy (even with afterScreenUpdates:false) has
        // hung the iPad XCTest host for minutes when the tab/split chrome is complex.
        CATransaction.flush()
        view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            view.layer.render(in: ctx.cgContext)
        }
    }

    private func write(_ image: UIImage, name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        guard let data = image.pngData() else { return }
        let filename = "\(name).png"
        var dirs = [
            URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("katecheo-ipad", isDirectory: true),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("artifacts", isDirectory: true),
        ]
        let cursorArtifacts = URL(fileURLWithPath: "/opt/cursor/artifacts", isDirectory: true)
        if FileManager.default.isWritableFile(atPath: "/opt/cursor")
            || FileManager.default.fileExists(atPath: "/opt/cursor/artifacts")
        {
            dirs.append(cursorArtifacts)
        }
        for dir in dirs {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(filename)
            try? data.write(to: url)
        }
    }

    private static func sampleGroup() -> NativeAPIClient.GroupDTO {
        NativeAPIClient.GroupDTO(
            id: "g-shot",
            name: "Grupo de estudo",
            description: "Captura de tela",
            visibility: "private",
            postPolicy: "members",
            createdBy: "u1",
            memberCount: 3,
            myRole: "admin",
            myStatus: "accepted",
            updatedAt: "2026-11-10T00:00:00Z",
            published: nil
        )
    }

    private static func sampleNote(
        id: String = UUID().uuidString.replacingOccurrences(of: "-", with: ""),
        title: String,
        body: String
    ) -> NativeAPIClient.NoteDocument {
        func block(_ type: String, _ text: String) -> NativeAPIClient.LineBlock {
            NativeAPIClient.LineBlock(
                id: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                type: type,
                spans: [
                    .init(
                        type: "text",
                        text: text,
                        marks: nil,
                        bookId: nil,
                        chapter: nil,
                        verseStart: nil,
                        verseEnd: nil,
                        href: nil
                    ),
                ],
                speakerId: nil,
                title: nil,
                collapsed: nil,
                checked: nil,
                blocks: nil
            )
        }
        var note = NativeAPIClient.emptyNote(id: id)
        note.title = title
        // Long paragraph so both margins are visible when the line wraps, then a quote
        // sandwiched between paragraphs to show the spacing before / after it.
        note.body = NativeAPIClient.NoteBody(blocks: [
            block("paragraph", body + " Esta frase longa existe para que o texto quebre linha e as margens esquerda e direita fiquem visiveis e simetricas na captura, em qualquer largura de janela."),
            block("quote", "Citação: a palavra do Senhor permanece para sempre, e esta linha também quebra para mostrar o recuo da barra."),
            block("paragraph", "Parágrafo depois da citação, com espaço confortável acima."),
        ])
        return note
    }
}
