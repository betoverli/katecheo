import UIKit

/// iPad-only chrome helpers: column metrics, reading insets, split tiling, utility sheets.
/// iPhone keeps the classic 4-tab shell.
enum PadChrome {
    static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    /// Mail-like message-list width (~340–375pt on iPad), still tiling beside the editor.
    static let notebookPrimaryFraction: CGFloat = 0.34
    static let notebookPrimaryMin: CGFloat = 320
    static let notebookPrimaryMax: CGFloat = 375

    /// Minimum horizontal text-container inset on regular-width iPad (Notes-like margin).
    static let editorHorizontalInset: CGFloat = 20

    /// Symmetric iPad editor margin for a column of `width`: grows with the window
    /// (~4% per side) and, on very wide columns, centers a readable measure — the
    /// same value is used for left and right so both margins always match.
    static func editorHorizontalInset(forWidth width: CGFloat) -> CGFloat {
        guard width > 0 else { return editorHorizontalInset }
        let proportional = min(max(width * 0.04, editorHorizontalInset), 48)
        let centering = (width - editorMaxReadableWidth) / 2
        return max(proportional, centering)
    }

    /// Pre-#136 iPhone / compact text-container inset (`KCDesign.Space.md`).
    static let phoneEditorHorizontalInset: CGFloat = 16

    /// Max text measure on very wide windows (extra width becomes equal side margins).
    static let editorMaxReadableWidth: CGFloat = 820

    /// Large form sheet size (Profile / Tools) — App Store account–like panel.
    static let utilitySheetSize = CGSize(width: 540, height: 720)

    /// True when Tools/Profile should open as a modal panel (regular-width iPad).
    static func presentsUtilitySheets(for traits: UITraitCollection) -> Bool {
        isPad && traits.horizontalSizeClass == .regular
    }

