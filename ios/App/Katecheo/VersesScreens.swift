import UIKit

// MARK: - Chapter picker (number grid)

final class VerseChapterViewController: UIViewController, UICollectionViewDelegate, UICollectionViewDataSource {
    private let book: NativeAPIClient.BibleBookDTO
    private let prefs: NativeAPIClient.PrefsDTO?
    private var collectionView: UICollectionView!
    private let hintLabel = UILabel()

    init(book: NativeAPIClient.BibleBookDTO, prefs: NativeAPIClient.PrefsDTO?) {
        self.book = book
        self.prefs = prefs
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = book.name

        hintLabel.text = String(localized: "Capítulo")
        hintLabel.font = KCDesign.sectionHeader()
        hintLabel.textColor = .secondaryLabel
        hintLabel.translatesAutoresizingMaskIntoConstraints = false

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: KCNumberGridLayout.make())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.register(KCNumberCell.self, forCellWithReuseIdentifier: KCNumberCell.reuseId)

        view.addSubview(hintLabel)
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            hintLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: KCDesign.Space.sm),
            hintLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),

            collectionView.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: KCDesign.Space.xs),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        _ = KCGlassMaterial.sdkHasLiquidGlass()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        book.chapters
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: KCNumberCell.reuseId, for: indexPath) as? KCNumberCell else {
            return UICollectionViewCell()
        }
        cell.configure(number: indexPath.item + 1, style: .plain)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        KCHaptics.selection()
        let chapter = indexPath.item + 1
        let verseCount = book.verses.indices.contains(indexPath.item) ? book.verses[indexPath.item] : 0
        navigationController?.pushViewController(
            VerseNumberViewController(book: book, chapter: chapter, verseCount: verseCount, prefs: prefs),
            animated: true
        )
    }
}

// MARK: - Verse number picker (grid + range: first tap start, second tap end)

final class VerseNumberViewController: UIViewController, UICollectionViewDelegate, UICollectionViewDataSource {
    private let book: NativeAPIClient.BibleBookDTO
    private let chapter: Int
    private let verseCount: Int
    private let prefs: NativeAPIClient.PrefsDTO?
    private var rangeStart: Int?
    private var rangeEnd: Int?
    private var collectionView: UICollectionView!
    private let hintLabel = UILabel()

    init(book: NativeAPIClient.BibleBookDTO, chapter: Int, verseCount: Int, prefs: NativeAPIClient.PrefsDTO?) {
        self.book = book
        self.chapter = chapter
        self.verseCount = verseCount
        self.prefs = prefs
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = String(localized: "\(book.abbr) \(chapter)")
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Capítulo inteiro"),
            style: .plain,
            target: self,
            action: #selector(selectWholeChapter)
        )

        hintLabel.font = KCDesign.caption()
        hintLabel.textColor = .secondaryLabel
        hintLabel.numberOfLines = 0
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        refreshHint()

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: KCNumberGridLayout.make())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        collectionView.dataSource = self
        collectionView.register(KCNumberCell.self, forCellWithReuseIdentifier: KCNumberCell.reuseId)

        view.addSubview(hintLabel)
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            hintLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: KCDesign.Space.sm),
            hintLabel.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),

            collectionView.topAnchor.constraint(equalTo: hintLabel.bottomAnchor, constant: KCDesign.Space.xs),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        _ = KCGlassMaterial.sdkHasLiquidGlass()
    }

    private func refreshHint() {
        if let rangeStart, rangeEnd == nil {
            hintLabel.text = String(localized: "Toque no versículo final (início: \(rangeStart))")
        } else {
            hintLabel.text = String(localized: "Toque para escolher · segundo toque define o intervalo")
        }
    }

    @objc private func selectWholeChapter() {
        openActions(passage: NativeAPIClient.PassageDTO(
            bookId: book.id,
            chapter: chapter,
            verseStart: nil,
            verseEnd: nil
        ))
    }

    private func style(for verse: Int) -> KCNumberCell.Style {
        if let start = rangeStart, let end = rangeEnd {
            let lo = min(start, end)
            let hi = max(start, end)
            if verse == lo || verse == hi { return .edge }
            if verse > lo && verse < hi { return .inRange }
            return .plain
        }
        if let start = rangeStart, verse == start { return .edge }
        return .plain
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        verseCount
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(withReuseIdentifier: KCNumberCell.reuseId, for: indexPath) as? KCNumberCell else {
            return UICollectionViewCell()
        }
        let verse = indexPath.item + 1
        cell.configure(number: verse, style: style(for: verse))
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        KCHaptics.selection()
        let verse = indexPath.item + 1
        if rangeStart == nil || rangeEnd != nil {
            rangeStart = verse
            rangeEnd = nil
            refreshHint()
            collectionView.reloadData()
            return
        }
        rangeEnd = verse
        refreshHint()
        collectionView.reloadData()
        let start = min(rangeStart!, rangeEnd!)
        let end = max(rangeStart!, rangeEnd!)
        // Brief highlight of the contiguous range, then open actions.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self else { return }
            self.openActions(passage: NativeAPIClient.PassageDTO(
                bookId: self.book.id,
                chapter: self.chapter,
                verseStart: start,
                verseEnd: end == start ? start : end
            ))
        }
    }

    private func openActions(passage: NativeAPIClient.PassageDTO) {
        let label = formatLabel(passage)
        let actions = VerseActionsViewController(passage: passage, label: label, prefs: prefs)
        navigationController?.pushViewController(actions, animated: true)
    }

    private func formatLabel(_ passage: NativeAPIClient.PassageDTO) -> String {
        BibleBookCatalog.formatPassage(
            bookId: passage.bookId,
            chapter: passage.chapter,
            verseStart: passage.verseStart,
            verseEnd: passage.verseEnd
        )
    }
}

