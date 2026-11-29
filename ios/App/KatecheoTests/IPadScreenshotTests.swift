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
        // Drop in-memory SWR notes so Caderno paints the seeded disk list (not a
        // stale suite cache that omits the screenshot note id → selection assert fails).
        NativeSWR.invalidate(.notes, .granted)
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
        NativeSWR.invalidate(.notes, .granted)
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
        // Wipe then seed — prior NoteDetail autosaves / SWR memory must not win row 0.
        NativeSWR.invalidate(.notes, .granted)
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
            // Re-assert highlight after detail layout / cache paint races settle.
            XCTAssertGreaterThan(list.testing_filteredRowCount, 0, "Caderno list must still have the seeded note")
            list.highlightSelectedNote(id: titled.id)
            list.view.layoutIfNeeded()
            XCTAssertEqual(list.testing_highlightedNoteId, titled.id, "Open note row must stay highlighted")
            XCTAssertTrue(
                list.testing_hasSelectedRow,
                "UITableView selection must survive reload (filtered=\(list.testing_filteredRowCount))"
            )

            // Real frame tile: editor clears the Caderno list container.
            XCTAssertEqual(split.preferredDisplayMode, .oneBesideSecondary)
            if #available(iOS 16.0, *) {
                XCTAssertEqual(split.preferredSplitBehavior, .tile)
            }
            assertEditorClearsList(list: list, detail: detail, context: "\(orientation) caderno-note")
            try assertBarButtonsUseSystemLabelTint(
                on: list.navigationController?.navigationBar,
                items: list.navigationItem.rightBarButtonItems,
                context: "\(orientation) caderno list"
            )
            try assertBarButtonsUseSystemLabelTint(
                on: detail.navigationController?.navigationBar,
                items: detail.navigationItem.rightBarButtonItems,
                context: "\(orientation) caderno editor"
            )

            list.testing_scrollToTopForLargeTitle()
            tabs.view.layoutIfNeeded()
            assertCadernoLargeTitleVisible(on: list, context: "\(orientation) caderno-note")
            let cadernoShot = render(tabs.view, size: size, priming: detail)
            write(cadernoShot, name: "ipad-\(orientation)-caderno-note")
            // Top tab bar (sidebar collapsed) — titles must contrast on cream.
            write(cadernoShot, name: "ipad-\(orientation)-top-tabbar")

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
        NativeSWR.invalidate(.notes, .granted)
        LocalNoteCache.saveNotes([])
        LocalNoteCache.saveNotes([titled])
        let group = Self.sampleGroup()
        LocalSessionCache.saveGroups([group])

        let size = CGSize(width: 390, height: 844)
        let tabs = NativeRootTabBarController()
        let window = attachWindow(root: tabs, size: size)
        tabs.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()
        write(render(tabs.view, size: size), name: "iphone-caderno")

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

        // Profile — harvest button chrome (sign-in / preference rows) into the artifact.
        tabs.selectedIndex = 3
        if let nav = tabs.viewControllers?[3] as? UINavigationController,
           let profile = nav.viewControllers.first as? ProfileViewController
        {
            profile.loadViewIfNeeded()
            profile.beginAppearanceTransition(true, animated: false)
            profile.endAppearanceTransition()
        }
        tabs.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        write(render(tabs.view, size: size), name: "iphone-profile")
        write(render(tabs.view, size: size), name: "ipad-iphone-profile")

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
        let deadline = Date().addingTimeInterval(2.0)
        while host.presentedViewController == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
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

    /// Caderno … / + / editor … must use system label tint (glass-readable, not white-on-cream).
    private func assertBarButtonsUseSystemLabelTint(
        on bar: UINavigationBar?,
        items: [UIBarButtonItem]?,
        context: String
    ) throws {
        let bar = try XCTUnwrap(bar, "\(context): navigation bar")
        let traits = bar.traitCollection
        let expected = UIColor.label.resolvedColor(with: traits)
        assertResolvedColor(
            (bar.tintColor ?? .clear).resolvedColor(with: traits),
            equals: expected,
            context: "\(context): navigationBar.tintColor"
        )
        let systemLabels: Set<String> = [
            String(localized: "Mais opções"),
            String(localized: "Mais opções da nota"),
            String(localized: "Nova nota"),
            String(localized: "Novo grupo"),
        ]
        var sawSystemItem = false
        for item in items ?? [] {
            let label = item.accessibilityLabel ?? (item.customView as? UIButton)?.accessibilityLabel ?? ""
            guard systemLabels.contains(label) else { continue }
            sawSystemItem = true
            // System UIBarButtonItem (image) — no customView brand host.
            if item.customView == nil {
                XCTAssertNotNil(item.image, "\(context): \(label) should be a system image bar item")
            }
        }
        XCTAssertTrue(sawSystemItem, "\(context): expected a system …/+ bar button to assert")
    }

    private func assertResolvedColor(_ actual: UIColor, equals expected: UIColor, context: String) {
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var er: CGFloat = 0, eg: CGFloat = 0, eb: CGFloat = 0, ea: CGFloat = 0
        XCTAssertTrue(actual.getRed(&ar, green: &ag, blue: &ab, alpha: &aa), "\(context): actual RGB")
        XCTAssertTrue(expected.getRed(&er, green: &eg, blue: &eb, alpha: &ea), "\(context): expected RGB")
        XCTAssertEqual(ar, er, accuracy: 0.02, "\(context): red")
        XCTAssertEqual(ag, eg, accuracy: 0.02, "\(context): green")
        XCTAssertEqual(ab, eb, accuracy: 0.02, "\(context): blue")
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
        var note = NativeAPIClient.emptyNote(id: id)
        note.title = title
        note.body = NativeAPIClient.NoteBody(blocks: [
            NativeAPIClient.LineBlock(
                id: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
                type: "paragraph",
                spans: [
                    .init(
                        type: "text",
                        text: body,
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
            ),
        ])
        return note
    }
}
