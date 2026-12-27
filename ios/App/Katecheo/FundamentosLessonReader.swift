import QuickLook
import UIKit

// KA-28 — Native lesson reading: the apostila text in the note editor's language
// (warm canvas, editor ink, title1 title, body paragraphs), with the PDF kept as
// the secondary action. Content comes from
// GET /api/native/v1/fundamentos/lessons/:lessonKey?locale=pt|en|es and is cached
// memory + disk (same pattern as FundamentosCatalogStore) so a lesson already read
// opens instantly and offline. UIKit only.

typealias FundamentosLessonContent = NativeAPIClient.FundamentosLessonContentDTO

// MARK: - Lesson content cache (memory + disk)

/// One JSON file per lesson + locale in Caches; the network refresh replaces both.
/// v4: blocks carry content images from the source PDF (kind "image");
/// v3 payloads dropped the diagrams/raster tables the text points at.
/// v3: blocks carry vector tables from the source PDF (kind "table");
/// v2 payloads flattened them into highlight lines or lost cell words.
/// v2: blocks now come from the source PDF's typography (spans/markers);
/// v1 payloads carried the rejected heuristic formatting.
/// Keyed by locale because the same lesson reads differently in pt/en/es.
@MainActor
enum FundamentosLessonContentStore {
    private static var memory: [String: FundamentosLessonContent] = [:]

    /// Test seam: redirect the disk cache (tests must not touch the real Caches).
    static var testing_directory: URL?

    static var directory: URL {
        if let testing_directory { return testing_directory }
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("fundamentos-lessons-v4", isDirectory: true)
    }

    private static func memoryKey(lessonKey: String, locale: String) -> String {
        "\(lessonKey)|\(locale)"
    }

    static func fileURL(lessonKey: String, locale: String) -> URL {
        // Lesson keys are "L147" / "L1.1" today; keep the file name safe regardless.
        let safe = lessonKey.unicodeScalars.map { scalar -> String in
            CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_")).contains(scalar)
                ? String(scalar) : "-"
        }.joined()
        return directory.appendingPathComponent("\(safe)-\(locale).json")
    }

    static func cached(lessonKey: String, locale: String) -> FundamentosLessonContent? {
        let key = memoryKey(lessonKey: lessonKey, locale: locale)
        if let hit = memory[key] { return hit }
        guard let data = try? Data(contentsOf: fileURL(lessonKey: lessonKey, locale: locale)),
              let dto = try? NativeAPIClient.decodeFundamentosLessonContent(data: data),
              dto.lesson.key == lessonKey
        else { return nil }
        memory[key] = dto
        return dto
    }

    static func store(_ dto: FundamentosLessonContent, locale: String) {
        memory[memoryKey(lessonKey: dto.lesson.key, locale: locale)] = dto
        guard let data = try? JSONEncoder().encode(dto) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL(lessonKey: dto.lesson.key, locale: locale), options: .atomic)
    }

    static func refresh(lessonKey: String, locale: String) async throws -> FundamentosLessonContent {
        let dto = try await NativeAPIClient.fetchFundamentosLessonContent(lessonKey: lessonKey, locale: locale)
        store(dto, locale: locale)
        return dto
    }

    /// Test seam: forget the in-memory copies (disk files are left alone).
    static func testing_resetMemory() { memory = [:] }
}

// MARK: - Reader screen

final class FundamentosLessonReaderViewController: UIViewController, QLPreviewControllerDataSource, UIScrollViewDelegate {
    let lesson: FundamentosLesson
    /// Language the text was asked in (`AppLocale.apiCode` at push time).
    let requestedLocale: String
    var testing_disableAutoState = false

    private(set) var content: FundamentosLessonContent?

    /// Clipping container for the header stack: its height animates between
    /// the measured header height and 0 so the title/author block slides
    /// away while reading (Beto: it took too much fixed space on screen).
    private let headerContainer = UIView()
    private var headerHeightConstraint: NSLayoutConstraint?
    private(set) var headerCollapsed = false
    private let headerStack = UIStackView()
    private let overlineLabel = UILabel()
    private let titleLabel = UILabel()
    private let teacherLabel = UILabel()
    private let noticeLabel = UILabel()
    private let headerDivider = UIView()
    private var dividerHeight: NSLayoutConstraint?

    /// Note-editor quote chrome (fill + accent bar) behind quote blocks.
    private let bodyLayoutManager = NoteSpeakerRailLayoutManager()
    private lazy var bodyTextView: FundamentosAnswerTextView = {
        let storage = NSTextStorage()
        storage.addLayoutManager(bodyLayoutManager)
        let container = NSTextContainer(size: .zero)
        container.widthTracksTextView = true
        bodyLayoutManager.addTextContainer(container)
        return FundamentosAnswerTextView(frame: .zero, textContainer: container)
    }()
    private let stateView = UIView()
    private let stateStack = UIStackView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let stateLabel = UILabel()
    private var retryButton: UIButton?
    private var statePDFButton: UIButton?

    private var pdfBarButton: UIBarButtonItem?
    private var previewURL: URL?
    private var loadTask: Task<Void, Never>?
    private var pdfTask: Task<Void, Never>?
    /// Leading/trailing constraints whose constant follows the reading inset.
    private var insetConstraints: [(constraint: NSLayoutConstraint, sign: CGFloat)] = []
    private var appliedInset: CGFloat = -1
    /// Table/image views overlaid on their attachments in the body text
    /// (the reader is TextKit 1 — custom quote-rail layout manager — so
    /// attachment view providers, a TextKit 2 feature, cannot host them).
    private var overlayViews: [UIView] = []
    private var lastBodyWidth: CGFloat = 0