// MARK: - Actions for a selected passage

final class VerseActionsViewController: UITableViewController {
    private enum Row: Int, CaseIterable {
        case openBible
        case share
        case copy
        case addToNote
        case saveToList
    }

    private let passage: NativeAPIClient.PassageDTO
    private let label: String
    private var prefs: NativeAPIClient.PrefsDTO?
    private var linkItem: NativeAPIClient.LinkItemDTO?
    private let statusLabel = UILabel()

    init(passage: NativeAPIClient.PassageDTO, label: String, prefs: NativeAPIClient.PrefsDTO?) {
        self.passage = passage
        self.label = label
        self.prefs = prefs
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        title = label
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "action")
        statusLabel.numberOfLines = 0
        statusLabel.font = KCDesign.caption()
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        let header = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 72))
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -20),
            statusLabel.topAnchor.constraint(equalTo: header.topAnchor, constant: 12),
            statusLabel.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -8),
        ])
        tableView.tableHeaderView = header
        _ = KCGlassMaterial.sdkHasLiquidGlass()
        Task { await resolveLink() }
    }

    private func resolveLink() async {
        // Prefer the local deep-link builder (same as note pills) — no network on the hot path.
        let localPrefs = prefs.map {
            BibleDeepLink.ResolvedPrefs(
                appId: $0.appId.isEmpty ? "youversion" : $0.appId,
                translationId: ProfileBibleCatalog.canonicalTranslationId($0.translationId, locale: $0.locale),
                preferNative: $0.preferNative,
                locale: $0.locale
            )
        } ?? BibleDeepLink.loadLocalPrefs()
        let localPassage = BibleDeepLink.Passage(
            bookId: passage.bookId,
            chapter: passage.chapter,
            verseStart: passage.verseStart,
            verseEnd: passage.verseEnd
        )
        if let url = BibleDeepLink.urlForOpening(
            appId: localPrefs.appId,
            passage: localPassage,
            translationId: localPrefs.translationId,
            preferNative: localPrefs.preferNative,
            locale: localPrefs.locale
        ) {
            let plain = BibleBookCatalog.formatPassage(
                bookId: passage.bookId,
                chapter: passage.chapter,
                verseStart: passage.verseStart,
                verseEnd: passage.verseEnd
            )
            linkItem = NativeAPIClient.LinkItemDTO(
                input: plain,
                label: plain,
                url: url.absoluteString,
                markdown: nil,
                html: nil,
                plain: plain
            )
            await MainActor.run {
                statusLabel.text = linkItem?.url ?? String(localized: "Link pronto")
                statusLabel.textColor = .secondaryLabel
                tableView.reloadData()
            }
            return
        }

        do {
            if prefs == nil, NativeAPIClient.hasBearer {
                prefs = try? await NativeAPIClient.getPrefs()
            }
            // Never send a legacy numeric YouVersion id to the link API.
            let translationId = prefs.map {
                ProfileBibleCatalog.canonicalTranslationId($0.translationId, locale: $0.locale)
            }
            linkItem = try await NativeAPIClient.resolveBibleLink(
                passage: passage,
                appId: prefs?.appId,
                translationId: translationId,
                preferNative: prefs?.preferNative,
                timeout: 8
            )
            await MainActor.run {
                statusLabel.text = linkItem?.url ?? String(localized: "Link pronto")
                statusLabel.textColor = .secondaryLabel
                tableView.reloadData()
            }
        } catch {
            #if DEBUG
            print("[VerseActions] resolveLink failed: \(error)")
            #endif
            await MainActor.run {
                // Friendly copy only — never surface raw HTTP/JSON to the user.
                statusLabel.text = String(localized: "Não foi possível gerar o link agora. Tente de novo.")
                statusLabel.textColor = .secondaryLabel
                // Keep action rows usable (open/share will retry resolveLink).
                tableView.reloadData()
            }
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Row.allCases.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "action", for: indexPath)
        var config = cell.defaultContentConfiguration()
        guard let row = Row(rawValue: indexPath.row) else { return cell }
        let symbol: String
        switch row {
        case .openBible:
            config.text = String(localized: "Abrir na Bíblia")
            config.secondaryText = ProfileBibleCatalog.name(
                for: prefs?.appId ?? BibleDeepLink.loadLocalPrefs().appId
            )
            symbol = "book.fill"
        case .share:
            config.text = String(localized: "Compartilhar")
            symbol = "square.and.arrow.up"
        case .copy:
            config.text = String(localized: "Copiar referência")
            symbol = "doc.on.doc"
        case .addToNote:
            config.text = String(localized: "Adicionar à nota de hoje")
            symbol = "note.text.badge.plus"
        case .saveToList:
            config.text = String(localized: "Salvar na minha lista")
            symbol = "bookmark"
        }
        config.kcApplyBrandListStyle(symbol: symbol)
        cell.contentConfiguration = config
        cell.kcApplyBrandChrome()
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = Row(rawValue: indexPath.row) else { return }
        switch row {
        case .openBible: openBible()
        case .share: share()
        case .copy: copyRef()
        case .addToNote: addToNote()
        case .saveToList: saveToList()
        }
    }

    private func openBible() {
        Task { @MainActor in
            let localPrefs = prefs.map {
                BibleDeepLink.ResolvedPrefs(
                    appId: $0.appId.isEmpty ? "youversion" : $0.appId,
                    translationId: ProfileBibleCatalog.canonicalTranslationId($0.translationId, locale: $0.locale),
                    preferNative: $0.preferNative,
                    locale: $0.locale
                )
            } ?? BibleDeepLink.loadLocalPrefs()
            let localPassage = BibleDeepLink.Passage(
                bookId: passage.bookId,
                chapter: passage.chapter,
                verseStart: passage.verseStart,
                verseEnd: passage.verseEnd
            )
            if let url = BibleDeepLink.urlForOpening(
                appId: localPrefs.appId,
                passage: localPassage,
                translationId: localPrefs.translationId,
                preferNative: localPrefs.preferNative,
                locale: localPrefs.locale
            ) {
                BibleDeepLink.open(url)
                return
            }
            if linkItem == nil { await resolveLink() }
            guard let raw = linkItem?.url, let url = URL(string: raw) else {
                presentAlert(title: String(localized: "Sem link"), message: String(localized: "Não foi possível montar o link da Bíblia."))
                return
            }
            BibleDeepLink.open(url)
        }
    }

    private func share() {
        Task { @MainActor in
            if linkItem == nil { await resolveLink() }
            let text = linkItem?.plain ?? label
            let url = linkItem.flatMap { URL(string: $0.url) }
            var items: [Any] = [text]
            if let url { items.append(url) }
            let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
            KCConfirmation.presentActivity(vc, from: self, sourceView: tableView)
        }
    }

    private func copyRef() {
        UIPasteboard.general.string = linkItem?.plain ?? label
        statusLabel.text = String(localized: "Copiado: \(label)")
    }

    private func addToNote() {
        guard NativeAPIClient.hasBearer else {
            presentSignInNeeded()
            return
        }
        Task { @MainActor in
            do {
                let result = try await NativeAPIClient.appendVerse(passage)
                statusLabel.text = String(localized: "Adicionado à nota: \(result.label)")
                let alert = UIAlertController(
                    title: String(localized: "Na nota de hoje"),
                    message: String(localized: "\(result.label) foi inserido como referência (bibleRef)."),
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                alert.addAction(UIAlertAction(title: String(localized: "Abrir nota"), style: .default) { [weak self] _ in
                    self?.openNote(result.note)
                })
                present(alert, animated: true)
            } catch NativeAPIClient.APIError.unauthorized {
                presentSignInNeeded()
            } catch {
                presentAlert(title: String(localized: "Não foi possível adicionar"), message: error.localizedDescription)
            }
        }
    }

    private func openNote(_ note: NativeAPIClient.NoteDocument) {
        guard let tabs = tabBarController else { return }
        // Caderno is index 0 in NativeRootTabBarController.
        tabs.selectedIndex = 0
        if let nav = tabs.viewControllers?[0] as? UINavigationController {
            let detail = NoteDetailViewController(noteId: note.id, initial: note)
            nav.popToRootViewController(animated: false)
            nav.pushViewController(detail, animated: true)
        }
    }

    private func saveToList() {
        guard NativeAPIClient.hasBearer else {
            presentSignInNeeded()
            return
        }
        Task { @MainActor in
            do {
                let collections = try await NativeAPIClient.listMyCollections()
                if collections.isEmpty {
                    let created = try await NativeAPIClient.savePassageToCollection(
                        passage: passage,
                        title: String(localized: "Minha lista")
                    )
                    statusLabel.text = String(localized: "Salvo em «\(created.title)»")
                    return
                }
                let sheet = UIAlertController(title: String(localized: "Salvar na lista"), message: nil, preferredStyle: .actionSheet)
                sheet.view.tintColor = KCDesign.accent
                for collection in collections {
                    sheet.addAction(UIAlertAction(title: collection.title, style: .default) { [weak self] _ in
                        self?.save(to: collection.id)
                    })
                }
                sheet.addAction(UIAlertAction(title: String(localized: "Nova lista…"), style: .default) { [weak self] _ in
                    self?.promptNewList()
                })
                sheet.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
                KCConfirmation.presentActionSheet(sheet, from: self, sourceView: tableView)
            } catch {
                presentAlert(title: String(localized: "Listas"), message: error.localizedDescription)
            }
        }
    }

    private func save(to collectionId: String) {
        Task { @MainActor in
            do {
                let collection = try await NativeAPIClient.savePassageToCollection(
                    passage: passage,
                    collectionId: collectionId
                )
                statusLabel.text = String(localized: "Salvo em «\(collection.title)»")
            } catch {
                presentAlert(title: String(localized: "Não foi possível salvar"), message: error.localizedDescription)
            }
        }
    }

    private func promptNewList() {
        let form = KCNamedCreateViewController(kind: .list) { [weak self] name in
            guard let self else { return }
            Task { @MainActor in
                do {
                    let collection = try await NativeAPIClient.savePassageToCollection(
                        passage: self.passage,
                        title: name
                    )
                    if let nav = self.presentedViewController as? UINavigationController,
                       let form = nav.viewControllers.first as? KCNamedCreateViewController
                    {
                        form.finishSuccess()
                    } else {
                        self.dismiss(animated: true)
                    }
                    self.statusLabel.text = String(localized: "Salvo em «\(collection.title)»")
                } catch {
                    if let nav = self.presentedViewController as? UINavigationController,
                       let form = nav.viewControllers.first as? KCNamedCreateViewController
                    {
                        form.presentFailure(error.localizedDescription)
                    } else {
                        self.presentAlert(title: String(localized: "Não foi possível salvar"), message: error.localizedDescription)
                    }
                }
            }
        }
        let nav = UINavigationController(rootViewController: form)
        KCChrome.style(navigationController: nav)
        if #available(iOS 15.0, *) {
            if let sheet = nav.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
            }
        }
        present(nav, animated: true)
    }

    private func presentSignInNeeded() {
        presentAlert(title: String(localized: "Entrar"), message: String(localized: "Inicie sessão na aba Perfil ou Caderno para salvar versículos."))
    }

    private func presentAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.view.tintColor = KCDesign.accent
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}

