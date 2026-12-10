import XCTest
@testable import Katecheo

/// iPad navigation contracts: note opens in detail, group pushes notes in sidebar,
/// 4-tab / tabSidebar shell, tile split chrome. iPhone keeps 4 tabs.
@MainActor
final class IPadNavigationTests: XCTestCase {
    private var hostWindow: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        // NoteDetail autosave (`recordLocalEdit`) can leave prior notes on disk —
        // wipe before every case so selectRow(0) cannot open a stale id.
        LocalNoteCache.saveNotes([])
        LocalSessionCache.clearGroups()
        OnboardingStore.markSettingsGuideSeen()
    }

    override func tearDown() async throws {
        // Release the hosted VC first so any deferred autosave lands, then wipe.
        hostWindow?.rootViewController?.dismiss(animated: false)
        hostWindow?.rootViewController = nil
        hostWindow?.isHidden = true
        hostWindow = nil
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        LocalNoteCache.saveNotes([])
        LocalSessionCache.clearGroups()
        try await super.tearDown()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func makePadWindow(root: UIViewController, size: CGSize = CGSize(width: 1180, height: 820)) -> UIWindow {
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

    func testPad_rootTabs_hasFourDestinations() throws {
        try XCTSkipUnless(isPad, "iPad-only tab chrome")
        let tabs = NativeRootTabBarController()
        tabs.loadViewIfNeeded()
        XCTAssertEqual(tabs.viewControllers?.count, 5)
        XCTAssertTrue(tabs.viewControllers?[0] is NotebookSplitViewController)
        XCTAssertTrue(tabs.viewControllers?[1] is GroupsSplitViewController)
        XCTAssertTrue(tabs.viewControllers?[2] is UINavigationController)
        XCTAssertTrue(tabs.viewControllers?[3] is UINavigationController)
        XCTAssertTrue(tabs.viewControllers?[4] is UINavigationController)
        // tabSidebar is applied outside XCTest (hangs drawHierarchy in unit-test windows).
        // Assert the four destinations + a11y id used under the test host.
        XCTAssertEqual(tabs.view.accessibilityIdentifier, "pad.shell.tabs")
        if #available(iOS 18.0, *) {
            tabs.mode = .tabSidebar
            XCTAssertEqual(tabs.mode, .tabSidebar)
        }
    }

    func testPad_selectingNote_opensInSecondaryColumn() throws {
        try XCTSkipUnless(isPad, "iPad-only split detail routing")

        var titled = NativeAPIClient.emptyNote(id: "pad-select-note")
        titled.title = "Nota iPad"
        titled.body.blocks = [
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
        LocalNoteCache.saveNotes([titled])

        let tabs = NativeRootTabBarController()
        _ = makePadWindow(root: tabs)
        tabs.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()

        let split = try XCTUnwrap(tabs.viewControllers?.first as? NotebookSplitViewController)
        _ = split.view
        split.view.layoutIfNeeded()
        let list = split.listViewController
        list.loadViewIfNeeded()
        list.beginAppearanceTransition(true, animated: false)
        list.endAppearanceTransition()
        list.view.layoutIfNeeded()
        // Open the exact note — avoid selectRow(0) picking a stale autosaved sibling.
        split.showNote(NoteDetailViewController(noteId: titled.id, initial: titled), animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        XCTAssertEqual(split.selectedNoteId, titled.id)
        XCTAssertEqual(split.openDetailNoteId, titled.id)
        XCTAssertEqual(list.testing_highlightedNoteId, titled.id)

        let detail = try XCTUnwrap(
            (split.viewController(for: .secondary) as? UINavigationController)?
                .topViewController as? NoteDetailViewController
        )
        detail.ensureEditorContentVisible()
        XCTAssertTrue(
            detail.testing_editor.testing_plainText.contains("Nota iPad"),
            "Detail editor must show the selected note title"
        )
        XCTAssertNil(
            detail.navigationItem.leftBarButtonItem,
            "Secondary must not show the empty displayMode circle"
        )

        // Tile contract: real window frames of the list container vs note.editor.
        split.view.setNeedsLayout()
        split.view.layoutIfNeeded()
        PadChrome.ensureSecondaryContentClearsPrimary(on: split)
        detail.view.setNeedsLayout()
        detail.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        PadChrome.ensureSecondaryContentClearsPrimary(on: split)
        detail.view.layoutIfNeeded()

        XCTAssertEqual(
            split.preferredDisplayMode,
            .oneBesideSecondary,
            "preferredDisplayMode must stay beside after opening a note"
        )
        XCTAssertFalse(split.isCollapsed, "Regular-width iPad host must keep the split expanded")

        let listView = list.view!
        let listFrame = listView.convert(listView.bounds, to: nil)
        let textView = detail.testing_editor.testing_textView
        textView.layoutIfNeeded()
        let editorFrame = textView.convert(textView.bounds, to: nil)
        XCTAssertFalse(listFrame.isEmpty, "Primary list frame must be non-empty")
        XCTAssertFalse(editorFrame.isEmpty, "UITextView frame must be non-empty")
        XCTAssertGreaterThanOrEqual(
            editorFrame.minX,
            listFrame.maxX - 2,
            "UITextView must start to the right of the Caderno list; editor.minX=\(editorFrame.minX) list.maxX=\(listFrame.maxX) displayMode=\(split.displayMode.rawValue) extraInset=\(split.viewController(for: .secondary)?.additionalSafeAreaInsets.left ?? -1)"
        )
        // Leading-aligned Notes margins (~20pt) relative to the list trailing edge.
        XCTAssertLessThanOrEqual(
            editorFrame.minX,
            listFrame.maxX + 40,
            "Editor must sit within ~40pt of the detail column leading edge; editor.minX=\(editorFrame.minX) list.maxX=\(listFrame.maxX)"
        )
    }

    func testPad_selectingGroup_pushesNotesInSidebar() throws {
        try XCTSkipUnless(isPad, "iPad-only groups double column")

        let group = Self.sampleGroup()
        LocalSessionCache.saveGroups([group])

        let tabs = NativeRootTabBarController()
        _ = makePadWindow(root: tabs)
        tabs.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()
        tabs.selectedIndex = 1

        let split = try XCTUnwrap(tabs.viewControllers?[1] as? GroupsSplitViewController)
        XCTAssertEqual(split.style, .doubleColumn)
        _ = split.view
        split.view.layoutIfNeeded()
        let groups = split.groupsListViewController
        groups.loadViewIfNeeded()
        groups.testing_replaceGroups([group])
        XCTAssertEqual(groups.testing_filteredCount, 1)

        if groups.splitViewController is GroupsSplitViewController {
            groups.testing_selectRow(at: 0)
        } else {
            split.showGroup(group, animated: false)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))

        XCTAssertEqual(split.selectedGroupId, group.id)
        XCTAssertNotNil(split.openGroupNotesList)
        XCTAssertEqual(split.openGroupNotesList?.testing_groupId, group.id)
    }

    func testPad_toolsAndProfile_presentAsFormSheets() throws {
        try XCTSkipUnless(isPad, "iPad-only Tools/Profile sheets")
        // The Caderno auto-presents a full-screen sign-in when it is empty and signed out
        // (the cache is wiped in setUp). That raced with the Tools sheet and made this test
        // read the sign-in (style fullScreen) instead. Skip the auto sign-in for this case.
        OnboardingStore.setSkipAutoSignInForTesting(true)
        defer { OnboardingStore.setSkipAutoSignInForTesting(false) }

        let tabs = NativeRootTabBarController()
        _ = makePadWindow(root: tabs, size: CGSize(width: 1180, height: 820))
        tabs.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()
        // Stay on Caderno — sheets keep the previous section visible behind.
        XCTAssertEqual(tabs.selectedIndex, 0)
        tabs.presentedViewController?.dismiss(animated: false)
        waitUntilPresentedCleared(on: tabs, timeout: 2.0)

        tabs.presentToolsSheet(animated: false)
        let toolsNav = try XCTUnwrap(
            waitForPresentedNav(on: tabs, accessibilityId: "pad.sheet.tools", timeout: 2.0),
            "Tools must present a modal navigation controller"
        )
        XCTAssertEqual(tabs.selectedIndex, 0, "Caderno stays selected behind the Tools panel")
        XCTAssertEqual(toolsNav.modalPresentationStyle, .formSheet)
        XCTAssertTrue(toolsNav.viewControllers.first is VersesHomeViewController)
        XCTAssertNotNil(toolsNav.viewControllers.first?.navigationItem.leftBarButtonItem)

        // Dismiss from the tab host — sheet dismiss completion can fire before
        // `presentedViewController` clears when dismissing the child nav directly.
        tabs.dismiss(animated: false)
        waitUntilPresentedCleared(on: tabs, timeout: 2.0)

        tabs.presentProfileSheet(animated: false)
        let profileNav = try XCTUnwrap(
            waitForPresentedNav(on: tabs, accessibilityId: "pad.sheet.profile", timeout: 2.0),
            "Profile must present a modal navigation controller"
        )
        XCTAssertEqual(tabs.selectedIndex, 0, "Caderno stays selected behind the Profile panel")
        XCTAssertTrue(
            profileNav.modalPresentationStyle == .formSheet
                || profileNav.modalPresentationStyle == .pageSheet
        )
        XCTAssertTrue(profileNav.viewControllers.first is ProfileViewController)
    }

    private func waitForPresentedNav(
        on host: UIViewController,
        accessibilityId: String,
        timeout: TimeInterval
    ) -> UINavigationController? {
        let exp = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (host.presentedViewController as? UINavigationController)?
                    .view.accessibilityIdentifier == accessibilityId
            },
            object: nil
        )
        wait(for: [exp], timeout: timeout)
        return host.presentedViewController as? UINavigationController
    }

    private func waitUntilPresentedCleared(on host: UIViewController, timeout: TimeInterval) {
        let exp = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in host.presentedViewController == nil },
            object: nil
        )
        wait(for: [exp], timeout: timeout)
    }

    func testPhone_toolsAndProfile_areTabsNotSheets() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone tab contract")

        OnboardingStore.markSettingsGuideSeen()
        let tabs = NativeRootTabBarController()
        _ = makePadWindow(root: tabs, size: CGSize(width: 390, height: 844))
        tabs.loadViewIfNeeded()
        tabs.presentedViewController?.dismiss(animated: false)

        tabs.presentToolsSheet(animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(tabs.selectedIndex, NativeRootTabBarController.toolsIndex)
        XCTAssertNil(
            (tabs.presentedViewController as? UINavigationController)?
                .view.accessibilityIdentifier,
            "iPhone Tools stays a tab — no pad.sheet.tools"
        )
        XCTAssertTrue(
            (tabs.selectedViewController as? UINavigationController)?.viewControllers.first is VersesHomeViewController
        )

        tabs.presentProfileSheet(animated: false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(tabs.selectedIndex, NativeRootTabBarController.profileIndex)
        XCTAssertTrue(
            (tabs.selectedViewController as? UINavigationController)?.viewControllers.first is ProfileViewController
        )
    }

    func testPhone_editorHorizontalInset_matchesPre136() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone editor inset")
        let detail = NoteDetailViewController(noteId: "phone-inset", initial: NativeAPIClient.emptyNote(id: "phone-inset"))
        _ = makePadWindow(root: UINavigationController(rootViewController: detail), size: CGSize(width: 390, height: 844))
        detail.loadViewIfNeeded()
        detail.view.layoutIfNeeded()
        let inset = detail.testing_editor.testing_textView.textContainerInset.left
        XCTAssertEqual(
            inset,
            PadChrome.phoneEditorHorizontalInset,
            accuracy: 0.5,
            "iPhone editor left inset must equal pre-#136 value (\(PadChrome.phoneEditorHorizontalInset))"
        )
        XCTAssertEqual(inset, 16, accuracy: 0.5)
    }

    func testPad_editorFormatToolbar_clearsSystemAssistantAndDocks() throws {
        try XCTSkipUnless(isPad, "iPad format toolbar")

        var note = NativeAPIClient.emptyNote(id: "pad-toolbar")
        note.title = "Nota"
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
        // Seed the note on disk so closing it is a no-op (unchanged content → no `persist()`,
        // which would otherwise enqueue/mark this note asynchronously AFTER the cache is wiped
        // and pollute later Caderno list tests that select row 0).
        LocalNoteCache.saveNotes([note])
        let detail = NoteDetailViewController(noteId: note.id, initial: note)
        let nav = UINavigationController(rootViewController: detail)
        _ = makePadWindow(root: nav, size: CGSize(width: 900, height: 700))
        // Closing the note flushes it through an async `persist()`; do that here, let it land and
        // wipe the cache so the flush can't leak into the next suite's Caderno list (row 0).
        defer {
            nav.setViewControllers([UIViewController()], animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            LocalNoteCache.saveNotes([])
        }
        detail.loadViewIfNeeded()
        detail.view.layoutIfNeeded()
        let editor = detail.testing_editor
        editor.testing_forcePadDockedToolbar()
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        XCTAssertTrue(
            editor.testing_inputAssistantBarButtonGroupsAreEmpty(),
            "iPad inputAssistantItem leading/trailing groups must be empty"
        )
        XCTAssertTrue(
            editor.testing_isFormattingToolbarVisible(),
            "Katecheo format toolbar must be visible while editing on iPad"
        )
        let frame = try XCTUnwrap(
            editor.testing_dockedFormatToolbarFrame(),
            "Docked toolbar must be in the hierarchy with a real frame"
        )
        XCTAssertGreaterThan(frame.width, 100)
        XCTAssertGreaterThan(frame.height, 40)
    }

    func testPad_notebookSplit_tilesBesideNeverOverlay() throws {
        try XCTSkipUnless(isPad, "iPad-only column metrics")
        let split = NotebookSplitViewController()
        _ = makePadWindow(root: split)
        _ = split.view
        split.view.layoutIfNeeded()
        XCTAssertEqual(split.preferredPrimaryColumnWidthFraction, PadChrome.notebookPrimaryFraction, accuracy: 0.001)
        XCTAssertEqual(split.minimumPrimaryColumnWidth, PadChrome.notebookPrimaryMin)
        XCTAssertEqual(split.maximumPrimaryColumnWidth, PadChrome.notebookPrimaryMax)
        XCTAssertEqual(split.preferredDisplayMode, .oneBesideSecondary)
        if #available(iOS 16.0, *) {
            XCTAssertEqual(split.preferredSplitBehavior, .tile)
        }
        XCTAssertNotEqual(split.displayMode, .oneOverSecondary)
        XCTAssertNotEqual(split.displayMode, .primaryOverlay)
    }

    func testPad_groupsSplit_isDoubleColumn() throws {
        try XCTSkipUnless(isPad, "iPad-only double column")
        let split = GroupsSplitViewController()
        _ = split.view
        XCTAssertEqual(split.style, .doubleColumn)
        XCTAssertEqual(split.preferredPrimaryColumnWidthFraction, PadChrome.notebookPrimaryFraction, accuracy: 0.001)
        if #available(iOS 16.0, *) {
            XCTAssertEqual(split.preferredSplitBehavior, .tile)
        }
    }

    func testPad_listRoots_preferLargeTitles() throws {
        try XCTSkipUnless(isPad, "iPad list title chrome")
        let caderno = NotebookListViewController()
        let grupos = GroupsListViewController()
        let tools = VersesHomeViewController()
        let profile = ProfileViewController()
        for root in [caderno as UIViewController, grupos, tools, profile] {
            let nav = UINavigationController(rootViewController: root)
            KCChrome.style(navigationController: nav)
            _ = makePadWindow(root: nav)
            root.loadViewIfNeeded()
            root.viewWillAppear(false)
            XCTAssertTrue(nav.navigationBar.prefersLargeTitles, "\(type(of: root)) nav prefers large titles")
            XCTAssertEqual(
                root.navigationItem.largeTitleDisplayMode,
                .always,
                "\(type(of: root)) largeTitleDisplayMode must be .always"
            )
        }
    }

    func testPhone_hasFiveTabs() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "iPhone tab contract")
        let tabs = NativeRootTabBarController()
        tabs.loadViewIfNeeded()
        XCTAssertEqual(tabs.viewControllers?.count, 5)
    }

    private static func sampleGroup() -> NativeAPIClient.GroupDTO {
        NativeAPIClient.GroupDTO(
            id: "g-ipad-1",
            name: "Grupo iPad",
            description: "",
            visibility: "private",
            postPolicy: "members",
            createdBy: "u1",
            memberCount: 1,
            myRole: "admin",
            myStatus: "accepted",
            updatedAt: "2026-11-10T00:00:00Z",
            published: nil
        )
    }

    func testPad_editorInset_isDynamicWithWidthAndSymmetric() {
        var previous: CGFloat = 0
        for width in stride(from: CGFloat(320), through: 1500, by: 60) {
            let inset = PadChrome.editorHorizontalInset(forWidth: width)
            XCTAssertGreaterThanOrEqual(inset, PadChrome.editorHorizontalInset)
            XCTAssertLessThanOrEqual(inset, 96)
            XCTAssertGreaterThanOrEqual(inset, previous, "margin never shrinks as the editor widens")
            previous = inset
        }
        XCTAssertGreaterThan(
            PadChrome.editorHorizontalInset(forWidth: 1180),
            PadChrome.editorHorizontalInset(forWidth: 805),
            "margins follow the editor width (columns hidden → wider note → wider margins)"
        )
    }
}
