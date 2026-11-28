import UIKit
import XCTest

/// iPad XCUITest: editor not covered by list sidebar (tile geometry), large titles on
/// list roots, Caderno/Grupos detail editor content. Skips on iPhone destinations.
final class IPadChromeUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        let idiom = UIDevice.current.userInterfaceIdiom
        try XCTSkipUnless(idiom == .pad, "iPad Simulator only")
    }

    /// Portrait + landscape: note detail column starts to the right of the list sidebar.
    func testIPad_editorNotCoveredBySidebar_portraitAndLandscape() throws {
        let app = launchApp(seedNotes: true, openGrupos: false)

        let caderno = app.otherElements["caderno.list"]
        XCTAssertTrue(caderno.waitForExistence(timeout: 15), "Caderno list should appear")

        let cadernoRow = app.cells.matching(
            NSPredicate(format: "label CONTAINS %@", "Nota UITest Caderno")
        ).firstMatch
        XCTAssertTrue(cadernoRow.waitForExistence(timeout: 8), "Seeded Caderno note row should exist")
        tapRow(cadernoRow)

        let editor = app.textViews["note.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Caderno editor should open")

        // Prefer split column hosts — `caderno.list` / `note.editor` a11y frames can
        // falsely report x=0 while already tiled beside (same class of bug as unit tests).
        waitForSecondaryBesidePrimary(in: app, timeout: 4)
        assertSecondaryBesidePrimary(in: app, editor: editor, context: "portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        waitForSecondaryBesidePrimary(in: app, timeout: 4)
        assertSecondaryBesidePrimary(in: app, editor: editor, context: "landscape")

        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    /// List roots show a large / navigation title (Caderno, Grupos, Ferramentas, Perfil).
    func testIPad_listRoots_showLargeTitles() throws {
        let app = launchApp(seedNotes: false)

        XCTAssertTrue(
            app.otherElements["caderno.list"].waitForExistence(timeout: 15)
                || app.navigationBars.element.waitForExistence(timeout: 5),
            "Main shell should appear"
        )

        assertNavTitle(
            in: app,
            names: ["Caderno", "Notebook", "Cuaderno"],
            context: "Caderno"
        )

        tapDestination(in: app, index: 1, labels: ["Grupos", "Groups"], identifier: "tab.grupos")
        XCTAssertTrue(
            app.otherElements["grupos.list"].waitForExistence(timeout: 8),
            "Grupos list should appear"
        )
        assertNavTitle(in: app, names: ["Grupos", "Groups"], context: "Grupos")

        tapDestination(
            in: app,
            index: 2,
            labels: ["Ferramentas", "Tools", "Herramientas"],
            identifier: "tab.ferramentas"
        )
        assertNavTitle(
            in: app,
            names: ["Ferramentas", "Tools", "Herramientas"],
            context: "Ferramentas"
        )
        // Tools is a formSheet on iPad — dismiss before opening Profile.
        dismissPadUtilitySheetIfPresent(in: app)

        tapDestination(
            in: app,
            index: 3,
            labels: ["Perfil", "Profile"],
            identifier: "tab.perfil"
        )
        assertNavTitle(in: app, names: ["Perfil", "Profile"], context: "Perfil")
        dismissPadUtilitySheetIfPresent(in: app)
    }

    /// Caderno detail: seeded note title/body via accessibility.
    func testIPad_cadernoNote_detailEditorShowsTitleAndBody() throws {
        let app = launchApp(seedNotes: true, openGrupos: false)

        let caderno = app.otherElements["caderno.list"]
        XCTAssertTrue(caderno.waitForExistence(timeout: 15), "Caderno list should appear")

        let cadernoRow = app.cells.matching(
            NSPredicate(format: "label CONTAINS %@", "Nota UITest Caderno")
        ).firstMatch
        XCTAssertTrue(cadernoRow.waitForExistence(timeout: 8), "Seeded Caderno note row should exist")
        tapRow(cadernoRow)

        assertEditor(
            in: app,
            title: "Nota UITest Caderno",
            body: "Corpo da nota no Caderno.",
            context: "Caderno"
        )
    }

    /// Production default: tabSidebar expanded in landscape with `.tile` layout.
    /// Taps a real hittable note row (no coordinate fallback) and asserts the editor
    /// sits beside the list, not covered by the main-menu sidebar.
    func testIPad_sidebarExpandedLandscape_hittableRow_editorBesideList() throws {
        let app = launchApp(seedNotes: true, openGrupos: false, expandTabSidebar: true)

        XCUIDevice.shared.orientation = .landscapeLeft
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))

        let caderno = app.otherElements["caderno.list"]
        XCTAssertTrue(caderno.waitForExistence(timeout: 15), "Caderno list should appear")

        let cadernoRow = app.cells.matching(
            NSPredicate(format: "label CONTAINS %@", "Nota UITest Caderno")
        ).firstMatch
        XCTAssertTrue(cadernoRow.waitForExistence(timeout: 8), "Seeded Caderno note row should exist")

        // Honesty: must be a real hittable element under tiled sidebar — no coordinate tap.
        let hittableDeadline = Date().addingTimeInterval(6)
        while Date() < hittableDeadline, !cadernoRow.isHittable {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        XCTAssertTrue(
            cadernoRow.isHittable,
            "sidebar-expanded landscape: note row must be hittable (tiled layout, not under sidebar)"
        )
        cadernoRow.tap()

        let editor = app.textViews["note.editor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "Caderno editor should open")

        waitForSecondaryBesidePrimary(in: app, timeout: 5)
        assertSecondaryBesidePrimary(
            in: app,
            editor: editor,
            context: "sidebar-expanded landscape"
        )

        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
    }

    /// Grupos detail: launch on Grupos, open group → note, assert title/body a11y.
    func testIPad_groupNote_detailEditorShowsTitleAndBody() throws {
        let app = launchApp(seedNotes: true, openGrupos: true)

        let gruposList = app.otherElements["grupos.list"]
        XCTAssertTrue(gruposList.waitForExistence(timeout: 15), "Grupos list should appear")

        let groupRow = app.cells.matching(
            NSPredicate(format: "label CONTAINS %@", "Grupo UITest")
        ).firstMatch
        XCTAssertTrue(groupRow.waitForExistence(timeout: 8), "Seeded group row should exist")
        tapRow(groupRow)

        let groupNotes = app.otherElements["caderno.group.list"]
        XCTAssertTrue(groupNotes.waitForExistence(timeout: 8), "Group notes list should push in sidebar")

        let groupNoteRow = app.cells.matching(
            NSPredicate(format: "label CONTAINS %@", "Nota UITest Grupo")
        ).firstMatch
        XCTAssertTrue(groupNoteRow.waitForExistence(timeout: 8), "Seeded group note row should exist")
        tapRow(groupNoteRow)

        assertEditor(
            in: app,
            title: "Nota UITest Grupo",
            body: "Corpo publicado no grupo.",
            context: "Grupos"
        )
    }

    // MARK: - Helpers

    /// tabSidebar can leave list cells existing but not hittable; coordinate-tap the center.
    private func tapRow(_ element: XCUIElement) {
        if element.isHittable {
            element.tap()
            return
        }
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !element.isHittable {
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    private func launchApp(
        seedNotes: Bool,
        openGrupos: Bool = false,
        expandTabSidebar: Bool = false
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [
            "-katecheoSkipOnboarding",
            "-katecheoSkipSettingsGuide",
            // Full-screen auto sign-in hides tab/toolbar chrome from XCUITest.
            "-katecheoSkipAutoSignIn",
        ]
        if seedNotes {
            app.launchArguments += ["-katecheoUITestSeedNotes"]
        }
        if openGrupos {
            app.launchArguments += ["-katecheoUITestOpenGrupos"]
        }
        if expandTabSidebar {
            // Must match NativeRootTabBarController.expandTabSidebarLaunchArgument.
            app.launchArguments += ["-katecheoUITestExpandTabSidebar"]
        }
        app.launch()
        return app
    }

    private func waitForSecondaryBesidePrimary(in app: XCUIApplication, timeout: TimeInterval) {
        let list = app.otherElements["caderno.list"]
        let editor = app.textViews["note.editor"]
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if list.exists, editor.exists {
                let listFrame = list.frame
                let editorFrame = editor.frame
                let appWidth = app.frame.width
                // Prefer origin when honest; otherwise width proves the editor is not full-bleed.
                if !listFrame.isEmpty, !editorFrame.isEmpty, editorFrame.width > 40 {
                    if editorFrame.minX >= listFrame.maxX - 2 { return }
                    let maxTiledWidth = appWidth - min(listFrame.width, 180) + 24
                    if editorFrame.width < maxTiledWidth { return }
                }
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        }
    }

    /// Tile contract: editor must not be full-bleed under the Caderno list.
    ///
    /// XCUITest a11y frames for split secondary / UITextView often report `minX = 0`
    /// (or the sidebar leading edge) while already tiled — the same class of lie as
    /// unit-test `convert(_:to: nil)`. Width is honest: a full-bleed editor is ~app
    /// width; a tiled editor is roughly `appWidth - listWidth`.
    private func assertSecondaryBesidePrimary(
        in app: XCUIApplication,
        editor: XCUIElement,
        context: String
    ) {
        let list = app.otherElements["caderno.list"]
        XCTAssertTrue(list.waitForExistence(timeout: 5), "\(context): caderno.list")
        XCTAssertTrue(editor.waitForExistence(timeout: 5), "\(context): note.editor")

        let listFrame = list.frame
        let editorFrame = editor.frame
        let appWidth = app.frame.width
        XCTAssertFalse(listFrame.isEmpty, "\(context): Caderno list frame must be non-empty")
        XCTAssertFalse(editorFrame.isEmpty, "\(context): note.editor frame must be non-empty")
        XCTAssertGreaterThan(
            editorFrame.width,
            40,
            "\(context): note.editor frame should be a real text view, not a degenerate a11y box"
        )

        let maxTiledWidth = appWidth - min(listFrame.width, 180) + 24
        XCTAssertLessThan(
            editorFrame.width,
            maxTiledWidth,
            "\(context): editor width \(editorFrame.width) looks full-bleed under the list (app=\(appWidth), listWidth=\(listFrame.width)) — detail must tile beside"
        )

        // When a11y reports a believable origin, also require leading-aligned Notes margins.
        if editorFrame.minX > listFrame.minX + 1 {
            XCTAssertGreaterThanOrEqual(
                editorFrame.minX,
                listFrame.maxX - 2,
                "\(context): textView.minX (\(editorFrame.minX)) must be >= list.maxX (\(listFrame.maxX))"
            )
            XCTAssertLessThanOrEqual(
                editorFrame.minX,
                listFrame.maxX + 40,
                "\(context): textView.minX (\(editorFrame.minX)) must be within ~40pt of the detail column leading edge (list.maxX=\(listFrame.maxX))"
            )
        }
    }

    private func dismissPadUtilitySheetIfPresent(in app: XCUIApplication) {
        let done = app.buttons["pad.sheet.done"].firstMatch
        if done.waitForExistence(timeout: 2), done.isHittable {
            done.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            return
        }
        let labeled = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Fechar", "Done")
        ).firstMatch
        if labeled.waitForExistence(timeout: 1), labeled.isHittable {
            labeled.tap()
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        }
    }

    /// Profile / Tools open as formSheet panels on iPad; Caderno stays behind.
    func testIPad_profileAndTools_presentAsSheets() throws {
        let app = launchApp(seedNotes: false)

        XCTAssertTrue(
            app.otherElements["caderno.list"].waitForExistence(timeout: 15)
                || app.navigationBars.element.waitForExistence(timeout: 5),
            "Main shell should appear"
        )

        tapDestination(
            in: app,
            index: 2,
            labels: ["Ferramentas", "Tools", "Herramientas"],
            identifier: "tab.ferramentas"
        )
        let toolsSheet = app.otherElements["pad.sheet.tools"]
        XCTAssertTrue(
            toolsSheet.waitForExistence(timeout: 6)
                || app.navigationBars.matching(
                    NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Ferramentas", "Tools", "Herramientas")
                ).firstMatch.waitForExistence(timeout: 4),
            "Tools should present as a modal panel on iPad"
        )
        // Caderno list remains in the hierarchy behind the sheet.
        XCTAssertTrue(
            app.otherElements["caderno.list"].exists
                || app.otherElements["caderno.split"].exists,
            "Caderno should stay visible behind the Tools panel"
        )
        let done = app.buttons["pad.sheet.done"].firstMatch
        if done.waitForExistence(timeout: 2), done.isHittable {
            done.tap()
        } else {
            app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Fechar", "Done")).firstMatch.tap()
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))

        tapDestination(
            in: app,
            index: 3,
            labels: ["Perfil", "Profile"],
            identifier: "tab.perfil"
        )
        let profileSheet = app.otherElements["pad.sheet.profile"]
        XCTAssertTrue(
            profileSheet.waitForExistence(timeout: 6)
                || app.navigationBars.matching(
                    NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Perfil", "Profile")
                ).firstMatch.waitForExistence(timeout: 4),
            "Profile should present as a modal panel on iPad"
        )
    }

    private func assertNavTitle(in app: XCUIApplication, names: [String], context: String) {
        let predicate = NSPredicate(
            format: names.map { _ in "label CONTAINS[c] %@" }.joined(separator: " OR "),
            argumentArray: names
        )
        let bar = app.navigationBars.matching(predicate).firstMatch
        let staticTitle = app.staticTexts.matching(predicate).firstMatch
        XCTAssertTrue(
            bar.waitForExistence(timeout: 6) || staticTitle.waitForExistence(timeout: 2),
            "\(context): large/navigation title should exist (\(names.joined(separator: "/")))"
        )
    }

    /// Prefer legacy menu cells, then a single tab identifier match, then label.
    private func tapDestination(
        in app: XCUIApplication,
        index: Int,
        labels: [String],
        identifier: String
    ) {
        let menuCell = app.otherElements["pad.main.menu.\(index)"]
        if menuCell.waitForExistence(timeout: 1) {
            menuCell.tap()
            return
        }
        // tabSidebar duplicates identifiers — always take the first match.
        let byId = app.descendants(matching: .any).matching(identifier: identifier).element(boundBy: 0)
        if byId.waitForExistence(timeout: 2), byId.isHittable {
            byId.tap()
            return
        }
        let predicate = NSPredicate(
            format: labels.map { _ in "label CONTAINS[c] %@" }.joined(separator: " OR "),
            argumentArray: labels
        )
        let tab = app.tabBars.buttons.matching(predicate).element(boundBy: 0)
        if tab.waitForExistence(timeout: 3) {
            tab.tap()
            return
        }
        let any = app.buttons.matching(predicate).element(boundBy: 0)
        if any.waitForExistence(timeout: 3) {
            any.tap()
        }
    }

    private func assertEditor(
        in app: XCUIApplication,
        title: String,
        body: String,
        context: String
    ) {
        let titleField = app.otherElements["note.editor.title"]
        let bodyField = app.otherElements["note.editor.body"]
        let editor = app.textViews["note.editor"]

        XCTAssertTrue(
            editor.waitForExistence(timeout: 10)
                || titleField.waitForExistence(timeout: 2),
            "\(context): detail editor should appear after selecting a note"
        )

        if titleField.exists {
            let titleValue = (titleField.value as? String) ?? titleField.label
            XCTAssertTrue(
                titleValue.contains(title),
                "\(context): title accessibility value must include “\(title)”; got: \(titleValue)"
            )
        }

        if bodyField.exists {
            let bodyValue = (bodyField.value as? String) ?? bodyField.label
            XCTAssertTrue(
                bodyValue.contains(body),
                "\(context): body accessibility value must include “\(body)”; got: \(bodyValue)"
            )
        }

        if editor.exists {
            let editorValue = (editor.value as? String) ?? ""
            XCTAssertTrue(
                editorValue.contains(title),
                "\(context): editor value must include title “\(title)”; got: \(editorValue.prefix(120))"
            )
            XCTAssertTrue(
                editorValue.contains(body),
                "\(context): editor value must include body “\(body)”; got: \(editorValue.prefix(160))"
            )
            XCTAssertFalse(editor.label.isEmpty, "\(context): editor accessibility label should be set")
        } else {
            XCTAssertTrue(
                titleField.exists && bodyField.exists,
                "\(context): expected note.editor or title+body probes"
            )
        }
    }
}