// MARK: - Themes (built-in collections)

final class ThemesHomeViewController: UITableViewController, UISearchResultsUpdating, UISearchBarDelegate, KCToolsHeaderHosting {
    private var prefs: NativeAPIClient.PrefsDTO?
    private let embedded: Bool
    /// Serializes reload cycles (see KCRefreshGate) — one refresh per pull.
    private let refreshGate = KCRefreshGate()
    /// Hosts the Ferramentas type selector in the table header when embedded
    /// (see KCToolsHeaderHosting).
    private let toolsHeaderHost = KCTableToolsHeaderHost()
    private var categories: [NativeAPIClient.CategoryCardDTO] = []
    private var themes: [NativeAPIClient.ThemeCardDTO] = []
    private var kind = "index"
    private let search = UISearchController(searchResultsController: nil)
    private let emptyState = KCEmptyStateView()

    init(prefs: NativeAPIClient.PrefsDTO?, embedded: Bool = false) {
        self.prefs = prefs
        self.embedded = embedded
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        if !embedded {
            title = String(localized: "Temas")
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: String(localized: "Novo"),
                style: .plain,
                target: self,
                action: #selector(createTheme)
            )
            navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Novo tema")
            navigationItem.rightBarButtonItem?.tintColor = KCDesign.accent
        }
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "theme")
        tableView.backgroundView = emptyState
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.placeholder = String(localized: "Buscar temas")
        search.searchBar.tintColor = KCDesign.accent
        if embedded {
            // Parent Ferramentas owns navigationItem.searchController (pull-to-reveal).
            // No permanent embedded search bar.
        } else {
            navigationItem.searchController = search
            navigationItem.hidesSearchBarWhenScrolling = true
        }
        refreshControl = UIRefreshControl()
        refreshControl?.tintColor = KCDesign.accent
        refreshControl?.addTarget(self, action: #selector(pullToRefresh), for: .valueChanged)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(catalogDidChange),
            name: NativeCatalogSync.themesDidChange,
            object: nil
        )
        _ = KCGlassMaterial.sdkHasLiquidGlass()
        if !embedded {
            reload(forceNetwork: false)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func pullToRefresh() {
        reload(forceNetwork: true)
    }

    @objc private func catalogDidChange() {
        reload(forceNetwork: true)
    }

    @objc private func createTheme() {
        guard NativeAPIClient.hasBearer else {
            let alert = UIAlertController(
                title: String(localized: "Entrar"),
                message: String(localized: "Inicie sessão para criar um tema pessoal."),
                preferredStyle: .alert
            )
            alert.view.tintColor = KCDesign.accent
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return
        }
        let form = KCNamedCreateViewController(kind: .theme) { [weak self] name in
            guard let self else { return }
            Task { @MainActor in
                do {
                    // Personal themes are stored as user collections (same backend as Listas).
                    let created = try await NativeAPIClient.createMyCollection(title: name)
                    if let nav = self.presentedViewController as? UINavigationController,
                       let form = nav.viewControllers.first as? KCNamedCreateViewController
                    {
                        form.finishSuccess()
                    } else {
                        self.dismiss(animated: true)
                    }
                    self.navigationController?.pushViewController(
                        MyCollectionDetailViewController(collection: created),
                        animated: true
                    )
                } catch {
                    if let nav = self.presentedViewController as? UINavigationController,
                       let form = nav.viewControllers.first as? KCNamedCreateViewController
                    {
                        form.presentFailure(error.localizedDescription)
                    }
                }
            }
        }
        let nav = UINavigationController(rootViewController: form)
        KCChrome.style(navigationController: nav)
        if #available(iOS 15.0, *) {
            if let sheet = nav.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
            }
        }
        present(nav, animated: true)
    }

    func updatePrefs(_ prefs: NativeAPIClient.PrefsDTO?) {
        self.prefs = prefs
    }

    func reloadFromParent() {
        // Cache-first — no appear poll. Push / version / pull-to-refresh force network.
        reload(forceNetwork: false)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        toolsHeaderHost.refit(in: tableView)
    }

    // MARK: - KCToolsHeaderHosting

    func installToolsHeader(_ header: UIView) {
        loadViewIfNeeded()
        toolsHeaderHost.install(header, in: tableView)
    }

    func uninstallToolsHeader(_ header: UIView) {
        guard isViewLoaded else { return }
        toolsHeaderHost.uninstall(from: tableView)
    }

    /// Parent Tools search forwards here when Temas is selected.
    func applyParentSearchQuery(_ query: String) {
        search.searchBar.text = query
        reload(forceNetwork: true)
    }

    var parentSearchController: UISearchController { search }

    @objc private func reload() {
        reload(forceNetwork: refreshControl?.isRefreshing == true)
    }

    private func reload(forceNetwork: Bool) {
        refreshGate.run { [weak self] token in
            guard let self else { return }
            defer {
                if refreshGate.isCurrent(token) { refreshControl?.endRefreshing() }
            }
            let q = (search.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                let result = try await NativeAPIClient.fetchThemes(
                    query: q.isEmpty ? nil : q,
                    force: forceNetwork || !q.isEmpty
                )
                kind = result.kind
                categories = result.categories
                themes = result.themes
                tableView.reloadData()
                refreshEmptyState()
            } catch {
                if categories.isEmpty && themes.isEmpty {
                    let alert = UIAlertController(title: String(localized: "Temas"), message: error.localizedDescription, preferredStyle: .alert)
                    alert.view.tintColor = KCDesign.accent
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                    present(alert, animated: true)
                }
            }
        }
    }

    private func refreshEmptyState() {
        if categories.isEmpty && themes.isEmpty {
            emptyState.show(
                symbol: "bookmark.fill",
                title: String(localized: "Nenhum tema encontrado."),
                message: String(localized: "Tente outra busca ou crie um tema pessoal.")
            )
        } else {
            emptyState.hide()
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        reload(forceNetwork: true)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        reload(forceNetwork: true)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        reload(forceNetwork: true)
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        if categories.isEmpty && themes.isEmpty { return 0 }
        return themes.isEmpty ? 1 : 2
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 { return categories.isEmpty ? nil : String(localized: "Categorias") }
        return String(localized: "Temas")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return categories.count }
        return themes.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "theme", for: indexPath)
        var config = cell.defaultContentConfiguration()
        if indexPath.section == 0 {
            let category = categories[indexPath.row]
            config.text = category.name
            if let count = category.count {
                config.secondaryText = String(localized: "\(count) temas")
            }
            config.kcApplyBrandListStyle(symbol: "folder.fill")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        } else {
            let theme = themes[indexPath.row]
            config.text = theme.name
            config.secondaryText = theme.snippet
            config.kcApplyBrandListStyle(symbol: "bookmark.fill")
            cell.accessoryType = .disclosureIndicator
            cell.selectionStyle = .default
        }
        cell.contentConfiguration = config
        cell.kcApplyBrandChrome()
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0 {
            guard !categories.isEmpty else { return }
            let category = categories[indexPath.row]
            navigationController?.pushViewController(
                ThemeCategoryViewController(category: category, prefs: prefs),
                animated: true
            )
        } else {
            let theme = themes[indexPath.row]
            navigationController?.pushViewController(
                ThemeDetailViewController(themeId: theme.id, themeName: theme.name, prefs: prefs),
                animated: true
            )
        }
    }
}