    init(lesson: FundamentosLesson, locale: String = AppLocale.apiCode) {
        self.lesson = lesson
        self.requestedLocale = locale
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
        pdfTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Note-editor paper, not tab chrome: canvas + editor ink, like a note.
        KCChrome.styleCanvas(view)
        title = FundamentosFormat.lessonLabel(lesson) ?? FundamentosL10n.s("Fundamentos")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
        let barAppearance = KCChrome.makeNavigationBarAppearance(background: KCDesign.canvas)
        navigationItem.standardAppearance = barAppearance
        navigationItem.compactAppearance = barAppearance
        navigationItem.scrollEdgeAppearance = barAppearance
        view.accessibilityIdentifier = "fundamentos.reader"

        buildHeader()
        buildBody()
        buildStateView()
        updateHeader()
        updatePDFBarButton()

        if !testing_disableAutoState {
            load()
        } else {
            showState(.loading)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        FundamentosNavBar.settleInlineBarAfterTransition(for: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Phone: the note editor's 16pt. Regular-width iPad: its reading inset.
        let inset = traitCollection.horizontalSizeClass == .regular
            ? PadChrome.editorHorizontalInset(forWidth: view.bounds.width)
            : PadChrome.phoneEditorHorizontalInset
        if abs(inset - appliedInset) > 0.5 {
            appliedInset = inset
            for entry in insetConstraints {
                entry.constraint.constant = entry.sign * inset
            }
        }
        let thickness: CGFloat = traitCollection.userInterfaceStyle == .dark
            ? 1 : 1 / max(view.window?.screen.scale ?? UIScreen.main.scale, 1)
        if abs((dividerHeight?.constant ?? 0) - thickness) > 0.01 {
            dividerHeight?.constant = thickness
        }
        // Keep the expanded header height in sync with its content (notice
        // label appearing, Dynamic Type changes) while it is visible.
        if !headerCollapsed, headerContainer.bounds.width > 0 {
            let natural = measuredHeaderHeight
            if abs((headerHeightConstraint?.constant ?? 0) - natural) > 0.5 {
                headerHeightConstraint?.constant = natural
            }
        }
        // Table/image attachments are measured for a fixed width; a
        // rotation or split-view resize re-measures them for the new
        // reading width.
        if let content, bodyTextView.bounds.width > 0,
           abs(bodyTextView.bounds.width - lastBodyWidth) > 8 {
            render(content, preservingOffset: true)
        } else {
            positionOverlayViews()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        // Attributed fonts are baked at render time; re-bake for the new text size.
        if traitCollection.preferredContentSizeCategory != previousTraitCollection?.preferredContentSizeCategory,
           let content {
            render(content, preservingOffset: true)
        }
    }

    // MARK: Layout

    private func pinHorizontally(_ subview: UIView) {
        let leading = subview.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: KCDesign.Space.md)
        let trailing = subview.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -KCDesign.Space.md)
        NSLayoutConstraint.activate([leading, trailing])
        insetConstraints.append((leading, 1))
        insetConstraints.append((trailing, -1))
    }

    private func buildHeader() {
        overlineLabel.font = KCDesign.preferred(.footnote, weight: .semibold)
        overlineLabel.adjustsFontForContentSizeCategory = true
        overlineLabel.textColor = KCDesign.accent
        overlineLabel.numberOfLines = 0

        // Same title treatment as a note's first line.
        titleLabel.font = UIFont.preferredFont(forTextStyle: .title1)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = KCDesign.editorInkDynamic
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header
        titleLabel.accessibilityIdentifier = "fundamentos.reader.title"

        teacherLabel.font = KCDesign.rowSubtitle()
        teacherLabel.adjustsFontForContentSizeCategory = true
        teacherLabel.textColor = .secondaryLabel
        teacherLabel.numberOfLines = 0

        noticeLabel.font = KCDesign.preferred(.footnote, weight: .regular).italic()
        noticeLabel.adjustsFontForContentSizeCategory = true
        noticeLabel.textColor = .secondaryLabel
        noticeLabel.numberOfLines = 0
        noticeLabel.isHidden = true
        noticeLabel.accessibilityIdentifier = "fundamentos.reader.notice"

        headerDivider.backgroundColor = KCDesign.headerDivider
        headerDivider.isUserInteractionEnabled = false
        dividerHeight = headerDivider.heightAnchor.constraint(equalToConstant: 1)
        dividerHeight?.isActive = true

        headerStack.axis = .vertical
        headerStack.spacing = KCDesign.Space.xs
        headerStack.alignment = .fill
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        for sub in [overlineLabel, titleLabel, teacherLabel, noticeLabel, headerDivider] {
            headerStack.addArrangedSubview(sub)
        }
        headerStack.setCustomSpacing(KCDesign.Space.sm, after: noticeLabel)

        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.clipsToBounds = true
        headerContainer.backgroundColor = KCDesign.canvas
        headerContainer.addSubview(headerStack)
        view.addSubview(headerContainer)
        pinHorizontally(headerContainer)
        let height = headerContainer.heightAnchor.constraint(equalToConstant: 0)
        headerHeightConstraint = height
        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(
                equalTo: view.safeAreaLayoutGuide.topAnchor, constant: KCDesign.Space.md
            ),
            height,
            headerStack.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            headerStack.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            headerStack.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
        ])
    }

    /// Natural height of the header stack at the current container width.
    private var measuredHeaderHeight: CGFloat {
        let width = max(headerContainer.bounds.width, 1)
        let size = headerStack.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        return ceil(size.height)
    }

    /// Collapse/expand the lesson header. Scrolling down past a threshold
    /// hides it so the text gets the whole screen; returning near the top
    /// (or any programmatic reset) brings it back.
    private func setHeaderCollapsed(_ collapsed: Bool, animated: Bool) {
        guard headerCollapsed != collapsed else { return }
        headerCollapsed = collapsed
        let target = collapsed ? 0 : measuredHeaderHeight
        headerHeightConstraint?.constant = target
        headerContainer.isUserInteractionEnabled = !collapsed
        let animations = { [weak self] in
            self?.headerStack.alpha = collapsed ? 0 : 1
            self?.view.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut], animations: animations)
        } else {
            animations()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === bodyTextView else { return }
        let y = scrollView.contentOffset.y
        if y > 72 {
            setHeaderCollapsed(true, animated: true)
        } else if y < 16 {
            setHeaderCollapsed(false, animated: true)
        }
    }

    private func buildBody() {
        bodyTextView.translatesAutoresizingMaskIntoConstraints = false
        bodyTextView.backgroundColor = KCDesign.canvas
        bodyTextView.isEditable = false
        bodyTextView.isSelectable = true
        bodyTextView.isScrollEnabled = true
        bodyTextView.onOpenRef = { payload in
            FundamentosBaseViewController.openBibleRef(payload)
        }
        bodyTextView.alwaysBounceVertical = true
        bodyTextView.adjustsFontForContentSizeCategory = true
        bodyTextView.textColor = KCDesign.editorInkDynamic
        bodyTextView.tintColor = KCDesign.accent
        // Header and body share the reading inset; no extra fragment padding.
        bodyTextView.textContainer.lineFragmentPadding = 0
        bodyTextView.textContainerInset = UIEdgeInsets(
            top: KCDesign.Space.sm, left: 0, bottom: KCDesign.Space.xl, right: 0
        )
        bodyTextView.accessibilityIdentifier = "fundamentos.reader.body"
        bodyTextView.accessibilityLabel = FundamentosFormat.displayTitle(lesson)
        bodyTextView.delegate = self
        view.addSubview(bodyTextView)
        pinHorizontally(bodyTextView)
        NSLayoutConstraint.activate([
            bodyTextView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            bodyTextView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildStateView() {
        stateView.translatesAutoresizingMaskIntoConstraints = false
        stateView.backgroundColor = KCDesign.canvas
        view.addSubview(stateView)
        pinHorizontally(stateView)
        NSLayoutConstraint.activate([
            stateView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            stateView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        spinner.hidesWhenStopped = true
        spinner.color = KCDesign.accent
        stateLabel.font = KCDesign.body()
        stateLabel.adjustsFontForContentSizeCategory = true
        stateLabel.textColor = .secondaryLabel
        stateLabel.numberOfLines = 0
        stateLabel.textAlignment = .center

        let retry = makeStateButton(
            title: FundamentosL10n.s("Tentar novamente"), prominent: true,
            id: "fundamentos.reader.retry"
        ) { [weak self] in self?.load() }
        retryButton = retry
        let pdf = makeStateButton(
            title: FundamentosL10n.s("Ver apostila (PDF)"), prominent: false,
            id: "fundamentos.reader.errorPdf"
        ) { [weak self] in self?.openPDF() }
        statePDFButton = pdf

        stateStack.axis = .vertical
        stateStack.spacing = KCDesign.Space.md
        stateStack.alignment = .center
        stateStack.translatesAutoresizingMaskIntoConstraints = false
        for sub in [spinner, stateLabel, retry, pdf] {
            stateStack.addArrangedSubview(sub)
        }
        stateView.addSubview(stateStack)
        NSLayoutConstraint.activate([
            stateStack.centerXAnchor.constraint(equalTo: stateView.centerXAnchor),
            stateStack.centerYAnchor.constraint(equalTo: stateView.centerYAnchor, constant: -KCDesign.Space.xl),
            stateStack.leadingAnchor.constraint(greaterThanOrEqualTo: stateView.leadingAnchor),
            stateStack.trailingAnchor.constraint(lessThanOrEqualTo: stateView.trailingAnchor),
            stateLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
        ])
    }

    private func makeStateButton(
        title: String, prominent: Bool, id: String, action: @escaping () -> Void
    ) -> UIButton {
        var config = prominent ? KCButtonStyle.prominentConfiguration() : KCButtonStyle.glassConfiguration()
        config.title = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.preferred(.body, weight: .semibold)
            return out
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.accessibilityIdentifier = id
        return button
    }

    // MARK: States

    private enum ReaderState {
        case loading
        case content
        case empty
        case error
    }

    private func showState(_ state: ReaderState) {
        let showsBody = state == .content
        bodyTextView.isHidden = !showsBody
        stateView.isHidden = showsBody
        switch state {
        case .loading:
            stateView.accessibilityIdentifier = "fundamentos.reader.loading"
            spinner.startAnimating()
            stateLabel.text = FundamentosL10n.s("Carregando a lição…")
            retryButton?.isHidden = true
            statePDFButton?.isHidden = true
        case .content:
            spinner.stopAnimating()
        case .empty:
            stateView.accessibilityIdentifier = "fundamentos.reader.empty"
            spinner.stopAnimating()
            stateLabel.text = FundamentosL10n.s("O texto desta lição ainda não está disponível aqui.")
            retryButton?.isHidden = true
            statePDFButton?.isHidden = effectivePDFLesson.pdfUrl == nil
        case .error:
            stateView.accessibilityIdentifier = "fundamentos.reader.error"
            spinner.stopAnimating()
            stateLabel.text = FundamentosL10n.s("Não foi possível carregar o texto da lição")
            retryButton?.isHidden = false
            statePDFButton?.isHidden = effectivePDFLesson.pdfUrl == nil
        }
    }

    // MARK: Loading

    private func load() {
        // Cached copy first (instant, offline); the refresh below replaces it.
        if content == nil, let cached = FundamentosLessonContentStore.cached(
            lessonKey: lesson.lessonKey, locale: requestedLocale
        ) {
            render(cached, preservingOffset: false)
        }
        if content == nil {
            showState(.loading)
        }
        loadTask?.cancel()
        let lessonKey = lesson.lessonKey
        let locale = requestedLocale
        loadTask = Task { @MainActor [weak self] in
            do {
                let fresh = try await FundamentosLessonContentStore.refresh(lessonKey: lessonKey, locale: locale)
                guard let self, !Task.isCancelled else { return }
                if fresh != self.content {
                    self.render(fresh, preservingOffset: self.content != nil)
                } else if self.content == nil {
                    self.render(fresh, preservingOffset: false)
                }
            } catch {
                guard let self, !Task.isCancelled, !(error is CancellationError) else { return }
                // A cached copy on screen stays; only a cold failure is an error.
                if self.content == nil {
                    self.showState(.error)
                }
            }
        }
    }

    /// Test seam: render a fixture without network (screenshots / unit tests).
    func testing_show(content: FundamentosLessonContent) {
        loadViewIfNeeded()
        render(content, preservingOffset: false)
    }

    /// Test seam: the cold-failure state.
    func testing_showError() {
        loadViewIfNeeded()
        content = nil
        showState(.error)
    }

    /// Test seam: current header container height (0 when collapsed).
    var testing_headerHeight: CGFloat {
        loadViewIfNeeded()
        view.layoutIfNeeded()
        return headerContainer.bounds.height
    }

    /// Test seam: drive the collapse logic as a scroll would.
    func testing_scrollBody(toOffsetY y: CGFloat) {
        loadViewIfNeeded()
        bodyTextView.contentOffset = CGPoint(x: 0, y: y)
        scrollViewDidScroll(bodyTextView)
        view.layoutIfNeeded()
    }

    // MARK: Rendering

    private func render(_ newContent: FundamentosLessonContent, preservingOffset: Bool) {
        let offset = preservingOffset ? bodyTextView.contentOffset : .zero
        content = newContent
        updateHeader()
        updatePDFBarButton()
        let width = bodyTextView.bounds.width > 0
            ? bodyTextView.bounds.width
            : UIScreen.main.bounds.width - 32
        lastBodyWidth = width
        let body = Self.attributedBody(
            content: newContent,
            availableWidth: width,
            onOpenImage: { [weak self] attachment in
                self?.presentImageViewer(attachment)
            }
        )
        bodyTextView.attributedText = body
        bodyLayoutManager.quoteBlocks = NoteDocumentCodec.quoteBlockSpecs(in: body)
        rebuildOverlayViews(in: body)
        let tablePayloads = Self.tableAttachments(in: body).flatMap { $0.cellPayloads }
        bodyTextView.accessibilityCustomActions =
            (FundamentosBaseViewController.pillPayloads(in: body) + tablePayloads).map { payload in
                UIAccessibilityCustomAction(
                    name: FundamentosL10n.s("Abrir \(NoteDocumentCodec.displayText(for: payload))")
                ) { _ in
                    FundamentosBaseViewController.openBibleRef(payload)
                    return true
                }
            }
        showState(body.length == 0 ? .empty : .content)
        if preservingOffset {
            bodyTextView.layoutIfNeeded()
            let maxY = max(bodyTextView.contentSize.height - bodyTextView.bounds.height, 0)
            bodyTextView.contentOffset = CGPoint(x: 0, y: min(max(offset.y, 0), maxY))
        } else {
            bodyTextView.contentOffset = .zero
        }
    }

    private func updateHeader() {
        let cycle = FundamentosFormat.cycleLine(
            number: lesson.cycleNumber ?? content?.lesson.cycleNumber,
            title: lesson.cycleTitle
        )
        overlineLabel.text = cycle ?? FundamentosFormat.lessonLabel(lesson)
        overlineLabel.isHidden = overlineLabel.text == nil

        // The content title follows the reading language; the catalog title is the
        // fallback while loading (and keeps the "1.1 · " prefix stripped).
        let contentTitle = content?.lesson.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        titleLabel.text = (!contentTitle.isEmpty && contentTitle != lesson.title)
            ? contentTitle
            : FundamentosFormat.displayTitle(lesson)
        bodyTextView.accessibilityLabel = titleLabel.text

        let teacher = content?.lesson.teacher ?? lesson.author
        teacherLabel.text = FundamentosFormat.author(teacher)
        teacherLabel.isHidden = teacherLabel.text == nil

        noticeLabel.text = content.flatMap {
            Self.noticeText(content: $0, requestedLocale: requestedLocale)
        }
        noticeLabel.isHidden = noticeLabel.text == nil
    }

    /// Translation honesty line: machine translation, or Portuguese fallback.
    static func noticeText(content: FundamentosLessonContent, requestedLocale: String) -> String? {
        guard requestedLocale != "pt" else { return nil }
        if content.translated == true {
            return FundamentosL10n.s("Tradução automática do português. Em caso de dúvida, confira a apostila em PDF.")
        }
        if content.locale == "pt" || content.translated == false {
            return FundamentosL10n.s("Esta lição ainda não foi traduzida; o texto abaixo está em português.")
        }
        return nil
    }

    /// Note-editor paragraph language: body font, editor ink, lineSpacing 3,
    /// paragraphSpacing 10 (NoteDocumentCodec.baseAttributes). Headings in
    /// the speaker-section voice (title3 semibold), subheadings accent
    /// headline, scripture quotes italic inside the note quote chrome,
    /// highlight lines semibold on the soft accent fill, Bible references as
    /// the same tappable pills used in notes. No PDF page markers — the
    /// apostila stays one tap away in the bar.
    static func attributedBody(
        content: FundamentosLessonContent,
        availableWidth: CGFloat = UIScreen.main.bounds.width - 32,
        onOpenImage: ((FundamentosImageAttachment) -> Void)? = nil
    ) -> NSAttributedString {
        if let blocks = content.blocks, !blocks.isEmpty {
            return attributedBody(blocks: blocks, availableWidth: availableWidth, onOpenImage: onOpenImage)
        }
        // Payload cached by an older build: paragraphs only, still no pages.
        let blocks = content.paragraphs.map { paragraph in
            FundamentosLessonContent.Block(
                kind: paragraph.heading == true ? "heading" : "paragraph",
                text: paragraph.text,
                refs: nil
            )
        }
        return attributedBody(blocks: blocks, availableWidth: availableWidth, onOpenImage: onOpenImage)
    }

    static func attributedBody(
        blocks: [FundamentosLessonContent.Block],
        availableWidth: CGFloat = UIScreen.main.bounds.width - 32,
        onOpenImage: ((FundamentosImageAttachment) -> Void)? = nil
    ) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var isFirst = true
        for block in blocks {
            let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let rendered: NSAttributedString
            if block.kind == "table", block.table != nil {
                rendered = attributedTable(block, availableWidth: availableWidth, isFirst: isFirst)
            } else if block.kind == "image", block.image != nil {
                rendered = attributedImage(
                    block, availableWidth: availableWidth, isFirst: isFirst, onOpenImage: onOpenImage
                )
            } else {
                rendered = attributedBlock(block, text: text, isFirst: isFirst)
            }
            if out.length > 0 {
                out.append(NSAttributedString(string: "\n"))
            }
            out.append(rendered)
            isFirst = false
        }
        return out
    }

    private static func attributedBlock(
        _ block: FundamentosLessonContent.Block,
        text: String,
        isFirst: Bool
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        var font = UIFont.preferredFont(forTextStyle: .body)
        var color = KCDesign.editorInkDynamic
        var extra: [NSAttributedString.Key: Any] = [:]

        switch block.kind {
        case "heading":
            font = KCDesign.preferred(.title3, weight: .semibold)
            style.paragraphSpacingBefore = isFirst ? 0 : 22
            style.paragraphSpacing = 8
        case "subheading":
            font = KCDesign.preferred(.headline, weight: .semibold)
            color = KCDesign.accent
            style.paragraphSpacingBefore = isFirst ? 0 : 18
            style.paragraphSpacing = 6
        case "quote":
            font = font.italic()
            style.firstLineHeadIndent = NoteDocumentCodec.quoteContentInset
            style.headIndent = NoteDocumentCodec.quoteContentInset
            style.paragraphSpacingBefore = isFirst ? 0 : 14
            style.paragraphSpacing = 14
            extra[NoteDocumentCodec.blockTypeKey] = "quote"
        case "highlight":
            font = KCDesign.preferred(.body, weight: .semibold)
            style.firstLineHeadIndent = 12
            style.headIndent = 12
            style.paragraphSpacingBefore = 2
            style.paragraphSpacing = 2
            extra[.backgroundColor] = KCDesign.accentSoft
        default:
            style.paragraphSpacing = 10
        }

        // Numbered-circle list items ("01"..."07" in the apostila margin)
        // hang under their marker, like a note list.
        if block.marker != nil {
            style.firstLineHeadIndent = 0
            style.headIndent = 34
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style,
        ]
        for (key, value) in extra { attrs[key] = value }
        let out = NSMutableAttributedString(string: text, attributes: attrs)
        let ns = text as NSString

        // Inline typography from the source PDF: strong/emphasis spans in
        // reading order, joining to `text`. When present they replace the
        // legacy text heuristics below — the apostila already decided.
        if let spans = block.spans, !spans.isEmpty {
            var offset = 0
            for span in spans {
                let length = (span.text as NSString).length
                defer { offset += length }
                guard length > 0, offset + length <= ns.length else { continue }
                let range = NSRange(location: offset, length: length)
                let marks = Set(span.marks ?? [])
                if marks.contains("strong") && marks.contains("emphasis") {
                    out.addAttribute(.font, value: KCDesign.preferred(.body, weight: .semibold).italic(), range: range)
                } else if marks.contains("strong") {
                    out.addAttribute(.font, value: KCDesign.preferred(.body, weight: .semibold), range: range)
                } else if marks.contains("emphasis") {
                    out.addAttribute(.font, value: font.italic(), range: range)
                }
            }
        } else if block.kind == "paragraph" {
            // Emphasis the apostila set in italics survives as quoted spans;
            // a short lead-in before a colon reads as the note bold lead-in.
            if let regex = try? NSRegularExpression(pattern: "“[^”]{2,240}”") {
                for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    out.addAttributes([
                        .font: font.italic(),
                        .backgroundColor: KCDesign.accentSoft,
                    ], range: match.range)
                }
            }
            if let colon = text.firstIndex(of: ":"),
               text.distance(from: text.startIndex, to: colon) <= 70,
               !text[..<colon].contains(".") {
                let range = NSRange(location: 0, length: ns.range(of: ":").location + 1)
                out.addAttribute(
                    .font,
                    value: KCDesign.preferred(.body, weight: .semibold),
                    range: range
                )
            }
        }

        // Bible references become note pills (tap opens the user's Bible
        // app; Katecheo never shows Bible text). Replace from the end so
        // earlier UTF-16 offsets stay valid; skip overlaps.
        var nextStart = ns.length
        for ref in (block.refs ?? []).sorted(by: { $0.start > $1.start }) {
            let range = NSRange(location: ref.start, length: ref.length)
            guard range.location >= 0, range.length > 0, NSMaxRange(range) <= nextStart else { continue }
            let payload = NoteDocumentCodec.BibleRefPayload(
                bookId: ref.bookId,
                chapter: ref.chapter,
                verseStart: ref.verseStart,
                verseEnd: ref.verseEnd,
                text: ref.text
            )
            out.replaceCharacters(
                in: range,
                with: NoteDocumentCodec.bibleRefPill(payload: payload, base: attrs)
            )
            nextStart = range.location
        }
        // Marker last, so pill offsets above stay valid.
        if let marker = block.marker, !marker.isEmpty {
            var markerAttrs = attrs
            markerAttrs[.font] = KCDesign.preferred(.body, weight: .semibold)
            markerAttrs[.foregroundColor] = KCDesign.accent
            out.insert(NSAttributedString(string: "\(marker)  ", attributes: markerAttrs), at: 0)
        }
        return out
    }

    /// A vector table as a measured attachment; the overlay view that
    /// hosts the horizontally scrolling grid is positioned over it.
    private static func attributedTable(
        _ block: FundamentosLessonContent.Block,
        availableWidth: CGFloat,
        isFirst: Bool
    ) -> NSAttributedString {
        guard let table = block.table else {
            return attributedBlock(block, text: block.text, isFirst: isFirst)
        }
        let attachment = FundamentosTableAttachment(
            table: table,
            fallbackText: block.text,
            availableWidth: availableWidth
        ) { payload in
            FundamentosBaseViewController.openBibleRef(payload)
        }
        let out = NSMutableAttributedString(attachment: attachment)
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = isFirst ? 0 : 10
        style.paragraphSpacing = 12
        out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
        return out
    }

    /// A content image as a measured attachment; the overlay view that
    /// hosts the picture (and its caption) is positioned over it.
    private static func attributedImage(
        _ block: FundamentosLessonContent.Block,
        availableWidth: CGFloat,
        isFirst: Bool,
        onOpenImage: ((FundamentosImageAttachment) -> Void)?
    ) -> NSAttributedString {
        guard let image = block.image else {
            return attributedBlock(block, text: block.text, isFirst: isFirst)
        }
        let attachment = FundamentosImageAttachment(
            image: image,
            fallbackText: block.text,
            availableWidth: availableWidth,
            onOpen: onOpenImage
        )
        let out = NSMutableAttributedString(attachment: attachment)
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = isFirst ? 0 : 10
        style.paragraphSpacing = 12
        out.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: out.length))
        return out
    }

    static func tableAttachments(in body: NSAttributedString) -> [FundamentosTableAttachment] {
        var out: [FundamentosTableAttachment] = []
        body.enumerateAttribute(.attachment, in: NSRange(location: 0, length: body.length)) { value, _, _ in
            if let table = value as? FundamentosTableAttachment { out.append(table) }
        }
        return out
    }

    static func imageAttachments(in body: NSAttributedString) -> [FundamentosImageAttachment] {
        var out: [FundamentosImageAttachment] = []
        body.enumerateAttribute(.attachment, in: NSRange(location: 0, length: body.length)) { value, _, _ in
            if let image = value as? FundamentosImageAttachment { out.append(image) }
        }
        return out
    }

    private func rebuildOverlayViews(in body: NSAttributedString) {
        for view in overlayViews { view.removeFromSuperview() }
        overlayViews = []
        body.enumerateAttribute(.attachment, in: NSRange(location: 0, length: body.length)) { value, _, _ in
            let view: UIView?
            if let table = value as? FundamentosTableAttachment {
                view = table.makeView()
            } else if let image = value as? FundamentosImageAttachment {
                view = image.makeView()
            } else {
                view = nil
            }
            if let view {
                bodyTextView.addSubview(view)
                overlayViews.append(view)
            }
        }
        positionOverlayViews()
    }

    /// Overlay frames follow the attachment glyph rects in text-container
    /// coordinates; as subviews of the text view they scroll with it.
    private func positionOverlayViews() {
        guard !overlayViews.isEmpty, let body = bodyTextView.attributedText, body.length > 0 else { return }
        bodyTextView.layoutManager.ensureLayout(for: bodyTextView.textContainer)
        var index = 0
        body.enumerateAttribute(.attachment, in: NSRange(location: 0, length: body.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment,
                  attachment is FundamentosTableAttachment || attachment is FundamentosImageAttachment,
                  index < overlayViews.count else { return }
            let glyphRange = bodyTextView.layoutManager.glyphRange(
                forCharacterRange: range, actualCharacterRange: nil
            )
            let rect = bodyTextView.layoutManager.boundingRect(
                forGlyphRange: glyphRange, in: bodyTextView.textContainer
            )
            overlayViews[index].frame = CGRect(
                x: rect.minX + bodyTextView.textContainerInset.left,
                y: rect.minY + bodyTextView.textContainerInset.top,
                width: attachment.bounds.width,
                height: attachment.bounds.height
            )
            index += 1
        }
    }

    /// Tap on a lesson image: fullscreen viewer with pinch-zoom and pan.
    private func presentImageViewer(_ attachment: FundamentosImageAttachment) {
        let viewer = FundamentosImageViewerViewController(attachment: attachment)
        viewer.modalPresentationStyle = .fullScreen
        present(viewer, animated: true)
    }

    // MARK: PDF (secondary)

    /// Catalog lesson, with the content payload's PDF filled in when the catalog
    /// row had none — FundamentosPDFCache keys its file name off the lesson.
    private var effectivePDFLesson: FundamentosLesson {
        var effective = lesson
        if effective.pdfUrl == nil {
            effective.pdfUrl = content?.lesson.pdfUrl
        }
        return effective
    }

    private func updatePDFBarButton() {
        guard effectivePDFLesson.pdfUrl != nil else {
            navigationItem.rightBarButtonItem = nil
            pdfBarButton = nil
            return
        }
        if pdfBarButton == nil {
            let item = UIBarButtonItem(
                image: UIImage(systemName: "doc.text"),
                style: .plain,
                target: self,
                action: #selector(pdfBarButtonTapped)
            )
            item.accessibilityLabel = FundamentosL10n.s("Ver apostila (PDF)")
            item.accessibilityIdentifier = "fundamentos.reader.pdf"
            pdfBarButton = item
        }
        navigationItem.rightBarButtonItem = pdfBarButton
    }

    @objc private func pdfBarButtonTapped() {
        openPDF()
    }

    private func openPDF() {
        KCHaptics.selection()
        guard pdfTask == nil else { return }
        let pdfLesson = effectivePDFLesson
        if let local = FundamentosPDFCache.localFile(for: pdfLesson) {
            presentPreview(url: local)
            return
        }
        pdfBarButton?.isEnabled = false
        statePDFButton?.isEnabled = false
        pdfTask = Task { @MainActor [weak self] in
            do {
                let url = try await FundamentosPDFCache.download(pdfLesson)
                guard let self else { return }
                self.pdfTask = nil
                self.pdfBarButton?.isEnabled = true
                self.statePDFButton?.isEnabled = true
                self.presentPreview(url: url)
            } catch {
                guard let self else { return }
                self.pdfTask = nil
                self.pdfBarButton?.isEnabled = true
                self.statePDFButton?.isEnabled = true
                if !(error is CancellationError) { self.showPDFError() }
            }
        }
    }

    private func presentPreview(url: URL) {
        previewURL = url
        let preview = QLPreviewController()
        preview.dataSource = self
        present(preview, animated: true)
    }

    private func showPDFError() {
        let alert = UIAlertController(
            title: FundamentosL10n.s("Não foi possível abrir a apostila"),
            message: FundamentosL10n.s("Verifique sua conexão e tente novamente."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: FundamentosL10n.s("OK"), style: .default))
        present(alert, animated: true)
    }

    // MARK: QLPreviewControllerDataSource

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        previewURL == nil ? 0 : 1
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        (previewURL ?? FundamentosPDFCache.directory) as NSURL
    }
}

