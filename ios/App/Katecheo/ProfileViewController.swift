import UIKit

/// Native Perfil tab: identity header (photo, name + edit pencil, @handle,
/// email), gear / account bar buttons into the pushed Configuração and
/// Conta screens, and two internal tabs — Selos (quiz points + the badge
/// grid) and Amigos (the friends list). On iPad the whole flow already
/// opens as a PadChrome utility sheet (NativeRootTabBarController
/// .presentProfileSheet); pushes and sheets stay inside that nav stack.
final class ProfileViewController: UIViewController, UITableViewDelegate, UITableViewDataSource {
    private enum ProfileTab: Int {
        case selos
        case amigos
    }

    private enum FriendSection: Hashable {
        case search
        case incoming
        case outgoing
        case friends
    }

    private enum GuestRow: Int, CaseIterable {
        case signIn
        case viewIntro
    }

    private let tableView: UITableView = {
        let table = UITableView(frame: .zero, style: .insetGrouped)
        // Experiment 2026-12-27: short list must still rubber-band on pull.
        table.alwaysBounceVertical = true
        return table
    }()
    private let refresh = UIRefreshControl()
    /// Serializes reload cycles (see KCRefreshGate) — one refresh per pull.
    private let refreshGate = KCRefreshGate()
    private var me: NativeAPIClient.MeDTO?
    private var loadError: String?
    /// Own quiz badge grid (Selos tab): the same server-derived badges and
    /// points the public profile shows, fetched via the public-profile
    /// payload for `me` (the server derives them from quiz progress).
    private var quizBadges: [NativeAPIClient.PublicBadgeDTO] = []
    private var quizPoints: Int = 0
    /// Trophy shelf (Beto, 1 Jan 2027): the Selos tab renders only EARNED
    /// badges — the payload keeps the full inventory, the tab shows what
    /// was conquered. The empty state keys off this, not the raw payload:
    /// a user with badges registered but none earned sees the hint row.
    private var earnedQuizBadges: [NativeAPIClient.PublicBadgeDTO] {
        quizBadges.filter { $0.earned }
    }
    private var selectedTab: ProfileTab = .selos
    /// Amigos tab data (same listLinks payload FriendsActivity uses).
    private var friends: [NativeAPIClient.LinkPersonDTO] = []
    private var incoming: [NativeAPIClient.LinkPersonDTO] = []
    private var outgoing: [NativeAPIClient.LinkPersonDTO] = []
    private var friendsLoading = false

    private let headerStack = UIStackView()
    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let handleLabel = UILabel()
    private let emailLabel = UILabel()
    private let editButton = UIButton(type: .system)
    private let tabControl = UISegmentedControl()
    private var settingsItem: UIBarButtonItem!
    private var accountItem: UIBarButtonItem!

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = String(localized: "Perfil")
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        if let nav = navigationController {
            KCChrome.style(navigationController: nav)
        }

        settingsItem = UIBarButtonItem(
            image: UIImage(systemName: "gearshape"),
            style: .plain,
            target: self,
            action: #selector(openSettings)
        )
        settingsItem.accessibilityLabel = String(localized: "Configuração")
        settingsItem.accessibilityIdentifier = "perfil.openSettings"
        accountItem = UIBarButtonItem(
            image: UIImage(systemName: "person.crop.circle"),
            style: .plain,
            target: self,
            action: #selector(openAccount)
        )
        accountItem.accessibilityLabel = String(localized: "Conta")
        accountItem.accessibilityIdentifier = "perfil.openAccount"