final class ThemeCategoryViewController: UITableViewController {
    private let category: NativeAPIClient.CategoryCardDTO
    private let prefs: NativeAPIClient.PrefsDTO?
    private var themes: [NativeAPIClient.ThemeCardDTO] = []

    init(category: NativeAPIClient.CategoryCardDTO, prefs: NativeAPIClient.PrefsDTO?) {
        self.category = category
        self.prefs = prefs
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        title = category.name
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "theme")
        Task { await load() }
    }

    private func load() async {
        do {
            let result = try await NativeAPIClient.fetchThemes(categoryId: category.id)
            await MainActor.run {
                themes = result.themes
                tableView.reloadData()
            }
        } catch {
            await MainActor.run {
                let alert = UIAlertController(title: String(localized: "Categoria"), message: error.localizedDescription, preferredStyle: .alert)
                alert.view.tintColor = KCDesign.accent
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        themes.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "theme", for: indexPath)
        let theme = themes[indexPath.row]
        var config = cell.defaultContentConfiguration()
        config.text = theme.name
        config.secondaryText = theme.snippet
        config.kcApplyBrandListStyle(symbol: "bookmark.fill")
        cell.contentConfiguration = config
        cell.kcApplyBrandChrome()
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let theme = themes[indexPath.row]
        navigationController?.pushViewController(
            ThemeDetailViewController(themeId: theme.id, themeName: theme.name, prefs: prefs),
            animated: true
        )
    }
}