// MARK: - Vector table (attachment + horizontally scrolling grid)

/// Measured layout for one table block: column widths from cell content
/// (capped, so wide tables scroll horizontally instead of crushing),
/// deterministic row heights so the attachment reserves exactly the
/// height the grid needs. Beto chose horizontal scroll over stacking.
struct FundamentosTableLayout {
    let columnWidths: [CGFloat]
    let rowHeights: [CGFloat]
    let contentWidth: CGFloat
    let totalHeight: CGFloat
    /// Attributed cell text, aligned with the table rows (a merged title
    /// row has a single entry spanning `contentWidth`).
    let cellTexts: [[NSAttributedString]]
    let cellPayloads: [NoteDocumentCodec.BibleRefPayload]

    static let paddingH: CGFloat = 10
    static let paddingV: CGFloat = 8
    static let gap: CGFloat = 1
    static let minColumnWidth: CGFloat = 88
    static let maxColumnWidth: CGFloat = 230

    init(table: FundamentosLessonContent.Block.Table, availableWidth: CGFloat) {
        let columns = max(table.rows.map(\.count).max() ?? 0, 1)
        var payloads: [NoteDocumentCodec.BibleRefPayload] = []
        var texts: [[NSAttributedString]] = []
        for (rowIndex, row) in table.rows.enumerated() {
            var rowTexts: [NSAttributedString] = []
            for (colIndex, cell) in row.enumerated() {
                rowTexts.append(Self.attributedCell(
                    cell,
                    header: table.header && rowIndex == 0,
                    rowHeader: colIndex == 0 && !(table.header && rowIndex == 0),
                    payloads: &payloads
                ))
            }
            texts.append(rowTexts)
        }
        cellTexts = texts
        cellPayloads = payloads

        // Natural column widths from the widest cell, capped; a merged
        // title row does not widen any column.
        var widths: [CGFloat] = []
        for col in 0..<columns {
            var natural = Self.minColumnWidth
            for (rowIndex, row) in table.rows.enumerated() where row.count == columns {
                let text = texts[rowIndex][col]
                let singleLine = text.boundingRect(
                    with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                ).width
                natural = max(natural, min(ceil(singleLine) + 2 * Self.paddingH, Self.maxColumnWidth))
            }
            widths.append(natural)
        }
        let gaps = Self.gap * CGFloat(max(columns - 1, 0))
        let naturalTotal = widths.reduce(0, +) + gaps
        if naturalTotal < availableWidth, naturalTotal > gaps {
            // Fits: stretch proportionally to the reading width (2-column
            // tables fill the page and never scroll).
            let extra = availableWidth - naturalTotal
            let sum = widths.reduce(0, +)
            widths = widths.map { $0 + extra * $0 / sum }
        }
        columnWidths = widths
        let totalContentWidth = widths.reduce(0, +) + gaps
        contentWidth = totalContentWidth

        var heights: [CGFloat] = []
        for (rowIndex, row) in table.rows.enumerated() {
            let cellHeights: [CGFloat]
            if row.count == 1, columns > 1 {
                cellHeights = [Self.textHeight(texts[rowIndex][0], width: totalContentWidth - 2 * Self.paddingH)]
            } else {
                cellHeights = row.indices.map { col in
                    Self.textHeight(texts[rowIndex][col], width: widths[col] - 2 * Self.paddingH)
                }
            }
            heights.append(max((cellHeights.max() ?? 0) + 2 * Self.paddingV, 38))
        }
        rowHeights = heights
        totalHeight = heights.reduce(0, +) + Self.gap * CGFloat(max(table.rows.count - 1, 0))
    }

