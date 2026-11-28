import UIKit

/// Design tokens for Katecheo native UI.
/// Palette follows the notebook app icon: warm paper, leather spine, blue bookmark.
enum KCDesign {
    // MARK: - Colors (light / dark)

    /// Warm bronze accent — primary chrome tint (tabs, buttons, nav).
    static let accent = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.83, green: 0.65, blue: 0.45, alpha: 1) // #D4A574
        }
        return UIColor(red: 0.69, green: 0.48, blue: 0.27, alpha: 1) // #B07A45
    }

    /// Soft warm fill for selected chips / subtle highlights.
    static let accentSoft = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.83, green: 0.65, blue: 0.45, alpha: 0.22)
        }
        return UIColor(red: 0.69, green: 0.48, blue: 0.27, alpha: 0.14)
    }

    /// Notebook spine taupe — secondary brand mark (row spine, icons).
    static let spine = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.55, green: 0.50, blue: 0.45, alpha: 1)
        }
        return UIColor(red: 0.675, green: 0.592, blue: 0.518, alpha: 1) // #AC9784
    }

    /// Blue bookmark ribbon — bible refs / secondary actions.
    static let bookmark = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.35, green: 0.65, blue: 0.95, alpha: 1)
        }
        return UIColor(red: 0.188, green: 0.565, blue: 0.910, alpha: 1) // #3090E8
    }

    /// Warm paper for the note editor body (not tab chrome).
    static let canvas = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.11, green: 0.10, blue: 0.09, alpha: 1) // #1C1A17
        }
        return UIColor(red: 0.961, green: 0.929, blue: 0.878, alpha: 1) // #F5EDE0
    }

    /// Concrete title/body ink on `canvas` — not dynamic `.label` (washes out in split snapshots).
    static func editorInk(for style: UIUserInterfaceStyle) -> UIColor {
        if style == .dark {
            return UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1)
        }
        return UIColor(red: 0.14, green: 0.12, blue: 0.10, alpha: 1)
    }

    /// Elevated card / grouped cell surface.
    static let surface = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.18, green: 0.17, blue: 0.15, alpha: 1) // #2E2B26
        }
        return UIColor(red: 0.996, green: 0.988, blue: 0.973, alpha: 1) // #FEFCF8
    }

    /// Single fill for every root tab (Caderno / Grupos / Ferramentas / Perfil).
    /// Matches the Profile list page — nav, view, and scroll content must all use this.
    static let screenBackground = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.09, green: 0.08, blue: 0.07, alpha: 1)
        }
        return UIColor(red: 0.945, green: 0.910, blue: 0.855, alpha: 1) // #F1E8DA
    }

    /// Grouped lists / settings — same token as `screenBackground` (no lighter header band).
    static var groupedBackground: UIColor { screenBackground }

    static let separator = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(white: 1, alpha: 0.10)
        }
        return UIColor(red: 0.675, green: 0.592, blue: 0.518, alpha: 0.28)
    }

    /// Note editor header band only — stronger than `separator` in dark so the line
    /// stays visible on canvas `#1C1A17`. Light uses the same warm separator hue at a
    /// higher opacity so contrast is comparable to dark (hairline was nearly invisible).
    static let headerDivider = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(white: 1, alpha: 0.22)
        }
        return UIColor(red: 0.675, green: 0.592, blue: 0.518, alpha: 0.52)
    }

    static let danger = UIColor.systemRed

    // MARK: - Typography (Dynamic Type)

    static func displayTitle() -> UIFont {
        preferred(.largeTitle, weight: .bold)
    }

    static func screenTitle() -> UIFont {
        preferred(.title2, weight: .semibold)
    }

    static func sectionHeader() -> UIFont {
        preferred(.footnote, weight: .semibold)
    }

    static func rowTitle() -> UIFont {
        preferred(.body, weight: .semibold)
    }

    static func rowSubtitle() -> UIFont {
        preferred(.subheadline, weight: .regular)
    }

    static func caption() -> UIFont {
        preferred(.caption1, weight: .medium)
    }

    static func body() -> UIFont {
        preferred(.body, weight: .regular)
    }

    static func headline() -> UIFont {
        preferred(.headline, weight: .semibold)
    }

    static func preferred(_ style: UIFont.TextStyle, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style)
        let descriptor = base.fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: weight],
        ])
        let sized = UIFont(descriptor: descriptor, size: base.pointSize)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: sized)
    }

    // MARK: - Spacing

    enum Space {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32
        static let xxl: CGFloat = 48
    }

    // MARK: - Radii

    enum Radius {
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 22
        static let pill: CGFloat = 999
    }

    // MARK: - Shadow / material

    static func applyCardShadow(to layer: CALayer) {
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = UITraitCollection.current.userInterfaceStyle == .dark ? 0.35 : 0.08
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.shadowRadius = 8
        layer.masksToBounds = false
    }

    static func softMaterial() -> UIBlurEffect {
        if KCGlassMaterial.sdkHasLiquidGlass() {
            // Classic blur still used as fallback surface when glass isn't painted on a view.
            return UIBlurEffect(style: .systemChromeMaterial)
        }
        return UIBlurEffect(style: .systemChromeMaterial)
    }
}