    /// Apply Notes-folder split chrome: beside (tile), never overlay the detail.
    /// Assignments are idempotent — re-setting the same preferred* values every
    /// layout pass can keep UIKit invalidating layout (XCTest hang).
    @MainActor
    static func applyNotesFolderSplitChrome(
        to split: UISplitViewController,
        primaryFraction: CGFloat = notebookPrimaryFraction,
        min: CGFloat = notebookPrimaryMin,
        max: CGFloat = notebookPrimaryMax
    ) {
        if #available(iOS 16.0, *) {
            // Tile displaces columns; `.overlay` hid note text under the list (TF 499).
            if split.preferredSplitBehavior != .tile {
                split.preferredSplitBehavior = .tile
            }
        }
        if split.preferredDisplayMode != .oneBesideSecondary {
            split.preferredDisplayMode = .oneBesideSecondary
        }
        if !split.presentsWithGesture {
            split.presentsWithGesture = true
        }
        if #available(iOS 14.5, *) {
            if split.displayModeButtonVisibility != .never {
                split.displayModeButtonVisibility = .never
            }
        }
        if abs(split.preferredPrimaryColumnWidthFraction - primaryFraction) > 0.0001 {
            split.preferredPrimaryColumnWidthFraction = primaryFraction
        }
        if split.minimumPrimaryColumnWidth != min {
            split.minimumPrimaryColumnWidth = min
        }
        if split.maximumPrimaryColumnWidth != max {
            split.maximumPrimaryColumnWidth = max
        }
        // Sidebar chrome so UIKit reserves a real leading safe-area on the secondary
        // (floating card still looks like Notes; detail content must not draw under it).
        if split.primaryBackgroundStyle != .sidebar {
            split.primaryBackgroundStyle = .sidebar
        }
        // Only force-show primary when UIKit hid it (`.secondaryOnly`). Calling
        // `show(.primary)` on every detail swap can re-layout panels full-bleed.
        if !split.isCollapsed, split.view.window != nil, split.displayMode == .secondaryOnly {
            split.show(.primary)
        }
    }

    /// If UIKit flips into overlay / secondary-only, snap back to beside.
    /// Only when the host is wide enough for two columns — setting
    /// `preferredDisplayMode` in a narrow XCTest window (e.g. 390pt) while
    /// UIKit keeps overlay causes an infinite layout loop / hang.
    @MainActor
    static func enforceBesideDisplayMode(on split: UISplitViewController) {
        guard !split.isCollapsed else { return }
        let minWidthForTile = notebookPrimaryMin + 280
        guard split.view.bounds.width >= minWidthForTile else { return }
        let broken: Bool
        switch split.displayMode {
        case .oneOverSecondary, .primaryOverlay, .secondaryOnly:
            broken = true
        default:
            broken = false
        }
        guard broken else { return }
        // Re-apply only the deltas — avoid layout thrash inside viewDidLayoutSubviews.
        applyNotesFolderSplitChrome(to: split)
    }

    /// Real on-screen frame of a split column VC's view in window coordinates.
    /// Uses `convert(_:to: nil)` only — never `primaryColumnWidth` or a custom
    /// `accessibilityFrame`.
    @MainActor
    static func columnWindowFrame(
        for column: UISplitViewController.Column,
        in split: UISplitViewController
    ) -> CGRect? {
        guard let columnView = split.viewController(for: column)?.view, columnView.window != nil else {
            return nil
        }
        return columnView.convert(columnView.bounds, to: nil)
    }

    /// Keep secondary *content* clear of the Caderno/Grupos list column.
    ///
    /// On recent iPadOS the primary can paint as a floating card while the secondary
    /// VC still reports a full-bleed frame (`convert` → x=0). UIKit usually already
    /// puts the clearance in `safeAreaInsets.left`; NoteDetail pins to that guide.
    ///
    /// Only invent `additionalSafeAreaInsets` when a real editor text view is still
    /// under the list in **window** coordinates — never from column-VC frames alone
    /// (those double-count when already tiled). Clear the invent when the editor
    /// already clears the list, or when collapsed / no editor.
    @MainActor
    static func ensureSecondaryContentClearsPrimary(on split: UISplitViewController) {
        guard let secondary = split.viewController(for: .secondary) else { return }
        guard !split.isCollapsed,
              let primaryView = split.viewController(for: .primary)?.view,
              let secondaryView = secondary.view,
              primaryView.window != nil,
              secondaryView.window != nil
        else {
            if secondary.additionalSafeAreaInsets.left != 0 {
                secondary.additionalSafeAreaInsets.left = 0
            }
            return
        }

        // Opaque list column — no ghosting of editor ink through the floating panel.
        if primaryView.backgroundColor != KCDesign.screenBackground {
            primaryView.backgroundColor = KCDesign.screenBackground
        }

        let listFrame = primaryView.convert(primaryView.bounds, to: nil)
        guard !listFrame.isEmpty, listFrame.width > 40 else { return }

        // Prefer the live note editor — its window frame is honest even when the
        // secondary column VC's convert lies at x=0.
        if let textView = findNoteEditorTextView(in: secondary) {
            textView.layoutIfNeeded()
            let editorFrame = textView.convert(textView.bounds, to: nil)
            if editorFrame.isEmpty || editorFrame.width < 20 {
                return
            }
            // Subtract our invent so we can tell UIKit-tiled (system safe area already
            // clears the list) from "only clear because we invented an inset". Clearing
            // invent in the latter case oscillates forever inside viewDidLayoutSubviews.
            let additional = secondary.additionalSafeAreaInsets.left
            let editorMinWithoutInvent = editorFrame.minX - additional
            if editorMinWithoutInvent >= listFrame.maxX - 2 {
                if additional != 0 {
                    secondary.additionalSafeAreaInsets.left = 0
                }
                return
            }
            let needed = max(0, listFrame.maxX - editorMinWithoutInvent)
            if abs(additional - needed) > 0.5 {
                secondary.additionalSafeAreaInsets.left = needed
            }
            return
        }

        // Empty detail / no editor: rely on UIKit safe area only.
        if secondary.additionalSafeAreaInsets.left != 0 {
            secondary.additionalSafeAreaInsets.left = 0
        }
    }

    /// Walk the secondary column for the note body UITextView (`note.editor`).
    @MainActor
    private static func findNoteEditorTextView(in secondary: UIViewController) -> UITextView? {
        let rootView: UIView
        if let nav = secondary as? UINavigationController {
            rootView = nav.topViewController?.view ?? nav.view
        } else {
            rootView = secondary.view
        }
        return findTextView(in: rootView, accessibilityId: "note.editor")
    }

    @MainActor
    private static func findTextView(in view: UIView, accessibilityId: String) -> UITextView? {
        if let textView = view as? UITextView, textView.accessibilityIdentifier == accessibilityId {
            return textView
        }
        for child in view.subviews {
            if let found = findTextView(in: child, accessibilityId: accessibilityId) {
                return found
            }
        }
        return nil
    }

    /// Leading edge of the detail column in window coordinates when tiled.
    /// Prefers a secondary VC frame that already sits beside the primary; otherwise
    /// uses the primary's trailing edge (child VC frames can falsely report x=0).
    @MainActor
    static func secondaryLeadingEdge(in split: UISplitViewController) -> CGFloat? {
        guard let primary = columnWindowFrame(for: .primary, in: split) else { return nil }
        if let secondary = columnWindowFrame(for: .secondary, in: split),
           secondary.minX >= primary.maxX - 2
        {
            return secondary.minX
        }
        return primary.maxX
    }

    /// Present Tools or Profile as a large modal sheet (regular-width iPad).
    @MainActor
    static func presentUtilitySheet(
        root: UIViewController,
        from host: UIViewController,
        animated: Bool = true,
        accessibilityId: String? = nil
    ) {
        precondition(isPad, "Utility sheets are iPad-only; iPhone keeps tab roots")
        let nav: UINavigationController
        if let existing = root as? UINavigationController {
            nav = existing
        } else {
            nav = UINavigationController(rootViewController: root)
            KCChrome.style(navigationController: nav)
            nav.navigationBar.prefersLargeTitles = true
        }
        if let id = accessibilityId {
            nav.view.accessibilityIdentifier = id
        }
        installDoneButton(on: nav.viewControllers.first ?? root, nav: nav)

        nav.modalPresentationStyle = .formSheet
        nav.preferredContentSize = utilitySheetSize
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.selectedDetentIdentifier = .large
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = true
            if #available(iOS 16.0, *) {
                sheet.prefersEdgeAttachedInCompactHeight = true
            }
        }
        var top = host
        while let presented = top.presentedViewController { top = presented }
        top.present(nav, animated: animated)
    }

    @MainActor
    private static func installDoneButton(on root: UIViewController, nav: UINavigationController) {
        // Standard system close (xmark) — no prominent/tinted "done" pill.
        let done = UIBarButtonItem(
            systemItem: .close,
            primaryAction: UIAction { [weak nav] _ in
                nav?.dismiss(animated: true)
            }
        )
        done.accessibilityLabel = String(localized: "Fechar")
        done.accessibilityIdentifier = "pad.sheet.done"
        if root.navigationItem.leftBarButtonItem == nil {
            root.navigationItem.leftBarButtonItem = done
        } else {
            root.navigationItem.rightBarButtonItem = done
        }
    }
}