    private static func textHeight(_ text: NSAttributedString, width: CGFloat) -> CGFloat {
        guard text.length > 0 else { return 0 }
        return ceil(text.boundingRect(
            with: CGSize(width: max(width, 1), height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).height)
    }

    /// Cell text with the PDF's spans and tappable Bible pills, in the
    /// reader's language: subheadline, green header with white text.
    private static func attributedCell(
        _ cell: FundamentosLessonContent.Block.Table.Cell,
        header: Bool,
        rowHeader: Bool,
        payloads: inout [NoteDocumentCodec.BibleRefPayload]
    ) -> NSAttributedString {
        let baseFont = KCDesign.preferred(.subheadline, weight: header || rowHeader ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: header ? UIColor.white : KCDesign.editorInkDynamic,
        ]
        let out = NSMutableAttributedString(string: cell.text, attributes: attrs)
        let ns = cell.text as NSString
        if let spans = cell.spans, !spans.isEmpty {
            var offset = 0
            for span in spans {
                let length = (span.text as NSString).length
                defer { offset += length }
                guard length > 0, offset + length <= ns.length else { continue }
                let range = NSRange(location: offset, length: length)
                let marks = Set(span.marks ?? [])
                if marks.contains("strong") && marks.contains("emphasis") {
                    out.addAttribute(
                        .font,
                        value: KCDesign.preferred(.subheadline, weight: .semibold).italic(),
                        range: range
                    )
                } else if marks.contains("strong") {
                    out.addAttribute(
                        .font,
                        value: KCDesign.preferred(.subheadline, weight: .semibold),
                        range: range
                    )
                } else if marks.contains("emphasis") {
                    out.addAttribute(.font, value: baseFont.italic(), range: range)
                }
            }
        }
        var nextStart = ns.length
        for ref in (cell.refs ?? []).sorted(by: { $0.start > $1.start }) {
            let range = NSRange(location: ref.start, length: ref.length)
            guard range.location >= 0, range.length > 0, NSMaxRange(range) <= nextStart else { continue }
            let payload = NoteDocumentCodec.BibleRefPayload(
                bookId: ref.bookId,
                chapter: ref.chapter,
                verseStart: ref.verseStart,
                verseEnd: ref.verseEnd,
                text: ref.text
            )
            payloads.append(payload)
            out.replaceCharacters(
                in: range,
                with: NoteDocumentCodec.bibleRefPill(payload: payload, base: attrs)
            )
            nextStart = range.location
        }
        return out
    }
}

/// Attachment reserving the measured table height in the body text; the
/// reader overlays `makeView()` on its glyph rect.
final class FundamentosTableAttachment: NSTextAttachment {
    let table: FundamentosLessonContent.Block.Table
    let fallbackText: String
    let layout: FundamentosTableLayout
    let onOpenRef: (NoteDocumentCodec.BibleRefPayload) -> Void