// MARK: - Chrome (nav + tab)

enum KCChrome {
    /// Apply brand tint + nav/tab appearances once at launch.
    static func applyAppWide() {
        precondition(Thread.isMainThread)
        let accent = KCDesign.accent
        UIView.appearance().tintColor = accent

        // Opaque + identical in every state so the large-title band never flashes a
        // lighter surface than the list (Profile-matched screenBackground).
        let nav = makeNavigationBarAppearance()
        let navProxy = UINavigationBar.appearance()
        navProxy.tintColor = accent
        navProxy.standardAppearance = nav
        navProxy.compactAppearance = nav
        navProxy.scrollEdgeAppearance = nav
        if #available(iOS 15.0, *) {
            navProxy.compactScrollEdgeAppearance = nav
        }

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = KCDesign.screenBackground
        tab.shadowColor = .clear
        let tabItem = UITabBarItemAppearance()
        tabItem.normal.iconColor = .secondaryLabel
        tabItem.normal.titleTextAttributes = [
            .foregroundColor: UIColor.secondaryLabel,
            .font: KCDesign.caption(),
        ]
        tabItem.selected.iconColor = accent
        tabItem.selected.titleTextAttributes = [
            .foregroundColor: accent,
            .font: KCDesign.caption(),
        ]
        tab.stackedLayoutAppearance = tabItem
        tab.inlineLayoutAppearance = tabItem
        tab.compactInlineLayoutAppearance = tabItem

