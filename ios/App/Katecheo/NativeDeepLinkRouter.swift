import UIKit

/// Routes universal links, custom scheme URLs, and push `href` payloads to native screens.
/// Never opens the Capacitor site host.
enum NativeDeepLinkRouter {
    enum Destination: Equatable {
        case notebook
        case note(id: String)
        case groups
        case group(id: String)
        /// Friend invite to a notebook group — accept/decline screen (not profile).
        case groupInvite(id: String)
        case verses
        case themes
        case reading
        case readingPlan(id: String)
        case readingInvite(groupId: String)
        case profile
        /// Profile → Amigos (pending / sent requests + friends list).
        case friends
        case signIn
        case unknown
    }

    static func destination(for url: URL) -> Destination {
        let host = (url.host ?? "").lowercased()
        let scheme = url.scheme?.lowercased() ?? ""
        let isAppHost = host.isEmpty
            || AppSite.acceptedHosts.contains(host)
            || scheme == "katecheo"
        guard isAppHost else { return .unknown }

        var path = url.path
        if path.hasPrefix("/") { path = String(path.dropFirst()) }
        let parts = path.split(separator: "/").map(String.init)

        if parts.isEmpty { return .notebook }

        switch parts[0] {
        case "notebook":
            if parts.count >= 2, !parts[1].isEmpty, parts[1] != "import" {
                return .note(id: parts[1])
            }
            return .notebook
        case "n":
            if parts.count >= 2, !parts[1].isEmpty { return .note(id: parts[1]) }
            return .notebook
        case "groups":
            // `/groups/invite/:inviteId` opens the invite screen (push tap), not the group notes list.
            if parts.count >= 3, parts[1] == "invite", !parts[2].isEmpty {
                return .groupInvite(id: parts[2])
            }
            if parts.count >= 2, !parts[1].isEmpty { return .group(id: parts[1]) }
            return .groups
        case "g":
            if parts.count >= 2, !parts[1].isEmpty { return .readingInvite(groupId: parts[1]) }
            return .reading
        case "app", "collections", "c":
            if parts[0] == "collections" { return .themes }
            return .verses
        case "reading":
            if parts.count >= 2, !parts[1].isEmpty, parts[1] != "all", parts[1] != "category" {
                return .readingPlan(id: parts[1])
            }
            return .reading
        case "profile":
            // Friend-request pushes use `/profile/friends` so the person can accept/decline.
            if parts.count >= 2, parts[1] == "friends" {
                return .friends
            }
            return .profile
        case "u", "inbox":
            return .profile
        case "login", "auth":
            return .signIn
        case "native-editor", "native-phase0":
            // Editor is embedded; cold open → Caderno.
            return .notebook
        default:
            return .notebook
        }
    }

