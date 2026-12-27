import UIKit

/// Phase 2 native Grupos tab: list, create, open detail (notes via Caderno-style list).
final class GroupsListViewController: UIViewController, UITableViewDelegate, UITableViewDataSource, UISearchResultsUpdating {
    private let tableView: UITableView = {
        let style: UITableView.Style = PadChrome.isPad ? .plain : .insetGrouped
        let table = UITableView(frame: .zero, style: style)
        // Experiment 2026-12-27: short list (few groups) must still rubber-band on pull.
        table.alwaysBounceVertical = true
        return table
    }()
    private let refresh = UIRefreshControl()
    /// Serializes reload cycles (see KCRefreshGate) — one refresh per pull.
    private let refreshGate = KCRefreshGate()
    private var groups: [NativeAPIClient.GroupDTO] = []
    private var filtered: [NativeAPIClient.GroupDTO] = []
    private let search = UISearchController(searchResultsController: nil)
    private let emptyState = KCEmptyStateView()
    private let statusBanner = KCStatusBanner()

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        view.accessibilityIdentifier = "grupos.list"
        title = String(localized: "Grupos")
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        if let nav = navigationController {
            KCChrome.style(navigationController: nav)
            nav.navigationBar.prefersLargeTitles = true
        }

        let createItem: UIBarButtonItem
        if PadChrome.isPad {
            // Compact + only — Tools/Profile live in the main menu / tab sidebar.
            createItem = KCChrome.makeSymbolBarButton(
                systemName: "plus",
                target: self,
                action: #selector(createGroup),
                accessibilityLabel: String(localized: "Novo grupo")
            )
        } else {
            createItem = UIBarButtonItem(
                title: String(localized: "Novo grupo"),
                style: .plain,
                target: self,
                action: #selector(createGroup)
            )
            createItem.accessibilityLabel = String(localized: "Novo grupo")
        }
        navigationItem.rightBarButtonItems = [createItem]

        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Pesquisar grupos")
        navigationItem.searchController = search
        definesPresentationContext = true