        let tabProxy = UITabBar.appearance()
        tabProxy.tintColor = accent
        tabProxy.unselectedItemTintColor = .secondaryLabel
        tabProxy.standardAppearance = tab
        if #available(iOS 15.0, *) {
            tabProxy.scrollEdgeAppearance = tab
        }

        UIRefreshControl.appearance().tintColor = accent
        UISearchBar.appearance().tintColor = accent
        UIBarButtonItem.appearance().tintColor = accent
    }

    static func style(navigationController: UINavigationController) {
        navigationController.navigationBar.prefersLargeTitles = true
        navigationController.navigationBar.tintColor = KCDesign.accent
        applyNavigationBarAppearance(to: navigationController.navigationBar)
        navigationController.view.backgroundColor = KCDesign.screenBackground
    }

    /// Shared nav appearance: opaque fill in every scroll state (no hairline / no flash).
    static func makeNavigationBarAppearance(
        background: UIColor = KCDesign.screenBackground
    ) -> UINavigationBarAppearance {
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = background
        nav.backgroundEffect = nil
        nav.titleTextAttributes = [
            .foregroundColor: UIColor.label,
            .font: KCDesign.preferred(.headline, weight: .semibold),
        ]
        nav.largeTitleTextAttributes = [
            .foregroundColor: UIColor.label,
            .font: KCDesign.preferred(.largeTitle, weight: .bold),
        ]
        nav.shadowColor = .clear
        // Keep bar button titles on accent — never white-on-cream. SF Symbol icons
        // follow `UINavigationBar.tintColor` / per-item `tintColor` (set in
        // `applyNavigationBarAppearance` / `applyBrandTint`); `iconColor` is not
        // available on every SDK we compile against.
        let button = UIBarButtonItemAppearance()
        button.normal.titleTextAttributes = [.foregroundColor: KCDesign.accent]
        button.highlighted.titleTextAttributes = [.foregroundColor: KCDesign.accent]
        button.disabled.titleTextAttributes = [.foregroundColor: KCDesign.accent.withAlphaComponent(0.4)]
        nav.buttonAppearance = button
        nav.doneButtonAppearance = button
        return nav
    }

    static func applyNavigationBarAppearance(
        to bar: UINavigationBar,
        background: UIColor = KCDesign.screenBackground
    ) {
        let appearance = makeNavigationBarAppearance(background: background)
        bar.standardAppearance = appearance
        bar.compactAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        if #available(iOS 15.0, *) {
            bar.compactScrollEdgeAppearance = appearance
        }
        bar.isTranslucent = false
        bar.barTintColor = background
        bar.backgroundColor = background
        // Brand tint for SF Symbol bar buttons (… / + / cloud) in light + dark.
        bar.tintColor = KCDesign.accent
    }

    /// Force image bar buttons onto the brand accent so iPad cream chrome never
    /// leaves white glyphs on `screenBackground` / `canvas`.
    static func applyBrandTint(to items: [UIBarButtonItem]?) {
        guard let items else { return }
        for item in items {
            item.tintColor = KCDesign.accent
        }
    }

    /// SF Symbol painted with brand accent as `.alwaysOriginal` so iPadOS liquid-glass
    /// nav chrome cannot bleach it to white-on-cream.
    static func brandBarImage(
        _ systemName: String,
        pointSize: CGFloat = 17,
        weight: UIImage.SymbolWeight = .medium,
        traits: UITraitCollection = .current
    ) -> UIImage? {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let color = KCDesign.accent.resolvedColor(with: traits)
        return UIImage(systemName: systemName, withConfiguration: config)?
            .withTintColor(color, renderingMode: .alwaysOriginal)
    }

    /// Bar button whose glyph stays brand-brown in light and dark (custom UIButton host).
    static func makeBrandBarButton(
        systemName: String,
        target: Any?,
        action: Selector,
        accessibilityLabel: String,
        pointSize: CGFloat = 17
    ) -> UIBarButtonItem {
        let button = UIButton(type: .system)
        button.setImage(brandBarImage(systemName, pointSize: pointSize), for: .normal)
        button.tintColor = KCDesign.accent
        button.addTarget(target, action: action, for: .touchUpInside)
        button.accessibilityLabel = accessibilityLabel
        button.frame = CGRect(x: 0, y: 0, width: 36, height: 36)
        let item = UIBarButtonItem(customView: button)
        item.tintColor = KCDesign.accent
        item.accessibilityLabel = accessibilityLabel
        return item
    }

    /// Note-editor paper (warm canvas) — not tab chrome.
    static func styleCanvas(_ view: UIView) {
        view.backgroundColor = KCDesign.canvas
    }

    /// Root tab / settings page fill (same token as Profile).
    static func styleScreen(_ view: UIView) {
        view.backgroundColor = KCDesign.screenBackground
    }

    static func styleGroupedTable(_ table: UITableView) {
        // UIKit equivalent of SwiftUI `.scrollContentBackground(.hidden)`:
        // opaque themed fill + explicit backgroundView so insetGrouped never shows
        // the system bluish template behind cells.
        table.backgroundColor = KCDesign.screenBackground
        table.backgroundView = UIView()
        table.backgroundView?.backgroundColor = KCDesign.screenBackground
        table.separatorColor = KCDesign.separator
        table.sectionHeaderTopPadding = KCDesign.Space.sm
        table.tintColor = KCDesign.accent
    }

    static func styleScrollSurface(_ scrollView: UIScrollView) {
        scrollView.backgroundColor = KCDesign.screenBackground
        if let table = scrollView as? UITableView {
            styleGroupedTable(table)
        }
        if let collection = scrollView as? UICollectionView {
            collection.backgroundColor = KCDesign.screenBackground
        }
    }
}