final class ThemeDetailViewController: UITableViewController {
    private let themeId: String
    private let themeName: String
    private let prefs: NativeAPIClient.PrefsDTO?
    private var passages: [NativeAPIClient.ThemePassageDTO] = []

    init(themeId: String, themeName: String, prefs: NativeAPIClient.PrefsDTO?) {
        self.themeId = themeId
        self.themeName = themeName
        self.prefs = prefs
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        title = themeName
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "passage")
        Task { await load() }
    }

    private func load() async {
        do {
            let result = try await NativeAPIClient.fetchThemes(themeId: themeId)
            await MainActor.run {
                passages = result.passages
                tableView.reloadData()
            }
        } catch {
            await MainActor.run {
                let alert = UIAlertController(title: String(localized: "Tema"), message: error.localizedDescription, preferredStyle: .alert)
                alert.view.tintColor = KCDesign.accent
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        passages.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "passage", for: indexPath)
        let passage = passages[indexPath.row]
        var config = cell.defaultContentConfiguration()
        let localized = BibleBookCatalog.formatPassage(
            bookId: passage.bookId,
            chapter: passage.chapter,
            verseStart: passage.verseStart,
            verseEnd: passage.verseEnd
        )
        config.text = passage.label ?? localized
        config.secondaryText = passage.snippet
        config.kcApplyBrandListStyle(symbol: "text.book.closed.fill")
        cell.contentConfiguration = config
        cell.kcApplyBrandChrome()
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let passage = passages[indexPath.row]
        let localized = BibleBookCatalog.formatPassage(
            bookId: passage.bookId,
            chapter: passage.chapter,
            verseStart: passage.verseStart,
            verseEnd: passage.verseEnd
        )
        let actions = VerseActionsViewController(
            passage: passage.asPassage,
            label: passage.label ?? localized,
            prefs: prefs
        )
        navigationController?.pushViewController(actions, animated: true)
    }
}