        tableView.translatesAutoresizingMaskIntoConstraints = false
        KCChrome.styleGroupedTable(tableView)
        if PadChrome.isPad {
            tableView.separatorInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 0)
            tableView.cellLayoutMarginsFollowReadableWidth = false
        }
        tableView.delegate = self
        tableView.dataSource = self
        tableView.register(KCGroupRowCell.self, forCellReuseIdentifier: KCGroupRowCell.reuseId)
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 72
        refresh.addTarget(self, action: #selector(reload), for: .valueChanged)
        tableView.refreshControl = refresh
        // Full-bleed table under the nav bar (stock layout): the status banner
        // lives in the table header (see installBannerHeader), NOT pinned as a
        // sibling above the table. A scroll view pinned below a custom pinned
        // header breaks UIKit's large-title / search / refresh-control
        // integration — during overscroll the bar expands, the pinned header
        // desyncs (vanishes / doubles against the moving bar) and the refresh
        // spinner lands in the gap above the content instead of the refresh area.
        view.addSubview(tableView)
        view.addSubview(emptyState)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyState.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            emptyState.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyState.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])

        // Offline-first paint from cache.
        if NativeAPIClient.hasBearer {
            groups = LocalSessionCache.loadGroups()
            applyFilter()
            if LocalSessionCache.showOfflineHint {
                setBannerStatus(String(localized: "Offline — mostrando grupos em cache."), kind: .warning)
            }
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reload),
            name: .nativeSessionDidChange,
            object: nil
        )
        installBannerHeader()
    }

    /// Status banner lives inside the table as `tableHeaderView` so it scrolls
    /// with the list and the refresh control gets a native refresh area at the
    /// true top of the table. The container is built once; reassigning
    /// `tableHeaderView` resets the table's layout, so later calls only
    /// reassign when the fitted height actually changes (a same-height text
    /// swap updates in place and must never reset layout mid-refresh).
    private var bannerHeaderContainer: UIView?
    private var bannerTop: NSLayoutConstraint?
    private var bannerBottom: NSLayoutConstraint?
    private var bannerHeightZero: NSLayoutConstraint?
    private var bannerHeightMin: NSLayoutConstraint?

    private func setBannerStatus(_ text: String?, kind: KCStatusBanner.Kind = .neutral) {
        statusBanner.setStatus(text, kind: kind)
        installBannerHeader()
    }

    private func installBannerHeader() {
        // Use the list/column width — never UIScreen (wrong in iPad split / Stage Manager).
        let width = max(view.bounds.width, tableView.bounds.width, 1)
        let header: UIView
        if let existing = bannerHeaderContainer {
            header = existing
        } else {
            header = UIView()
            header.backgroundColor = .clear
            bannerHeaderContainer = header

            statusBanner.removeFromSuperview()
            statusBanner.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(statusBanner)
            let top = statusBanner.topAnchor.constraint(equalTo: header.topAnchor)
            let bottom = statusBanner.bottomAnchor.constraint(equalTo: header.bottomAnchor)
            let heightZero = statusBanner.heightAnchor.constraint(equalToConstant: 0)
            let heightMin = statusBanner.heightAnchor.constraint(greaterThanOrEqualToConstant: 18)
            bannerTop = top
            bannerBottom = bottom
            bannerHeightZero = heightZero
            bannerHeightMin = heightMin
            NSLayoutConstraint.activate([
                top,
                statusBanner.leadingAnchor.constraint(equalTo: header.layoutMarginsGuide.leadingAnchor),
                statusBanner.trailingAnchor.constraint(equalTo: header.layoutMarginsGuide.trailingAnchor),
                bottom,
            ])
        }

        let hasText = !(statusBanner.text?.isEmpty ?? true)
        bannerTop?.constant = hasText ? KCDesign.Space.xxs : 0
        bannerBottom?.constant = hasText ? -KCDesign.Space.xxs : 0
        bannerHeightZero?.isActive = !hasText
        bannerHeightMin?.isActive = hasText

        header.setNeedsLayout()
        header.layoutIfNeeded()
        let fitted = header.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        let height = max(fitted, 0.5)
        if tableView.tableHeaderView === header,
           abs(header.frame.height - height) < 0.5,
           abs(header.frame.width - width) < 0.5 {
            return // Same size — leave the installed header (and layout) untouched.
        }
        header.frame = CGRect(x: 0, y: 0, width: width, height: height)
        tableView.tableHeaderView = header
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Keep the banner header fitted to the current column width (rotation /
        // split resize). installBannerHeader no-ops when the size is unchanged.
        if let header = bannerHeaderContainer,
           tableView.bounds.width > 1,
           abs(header.frame.width - tableView.bounds.width) > 0.5 {
            installBannerHeader()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        Task { @MainActor in
            if !NativeAPIClient.hasBearer {
                _ = await NativeSessionBootstrap.migrateCookieToKeychainIfNeeded()
            }
            if NativeAPIClient.hasBearer, groups.isEmpty {
                groups = LocalSessionCache.loadGroups()
                applyFilter()
            }
            reload()
        }
    }

    @objc private func reload() {
        refreshGate.run { [weak self] token in
            guard let self else { return }
            defer {
                if refreshGate.isCurrent(token) { refresh.endRefreshing() }
            }
            guard NativeAPIClient.hasBearer else {
                groups = []
                applyFilter()
                // Empty state carries the sign-in prompt — no persistent banner.
                setBannerStatus(nil)
                emptyState.show(
                    symbol: "person.2",
                    title: String(localized: "Nenhum grupo ainda"),
                    message: String(localized: "Entre para sincronizar e criar grupos."),
                    actionTitle: String(localized: "Entrar"),
                    action: { [weak self] in self?.presentSignInTapped() }
                )
                tableView.isHidden = true
                return
            }
            if groups.isEmpty {
                groups = LocalSessionCache.loadGroups()
                applyFilter()
            }
            do {
                let force = refresh.isRefreshing
                groups = try await NativeAPIClient.listGroups(force: force)
                // Success: no persistent "sincronizado" banner (was leaking across screens).
                setBannerStatus(nil)
                await refreshPendingActivityDots()
                applyFilter()
            } catch NativeAPIClient.APIError.unauthorized {
                setBannerStatus(String(localized: "Sessão expirada. Entre novamente."), kind: .error)
                groups = []
                applyFilter()
            } catch {
                // Keep cached groups — never treat network failure as logout.
                if groups.isEmpty {
                    groups = LocalSessionCache.loadGroups()
                }
                LocalSessionCache.showOfflineHint = true
                setBannerStatus(String(localized: "Offline — mostrando grupos em cache."), kind: .warning)
                applyFilter()
            }
        }
    }

    private func applyFilter() {
        let q = (search.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            filtered = groups
        } else {
            filtered = groups.filter {
                $0.name.lowercased().contains(q) || $0.description.lowercased().contains(q)
            }
        }
        if filtered.isEmpty {
            tableView.isHidden = true
            if NativeAPIClient.hasBearer {
                if q.isEmpty {
                    emptyState.show(
                        symbol: "person.3",
                        title: String(localized: "Você ainda não tem grupos"),
                        message: String(localized: "Crie um com «Novo grupo»."),
                        actionTitle: String(localized: "Novo grupo"),
                        action: { [weak self] in self?.createGroup() }
                    )
                } else {
                    emptyState.show(symbol: "magnifyingglass", title: String(localized: "Nenhum resultado"), message: String(localized: "Tente outro termo de busca."))
                }
            } else {
                emptyState.show(
                    symbol: "person.2",
                    title: String(localized: "Nenhum grupo ainda"),
                    message: String(localized: "Entre para sincronizar e criar grupos."),
                    actionTitle: String(localized: "Entrar"),
                    action: { [weak self] in self?.presentSignInTapped() }
                )
            }
        } else {
            emptyState.hide()
            tableView.isHidden = false
        }
        tableView.reloadData()
    }

    func updateSearchResults(for searchController: UISearchController) {
        applyFilter()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        filtered.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: KCGroupRowCell.reuseId, for: indexPath) as? KCGroupRowCell else {
            return UITableViewCell()
        }
        let group = filtered[indexPath.row]
        let unread = KCActivityStore.targetIds(kind: .groupActivity).contains(group.id)
            || KCActivityStore.targetIds(kind: .groupPending).contains(group.id)
        cell.configure(group, unread: unread)
        cell.applySidebarStyle(isPadSidebar: PadChrome.isPad)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        KCHaptics.selection()
        let group = filtered[indexPath.row]
        KCActivityStore.markGroupViewed(group.id)
        openGroup(group, keepingSelectionAt: indexPath)
    }

    /// iPad: push group notes inside the same sidebar column (Notes folders). iPhone: push Caderno.
    private func openGroup(_ group: NativeAPIClient.GroupDTO, keepingSelectionAt indexPath: IndexPath?) {
        if let indexPath {
            // Warm highlight flash, then deselect — drill-in covers this list (like Notes folders).
            tableView.deselectRow(at: indexPath, animated: true)
        }
        if PadChrome.isPad, let split = groupsSplit {
            split.showGroup(group, animated: true)
            return
        }
        let detail = NotebookChrome.makeGroupCaderno(group: group)
        navigationController?.pushViewController(detail, animated: true)
    }

    private var groupsSplit: GroupsSplitViewController? {
        if let split = splitViewController as? GroupsSplitViewController { return split }
        var parent: UIViewController? = self.parent
        while let current = parent {
            if let split = current as? GroupsSplitViewController { return split }
            parent = current.parent
        }
        return nil
    }

    /// Highlight the open group in the primary list (iPad regular width).
    func highlightSelectedGroup(id: String?) {
        guard let id, let row = filtered.firstIndex(where: { $0.id == id }) else {
            if let selected = tableView.indexPathForSelectedRow {
                tableView.deselectRow(at: selected, animated: true)
            }
            return
        }
        tableView.selectRow(at: IndexPath(row: row, section: 0), animated: false, scrollPosition: .none)
    }

    /// Admin groups: pending join requests are reachable in Membros — keep a groupPending dot.
    private func refreshPendingActivityDots() async {
        let adminGroups = groups.filter(\.isAdmin).prefix(12)
        for group in adminGroups {
            let members = (try? await NativeAPIClient.listGroupMembers(groupId: group.id)) ?? []
            let pending = members.filter(\.isPending).count
            KCActivityStore.reconcileGroupPending(groupId: group.id, pendingCount: pending)
        }
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        let group = filtered[indexPath.row]
        guard group.isAdmin else { return nil }
        let rename = UIContextualAction.kcIconOnly(
            style: .normal,
            systemName: "pencil",
            accessibilityLabel: String(localized: "Renomear"),
            backgroundColor: KCDesign.accent
        ) { [weak self] _, _, done in
            self?.promptRename(group)
            done(true)
        }
        let delete = UIContextualAction.kcIconOnly(
            style: .destructive,
            systemName: "trash",
            accessibilityLabel: String(localized: "Excluir")
        ) { [weak self] _, view, done in
            self?.confirmDelete(group, from: view, at: indexPath) { done($0) }
        }
        return UISwipeActionsConfiguration(actions: [delete, rename])
    }

    @objc private func createGroup() {
        guard NativeAPIClient.hasBearer else {
            presentSignInTapped()
            return
        }
        KCHaptics.light()
        let alert = UIAlertController(title: String(localized: "Novo grupo"), message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = String(localized: "Nome do grupo")
            field.autocapitalizationType = .sentences
        }
        let listed = UIAlertAction(title: String(localized: "Criar (listado)"), style: .default) { [weak self] _ in
            self?.submitCreate(name: alert.textFields?.first?.text ?? "", visibility: "listed")
        }
        let priv = UIAlertAction(title: String(localized: "Criar (privado)"), style: .default) { [weak self] _ in
            self?.submitCreate(name: alert.textFields?.first?.text ?? "", visibility: "private")
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
        alert.addAction(priv)
        alert.addAction(listed)
        present(alert, animated: true)
    }

    private func submitCreate(name: String, visibility: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            let err = UIAlertController(title: String(localized: "Nome muito curto"), message: String(localized: "Use pelo menos 2 caracteres."), preferredStyle: .alert)
            err.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(err, animated: true)
            return
        }
        Task { @MainActor in
            do {
                let group = try await NativeAPIClient.createGroup(name: trimmed, visibility: visibility)
                groups.insert(group, at: 0)
                applyFilter()
                KCHaptics.success()
                openGroup(group, keepingSelectionAt: nil)
            } catch {
                let err = UIAlertController(title: String(localized: "Não foi possível criar"), message: error.localizedDescription, preferredStyle: .alert)
                err.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(err, animated: true)
            }
        }
    }

    private func promptRename(_ group: NativeAPIClient.GroupDTO) {
        let alert = UIAlertController(title: String(localized: "Renomear grupo"), message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = group.name
            field.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Salvar"), style: .default) { [weak self] _ in
            let name = alert.textFields?.first?.text ?? ""
            self?.rename(group, to: name)
        })
        present(alert, animated: true)
    }

    private func rename(_ group: NativeAPIClient.GroupDTO, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return }
        Task { @MainActor in
            do {
                let updated = try await NativeAPIClient.updateGroup(id: group.id, name: trimmed)
                if let idx = groups.firstIndex(where: { $0.id == group.id }) {
                    groups[idx] = updated
                }
                applyFilter()
                KCHaptics.success()
            } catch {
                let err = UIAlertController(title: String(localized: "Erro"), message: error.localizedDescription, preferredStyle: .alert)
                err.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(err, animated: true)
            }
        }
    }

    private func confirmDelete(
        _ group: NativeAPIClient.GroupDTO,
        from source: UIView?,
        at indexPath: IndexPath,
        completion: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(
            title: String(localized: "Excluir «\(group.name)»?"),
            message: String(localized: "Esta ação remove o grupo e as publicações. Não dá para desfazer."),
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel) { _ in completion(false) })
        alert.addAction(UIAlertAction(title: String(localized: "Excluir grupo"), style: .destructive) { [weak self] _ in
            Task { @MainActor in
                do {
                    try await NativeAPIClient.deleteGroup(id: group.id)
                    self?.groups.removeAll { $0.id == group.id }
                    self?.applyFilter()
                    completion(true)
                } catch {
                    completion(false)
                    let err = UIAlertController(title: String(localized: "Erro"), message: error.localizedDescription, preferredStyle: .alert)
                    err.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                    self?.present(err, animated: true)
                }
            }
        })
        if let source {
            KCConfirmation.presentActionSheet(alert, from: self, sourceView: source, sourceRect: source.bounds)
        } else {
            KCConfirmation.presentActionSheet(
                alert,
                from: self,
                sourceView: tableView,
                sourceRect: tableView.rectForRow(at: indexPath)
            )
        }
    }

    @objc private func presentSignInTapped() {
        let signIn = NativeSignInViewController()
        signIn.onSignedIn = { [weak self] in
            NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
            self?.reload()
        }
        let nav = UINavigationController(rootViewController: signIn)
        KCChrome.style(navigationController: nav)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    // MARK: - Test hooks

    /// Seeds the list without a network round-trip (CI / AppTests).
    func testing_replaceGroups(_ items: [NativeAPIClient.GroupDTO]) {
        groups = items
        applyFilter()
        tableView.reloadData()
    }

    var testing_filteredCount: Int { filtered.count }

    /// Simulates a row tap (AppTests / CI) without reaching into private `tableView`.
    func testing_selectRow(at index: Int) {
        let path = IndexPath(row: index, section: 0)
        tableView(tableView, didSelectRowAt: path)
    }
}