// MARK: - Floating tab bar scroll clearance (TF214)

enum KCScrollChrome {
    /// Extra bottom inset so scroll content clears a floating / Liquid Glass tab bar.
    /// Pure helper — unit-tested with synthetic metrics.
    static func tabBarClearance(
        tabBarHeight: CGFloat,
        safeAreaBottom: CGFloat,
        tabBarMinYInView: CGFloat?,
        viewHeight: CGFloat
    ) -> CGFloat {
        guard tabBarHeight > 0 else { return 0 }
        var clearance = max(0, tabBarHeight - safeAreaBottom)
        if let minY = tabBarMinYInView {
            let overlap = max(0, viewHeight - max(minY, 0) - safeAreaBottom)
            clearance = max(clearance, overlap)
        }
        if clearance > 0 {
            clearance += KCDesign.Space.md
        }
        return clearance
    }

    /// Apply `contentInset` / indicator insets so the last rows sit above the tab bar.
    @MainActor
    static func applyTabBarClearance(to scrollView: UIScrollView, from host: UIViewController) {
        let tabBar = host.tabBarController?.tabBar
        let tabHeight = (tabBar?.isHidden == false) ? (tabBar?.bounds.height ?? 0) : 0
        let minY: CGFloat? = {
            guard let tabBar, tabBar.isHidden == false, let hostView = host.view else { return nil }
            return tabBar.convert(tabBar.bounds, to: hostView).minY
        }()
        let clearance = tabBarClearance(
            tabBarHeight: tabHeight,
            safeAreaBottom: host.view?.safeAreaInsets.bottom ?? 0,
            tabBarMinYInView: minY,
            viewHeight: host.view?.bounds.height ?? 0
        )
        // Raise contentInset.bottom only for the portion not already covered by safe-area adjustment.
        let currentBottom = scrollView.contentInset.bottom
        let systemBottom = scrollView.adjustedContentInset.bottom - scrollView.contentInset.bottom
        let needed = max(0, clearance - systemBottom)
        if abs(currentBottom - needed) > 0.5 {
            scrollView.contentInset.bottom = needed
            scrollView.verticalScrollIndicatorInsets.bottom = needed
        }
    }
}

extension UIViewController {
    /// Call from `viewDidLayoutSubviews` on Profile / settings screens that sit above the tab bar.
    @MainActor
    func kcApplyTabBarScrollClearance(to scrollView: UIScrollView?) {
        guard let scrollView else { return }
        KCScrollChrome.applyTabBarClearance(to: scrollView, from: self)
    }
}

// MARK: - Haptics

enum KCHaptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

// MARK: - Icon-only swipe actions (Mail / Notes style)

extension UIContextualAction {
    /// Image-only swipe button: `title` is nil so UIKit centers the SF Symbol;
    /// VoiceOver reads the localized `accessibilityLabel`.
    static func kcIconOnly(
        style: UIContextualAction.Style,
        systemName: String,
        accessibilityLabel: String,
        backgroundColor: UIColor? = nil,
        handler: @escaping UIContextualAction.Handler
    ) -> UIContextualAction {
        let action = UIContextualAction(style: style, title: nil, handler: handler)
        let config = UIImage.SymbolConfiguration(pointSize: 20, weight: .medium)
        action.image = UIImage(systemName: systemName, withConfiguration: config)
        action.accessibilityLabel = accessibilityLabel
        if let backgroundColor {
            action.backgroundColor = backgroundColor
        }
        return action
    }
}