    /// Parse push payload `href` (absolute or path-only).
    static func destination(href: String) -> Destination {
        let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unknown }
        if trimmed.hasPrefix("/"), !trimmed.hasPrefix("//") {
            if let url = URL(string: "\(AppSite.baseURL.absoluteString)\(trimmed)") {
                return destination(for: url)
            }
        }
        if let url = URL(string: trimmed) {
            return destination(for: url)
        }
        return .unknown
    }

    /// Tab indices: 0 Caderno · 1 Grupos · 2 Ferramentas · 3 Perfil
    private enum Tab: Int {
        case notebook = 0
        case groups = 1
        case fundamentos = 2 // NativeRootTabBarController.fundamentosIndex
        case tools = 3 // NativeRootTabBarController.toolsIndex
        case profile = 4 // NativeRootTabBarController.profileIndex
    }

    @MainActor
    static func open(_ destination: Destination, animated: Bool = true) {
        guard destination != .unknown else { return }
        guard let shell = rootShell() else {
            // Root not ready yet (cold start) — retry shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                open(destination, animated: animated)
            }
            return
        }

        switch destination {
        case .verses, .themes, .reading:
            shell.presentToolsSheet(animated: animated) { home in
                switch destination {
                case .themes:
                    home.selectHomeFilter("themes")
                case .reading:
                    home.selectHomeFilter("reading")
                default:
                    home.selectHomeFilter("books")
                }
            }
        case .groups, .group, .groupInvite:
            shell.selectedIndex = Tab.groups.rawValue
            if case .groupInvite(let inviteId) = destination {
                if !NativeAPIClient.hasBearer {
                    NotificationCenter.default.post(name: .nativeOpenSignIn, object: nil)
                    return
                }
                if let split = shell.selectedViewController as? GroupsSplitViewController {
                    // Present invite over the groups split.
                    let invite = GroupInviteDetailViewController(inviteId: inviteId)
                    let nav = UINavigationController(rootViewController: invite)
                    KCChrome.style(navigationController: nav)
                    nav.modalPresentationStyle = PadChrome.isPad ? .formSheet : .pageSheet
                    split.present(nav, animated: animated)
                } else if let nav = shell.selectedViewController as? UINavigationController {
                    nav.popToRootViewController(animated: false)
                    nav.pushViewController(GroupInviteDetailViewController(inviteId: inviteId), animated: animated)
                }
                return
            }
            if case .group(let id) = destination {
                Task { @MainActor in
                    do {
                        let group = try await NativeAPIClient.getGroup(id: id)
                        if let split = shell.selectedViewController as? GroupsSplitViewController {
                            split.showGroup(group, animated: animated)
                        } else if let nav = shell.selectedViewController as? UINavigationController {
                            nav.popToRootViewController(animated: false)
                            nav.pushViewController(NotebookChrome.makeGroupCaderno(group: group), animated: animated)
                        }
                    } catch {
                        // Stay on Grupos home if fetch fails (offline / not a member yet).
                    }
                }
            }
        case .notebook, .note:
            shell.selectedIndex = Tab.notebook.rawValue
            if case .note(let id) = destination {
                let cached = LocalNoteCache.loadNotes().first { $0.id == id }
                let detail = NoteDetailViewController(noteId: id, initial: cached)
                if let split = shell.selectedViewController as? NotebookSplitViewController {
                    split.popToListRoot(animated: false)
                    split.showNote(detail, animated: animated)
                } else if let nav = shell.selectedViewController as? UINavigationController {
                    nav.popToRootViewController(animated: false)
                    detail.hidesBottomBarWhenPushed = true
                    nav.pushViewController(detail, animated: animated)
                }
            } else if let split = shell.selectedViewController as? NotebookSplitViewController {
                split.popToListRoot(animated: animated)
            } else if let nav = shell.selectedViewController as? UINavigationController {
                nav.popToRootViewController(animated: animated)
            }
        case .readingPlan(let id):
            shell.presentToolsSheet(animated: animated) { home in
                home.selectHomeFilter("reading")
            }
            // Push plan onto the tools sheet (iPad) or tools tab (iPhone).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                guard let shell = rootShell() else { return }
                if let nav = presentedUtilityNav(from: shell, id: "pad.sheet.tools")
                    ?? toolsTabNav(in: shell)
                {
                    nav.pushViewController(ReadingPlanDetailViewController(planId: id), animated: animated)
                }
            }
        case .readingInvite(let groupId):
            shell.presentToolsSheet(animated: animated) { home in
                home.selectHomeFilter("reading")
            }
            Task { @MainActor in
                do {
                    if NativeAPIClient.hasBearer {
                        let planId = try await NativeAPIClient.joinReadingPlanGroup(groupId: groupId)
                        guard let shell = rootShell() else { return }
                        if let nav = presentedUtilityNav(from: shell, id: "pad.sheet.tools")
                            ?? toolsTabNav(in: shell)
                        {
                            nav.pushViewController(ReadingPlanDetailViewController(planId: planId), animated: animated)
                        }
                    } else {
                        NotificationCenter.default.post(name: .nativeOpenSignIn, object: nil)
                    }
                } catch {
                    // Stay on Leitura if join fails.
                }
            }
        case .friends:
            shell.presentProfileSheet(animated: animated) { _, nav in
                if nav.topViewController is FriendsActivityViewController { return }
                nav.pushViewController(FriendsActivityViewController(), animated: animated)
            }
        case .profile, .signIn:
            shell.presentProfileSheet(animated: animated, configure: nil)
            if destination == .signIn, !NativeAPIClient.hasBearer {
                NotificationCenter.default.post(name: .nativeOpenSignIn, object: nil)
            }
        case .unknown:
            break
        }
    }

    @MainActor
    static func open(url: URL, animated: Bool = true) {
        open(destination(for: url), animated: animated)
    }

    @MainActor
    static func open(href: String, animated: Bool = true) {
        open(destination(href: href), animated: animated)
    }

    @MainActor
    private static func rootShell() -> KatecheoRootShell? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // Prefer interactive application scenes (skip external-display / mirroring).
        let interactive = scenes.filter { SceneDelegate.shouldBuildRootUI(for: $0.session.role) }
        let scene = interactive.first { $0.activationState == .foregroundActive }
            ?? interactive.first
            ?? scenes.first
        let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
        if let tabs = window?.rootViewController as? NativeRootTabBarController {
            return tabs
        }
        if let legacy = window?.rootViewController as? PadLegacySidebarShell {
            return legacy
        }
        return nil
    }

    @MainActor
    private static func presentedUtilityNav(from shell: KatecheoRootShell, id: String) -> UINavigationController? {
        guard let host = shell as? UIViewController else { return nil }
        var top: UIViewController = host
        while let presented = top.presentedViewController {
            if let nav = presented as? UINavigationController,
               nav.view.accessibilityIdentifier == id
            {
                return nav
            }
            top = presented
        }
        return nil
    }
}

/// Tools (Ferramentas) tab navigation controller, found by its root (tab positions differ
/// between `NativeRootTabBarController` and `PadLegacySidebarShell`).
@MainActor
func toolsTabNav(in shell: KatecheoRootShell) -> UINavigationController? {
    shell.tabRoots?
        .compactMap { $0 as? UINavigationController }
        .first { $0.viewControllers.first is VersesHomeViewController }
}

/// Shared shell API for `NativeRootTabBarController` and `PadLegacySidebarShell`.
@MainActor
protocol KatecheoRootShell: AnyObject {
    var selectedIndex: Int { get set }
    var selectedViewController: UIViewController? { get }
    var tabRoots: [UIViewController]? { get }
    func presentToolsSheet(
        animated: Bool,
        configure: ((VersesHomeViewController) -> Void)?
    )
    func presentProfileSheet(
        animated: Bool,
        configure: ((ProfileViewController, UINavigationController) -> Void)?
    )
}

extension NativeRootTabBarController: KatecheoRootShell {
    var tabRoots: [UIViewController]? { viewControllers }
}

extension PadLegacySidebarShell: KatecheoRootShell {
    var selectedViewController: UIViewController? {
        let roots = viewControllersForTabs
        let idx = min(max(0, selectedIndex), roots.count - 1)
        return roots.isEmpty ? nil : roots[idx]
    }

    var tabRoots: [UIViewController]? { viewControllersForTabs }
}

extension Notification.Name {
    static let nativeOpenSignIn = Notification.Name("katecheo.nativeOpenSignIn")
}