// MARK: - User collections ("Minhas listas")

final class MyCollectionsViewController: UITableViewController, KCToolsHeaderHosting {
    private let embedded: Bool
    /// Serializes reload cycles (see KCRefreshGate) — one refresh per pull.
    private let refreshGate = KCRefreshGate()
    /// Hosts the Ferramentas type selector in the table header when embedded
    /// (see KCToolsHeaderHosting).
    private let toolsHeaderHost = KCTableToolsHeaderHost()
    private var collections: [NativeAPIClient.UserCollectionDTO] = []
    private var didPromptSignIn = false
    private let emptyState = KCEmptyStateView()

    init(embedded: Bool = false) {
        self.embedded = embedded
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        if !embedded {
            title = String(localized: "Minhas listas")
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                title: String(localized: "Nova"),
                style: .plain,
                target: self,
                action: #selector(createList)
            )
            navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Nova lista")
            navigationItem.rightBarButtonItem?.tintColor = KCDesign.accent
        }
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "list")
        // backgroundView + Auto Layout fights UITableView frame ownership (build-238:
        // empty copy + Nova lista sat indented). Use autoresizing fill instead.
        emptyState.translatesAutoresizingMaskIntoConstraints = true
        emptyState.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tableView.backgroundView = emptyState
        refreshControl = UIRefreshControl()
        refreshControl?.tintColor = KCDesign.accent
        refreshControl?.addTarget(self, action: #selector(reload), for: .valueChanged)
        // Paint signed-out empty state immediately so sheet snapshots aren't blank beige.
        if !NativeAPIClient.hasBearer {
            refreshEmptyState(signedOut: true)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        kcApplyTabBarScrollClearanceIfNeeded()
        toolsHeaderHost.refit(in: tableView)
        if let bg = tableView.backgroundView {
            bg.frame = tableView.bounds
        }
    }

    // MARK: - KCToolsHeaderHosting

    func installToolsHeader(_ header: UIView) {
        loadViewIfNeeded()
        toolsHeaderHost.install(header, in: tableView)
    }

    func uninstallToolsHeader(_ header: UIView) {
        guard isViewLoaded else { return }
        toolsHeaderHost.uninstall(from: tableView)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !embedded {
            reload()
        }
    }

    func reloadFromParent() {
        reload()
    }

    func presentCreateList() {
        createList()
    }

    @objc private func reload() {
        refreshGate.run { [weak self] token in
            guard let self else { return }
            defer {
                if refreshGate.isCurrent(token) { refreshControl?.endRefreshing() }
            }
            guard NativeAPIClient.hasBearer else {
                collections = []
                tableView.reloadData()
                refreshEmptyState(signedOut: true)
                // Embedded under Versículos chips: show empty row, don't steal focus with alerts every switch.
                if !embedded || !didPromptSignIn {
                    didPromptSignIn = true
                    let alert = UIAlertController(
                        title: String(localized: "Entrar"),
                        message: String(localized: "Inicie sessão para ver suas listas de versículos."),
                        preferredStyle: .alert
                    )
                    alert.view.tintColor = KCDesign.accent
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                    present(alert, animated: true)
                }
                return
            }
            do {
                collections = try await NativeAPIClient.listMyCollections()
                tableView.reloadData()
                refreshEmptyState(signedOut: false)
            } catch {
                let alert = UIAlertController(title: String(localized: "Listas"), message: error.localizedDescription, preferredStyle: .alert)
                alert.view.tintColor = KCDesign.accent
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                present(alert, animated: true)
            }
        }
    }

    private func refreshEmptyState(signedOut: Bool) {
        if collections.isEmpty {
            if signedOut {
                emptyState.show(
                    symbol: "person.crop.circle.badge.questionmark",
                    title: String(localized: "Entrar"),
                    message: String(localized: "Inicie sessão para ver suas listas de versículos.")
                )
            } else {
                emptyState.show(
                    symbol: "list.bullet.rectangle",
                    title: String(localized: "Nenhuma lista ainda."),
                    message: String(localized: "Salve um versículo em «Salvar na minha lista»."),
                    actionTitle: String(localized: "Nova lista"),
                    action: { [weak self] in self?.createList() }
                )
            }
        } else {
            emptyState.hide()
        }
    }

    @objc private func createList() {
        guard NativeAPIClient.hasBearer else {
            let alert = UIAlertController(
                title: String(localized: "Entrar"),
                message: String(localized: "Inicie sessão para ver suas listas de versículos."),
                preferredStyle: .alert
            )
            alert.view.tintColor = KCDesign.accent
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
            return
        }
        let form = KCNamedCreateViewController(kind: .list) { [weak self] name in
            guard let self else { return }
            Task { @MainActor in
                do {
                    let created = try await NativeAPIClient.createMyCollection(title: name)
                    if let nav = self.presentedViewController as? UINavigationController,
                       let form = nav.viewControllers.first as? KCNamedCreateViewController
                    {
                        form.finishSuccess()
                    } else {
                        self.dismiss(animated: true)
                    }
                    self.reload()
                    self.navigationController?.pushViewController(
                        MyCollectionDetailViewController(collection: created),
                        animated: true
                    )
                } catch {
                    if let nav = self.presentedViewController as? UINavigationController,
                       let form = nav.viewControllers.first as? KCNamedCreateViewController
                    {
                        form.presentFailure(error.localizedDescription)
                    }
                }
            }
        }
        let nav = UINavigationController(rootViewController: form)
        KCChrome.style(navigationController: nav)
        if #available(iOS 15.0, *) {
            if let sheet = nav.sheetPresentationController {
                sheet.detents = [.medium(), .large()]
                sheet.prefersGrabberVisible = true
            }
        }
        present(nav, animated: true)
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        collections.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "list", for: indexPath)
        var config = cell.defaultContentConfiguration()
        let item = collections[indexPath.row]
        config.text = item.title
        config.secondaryText = String(localized: "\(item.passages?.count ?? 0) versículos")
        config.kcApplyBrandListStyle(symbol: "list.bullet.rectangle.fill")
        cell.accessoryType = .disclosureIndicator
        cell.selectionStyle = .default
        cell.contentConfiguration = config
        cell.kcApplyBrandChrome()
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !collections.isEmpty else { return }
        let item = collections[indexPath.row]
        navigationController?.pushViewController(MyCollectionDetailViewController(collection: item), animated: true)
    }
}

