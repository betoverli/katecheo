import UIKit

/// A Ferramentas tool that can host the shared type selector inside its own
/// scroll content — the Fundamentos pattern: an in-content header that
/// scrolls with the list, never a pinned sibling above it and never a
/// custom collapse animation.
protocol KCToolsHeaderHosting: AnyObject {
    func installToolsHeader(_ header: UIView)
    func uninstallToolsHeader(_ header: UIView)
}

/// Ferramentas (Tools) tab: shared pills switch embedded content in place.
/// Opens on the last-used pill (UserDefaults) or Livros by default — no cards hub.
final class VersesHomeViewController: UIViewController, UISearchResultsUpdating {
    private enum Tool: String, CaseIterable {
        case books, themes, lists, reading

        var title: String {
            switch self {
            case .books: return String(localized: "Livros")
            case .themes: return String(localized: "Temas")
            case .lists: return String(localized: "Listas")
            case .reading: return String(localized: "Leitura")
            }
        }

        var symbol: String {
            switch self {
            case .books: return "book"
            case .themes: return "tag"
            case .lists: return "bookmark"
            case .reading: return "calendar"
            }
        }
    }

    private static let lastToolKey = "katecheo.ferramentas.lastTool"

    private let chips = KCFilterChipsView()
    /// Which tool currently hosts `chips` inside its scroll content. The
    /// selector is reparented to the visible tool on every switch — it is
    /// never pinned above the content (Beto, 2026-12-27: Ferramentas must
    /// behave like the Fundamentos tab, where in-content headers simply
    /// scroll with the list).
    private var chipsInstalledIn: Tool?
    private let contentHost = UIView()
    private var prefs: NativeAPIClient.PrefsDTO?
    private var selectedTool: Tool = .books

    private lazy var booksVC = BooksHomeViewController(prefs: nil, embedded: true)
    private lazy var themesVC = ThemesHomeViewController(prefs: nil, embedded: true)
    private lazy var listsVC = MyCollectionsViewController(embedded: true)
    private lazy var readingVC = ReadingHomeViewController(embedded: true)

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = String(localized: "Ferramentas")
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        definesPresentationContext = true
        if let nav = navigationController {
            KCChrome.style(navigationController: nav)
        }