        tableView.translatesAutoresizingMaskIntoConstraints = false
        KCChrome.styleGroupedTable(tableView)
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "gridCell")
        refresh.addTarget(self, action: #selector(reload), for: .valueChanged)
        tableView.refreshControl = refresh
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        buildHeader()
        applyGlassChromeIfAvailable()

        // Paint immediately from cache so the tab never flashes empty while networking.
        if NativeAPIClient.hasBearer, let cached = LocalSessionCache.loadMe() {
            me = cached
            seedCachedTabData()
            updateHeader()
            tableView.reloadData()
            layoutHeader()
        } else {
            seedCachedTabData()
            updateHeader()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reload),
            name: .nativeSessionDidChange,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        if selectedTab == .amigos {
            KCActivityStore.markFriendsAcceptedSeen()
        }
        Task { @MainActor in
            if !NativeAPIClient.hasBearer {
                _ = await NativeSessionBootstrap.migrateCookieToKeychainIfNeeded()
            }
            if me == nil, NativeAPIClient.hasBearer, let cached = LocalSessionCache.loadMe() {
                me = cached
                seedCachedTabData()
                updateHeader()
                tableView.reloadData()
                layoutHeader()
            }
            reload()
        }
    }

    private func buildHeader() {
        headerStack.axis = .vertical
        headerStack.alignment = .center
        headerStack.spacing = KCDesign.Space.xs
        headerStack.isLayoutMarginsRelativeArrangement = true
        headerStack.layoutMargins = UIEdgeInsets(top: KCDesign.Space.md, left: 20, bottom: KCDesign.Space.xs, right: 20)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 48
        avatarView.backgroundColor = KCDesign.accentSoft
        avatarView.tintColor = KCDesign.accent
        avatarView.layer.borderWidth = 2
        avatarView.layer.borderColor = KCDesign.spine.withAlphaComponent(0.35).cgColor
        avatarView.isAccessibilityElement = true
        avatarView.accessibilityLabel = String(localized: "Foto do perfil")
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: 96),
            avatarView.heightAnchor.constraint(equalToConstant: 96),
        ])

        nameLabel.font = KCDesign.screenTitle()
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontForContentSizeCategory = true

        // Editing lives ONLY here now: the pencil beside the name/photo.
        editButton.setImage(UIImage(systemName: "pencil"), for: .normal)
        editButton.tintColor = KCDesign.accent
        editButton.accessibilityLabel = String(localized: "Editar perfil")
        editButton.accessibilityIdentifier = "perfil.editProfile"
        editButton.addTarget(self, action: #selector(openEditProfile), for: .touchUpInside)
        editButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            editButton.widthAnchor.constraint(equalToConstant: 32),
            editButton.heightAnchor.constraint(equalToConstant: 32),
        ])
        let nameRow = UIStackView(arrangedSubviews: [nameLabel, editButton])
        nameRow.axis = .horizontal
        nameRow.alignment = .center
        nameRow.spacing = KCDesign.Space.xxs

        handleLabel.font = KCDesign.rowSubtitle()
        handleLabel.textColor = .secondaryLabel
        handleLabel.textAlignment = .center
        handleLabel.adjustsFontForContentSizeCategory = true

        emailLabel.font = KCDesign.caption()
        emailLabel.textColor = .tertiaryLabel
        emailLabel.textAlignment = .center
        emailLabel.numberOfLines = 2
        emailLabel.adjustsFontForContentSizeCategory = true

        // Internal tabs, in the content flow (the header scrolls with the
        // table — nothing pinned, Fundamentos parity). Full width: the
        // header stack centers its children, which would shrink-wrap the
        // control into a narrow centered pill — Beto called that out
        // against the approved draft, so the control is pinned to the
        // header's margins width (stock segmented look, stretched).
        tabControl.insertSegment(withTitle: String(localized: "Selos"), at: 0, animated: false)
        tabControl.insertSegment(withTitle: String(localized: "Amigos"), at: 1, animated: false)
        tabControl.selectedSegmentIndex = ProfileTab.selos.rawValue
        tabControl.addTarget(self, action: #selector(tabChanged), for: .valueChanged)
        tabControl.accessibilityIdentifier = "perfil.tabs"
        tabControl.translatesAutoresizingMaskIntoConstraints = false

        headerStack.addArrangedSubview(avatarView)
        headerStack.addArrangedSubview(nameRow)
        headerStack.addArrangedSubview(handleLabel)
        headerStack.addArrangedSubview(emailLabel)
        headerStack.addArrangedSubview(tabControl)
        headerStack.setCustomSpacing(KCDesign.Space.md, after: emailLabel)

        // The width pin must be activated only AFTER the control is inside
        // the header stack: activating a constraint whose items share no
        // common ancestor throws NSGenericException ("no common ancestor")
        // and crashes viewDidLoad — the #196 regression that failed every
        // Profile test on the simulator step. Installed here, the nearest
        // common ancestor is the header stack itself.
        NSLayoutConstraint.activate([
            tabControl.widthAnchor.constraint(equalTo: headerStack.layoutMarginsGuide.widthAnchor),
        ])

        let container = UIView()
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(headerStack)
        NSLayoutConstraint.activate([
            headerStack.topAnchor.constraint(equalTo: container.topAnchor),
            headerStack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            headerStack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            headerStack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        // Autosize header after layout.
        container.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 200)
        tableView.tableHeaderView = container
    }

    private func layoutHeader() {
        guard let header = tableView.tableHeaderView else { return }
        header.setNeedsLayout()
        header.layoutIfNeeded()
        let height = headerStack.systemLayoutSizeFitting(
            CGSize(width: tableView.bounds.width, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        var frame = header.frame
        frame.size.height = max(height, 120)
        frame.size.width = tableView.bounds.width
        // This runs from viewDidLayoutSubviews — i.e. on layout passes that also
        // fire mid-pull-to-refresh. Reassigning `tableHeaderView` resets the
        // table's layout, so only reassign when the size actually changed;
        // otherwise the header ghosts / snaps against the scrolling content.
        guard abs(header.frame.height - frame.size.height) > 0.5
            || abs(header.frame.width - frame.size.width) > 0.5 else { return }
        header.frame = frame
        tableView.tableHeaderView = header
    }

    private func applyGlassChromeIfAvailable() {
        // Liquid Glass (iOS 26 SDK) paints system nav/tab chrome; older OS keeps classic UIKit.
        _ = KCGlassMaterial.sdkHasLiquidGlass()
    }

    @objc private func reload() {
        refreshGate.run { [weak self] token in
            guard let self else { return }
            defer {
                if refreshGate.isCurrent(token) { refresh.endRefreshing() }
            }
            guard NativeAPIClient.hasBearer else {
                me = nil
                loadError = nil
                quizBadges = []
                quizPoints = 0
                friends = []
                incoming = []
                outgoing = []
                LocalSessionCache.clearMe()
                updateHeader()
                tableView.reloadData()
                return
            }
            // Keep cached identity on screen while refreshing in the background.
            if me == nil, let cached = LocalSessionCache.loadMe() {
                me = cached
                seedCachedTabData()
                updateHeader()
                tableView.reloadData()
            }
            let force = refresh.isRefreshing
            do {
                me = try await NativeAPIClient.getMe(force: force)
                LocalSessionCache.showOfflineHint = false
                loadError = nil
            } catch NativeAPIClient.APIError.unauthorized {
                // Only real auth failure clears session — never a transport error.
                me = nil
                quizBadges = []
                quizPoints = 0
                friends = []
                incoming = []
                outgoing = []
                LocalSessionCache.clearMe()
                loadError = String(localized: "Sessão expirada.")
            } catch {
                if me == nil, let cached = LocalSessionCache.loadMe() {
                    me = cached
                }
                LocalSessionCache.showOfflineHint = true
                loadError = me == nil ? error.localizedDescription : nil
            }
            if let me {
                await loadQuizShelf(userId: me.id, force: force)
                await loadFriends(force: force)
            }
            updateHeader()
            tableView.reloadData()
            layoutHeader()
        }
    }

    /// Cache-first seed for both internal tabs (stale-while-revalidate,
    /// the same posture as `me`): paint the last-known Selos shelf and
    /// Amigos lists from SWR memory / disk BEFORE the network answers,
    /// so opening Perfil never flashes the empty shelf or an empty
    /// friends list and then pops the real data in seconds later
    /// (Beto, build 713). Only fills still-empty state — fresher data
    /// already on screen is never overwritten by the seed.
    private func seedCachedTabData() {
        guard NativeAPIClient.hasBearer else { return }
        if quizBadges.isEmpty, let me {
            let locale = AppLocale.apiCode
            let cached: NativeAPIClient.PublicProfileDTO? =
                NativeSWR.cachedValue(.publicProfile("\(me.id)|\(locale)"))
                ?? NativeSWR.loadPublicProfile(userId: me.id, locale: locale)
            if let cached {
                quizBadges = cached.quizBadges
                quizPoints = cached.quizPoints
            }
        }
        if friends.isEmpty, incoming.isEmpty, outgoing.isEmpty {
            let pack: NativeSWR.LinksPack? =
                NativeSWR.cachedValue(.links) ?? NativeSWR.loadLinks()
            if let pack {
                friends = pack.friends
                incoming = pack.incoming
                outgoing = pack.outgoing
            }
        }
    }

    /// Fetch the signed-in user's own quiz badge grid through the
    /// public-profile payload (the server handles `self` and derives
    /// badges/points from fund_quiz_progress — nothing is computed or
    /// trusted client-side). Soft-fails: a shelf read error keeps
    /// whatever is already on screen.
    private func loadQuizShelf(userId: String, force: Bool = false) async {
        do {
            let profile = try await NativeAPIClient.getPublicProfile(userId: userId, force: force)
            quizBadges = profile.quizBadges
            quizPoints = profile.quizPoints
        } catch {
            // Keep the previous shelf; the profile itself must never break.
        }
    }

    /// Amigos tab data — the same listLinks payload (and failure posture:
    /// keep what's on screen) FriendsActivity uses.
    private func loadFriends(force: Bool = false) async {
        guard signedIn, !friendsLoading else { return }
        friendsLoading = true
        defer { friendsLoading = false }
        do {
            let pack = try await NativeAPIClient.listLinks(force: force)
            friends = pack.friends
            incoming = pack.incoming
            outgoing = pack.outgoing
            if selectedTab == .amigos {
                tableView.reloadData()
            }
        } catch {
            // Keep the previous lists; the profile itself must never break.
        }
    }

    /// Test seam — apply a quiz shelf fixture without network.
    func testing_applyQuizShelf(_ badges: [NativeAPIClient.PublicBadgeDTO], points: Int) {
        quizBadges = badges
        quizPoints = points
        tableView.reloadData()
    }

    /// Test seam — apply Amigos fixtures without network.
    func testing_applyFriends(
        friends: [NativeAPIClient.LinkPersonDTO],
        incoming: [NativeAPIClient.LinkPersonDTO],
        outgoing: [NativeAPIClient.LinkPersonDTO]
    ) {
        self.friends = friends
        self.incoming = incoming
        self.outgoing = outgoing
        tableView.reloadData()
    }

    /// Test seam — switch the internal tab without the control.
    func testing_selectTab(index: Int) {
        selectedTab = ProfileTab(rawValue: index) ?? .selos
        tabControl.selectedSegmentIndex = selectedTab.rawValue
        tableView.reloadData()
    }

    private func updateHeader() {
        if let me {
            nameLabel.text = me.displayName.isEmpty ? String(localized: "Sem nome") : me.displayName
            let handle = me.prefs.handle
            var handleText = handle.isEmpty ? String(localized: "Defina um @usuário") : "@\(handle)"
            if LocalSessionCache.showOfflineHint {
                handleText += " · " + String(localized: "Offline")
            }
            handleLabel.text = handleText
            emailLabel.text = me.email ?? me.prefs.profileEmail
            tableView.tableHeaderView?.isHidden = false
            loadAvatar(urlString: me.prefs.avatarUrl)
        } else {
            nameLabel.text = String(localized: "Conta Katecheo")
            handleLabel.text = NativeAPIClient.hasBearer
                ? (loadError ?? String(localized: "Carregando…"))
                : String(localized: "Entre para ver seu perfil.")
            emailLabel.text = ""
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarView.contentMode = .scaleAspectFit
        }
        editButton.isHidden = me == nil
        tabControl.isHidden = !signedIn
        // Gear (Configuração) left of the person (Conta) at the bar's
        // trailing edge — rightBarButtonItems[0] is the outermost item.
        navigationItem.rightBarButtonItems = signedIn ? [accountItem, settingsItem] : nil
        layoutHeader()
    }

    private func loadAvatar(urlString: String) {
        avatarView.contentMode = .scaleAspectFill
        guard let url = URL(string: urlString), !urlString.isEmpty else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarView.contentMode = .scaleAspectFit
            return
        }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                if let image = UIImage(data: data) {
                    await MainActor.run { self.avatarView.image = image }
                }
            } catch {
                await MainActor.run {
                    self.avatarView.image = UIImage(systemName: "person.crop.circle.fill")
                    self.avatarView.contentMode = .scaleAspectFit
                }
            }
        }
    }

    /// Bearer (or cached me) means logged in — network errors must not look like logout.
    private var signedIn: Bool { me != nil || NativeAPIClient.hasBearer }

    // MARK: - Navigation (header actions)

    @objc private func tabChanged() {
        selectedTab = ProfileTab(rawValue: tabControl.selectedSegmentIndex) ?? .selos
        if selectedTab == .amigos {
            KCActivityStore.markFriendsAcceptedSeen()
            Task { await loadFriends() }
        }
        tableView.reloadData()
    }

    @objc private func openEditProfile() {
        guard let me else { return }
        let edit = ProfileEditViewController(me: me) { [weak self] in self?.reload() }
        navigationController?.pushViewController(edit, animated: true)
    }

    @objc private func openSettings() {
        let settings = ProfileSettingsViewController(
            meProvider: { [weak self] in self?.me },
            onChanged: { [weak self] in self?.reload() },
            onReplayIntro: { [weak self] in self?.presentFundamentosIntro() }
        )
        navigationController?.pushViewController(settings, animated: true)
    }

    @objc private func openAccount() {
        let account = ProfileAccountViewController(
            onChanged: { [weak self] in self?.reload() },
            onSessionEnded: { [weak self] in
                guard let self else { return }
                me = nil
                quizBadges = []
                quizPoints = 0
                friends = []
                incoming = []
                outgoing = []
                updateHeader()
                tableView.reloadData()
                presentSignIn()
            },
            onAccountDeleted: { [weak self] in
                guard let self else { return }
                me = nil
                quizBadges = []
                quizPoints = 0
                friends = []
                incoming = []
                outgoing = []
                updateHeader()
                tableView.reloadData()
                let done = UIAlertController(
                    title: String(localized: "Conta apagada"),
                    message: String(localized: "Sua conta foi removida."),
                    preferredStyle: .alert
                )
                done.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
                    self?.presentSignIn()
                })
                present(done, animated: true)
            }
        )
        navigationController?.pushViewController(account, animated: true)
    }

    // MARK: - Table structure

    /// Amigos sections, mirroring FriendsActivity: search entry first,
    /// pending/sent only when non-empty, friends always last.
    private var visibleFriendSections: [FriendSection] {
        var sections: [FriendSection] = [.search]
        if !incoming.isEmpty { sections.append(.incoming) }
        if !outgoing.isEmpty { sections.append(.outgoing) }
        sections.append(.friends)
        return sections
    }

    private func friendSection(at index: Int) -> FriendSection {
        let sections = visibleFriendSections
        guard index >= 0, index < sections.count else { return .friends }
        return sections[index]
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        guard signedIn else { return 1 }
        switch selectedTab {
        case .selos: return 1
        case .amigos: return visibleFriendSections.count
        }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard signedIn else { return GuestRow.allCases.count }
        switch selectedTab {
        case .selos:
            // Points row + grid row; a single hint row while no badge is
            // EARNED yet (trophy shelf — see earnedQuizBadges).
            return earnedQuizBadges.isEmpty ? 1 : 2
        case .amigos:
            switch friendSection(at: section) {
            case .search: return 1
            case .incoming: return incoming.count
            case .outgoing: return outgoing.count
            case .friends: return max(friends.count, 1)
            }
        }
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard signedIn, selectedTab == .amigos else { return nil }
        switch friendSection(at: section) {
        case .search: return nil
        case .incoming: return String(format: String(localized: "Pedidos pendentes (%lld)"), incoming.count)
        case .outgoing: return String(format: String(localized: "Pedidos enviados (%lld)"), outgoing.count)
        case .friends: return String(localized: "Amigos")
        }
    }

    /// Breathing room between the header (Selos | Amigos selector) and
    /// the first block of each tab — the points box on Selos, the
    /// "Buscar amigos" row on Amigos. Both sat flush under the selector
    /// (Beto, build 713: "tudo muito colado"). The spacer is Space.md —
    /// the same gap Fundamentos' content stack uses between stacked
    /// blocks — on top of the standard section top padding.
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard signedIn, section == 0 else { return nil }
        let spacer = UIView()
        spacer.backgroundColor = .clear
        spacer.accessibilityIdentifier = "perfil.sectionSpacer"
        return spacer
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        guard signedIn, section == 0 else { return UITableView.automaticDimension }
        return KCDesign.Space.md
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        guard let header = view as? UITableViewHeaderFooterView else { return }
        header.textLabel?.font = KCDesign.sectionHeader()
        header.textLabel?.textColor = .secondaryLabel
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if !signedIn, let loadError { return loadError }
        return nil
    }

    /// Tag of the embedded badge grid inside a reused cell.
    private static let badgeGridViewTag = 7_102

    /// Separator pushed entirely off-screen: the clear Selos cells draw
    /// their own chrome (outline box, cards), so the stock hairline must
    /// not appear at their boundaries.
    private static let hiddenSeparatorInset = UIEdgeInsets(
        top: 0, left: 0, bottom: 0, right: .greatestFiniteMagnitude
    )

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if !signedIn {
            return guestCell(at: indexPath)
        }
        switch selectedTab {
        case .selos: return selosCell(at: indexPath)
        case .amigos: return amigosCell(at: indexPath)
        }
    }

    private func guestCell(at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var config = cell.defaultContentConfiguration()
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.accessoryView = nil
        guard let row = GuestRow(rawValue: indexPath.row) else { return cell }
        switch row {
        case .signIn:
            config.text = String(localized: "Entrar")
            config.secondaryText = String(localized: "Google, Apple ou email")
            config.image = UIImage(systemName: "person.badge.key")
            cell.accessoryType = .none
        case .viewIntro:
            config.text = String(localized: "Ver introdução")
            config.secondaryText = String(localized: "Ver de novo as telas iniciais")
            config.image = UIImage(systemName: "sparkles")
        }
        cell.contentConfiguration = config
        cell.kcApplyThemedGroupedCell()
        return cell
    }

    private func selosCell(at indexPath: IndexPath) -> UITableViewCell {
        if earnedQuizBadges.isEmpty {
            let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
            var config = cell.defaultContentConfiguration()
            config.text = String(localized: "Nenhum selo ainda")
            config.secondaryText = String(localized: "Conclua um quiz de lição para ganhar o primeiro selo.")
            config.image = UIImage(systemName: "rosette")
            cell.contentConfiguration = config
            cell.accessoryType = .none
            cell.selectionStyle = .none
            cell.accessoryView = nil
            cell.kcApplyThemedGroupedCell()
            return cell
        }
        if indexPath.row == 0 {
            // Points row: the shared thin-outline box on a clear cell —
            // as a grouped cell it rendered as a filled slab fused to
            // the grid below, which is what Beto rejected.
            let cell = tableView.dequeueReusableCell(withIdentifier: "gridCell", for: indexPath)
            cell.backgroundColor = .clear
            // Opaque screen color (what the clear cell showed anyway): any
            // hairline the table draws UNDER the content view in this row
            // is covered, so nothing can cross the points box's border.
            cell.contentView.backgroundColor = KCDesign.screenBackground
            cell.selectionStyle = .none
            cell.accessoryType = .none
            cell.accessoryView = nil
            // No table separator on the clear cells: the row-0 separator
            // drew a hairline across the top of the badge grid, visible
            // behind the cards' rounded corners (Beto, build 713).
            cell.separatorInset = Self.hiddenSeparatorInset
            cell.accessibilityIdentifier = "perfil.quizPoints"
            cell.contentView.viewWithTag(Self.badgeGridViewTag)?.removeFromSuperview()
            let box = QuizPointsBoxView(points: quizPoints)
            box.tag = Self.badgeGridViewTag
            box.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(box)
            NSLayoutConstraint.activate([
                box.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
                box.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
                // Space.xs off the row's top edge: flush against it, the
                // table's first-row hairline crossed the box's top border
                // as a straight line wider than the box (Beto, build 714).
                // The box's own outline is a shape-layer rounded rect
                // (QuizPointsBoxView); this lift keeps every table-drawn
                // line off it.
                box.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: KCDesign.Space.xs),
                box.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -KCDesign.Space.md),
            ])
            return cell
        }
        // Grid row: the badge cards sit directly on the grouped background
        // (clear cell), exactly like Fundamentos browse lays cards on the
        // screen background.
        let cell = tableView.dequeueReusableCell(withIdentifier: "gridCell", for: indexPath)
        cell.backgroundColor = .clear
        cell.contentView.backgroundColor = .clear
        cell.selectionStyle = .none
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.separatorInset = Self.hiddenSeparatorInset
        cell.accessibilityIdentifier = nil
        cell.contentView.viewWithTag(Self.badgeGridViewTag)?.removeFromSuperview()
        let grid = QuizBadgeGridView(badges: quizBadges) { [weak self] badge in
            guard let self else { return }
            let detail = QuizBadgeDetailViewController(
                badge: badge,
                badges: quizBadges,
                onOpenTarget: { [weak self] badge in self?.openBadgeTarget(badge) }
            )
            KCSheetPresenter.present(detail, from: self)
        }
        grid.tag = Self.badgeGridViewTag
        grid.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
            grid.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            grid.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
        ])
        return cell
    }

    /// Badge sheet's jump: lesson badges push the lesson screen, the
    /// cycle badge pushes ITS OWN cycle's screen — both resolved from the
    /// shared Fundamentos catalog cache (refreshing it if cold).
    private func openBadgeTarget(_ badge: NativeAPIClient.PublicBadgeDTO) {
        Task { @MainActor in
            var resolved = FundamentosCatalogStore.cached()
            if resolved == nil {
                resolved = try? await FundamentosCatalogStore.refresh()
            }
            guard let catalog = resolved else { return }
            if let lessonKey = badge.lessonKey {
                for cycle in catalog.cycles {
                    if let lesson = cycle.lessons.first(where: { $0.lessonKey == lessonKey }) {
                        let detail = FundamentosLessonViewController(lesson: lesson)
                        navigationController?.pushViewController(detail, animated: true)
                        return
                    }
                }
                if let lesson = catalog.extras.first(where: { $0.lessonKey == lessonKey }) {
                    let detail = FundamentosLessonViewController(lesson: lesson)
                    navigationController?.pushViewController(detail, animated: true)
                }
            } else if let n = QuizBadgeCardView.cycleNumber(for: badge),
                      let cycle = catalog.cycles.first(where: { $0.number == n }) {
                let screen = FundamentosCycleViewController(cycle: cycle)
                navigationController?.pushViewController(screen, animated: true)
            }
        }
    }

    private func amigosCell(at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var config = friendCompactConfig()
        cell.accessoryType = .none
        cell.accessoryView = nil
        cell.selectionStyle = .none

        switch friendSection(at: indexPath.section) {
        case .search:
            config.text = String(localized: "Buscar amigos")
            config.secondaryText = String(localized: "Buscar por @usuário")
            config.image = UIImage(systemName: "magnifyingglass")
            cell.selectionStyle = .default
            cell.accessoryType = .disclosureIndicator

        case .incoming:
            let person = incoming[indexPath.row]
            config.text = person.displayName
            config.secondaryText = person.handle.isEmpty ? nil : "@\(person.handle)"
            config.image = UIImage(systemName: "person.badge.plus")
            cell.contentConfiguration = config
            cell.accessoryView = incomingAccessory(for: person)
            cell.kcApplyThemedGroupedCell()
            return cell

        case .outgoing:
            let person = outgoing[indexPath.row]
            config.text = person.displayName
            config.secondaryText = person.handle.isEmpty ? nil : "@\(person.handle)"
            config.image = UIImage(systemName: "paperplane")
            cell.contentConfiguration = config
            cell.accessoryView = outgoingAccessory(for: person)
            cell.kcApplyThemedGroupedCell()
            return cell

        case .friends:
            if friends.isEmpty {
                config.text = String(localized: "Nenhum amigo ainda")
                config.secondaryText = friendsLoading
                    ? String(localized: "Carregando…")
                    : String(localized: "Busque pelo @usuário acima.")
                config.image = UIImage(systemName: "person.2")
            } else {
                let person = friends[indexPath.row]
                config.text = person.displayName
                config.secondaryText = person.handle.isEmpty ? nil : "@\(person.handle)"
                config.image = UIImage(systemName: "person.crop.circle.fill")
                cell.selectionStyle = .default
                cell.accessoryType = .disclosureIndicator
            }
        }

        cell.contentConfiguration = config
        cell.kcApplyThemedGroupedCell()
        return cell
    }

    /// Same compact row metrics as FriendsActivity's friend rows.
    private func friendCompactConfig() -> UIListContentConfiguration {
        var config = UIListContentConfiguration.subtitleCell()
        config.textProperties.font = .preferredFont(forTextStyle: .body)
        config.textProperties.numberOfLines = 1
        config.textProperties.lineBreakMode = .byTruncatingTail
        config.secondaryTextProperties.font = .preferredFont(forTextStyle: .footnote)
        config.secondaryTextProperties.color = .secondaryLabel
        config.secondaryTextProperties.numberOfLines = 1
        config.secondaryTextProperties.lineBreakMode = .byTruncatingTail
        config.imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        config.imageProperties.tintColor = KCDesign.accent
        config.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 8)
        config.imageToTextPadding = 10
        return config
    }

    // MARK: - Selection

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        KCHaptics.selection()
        guard signedIn else {
            guard let row = GuestRow(rawValue: indexPath.row) else { return }
            switch row {
            case .signIn: presentSignIn()
            case .viewIntro: presentOnboardingReplay()
            }
            return
        }
        guard selectedTab == .amigos else { return }
        switch friendSection(at: indexPath.section) {
        case .search:
            navigationController?.pushViewController(FriendsActivityViewController(), animated: true)
        case .friends:
            guard !friends.isEmpty else { return }
            openPublicProfile(for: friends[indexPath.row])
        case .incoming, .outgoing:
            break
        }
    }

    private func openPublicProfile(for person: NativeAPIClient.LinkPersonDTO) {
        let profile = PublicProfileViewController(person: person, friendshipStatus: "accepted") { [weak self] in
            Task { await self?.loadFriends() }
        }
        navigationController?.pushViewController(profile, animated: true)
    }

    // MARK: - Friend row actions (same flows as FriendsActivity)

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard signedIn, selectedTab == .amigos,
              friendSection(at: indexPath.section) == .friends, !friends.isEmpty
        else { return nil }
        let person = friends[indexPath.row]
        let remove = UIContextualAction(
            style: .destructive,
            title: String(localized: "Remover")
        ) { [weak self] _, _, done in
            self?.confirmRemoveFriend(person, at: indexPath)
            done(true)
        }
        remove.image = UIImage(systemName: "person.badge.minus")
        remove.accessibilityLabel = String(localized: "Remover amigo")
        return UISwipeActionsConfiguration(actions: [remove])
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard signedIn, selectedTab == .amigos,
              friendSection(at: indexPath.section) == .friends, !friends.isEmpty
        else { return nil }
        let person = friends[indexPath.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return UIMenu(children: []) }
            return self.friendContextMenu(for: person, at: indexPath)
        }
    }

    /// Shared ⋯ / long-press actions for a friend (report, block, unfriend).
    func friendContextMenu(for person: NativeAPIClient.LinkPersonDTO, at indexPath: IndexPath) -> UIMenu {
        let report = UIAction(
            title: String(localized: "Denunciar"),
            image: UIImage(systemName: "exclamationmark.bubble")
        ) { [weak self] _ in
            guard let self else { return }
            ReportBlockSupport.presentReport(
                target: .user(userId: person.userId, displayName: person.displayName),
                from: self,
                sourceView: self.tableView,
                sourceRect: self.tableView.rectForRow(at: indexPath)
            )
        }
        let block = UIAction(
            title: String(localized: "Bloquear"),
            image: UIImage(systemName: "hand.raised"),
            attributes: .destructive
        ) { [weak self] _ in
            guard let self else { return }
            ReportBlockSupport.confirmBlock(
                userId: person.userId,
                displayName: person.displayName,
                from: self,
                sourceView: self.tableView,
                sourceRect: self.tableView.rectForRow(at: indexPath)
            ) {
                Task { await self.loadFriends() }
            }
        }
        let remove = UIAction(
            title: String(localized: "Remover amigo"),
            image: UIImage(systemName: "person.badge.minus"),
            attributes: .destructive
        ) { [weak self] _ in
            self?.confirmRemoveFriend(person, at: indexPath)
        }
        return UIMenu(children: [report, block, remove])
    }

    private func confirmRemoveFriend(_ person: NativeAPIClient.LinkPersonDTO, at indexPath: IndexPath) {
        let sheet = UIAlertController(
            title: String(localized: "Remover amigo?"),
            message: String(localized: "Vocês deixam de ser amigos nos dois lados."),
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
        sheet.addAction(UIAlertAction(title: String(localized: "Remover amigo"), style: .destructive) { [weak self] _ in
            Task { await self?.removeFriend(person) }
        })
        let rect = tableView.rectForRow(at: indexPath)
        KCConfirmation.presentActionSheet(
            sheet,
            from: self,
            sourceView: tableView,
            sourceRect: rect.isEmpty ? nil : rect
        )
    }

    private func removeFriend(_ person: NativeAPIClient.LinkPersonDTO) async {
        let handle = person.handle
        guard !handle.isEmpty else { return }
        do {
            try await NativeAPIClient.removeLink(handle: handle)
            await loadFriends()
        } catch {
            presentError(error.localizedDescription)
        }
    }

    private func decide(person: NativeAPIClient.LinkPersonDTO, accept: Bool) async {
        let handle = person.handle
        guard !handle.isEmpty else { return }
        do {
            if accept {
                try await NativeAPIClient.acceptLink(handle: handle)
            } else {
                try await NativeAPIClient.declineLink(handle: handle)
            }
            KCActivityStore.clearFriendPending(targetId: handle)
            KCActivityStore.clearFriendPending(targetId: person.userId)
            await loadFriends()
        } catch {
            presentError(error.localizedDescription)
        }
    }

    private func cancelOutgoing(_ person: NativeAPIClient.LinkPersonDTO) async {
        let handle = person.handle
        guard !handle.isEmpty else { return }
        do {
            try await NativeAPIClient.declineLink(handle: handle)
            KCActivityStore.clearFriendPending(targetId: handle)
            await loadFriends()
        } catch {
            presentError(error.localizedDescription)
        }
    }

    // MARK: - Pending-request pills (same pattern as FriendsActivity)

    private func incomingAccessory(for person: NativeAPIClient.LinkPersonDTO) -> UIView {
        let decline = pillButton(
            title: String(localized: "Recusar"),
            style: .secondary
        ) { [weak self] in
            Task { await self?.decide(person: person, accept: false) }
        }
        let accept = pillButton(
            title: String(localized: "Aceitar"),
            style: .accent
        ) { [weak self] in
            Task { await self?.decide(person: person, accept: true) }
        }
        return accessoryStack([decline, accept])
    }

    private func outgoingAccessory(for person: NativeAPIClient.LinkPersonDTO) -> UIView {
        let cancel = pillButton(
            title: String(localized: "Cancelar"),
            style: .destructive
        ) { [weak self] in
            Task { await self?.cancelOutgoing(person) }
        }
        return accessoryStack([cancel])
    }

    private enum PillStyle {
        case accent
        case secondary
        case destructive
    }

    /// Compact capsule trailing actions. Must bake an explicit frame —
    /// `accessoryView` ignores Auto Layout (same note as FriendsActivity).
    private func pillButton(title: String, style: PillStyle, action: @escaping () -> Void) -> UIButton {
        var config: UIButton.Configuration
        switch style {
        case .accent:
            config = KCButtonStyle.prominentConfiguration()
        case .secondary:
            config = KCButtonStyle.glassConfiguration()
        case .destructive:
            config = KCButtonStyle.glassConfiguration()
            config.baseForegroundColor = .systemRed
        }
        config.cornerStyle = .capsule
        config.title = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            let weight: UIFont.Weight = (style == .accent) ? .semibold : .medium
            outgoing.font = .preferredFont(forTextStyle: .footnote).withWeight(weight)
                ?? .preferredFont(forTextStyle: .footnote)
            return outgoing
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = title
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        let fitted = button.systemLayoutSizeFitting(
            CGSize(width: UIView.layoutFittingCompressedSize.width, height: 32),
            withHorizontalFittingPriority: .fittingSizeLevel,
            verticalFittingPriority: .required
        )
        let width = max(ceil(fitted.width), 44)
        let height = max(ceil(fitted.height), 28)
        button.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        return button
    }

    private func accessoryStack(_ buttons: [UIView]) -> UIView {
        // Manual layout: UITableView only honors accessoryView.frame (not Auto Layout).
        let spacing: CGFloat = 8
        var x: CGFloat = 0
        var height: CGFloat = 32
        for button in buttons {
            button.frame.origin = CGPoint(x: x, y: 0)
            x += button.bounds.width + spacing
            height = max(height, button.bounds.height)
        }
        let width = max(x - spacing, 1)
        for button in buttons {
            button.center.y = height / 2
        }
        let container = UIView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        buttons.forEach { container.addSubview($0) }
        return container
    }

    // MARK: - Shared flows

    private func presentSignIn() {
        let signIn = NativeSignInViewController()
        signIn.onSignedIn = { [weak self] in
            NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
            self?.reload()
        }
        let nav = UINavigationController(rootViewController: signIn)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func presentOnboardingReplay() {
        let onboarding = OnboardingViewController()
        onboarding.onFinished = { [weak self] in
            self?.dismiss(animated: true)
        }
        onboarding.modalPresentationStyle = .fullScreen
        present(onboarding, animated: true)
    }

    /// Configuração → "Ver introdução" (v1.4.4): replays the Fundamentos
    /// first-visit intro on demand. The seen flag only gates the automatic
    /// first-visit presentation — a manual replay always opens the sheet.
    /// (Internal, not private, so tests can pin that behavior.)
    func presentFundamentosIntro() {
        FundamentosIntroViewController.present(from: self)
    }

    private func presentError(_ message: String) {
        let alert = UIAlertController(title: String(localized: "Erro"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutHeader()
        kcApplyTabBarScrollClearance(to: tableView)
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont? {
        let descriptor = fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: weight],
        ])
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

// MARK: - Configuração (pushed from the gear icon)

/// Everything that configures the app, moved out of the Perfil root:
/// Aparência, Idioma, App da Bíblia, Avisos, Introdução, Ajuda. Each row
/// pushes the same sub-screen the old Preferências section pushed.
final class ProfileSettingsViewController: UITableViewController {
    private enum Row: Int, CaseIterable {
        case appearance
        case language
        case bible
        case notifications
        case viewIntro
        case help
    }

    private let meProvider: () -> NativeAPIClient.MeDTO?
    private let onChanged: () -> Void
    private let onReplayIntro: () -> Void

    init(
        meProvider: @escaping () -> NativeAPIClient.MeDTO?,
        onChanged: @escaping () -> Void,
        onReplayIntro: @escaping () -> Void
    ) {
        self.meProvider = meProvider
        self.onChanged = onChanged
        self.onReplayIntro = onReplayIntro
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        title = String(localized: "Configuração")
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "cell")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Sub-screens may have changed prefs while we were covered.
        tableView.reloadData()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        kcApplyTabBarScrollClearanceIfNeeded()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Row.allCases.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var config = cell.defaultContentConfiguration()
        cell.accessoryType = .disclosureIndicator
        cell.accessoryView = nil
        let me = meProvider()
        guard let row = Row(rawValue: indexPath.row) else { return cell }
        switch row {
        case .appearance:
            config.text = String(localized: "Aparência")
            config.secondaryText = Self.themeLabel(me?.prefs.theme ?? "system")
            config.image = UIImage(systemName: "circle.lefthalf.filled")
        case .language:
            config.text = String(localized: "Idioma")
            config.secondaryText = String(localized: "Segue o idioma do aparelho")
            config.image = UIImage(systemName: "globe")
        case .bible:
            config.text = String(localized: "App de Bíblia")
            config.secondaryText = ProfileBibleCatalog.name(for: me?.prefs.appId ?? "youversion")
            config.image = UIImage(systemName: "book")
        case .notifications:
            config.text = String(localized: "Avisos")
            let devices = me?.notify.apnsDevices ?? 0
            config.secondaryText = devices > 0 ? String(localized: "\(devices) dispositivo(s)") : String(localized: "Configurar alertas")
            config.image = UIImage(systemName: "bell")
        case .viewIntro:
            config.text = String(localized: "Ver introdução")
            config.secondaryText = String(localized: "Ver de novo as telas iniciais")
            config.image = UIImage(systemName: "sparkles")
        case .help:
            config.text = String(localized: "Sobre e ajuda")
            config.secondaryText = String(localized: "Privacidade · site")
            config.image = UIImage(systemName: "questionmark.circle")
        }
        cell.contentConfiguration = config
        cell.kcApplyThemedGroupedCell()
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = Row(rawValue: indexPath.row) else { return }
        if row == .viewIntro {
            onReplayIntro()
            return
        }
        if row == .help {
            UIApplication.shared.open(AppSite.aboutURL())
            return
        }
        guard let me = meProvider() else { return }
        switch row {
        case .appearance:
            let vc = ProfileThemeViewController(theme: me.prefs.theme) { [weak self] in self?.onChanged() }
            navigationController?.pushViewController(vc, animated: true)
        case .language:
            let vc = ProfileLanguageViewController(prefs: me.prefs) { [weak self] in self?.onChanged() }
            navigationController?.pushViewController(vc, animated: true)
        case .bible:
            let vc = ProfileBibleViewController(prefs: me.prefs) { [weak self] in self?.onChanged() }
            navigationController?.pushViewController(vc, animated: true)
        case .notifications:
            let vc = ProfileNotifyViewController(notify: me.notify) { [weak self] in self?.onChanged() }
            navigationController?.pushViewController(vc, animated: true)
        case .viewIntro, .help:
            break
        }
    }

    private static func themeLabel(_ theme: String) -> String {
        switch theme {
        case "light": return String(localized: "Claro")
        case "dark": return String(localized: "Escuro")
        default: return String(localized: "Sistema")
        }
    }
}

// MARK: - Conta (pushed from the person icon)

/// Everything about the account itself, moved out of the Perfil root:
/// Contas conectadas, Usuários bloqueados, Sair da conta, Baixar dados,
/// Excluir conta — the same flows the old Conta section ran, anchored to
/// this screen's table.
final class ProfileAccountViewController: UITableViewController {
    private enum Row: Int, CaseIterable {
        case connectedIdentities
        case blockedUsers
        case signOut
        case exportData
        case deleteAccount
    }

    private let onChanged: () -> Void
    private let onSessionEnded: () -> Void
    private let onAccountDeleted: () -> Void

    init(
        onChanged: @escaping () -> Void,
        onSessionEnded: @escaping () -> Void,
        onAccountDeleted: @escaping () -> Void
    ) {
        self.onChanged = onChanged
        self.onSessionEnded = onSessionEnded
        self.onAccountDeleted = onAccountDeleted
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        title = String(localized: "Conta")
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "cell")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        kcApplyTabBarScrollClearanceIfNeeded()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Row.allCases.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var config = cell.defaultContentConfiguration()
        cell.accessoryType = .none
        cell.accessoryView = nil
        guard let row = Row(rawValue: indexPath.row) else { return cell }
        switch row {
        case .connectedIdentities:
            config.text = String(localized: "Contas conectadas")
            config.secondaryText = String(localized: "Apple, Google, email e senha")
            config.image = UIImage(systemName: "person.crop.circle.badge.checkmark")
            cell.accessoryType = .disclosureIndicator
        case .blockedUsers:
            config.text = String(localized: "Usuários bloqueados")
            config.secondaryText = String(localized: "Gerenciar bloqueios")
            config.image = UIImage(systemName: "hand.raised")
            cell.accessoryType = .disclosureIndicator
        case .signOut:
            config.text = String(localized: "Sair da conta")
            config.textProperties.color = .label
            config.image = UIImage(systemName: "rectangle.portrait.and.arrow.right")
        case .exportData:
            config.text = String(localized: "Baixar meus dados")
            config.image = UIImage(systemName: "square.and.arrow.up")
        case .deleteAccount:
            config.text = String(localized: "Excluir conta")
            config.textProperties.color = .systemRed
            config.image = UIImage(systemName: "trash")
            config.imageProperties.tintColor = .systemRed
        }
        cell.contentConfiguration = config
        cell.kcApplyThemedGroupedCell()
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = Row(rawValue: indexPath.row) else { return }
        switch row {
        case .connectedIdentities:
            let vc = ConnectedIdentitiesViewController { [weak self] in self?.onChanged() }
            navigationController?.pushViewController(vc, animated: true)
        case .blockedUsers:
            navigationController?.pushViewController(BlockedUsersViewController(), animated: true)
        case .signOut: confirmSignOut()
        case .exportData: exportData()
        case .deleteAccount: confirmDeleteAccount()
        }
    }

    private func confirmSignOut() {
        let alert = UIAlertController(
            title: String(localized: "Sair da conta?"),
            message: String(localized: "Você vai sair desta conta neste dispositivo."),
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Sair"), style: .destructive) { [weak self] _ in
            Task { @MainActor in
                await NativeLoginService.shared.signOut()
                NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
                self?.navigationController?.popViewController(animated: true)
                self?.onSessionEnded()
            }
        })
        let indexPath = IndexPath(row: Row.signOut.rawValue, section: 0)
        let rect = tableView.rectForRow(at: indexPath)
        KCConfirmation.presentActionSheet(
            alert,
            from: self,
            sourceView: tableView,
            sourceRect: rect.isEmpty ? nil : rect
        )
    }

    private func exportData() {
        Task { @MainActor in
            do {
                let data = try await NativeAPIClient.exportAccount()
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("katecheo-dados.json")
                try data.write(to: url, options: .atomic)
                let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                let indexPath = IndexPath(row: Row.exportData.rawValue, section: 0)
                let rect = tableView.rectForRow(at: indexPath)
                KCConfirmation.presentActivity(
                    activity,
                    from: self,
                    sourceView: tableView,
                    sourceRect: rect.isEmpty ? nil : rect
                )
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    private func confirmDeleteAccount() {
        let alert = UIAlertController(
            title: String(localized: "Excluir conta?"),
            message: String(localized: "Isso remove permanentemente suas notas, grupos e preferências. Não pode ser desfeito."),
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Excluir conta"), style: .destructive) { [weak self] _ in
            self?.performDeleteAccount()
        })
        let indexPath = IndexPath(row: Row.deleteAccount.rawValue, section: 0)
        let rect = tableView.rectForRow(at: indexPath)
        KCConfirmation.presentActionSheet(
            alert,
            from: self,
            sourceView: tableView,
            sourceRect: rect.isEmpty ? nil : rect
        )
    }

    private func performDeleteAccount() {
        Task { @MainActor in
            do {
                try await NativeAPIClient.deleteAccount()
                await NativeLoginService.shared.signOut()
                NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
                navigationController?.popViewController(animated: true)
                onAccountDeleted()
            } catch {
                presentError(error.localizedDescription)
            }
        }
    }

    private func presentError(_ message: String) {
        let alert = UIAlertController(title: String(localized: "Erro"), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