    init(
        table: FundamentosLessonContent.Block.Table,
        fallbackText: String,
        availableWidth: CGFloat,
        onOpenRef: @escaping (NoteDocumentCodec.BibleRefPayload) -> Void
    ) {
        self.table = table
        self.fallbackText = fallbackText
        self.layout = FundamentosTableLayout(table: table, availableWidth: availableWidth)
        self.onOpenRef = onOpenRef
        super.init(data: nil, ofType: nil)
        bounds = CGRect(x: 0, y: 0, width: availableWidth, height: layout.totalHeight)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    var cellPayloads: [NoteDocumentCodec.BibleRefPayload] { layout.cellPayloads }

    func makeView() -> UIView {
        FundamentosTableView(attachment: self)
    }
}

/// The grid itself: a horizontally scrolling view of cell views — green
/// header row, light zebra body, 1pt separators, tappable pills.
final class FundamentosTableView: UIView {
    init(attachment: FundamentosTableAttachment) {
        super.init(frame: .zero)
        accessibilityIdentifier = "fundamentos.reader.table"
        accessibilityLabel = attachment.fallbackText
        let layout = attachment.layout
        let table = attachment.table
        let columns = layout.columnWidths.count

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = true
        scroll.alwaysBounceHorizontal = false
        scroll.alwaysBounceVertical = false
        scroll.frame = bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(scroll)

        // Grid lines are the content view showing through the 1pt gaps
        // between cells. Use the app's own separator token (a faint warm
        // white in dark mode) — the system `UIColor.separator` rendered as
        // bright, uneven lines on the warm dark canvas — and snap every
        // cell to pixel boundaries so fractional offsets from the
        // proportional column stretch don't anti-alias into double lines
        // that appear to cut across rows in dark mode.
        let scale = max(UIScreen.main.scale, 1)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        let content = UIView(
            frame: CGRect(x: 0, y: 0, width: snap(layout.contentWidth), height: snap(layout.totalHeight))
        )
        content.backgroundColor = KCDesign.separator
        scroll.addSubview(content)
        scroll.contentSize = content.frame.size

        var y: CGFloat = 0
        for (rowIndex, row) in table.rows.enumerated() {
            let rowHeight = layout.rowHeights[rowIndex]
            let isHeader = table.header && rowIndex == 0
            var x: CGFloat = 0
            for (colIndex, _) in row.enumerated() {
                let width = row.count == 1 && columns > 1
                    ? layout.contentWidth
                    : layout.columnWidths[colIndex]
                let cellView = UIView(frame: CGRect(
                    x: snap(x), y: snap(y), width: snap(width), height: snap(rowHeight)
                ))
                cellView.backgroundColor = isHeader
                    ? UIColor(red: 0.35, green: 0.44, blue: 0.16, alpha: 1)
                    : (rowIndex % 2 == 0 ? KCDesign.surface : KCDesign.screenBackground)
                let textView = FundamentosAnswerTextView()
                textView.attributedText = layout.cellTexts[rowIndex][colIndex]
                textView.onOpenRef = attachment.onOpenRef
                textView.backgroundColor = .clear
                textView.frame = CGRect(
                    x: FundamentosTableLayout.paddingH,
                    y: FundamentosTableLayout.paddingV,
                    width: width - 2 * FundamentosTableLayout.paddingH,
                    height: rowHeight - 2 * FundamentosTableLayout.paddingV
                )
                cellView.addSubview(textView)
                content.addSubview(cellView)
                x += width + FundamentosTableLayout.gap
            }
            y += rowHeight + FundamentosTableLayout.gap
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Content image (attachment + overlay + fullscreen viewer)

/// Measured layout for one image block: the picture at the reading
/// width (capped in height, centred when capped) with its caption
/// below, so the attachment reserves exactly the height the overlay
/// needs before any bytes arrive.
struct FundamentosImageLayout {
    let imageWidth: CGFloat
    let imageHeight: CGFloat
    let captionHeight: CGFloat
    let totalHeight: CGFloat
    let caption: String

    static let captionSpacing: CGFloat = 6
    static let maxImageHeight: CGFloat = 600

    init(image: FundamentosLessonContent.Block.Image, availableWidth: CGFloat) {
        caption = (image.caption ?? image.alt).trimmingCharacters(in: .whitespacesAndNewlines)
        let aspect = image.width > 0 ? CGFloat(image.height) / CGFloat(image.width) : 0.75
        var width = availableWidth
        var height = width * aspect
        if height > Self.maxImageHeight {
            height = Self.maxImageHeight
            width = aspect > 0 ? height / aspect : availableWidth
        }
        imageWidth = width
        imageHeight = height
        if caption.isEmpty {
            captionHeight = 0
        } else {
            let font = UIFont.preferredFont(forTextStyle: .footnote)
            captionHeight = ceil((caption as NSString).boundingRect(
                with: CGSize(width: availableWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font],
                context: nil
            ).height)
        }
        totalHeight = imageHeight + (captionHeight > 0 ? Self.captionSpacing + captionHeight : 0)
    }
}

/// Attachment reserving the measured image height in the body text; the
/// reader overlays `makeView()` on its glyph rect.
final class FundamentosImageAttachment: NSTextAttachment {
    /// Not `image`: NSTextAttachment already owns `image: UIImage?`.
    let payload: FundamentosLessonContent.Block.Image
    let fallbackText: String
    let layout: FundamentosImageLayout
    let onOpen: ((FundamentosImageAttachment) -> Void)?

    init(
        image: FundamentosLessonContent.Block.Image,
        fallbackText: String,
        availableWidth: CGFloat,
        onOpen: ((FundamentosImageAttachment) -> Void)?
    ) {
        self.payload = image
        self.fallbackText = fallbackText
        self.layout = FundamentosImageLayout(image: image, availableWidth: availableWidth)
        self.onOpen = onOpen
        super.init(data: nil, ofType: nil)
        bounds = CGRect(x: 0, y: 0, width: availableWidth, height: layout.totalHeight)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    var url: URL? { NativeAPIClient.fundamentosAssetURL(payload.url) }

    func makeView() -> UIView {
        FundamentosImageView(attachment: self)
    }
}

/// The picture itself, loaded through the shared image cache (memory +
/// disk, so a lesson read once shows its diagrams offline), with the
/// caption below it. Before the bytes arrive — or if they never do —
/// the placeholder and caption stay: never a silent hole where the
/// teaching pointed at a picture. Tap opens the fullscreen viewer.
final class FundamentosImageView: UIView {
    private let attachment: FundamentosImageAttachment
    private let imageView = UIImageView()
    private var captionLabel: UILabel?
    private var loadTask: Task<Void, Never>?

    init(attachment: FundamentosImageAttachment) {
        self.attachment = attachment
        super.init(frame: .zero)
        accessibilityIdentifier = "fundamentos.reader.image"
        isAccessibilityElement = true
        accessibilityLabel = attachment.payload.alt
        accessibilityTraits = [.image, .button]

        let layout = attachment.layout
        // Diagrams are flattened onto the apostila's white page on the
        // server; keep that paper behind them in dark mode too.
        imageView.backgroundColor = .white
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.layer.cornerRadius = 8
        imageView.isAccessibilityElement = false
        addSubview(imageView)

        if layout.captionHeight > 0 {
            let captionLabel = UILabel()
            captionLabel.text = layout.caption
            captionLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
            captionLabel.adjustsFontForContentSizeCategory = true
            captionLabel.textColor = .secondaryLabel
            captionLabel.numberOfLines = 0
            captionLabel.isAccessibilityElement = false
            self.captionLabel = captionLabel
            addSubview(captionLabel)
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)

        guard let url = attachment.url else {
            showPlaceholder(in: imageView)
            return
        }
        if let hit = FundamentosImageLoader.shared.cachedImage(url, maxPixel: 1200) {
            imageView.image = hit
            return
        }
        showPlaceholder(in: imageView)
        let targetImageView = imageView
        loadTask = Task { @MainActor [weak self, weak targetImageView] in
            let loaded = await FundamentosImageLoader.shared.image(url, maxPixel: 1200)
            guard let self, !Task.isCancelled, let targetImageView, let loaded else { return }
            UIView.transition(with: targetImageView, duration: 0.18, options: .transitionCrossDissolve) {
                targetImageView.image = loaded
                targetImageView.contentMode = .scaleAspectFit
                targetImageView.backgroundColor = .white
                targetImageView.tintColor = nil
            }
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let layout = attachment.layout
        imageView.frame = CGRect(
            x: (bounds.width - layout.imageWidth) / 2,
            y: 0,
            width: layout.imageWidth,
            height: layout.imageHeight
        )
        captionLabel?.frame = CGRect(
            x: 0,
            y: layout.imageHeight + FundamentosImageLayout.captionSpacing,
            width: bounds.width,
            height: layout.captionHeight
        )
    }

    private func showPlaceholder(in imageView: UIImageView) {
        imageView.backgroundColor = .secondarySystemFill
        imageView.tintColor = .tertiaryLabel
        imageView.contentMode = .center
        imageView.image = UIImage(
            systemName: "photo",
            withConfiguration: UIImage.SymbolConfiguration(textStyle: .title2)
        )
    }

    @objc private func handleTap() {
        attachment.onOpen?(attachment)
    }
}

/// Fullscreen image viewer: pinch-zoom, pan, double-tap to zoom,
/// close button to dismiss. Loads through the same cache as the
/// inline view, so it paints instantly after the first open.
final class FundamentosImageViewerViewController: UIViewController, UIScrollViewDelegate {
    private let attachment: FundamentosImageAttachment
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private var loadTask: Task<Void, Never>?

    init(attachment: FundamentosImageAttachment) {
        self.attachment = attachment
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "fundamentos.reader.imageViewer"

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        view.addSubview(scrollView)

        imageView.backgroundColor = .white
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityLabel = attachment.payload.alt
        imageView.accessibilityTraits = .image
        scrollView.addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let caption = attachment.layout.caption
        if !caption.isEmpty {
            let captionLabel = UILabel()
            captionLabel.text = caption
            captionLabel.font = UIFont.preferredFont(forTextStyle: .footnote)
            captionLabel.adjustsFontForContentSizeCategory = true
            captionLabel.textColor = .white
            captionLabel.numberOfLines = 0
            captionLabel.textAlignment = .center
            captionLabel.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(captionLabel)
            NSLayoutConstraint.activate([
                captionLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
                captionLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
                captionLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            ])
        }

        let close = UIButton(type: .system)
        close.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        close.tintColor = .white
        close.accessibilityLabel = String(localized: "Fechar")
        close.accessibilityIdentifier = "fundamentos.reader.imageViewer.close"
        close.translatesAutoresizingMaskIntoConstraints = false
        close.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
        view.addSubview(close)
        NSLayoutConstraint.activate([
            close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            close.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            close.widthAnchor.constraint(equalToConstant: 36),
            close.heightAnchor.constraint(equalToConstant: 36),
        ])

        guard let url = attachment.url else { return }
        if let hit = FundamentosImageLoader.shared.cachedImage(url, maxPixel: 1200) {
            imageView.image = hit
            return
        }
        loadTask = Task { @MainActor [weak self] in
            let loaded = await FundamentosImageLoader.shared.image(url, maxPixel: 1200)
            guard let self, !Task.isCancelled, let loaded else { return }
            self.imageView.image = loaded
            self.view.setNeedsLayout()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard scrollView.zoomScale == 1 else { return }
        // Fit the picture (by its known aspect ratio) inside the screen;
        // zooming then scales this fitted rect, panning via the scroll view.
        let aspect = attachment.payload.width > 0
            ? CGFloat(attachment.payload.height) / CGFloat(attachment.payload.width)
            : 0.75
        let available = scrollView.bounds.size
        var size = CGSize(width: available.width, height: available.width * aspect)
        if size.height > available.height {
            size = CGSize(width: available.height / max(aspect, 0.01), height: available.height)
        }
        imageView.frame = CGRect(
            x: (available.width - size.width) / 2,
            y: (available.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
        scrollView.contentSize = available
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        if scrollView.zoomScale > 1 {
            scrollView.setZoomScale(1, animated: true)
        } else {
            // Zoom rect is in scroll-content coordinates; the fitted
            // image view is centred, so add its origin back.
            let inImage = gesture.location(in: imageView)
            let point = CGPoint(
                x: inImage.x + imageView.frame.minX,
                y: inImage.y + imageView.frame.minY
            )
            let size = CGSize(
                width: scrollView.bounds.width / 2.5,
                height: scrollView.bounds.height / 2.5
            )
            scrollView.zoom(
                to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height),
                animated: true
            )
        }
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }
}

private extension UIFont {
    func italic() -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(
            fontDescriptor.symbolicTraits.union(.traitItalic)
        ) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