        let initial = restoredTool()
        selectedTool = initial
        // Always keep one pill selected — no cards fallback.
        chips.allowsDeselect = false
        chips.configure(
            chips: Tool.allCases.map { KCFilterChip(id: $0.rawValue, title: $0.title, systemImage: $0.symbol) },
            selectedId: initial.rawValue,
            badgedIds: KCActivityStore.readingChipDot ? ["reading"] : []
        )
        chips.onSelect = { [weak self] id in
            guard let id, let tool = Tool(rawValue: id) else { return }
            self?.selectTool(tool, animated: true)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshReadingChipDot),
            name: KCActivityStore.didChangeNotification,
            object: nil
        )

        contentHost.translatesAutoresizingMaskIntoConstraints = false
        contentHost.backgroundColor = KCDesign.screenBackground

        // Full-bleed content under the (translucent) nav bar, exactly like
        // the Fundamentos root's scroll view: the embedded tool's list owns
        // the whole screen and the bar tracks it. The type selector is NOT
        // in this hierarchy — it lives inside the visible tool's scroll
        // content (see moveChips), so the first scroll view the bar meets
        // is the tool's own list.
        view.addSubview(contentHost)

        NSLayoutConstraint.activate([
            contentHost.topAnchor.constraint(equalTo: view.topAnchor),
            contentHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentHost.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentHost.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        // Only the selected tool is embedded (see attach/detach): the nav
        // bar derives large-title collapse and search hiding from ONE
        // tracked scroll view, and four permanently-embedded children put
        // four competing scroll views in the hierarchy — three of them
        // frozen inside hidden views — which desynced the bar from the
        // visible list on every prior build.
        selectTool(initial, animated: false)

        _ = KCGlassMaterial.sdkHasLiquidGlass()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Re-assert the whole chrome SYNCHRONOUSLY on every appearance.
        // This root swaps embedded children (and pushed screens come and go
        // above it), so bar state decided elsewhere can be stale by the
        // time the tab comes back — on build 696 the large title simply
        // never reappeared after a tab switch (Beto). The single-VC roots
        // (Caderno/Fundamentos) survive switches because their item is
        // stable; here the parent must restate its own item, including
        // which search controller the selected tool owns, before the bar
        // lays out — not in a later Task.
        title = String(localized: "Ferramentas")
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        installSearchController(for: selectedTool)
        navigationController?.navigationBar.setNeedsLayout()
        Task { @MainActor in
            if NativeAPIClient.hasBearer {
                // SWR — skip network when prefs TTL still fresh.
                prefs = try? await NativeAPIClient.getPrefs(force: false)
                booksVC.updatePrefs(prefs)
            }
            refreshSelectedEmbedded()
        }
    }

    /// Deep links / parent chrome: select the matching Tools pill (embedded, not a push).
    func selectHomeFilter(_ id: String) {
        guard let tool = Tool(rawValue: id) else { return }
        chips.setSelected(tool.rawValue, animated: false)
        selectTool(tool, animated: false)
    }

    /// Screenshot / UITest helper — force a tool and lay out embedded content.
    func testing_selectToolAndLayout(_ id: String) {
        selectHomeFilter(id)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        contentHost.layoutIfNeeded()
    }

    private func restoredTool() -> Tool {
        if let raw = UserDefaults.standard.string(forKey: Self.lastToolKey),
           let tool = Tool(rawValue: raw)
        {
            return tool
        }
        return .books
    }

    private func persistTool(_ tool: Tool) {
        UserDefaults.standard.set(tool.rawValue, forKey: Self.lastToolKey)
    }

    /// The tool currently embedded in `contentHost`. Exactly one child is
    /// in the hierarchy at a time, so the visible tool's scroll view is the
    /// ONLY scroll view under this root — the same structure as the
    /// single-VC tab roots (Caderno/Fundamentos), whose nav bars track
    /// their lists correctly.
    private var attachedTool: Tool?

    private func child(for tool: Tool) -> UIViewController {
        switch tool {
        case .books: return booksVC
        case .themes: return themesVC
        case .lists: return listsVC
        case .reading: return readingVC
        }
    }

    private func attach(_ tool: Tool) {
        let child = child(for: tool)
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        contentHost.addSubview(child.view)
        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: contentHost.topAnchor),
            child.view.leadingAnchor.constraint(equalTo: contentHost.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: contentHost.trailingAnchor),
            child.view.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor),
        ])
        child.didMove(toParent: self)
        attachedTool = tool
    }

    private func detach(_ tool: Tool) {
        // The shared chips view lives inside the outgoing tool's scroll
        // content — pull it out before the hierarchy goes away.
        if chipsInstalledIn == tool {
            headerHost(for: tool).uninstallToolsHeader(chips)
            chipsInstalledIn = nil
        }
        let child = child(for: tool)
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
        attachedTool = nil
    }

    private func selectTool(_ tool: Tool, animated: Bool) {
        selectedTool = tool
        persistTool(tool)
        let apply = {
            if self.attachedTool != tool {
                if let old = self.attachedTool { self.detach(old) }
                self.attach(tool)
            }
            switch tool {
            case .books:
                self.booksVC.reloadFromParent()
            case .themes:
                self.themesVC.reloadFromParent()
            case .lists:
                self.listsVC.reloadFromParent()
            case .reading:
                self.readingVC.reloadFromParent()
            }
            self.installSearchController(for: tool)
            self.moveChips(to: tool)
        }
        if animated {
            UIView.transition(with: contentHost, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }

    // MARK: - Type selector placement (board item 7)

    /// The selector lives inside the visible tool's scroll content, exactly
    /// like the in-content headers on the Fundamentos root: it scrolls away
    /// with the list and is back at the top — no pinned sibling, no KVO
    /// collapse animation (Beto, 2026-12-27: "deixar como a aba
    /// Fundamentos"). Switching tools reparents the one shared chips view
    /// into the newly visible tool's header slot.
    private func headerHost(for tool: Tool) -> KCToolsHeaderHosting {
        switch tool {
        case .books: return booksVC
        case .themes: return themesVC
        case .lists: return listsVC
        case .reading: return readingVC
        }
    }

    private func moveChips(to tool: Tool) {
        guard chipsInstalledIn != tool else { return }
        if let current = chipsInstalledIn {
            headerHost(for: current).uninstallToolsHeader(chips)
        }
        headerHost(for: tool).installToolsHeader(chips)
        chipsInstalledIn = tool
    }

    private func refreshSelectedEmbedded() {
        switch selectedTool {
        case .books: booksVC.reloadFromParent()
        case .themes: themesVC.reloadFromParent()
        case .lists: listsVC.reloadFromParent()
        case .reading: readingVC.reloadFromParent()
        }
        installSearchController(for: selectedTool)
    }

    /// Temas / Leitura: search collapses until pull-down (same as Caderno). Livros / Listas: none.
    private func installSearchController(for tool: Tool) {
        switch tool {
        case .themes:
            let sc = themesVC.parentSearchController
            sc.searchResultsUpdater = self
            sc.obscuresBackgroundDuringPresentation = false
            sc.searchBar.placeholder = String(localized: "Buscar temas")
            sc.searchBar.tintColor = KCDesign.accent
            navigationItem.searchController = sc
            navigationItem.hidesSearchBarWhenScrolling = true
        case .reading:
            let sc = readingVC.parentSearchController
            sc.searchResultsUpdater = self
            sc.obscuresBackgroundDuringPresentation = false
            sc.searchBar.placeholder = String(localized: "Buscar planos")
            sc.searchBar.tintColor = KCDesign.accent
            navigationItem.searchController = sc
            navigationItem.hidesSearchBarWhenScrolling = true
        case .books, .lists:
            navigationItem.searchController = nil
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let q = searchController.searchBar.text ?? ""
        switch selectedTool {
        case .themes: themesVC.applyParentSearchQuery(q)
        case .reading: readingVC.applyParentSearchQuery(q)
        case .books, .lists: break
        }
    }

    @objc private func refreshReadingChipDot() {
        chips.setBadgedIds(KCActivityStore.readingChipDot ? ["reading"] : [])
    }
}

// MARK: - Books grid (formerly Versículos home content)

/// Book picker with OT/NT sections and Siglas/Nomes toggle on the OT header.
final class BooksHomeViewController: UIViewController, UICollectionViewDelegate, UICollectionViewDataSource, KCToolsHeaderHosting {
    private let modeToggle = KCModeToggle()
    private let emptyState = KCEmptyStateView()
    private var collectionView: UICollectionView!
    private let embedded: Bool

    private var books: [NativeAPIClient.BibleBookDTO] = []
    private var filtered: [NativeAPIClient.BibleBookDTO] = []
    private var prefs: NativeAPIClient.PrefsDTO?
    private var booksCompact = false
    private var booksLoadToken = 0
    /// Serializes reload cycles (see KCRefreshGate) — one refresh per pull.
    private let refreshGate = KCRefreshGate()
    private var pendingLayoutRefresh = false
    /// The Ferramentas type selector while it lives in this grid: it rides
    /// in the top slot of the combined section-0 boundary header
    /// (see KCToolsHeaderHosting / KCToolsCombinedHeaderView).
    private var toolsHeaderView: UIView?
    /// This screen's own OT header row (label + Siglas/Nomes toggle),
    /// hosted in the combined header's bottom slot while the selector is
    /// installed — a dedicated instance, so no dequeued header from a
    /// previous tool can show through.
    private let otSectionHeaderView = KCBookSectionHeaderView()

    private var otBooks: [NativeAPIClient.BibleBookDTO] { filtered.filter { $0.testament == "ot" } }
    private var ntBooks: [NativeAPIClient.BibleBookDTO] { filtered.filter { $0.testament == "nt" } }

    init(prefs: NativeAPIClient.PrefsDTO?, embedded: Bool = false) {
        self.prefs = prefs
        self.embedded = embedded
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        if embedded {
            title = nil
            navigationItem.largeTitleDisplayMode = .never
        } else {
            title = String(localized: "Livros")
            navigationItem.largeTitleDisplayMode = .always
            navigationController?.navigationBar.prefersLargeTitles = true
        }

        applyBooksCompact(resolvedInitialBooksCompact(), rebuild: false)
        modeToggle.onChange = { [weak self] compact in
            self?.applyBooksCompact(compact, rebuild: true)
            if NativeAPIClient.hasBearer {
                Task { try? await NativeAPIClient.patchPrefs(["booksCompact": compact]) }
            }
        }

        let layout = KCBookGridLayout.make(
            isCompact: { [weak self] in self?.booksCompact ?? false },
            hasToolsHeader: { [weak self] in self?.toolsHeaderView != nil }
        )
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.alwaysBounceVertical = true
        collectionView.register(KCBookNameCell.self, forCellWithReuseIdentifier: KCBookNameCell.reuseId)
        collectionView.register(KCBookAbbrCell.self, forCellWithReuseIdentifier: KCBookAbbrCell.reuseId)
        collectionView.register(
            KCBookSectionHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: KCBookSectionHeaderView.reuseId
        )
        collectionView.register(
            KCToolsCombinedHeaderView.self,
            forSupplementaryViewOfKind: KCToolsCombinedHeaderView.elementKind,
            withReuseIdentifier: KCToolsCombinedHeaderView.reuseId
        )
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(reload), for: .valueChanged)
        collectionView.refreshControl = refresh

        view.addSubview(collectionView)
        view.addSubview(emptyState)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyState.topAnchor.constraint(equalTo: view.topAnchor),
            emptyState.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyState.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !embedded {
            navigationController?.navigationBar.prefersLargeTitles = true
            navigationItem.largeTitleDisplayMode = .always
        }
        reload()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if pendingLayoutRefresh, collectionView.bounds.width > 1 {
            refreshCollectionLayoutIfNeeded(force: true)
        }
    }

    func updatePrefs(_ prefs: NativeAPIClient.PrefsDTO?) {
        self.prefs = prefs
        if isViewLoaded {
            applyBooksCompact(resolvedInitialBooksCompact(), rebuild: true)
        }
    }

    func reloadFromParent() {
        guard isViewLoaded else { return }
        reload()
    }

    // MARK: - KCToolsHeaderHosting

    func installToolsHeader(_ header: UIView) {
        loadViewIfNeeded()
        toolsHeaderView = header
        collectionView.collectionViewLayout.invalidateLayout()
    }

    func uninstallToolsHeader(_ header: UIView) {
        guard isViewLoaded, collectionView != nil else { return }
        if toolsHeaderView === header { toolsHeaderView = nil }
        header.removeFromSuperview()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func resolvedInitialBooksCompact() -> Bool {
        if let prefs { return prefs.booksCompact }
        if UserDefaults.standard.object(forKey: "katecheo.booksCompact") != nil {
            return UserDefaults.standard.bool(forKey: "katecheo.booksCompact")
        }
        return false
    }

    private func applyBooksCompact(_ compact: Bool, rebuild: Bool) {
        booksCompact = compact
        modeToggle.setCompact(compact)
        UserDefaults.standard.set(compact, forKey: "katecheo.booksCompact")
        if rebuild {
            refreshCollectionLayoutIfNeeded(force: true)
        }
    }

    private func refreshCollectionLayoutIfNeeded(force: Bool) {
        guard collectionView != nil else { return }
        if collectionView.bounds.width <= 1 {
            pendingLayoutRefresh = true
            return
        }
        pendingLayoutRefresh = false
        collectionView.collectionViewLayout.invalidateLayout()
        if force {
            collectionView.reloadData()
        }
    }

    @objc private func reload() {
        // Through the refresh gate: the parent's appear and this screen's own
        // viewWillAppear both call reload — unguarded, the first task's defer
        // ended the spinner while the second load was still running (flicker).
        refreshGate.run { [weak self] gateToken in
            guard let self else { return }
            booksLoadToken += 1
            let token = booksLoadToken
            defer {
                if token == booksLoadToken, refreshGate.isCurrent(gateToken) {
                    collectionView.refreshControl?.endRefreshing()
                }
            }
            do {
                let forceNetwork = collectionView.refreshControl?.isRefreshing == true
                // Instant paint from disk / prior day cache before any network.
                if books.isEmpty, let cached = NativeSWR.loadBibleBooks(locale: AppLocale.apiCode) {
                    books = cached
                    applyFilter()
                }
                async let booksTask = NativeAPIClient.fetchBibleBooks(
                    locale: AppLocale.apiCode,
                    force: forceNetwork
                )
                if NativeAPIClient.hasBearer {
                    prefs = try? await NativeAPIClient.getPrefs(force: forceNetwork)
                    if let prefs {
                        applyBooksCompact(prefs.booksCompact, rebuild: false)
                    }
                }
                let loaded = try await booksTask
                guard token == booksLoadToken else { return }
                books = loaded
                applyFilter()
                refreshCollectionLayoutIfNeeded(force: true)
            } catch {
                guard token == booksLoadToken else { return }
                if books.isEmpty, let cached = NativeSWR.loadBibleBooks(locale: AppLocale.apiCode) {
                    books = cached
                }
                applyFilter()
            }
        }
    }

    private func applyFilter() {
        filtered = books
        if filtered.isEmpty {
            collectionView.isHidden = true
            emptyState.show(
                symbol: "book.closed",
                title: String(localized: "Não foi possível carregar"),
                message: String(localized: "Puxe para atualizar quando a rede voltar."),
                actionTitle: String(localized: "Tentar de novo"),
                action: { [weak self] in self?.reload() }
            )
        } else {
            emptyState.hide()
            collectionView.isHidden = false
        }
        collectionView.reloadData()
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { 2 }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? otBooks.count : ntBooks.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let book = (indexPath.section == 0 ? otBooks : ntBooks)[indexPath.item]
        if booksCompact {
            guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: KCBookAbbrCell.reuseId, for: indexPath) as? KCBookAbbrCell else {
                return UICollectionViewCell()
            }
            cell.configure(abbr: book.abbr, accessibilityName: book.name)
            return cell
        }
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: KCBookNameCell.reuseId, for: indexPath) as? KCBookNameCell else {
            return UICollectionViewCell()
        }
        cell.configure(name: book.name, abbr: book.abbr)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        if kind == KCToolsCombinedHeaderView.elementKind {
            let host = collectionView.dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: KCToolsCombinedHeaderView.reuseId,
                for: indexPath
            ) as? KCToolsCombinedHeaderView ?? KCToolsCombinedHeaderView(frame: .zero)
            // Chips slot bleeds to the screen edge so the selector's first
            // chip aligns with Caderno's strip (16pt), not sectionInset+16.
            host.setChipsBleed(KCBookGridLayout.sectionHorizontalInset)
            if let toolsHeaderView { host.hostChips(toolsHeaderView) }
            otSectionHeaderView.configure(
                title: String(localized: "Antigo Testamento"),
                trailing: modeToggle
            )
            host.hostSectionHeader(otSectionHeaderView)
            return host
        }
        guard let header = collectionView.dequeueReusableSupplementaryView(
            ofKind: kind,
            withReuseIdentifier: KCBookSectionHeaderView.reuseId,
            for: indexPath
        ) as? KCBookSectionHeaderView else {
            return KCBookSectionHeaderView(frame: .zero)
        }
        header.configure(
            title: indexPath.section == 0
                ? String(localized: "Antigo Testamento")
                : String(localized: "Novo Testamento"),
            trailing: indexPath.section == 0 ? modeToggle : nil
        )
        return header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        KCHaptics.selection()
        let book = (indexPath.section == 0 ? otBooks : ntBooks)[indexPath.item]
        navigationController?.pushViewController(VerseChapterViewController(book: book, prefs: prefs), animated: true)
    }
}