final class MyCollectionDetailViewController: UITableViewController {
    private var collection: NativeAPIClient.UserCollectionDTO
    private let emptyState = KCEmptyStateView()

    init(collection: NativeAPIClient.UserCollectionDTO) {
        self.collection = collection
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        kcApplyGroupedChrome()
        title = collection.title
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "passage")
        tableView.backgroundView = emptyState
        refreshEmptyState()
    }

    private func refreshEmptyState() {
        if (collection.passages?.isEmpty ?? true) {
            emptyState.show(
                symbol: "text.book.closed",
                title: String(localized: "Lista vazia"),
                message: String(localized: "Salve um versículo em «Salvar na minha lista».")
            )
        } else {
            emptyState.hide()
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        collection.passages?.count ?? 0
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "passage", for: indexPath)
        let passage = collection.passages![indexPath.row]
        var config = cell.defaultContentConfiguration()
        let localized = BibleBookCatalog.formatPassage(
            bookId: passage.bookId,
            chapter: passage.chapter,
            verseStart: passage.verseStart,
            verseEnd: passage.verseEnd
        )
        config.text = localized
        config.kcApplyBrandListStyle(symbol: "text.book.closed.fill")
        cell.contentConfiguration = config
        cell.kcApplyBrandChrome()
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let passage = collection.passages?[indexPath.row] else { return }
        let localized = BibleBookCatalog.formatPassage(
            bookId: passage.bookId,
            chapter: passage.chapter,
            verseStart: passage.verseStart,
            verseEnd: passage.verseEnd
        )
        let actions = VerseActionsViewController(passage: passage, label: localized, prefs: nil)
        navigationController?.pushViewController(actions, animated: true)
    }
}
