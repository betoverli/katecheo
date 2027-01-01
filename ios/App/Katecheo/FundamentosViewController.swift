import UIKit

/// Strings for the Fundamentos tab. `bundle` is swappable so screenshot tests can render en/es.
enum FundamentosL10n {
    static var bundle: Bundle = .main

    static func s(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: bundle)
    }

    /// Locale matching `bundle` (dates in the history list follow the app language).
    static var locale: Locale {
        // Tests swap in a `pt.lproj`/`en.lproj` bundle: its folder name is the language.
        if bundle.bundleURL.pathExtension == "lproj" {
            return Locale(identifier: bundle.bundleURL.deletingPathExtension().lastPathComponent)
        }
        if let lang = bundle.preferredLocalizations.first { return Locale(identifier: lang) }
        return .current
    }
}

extension Notification.Name {
    /// Posted after a Fundamentos answer is stored or a conversation is deleted.
    static let fundamentosHistoryDidChange = Notification.Name("katecheo.fundamentosHistoryDidChange")
}

/// Shared chrome for the Fundamentos screens: scrolling content, the glass question bar and
/// the card/chip builders (home, conversation). KA-25 layout; KA-26 split into screens.
class FundamentosBaseViewController: UIViewController, UITextViewDelegate {
    static let channelURL = URL(string: "https://www.youtube.com/@fundamentosme")!
    static let siteURL = URL(string: "https://www.fundamentos.me")!

    let scrollView = UIScrollView()
    let contentStack = UIStackView()
    let inputBar = UIVisualEffectView(effect: nil)
    let inputField = UITextView()
    let placeholderLabel = UILabel()
    let sendButton = UIButton(type: .system)
    fileprivate var inputHeight: NSLayoutConstraint?

    /// Test seam: skip network + session checks (screenshots / unit tests).
    var testing_disableAutoState = false

    /// True while a question is in flight (send disabled, field read-only).
    var isBusy: Bool { false }

    /// Subclasses decide what a submitted question does.
    func submit(_ question: String) {}

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Distance from the bottom of the scroll view up to the top of the question bar.
        // Using frames (not just the bar height) also covers the gap between the bar and the
        // keyboard guide and any bottom safe area the scroll view extends into, so the end of
        // the content (credit links) always scrolls fully above the bar.
        var bottom: CGFloat = 0
        if !inputBar.isHidden, inputBar.bounds.height > 0 {
            let barTop = inputBar.convert(CGPoint.zero, to: scrollView).y
            let overlap = scrollView.bounds.maxY - barTop
            bottom = max(overlap, inputBar.bounds.height) + KCDesign.Space.md
        }
        if scrollView.contentInset.bottom != bottom {
            scrollView.contentInset.bottom = bottom
            scrollView.verticalScrollIndicatorInsets.bottom = bottom
        }
    }

    // MARK: - Layout

    func buildScroll() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        KCChrome.styleScrollSurface(scrollView)
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.spacing = KCDesign.Space.md
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.isLayoutMarginsRelativeArrangement = true
        contentStack.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: KCDesign.Space.sm,
            leading: KCDesign.Space.md,
            bottom: KCDesign.Space.lg,
            trailing: KCDesign.Space.md
        )
        scrollView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
    }

    func buildInputBar() {
        inputBar.effect = KCGlassMaterial.effect(withInteractive: false) ?? UIBlurEffect(style: .systemChromeMaterial)
        inputBar.translatesAutoresizingMaskIntoConstraints = false
        inputBar.layer.cornerRadius = KCDesign.Radius.xl
        inputBar.layer.cornerCurve = .continuous
        inputBar.clipsToBounds = true
        view.addSubview(inputBar)

        inputField.translatesAutoresizingMaskIntoConstraints = false
        inputField.backgroundColor = .clear
        inputField.font = KCDesign.body()
        inputField.adjustsFontForContentSizeCategory = true
        inputField.textColor = .label
        inputField.isScrollEnabled = false
        inputField.textContainerInset = UIEdgeInsets(top: 10, left: 4, bottom: 10, right: 4)
        inputField.returnKeyType = .send
        inputField.delegate = self
        inputField.accessibilityIdentifier = "fundamentos.input"
        inputField.accessibilityLabel = FundamentosL10n.s("Pergunta")

        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.text = FundamentosL10n.s("Faça sua pergunta…")
        placeholderLabel.font = KCDesign.body()
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.isAccessibilityElement = false

        var send = KCButtonStyle.prominentConfiguration()
        send.image = UIImage(systemName: "arrow.up")
        send.cornerStyle = .capsule
        send.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        sendButton.configuration = send
        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.accessibilityIdentifier = "fundamentos.send"
        sendButton.accessibilityLabel = FundamentosL10n.s("Enviar pergunta")
        sendButton.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)
        sendButton.isEnabled = false

        let content = inputBar.contentView
        content.addSubview(inputField)
        content.addSubview(placeholderLabel)
        content.addSubview(sendButton)

        let height = inputField.heightAnchor.constraint(equalToConstant: 44)
        inputHeight = height
        NSLayoutConstraint.activate([
            inputBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: KCDesign.Space.md),
            inputBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -KCDesign.Space.md),
            inputBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -KCDesign.Space.xs),

            inputField.topAnchor.constraint(equalTo: content.topAnchor, constant: 4),
            inputField.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -4),
            inputField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: KCDesign.Space.sm),
            inputField.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -KCDesign.Space.xs),
            height,

            placeholderLabel.leadingAnchor.constraint(equalTo: inputField.leadingAnchor, constant: 9),
            placeholderLabel.centerYAnchor.constraint(equalTo: inputField.centerYAnchor),
            placeholderLabel.trailingAnchor.constraint(lessThanOrEqualTo: inputField.trailingAnchor),

            sendButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -KCDesign.Space.xs),
            sendButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -6),
            sendButton.widthAnchor.constraint(equalToConstant: 40),
            sendButton.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    // MARK: - Actions

    @objc func sendTapped() {
        let question = inputField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard question.count >= 3, !isBusy else { return }
        submit(question)
    }

    func clearInput() {
        inputField.text = ""
        textViewDidChange(inputField)
        inputField.resignFirstResponder()
    }

    func presentSignIn(onSignedIn: (() -> Void)? = nil) {
        let signIn = NativeSignInViewController()
        signIn.onSignedIn = {
            NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
            onSignedIn?()
        }
        let nav = UINavigationController(rootViewController: signIn)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    func open(_ url: URL) {
        KCHaptics.selection()
        UIApplication.shared.open(url)
    }

    /// Same path as a Bible pill in a note: the user's Bible app / translation preferences.
    func openBibleRef(_ ref: NoteDocumentCodec.BibleRefPayload) {
        Self.openBibleRef(ref)
    }

    static func openBibleRef(_ ref: NoteDocumentCodec.BibleRefPayload) {
        KCHaptics.selection()
        let prefs = BibleDeepLink.loadLocalPrefs()
        let passage = BibleDeepLink.Passage(
            bookId: ref.bookId,
            chapter: ref.chapter,
            verseStart: ref.verseStart,
            verseEnd: ref.verseEnd
        )
        if let url = BibleDeepLink.urlForOpening(
            appId: prefs.appId,
            passage: passage,
            translationId: prefs.translationId,
            preferNative: prefs.preferNative,
            locale: prefs.locale
        ) {
            BibleDeepLink.open(url)
        }
    }

    /// Top-right history entry (clock icon) on the Fundamentos screens.
    func makeHistoryButton() -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: UIImage(systemName: "clock.arrow.circlepath"),
            style: .plain,
            target: self,
            action: #selector(showHistory)
        )
        item.accessibilityLabel = FundamentosL10n.s("Conversas anteriores")
        item.accessibilityIdentifier = "fundamentos.history"
        return item
    }

    @objc func showHistory() {
        KCHaptics.selection()
        let history = FundamentosHistoryViewController()
        history.testing_disableAutoState = testing_disableAutoState
        navigationController?.pushViewController(history, animated: true)
    }

    // MARK: - UITextViewDelegate (input)

    func textViewDidChange(_ textView: UITextView) {
        guard textView === inputField else { return }
        placeholderLabel.isHidden = !textView.text.isEmpty
        let fitting = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
        let maxHeight = (textView.font?.lineHeight ?? 20) * 5 + 20
        inputHeight?.constant = min(max(44, fitting), maxHeight)
        textView.isScrollEnabled = fitting > maxHeight
        updateSendEnabled()
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard textView === inputField else { return true }
        if text == "\n" {
            sendTapped()
            return false
        }
        let current = (textView.text ?? "") as NSString
        return current.replacingCharacters(in: range, with: text).count <= 600
    }

    func updateSendEnabled() {
        inputField.isEditable = !isBusy
        sendButton.isEnabled = !isBusy && inputField.text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
    }
    // MARK: - Builders

    func makeCard() -> UIView {
        let card = UIView()
        card.backgroundColor = KCDesign.surface
        card.layer.cornerRadius = KCDesign.Radius.lg
        card.layer.cornerCurve = .continuous
        return card
    }

    func pin(_ inner: UIView, in card: UIView, inset: CGFloat = KCDesign.Space.md) {
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: inset),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: inset),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -inset),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -inset),
        ])
    }

    func label(_ text: String, font: UIFont, color: UIColor = .label, lines: Int = 0) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = font
        l.textColor = color
        l.numberOfLines = lines
        l.adjustsFontForContentSizeCategory = true
        return l
    }

    func makeQuestionBubble(_ question: String) -> UIView {
        let wrap = UIView()
        let bubble = UIView()
        bubble.backgroundColor = KCDesign.accentSoft
        bubble.layer.cornerRadius = KCDesign.Radius.lg
        bubble.layer.cornerCurve = .continuous
        bubble.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(bubble)
        let text = label(question, font: KCDesign.preferred(.body, weight: .medium))
        text.accessibilityIdentifier = "fundamentos.question"
        pin(text, in: bubble, inset: KCDesign.Space.sm)
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: wrap.topAnchor),
            bubble.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            bubble.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
            bubble.leadingAnchor.constraint(greaterThanOrEqualTo: wrap.leadingAnchor, constant: KCDesign.Space.xl),
        ])
        return wrap
    }

    func makeLoadingRow() -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = KCDesign.Space.sm
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        row.addArrangedSubview(spinner)
        row.addArrangedSubview(label(FundamentosL10n.s("Buscando a resposta…"), font: KCDesign.body(), color: .secondaryLabel))
        row.accessibilityIdentifier = "fundamentos.loading"
        return row
    }

    func makeSectionLabel(_ text: String) -> UIView {
        let l = label(text.uppercased(with: Locale.current), font: KCDesign.sectionHeader(), color: .secondaryLabel)
        l.accessibilityTraits = .header
        return l
    }

    static func chipTitle(for source: NativeAPIClient.FundamentosSourceDTO) -> String {
        switch source.kind {
        case "pdf":
            if let page = source.page { return FundamentosL10n.s("PDF · p. \(page)") }
            return FundamentosL10n.s("PDF")
        case "live":
            return FundamentosL10n.s("Live · \(timestamp(source.t ?? 0))")
        default:
            return FundamentosL10n.s("Vídeo · \(timestamp(source.t ?? 0))")
        }
    }

    static func timestamp(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    static func lessonTitle(_ lesson: NativeAPIClient.FundamentosLessonDTO) -> String {
        if let n = lesson.number { return FundamentosL10n.s("Lição \(n) · \(lesson.title)") }
        return lesson.title
    }

    func makeChip(title: String, symbol: String, url: URL, id: String) -> UIButton {
        var config = KCButtonStyle.glassConfiguration()
        config.title = title
        config.image = UIImage(systemName: symbol)
        config.imagePadding = 6
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.preferred(.footnote, weight: .semibold)
            return out
        }
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote)
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            self?.open(url)
        })
        button.accessibilityIdentifier = id
        return button
    }

    func makeLessonCard(_ lesson: NativeAPIClient.FundamentosLessonDTO, showIndex: Bool) -> UIView {
        let card = makeCard()
        card.accessibilityIdentifier = "fundamentos.lesson.\(lesson.lessonKey)"
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = KCDesign.Space.sm

        let header = UIStackView()
        header.axis = .horizontal
        header.spacing = KCDesign.Space.sm
        header.alignment = .top
        if showIndex {
            let badge = UILabel()
            badge.text = "\(lesson.index)"
            badge.font = KCDesign.preferred(.caption1, weight: .bold)
            badge.textColor = KCDesign.accent
            badge.textAlignment = .center
            badge.backgroundColor = KCDesign.accentSoft
            badge.layer.cornerRadius = 12
            badge.layer.masksToBounds = true
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.widthAnchor.constraint(equalToConstant: 24).isActive = true
            badge.heightAnchor.constraint(equalToConstant: 24).isActive = true
            badge.isAccessibilityElement = false
            header.addArrangedSubview(badge)
        }
        let titles = UIStackView()
        titles.axis = .vertical
        titles.spacing = 2
        titles.addArrangedSubview(label(Self.lessonTitle(lesson), font: KCDesign.preferred(.subheadline, weight: .semibold)))
        if let cycle = lesson.cycleTitle, !cycle.isEmpty {
            titles.addArrangedSubview(label(cycle.trimmingCharacters(in: .whitespaces), font: KCDesign.caption(), color: .secondaryLabel))
        }
        header.addArrangedSubview(titles)
        stack.addArrangedSubview(header)

        let chips = FundamentosFlowView(spacing: KCDesign.Space.xs)
        for (i, source) in lesson.sources.enumerated() {
            guard let url = URL(string: source.url) else { continue }
            let symbol: String
            switch source.kind {
            case "pdf": symbol = "doc.text"
            case "live": symbol = "dot.radiowaves.left.and.right"
            default: symbol = "play.rectangle"
            }
            chips.addChip(makeChip(title: Self.chipTitle(for: source), symbol: symbol, url: url, id: "fundamentos.chip.\(lesson.lessonKey).\(i)"))
        }
        if let page = lesson.pageUrl, let url = URL(string: page) {
            chips.addChip(makeChip(title: FundamentosL10n.s("Página da lição"), symbol: "arrow.up.forward.app", url: url, id: "fundamentos.chip.\(lesson.lessonKey).page"))
        }
        if !chips.subviews.isEmpty {
            stack.addArrangedSubview(chips)
        }
        pin(stack, in: card)
        return card
    }

    func makeNoticeCard(
        symbol: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> UIView {
        let card = makeCard()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = KCDesign.Space.xs
        stack.alignment = .leading
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = .secondaryLabel
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title3)
        stack.addArrangedSubview(icon)
        let t = label(title, font: KCDesign.headline())
        t.accessibilityIdentifier = "fundamentos.notice"
        stack.addArrangedSubview(t)
        stack.addArrangedSubview(label(message, font: KCDesign.body(), color: .secondaryLabel))
        if let actionTitle, let action {
            let button = UIButton(type: .system)
            KCButtonStyle.applySecondary(to: button, title: actionTitle)
            button.addAction(UIAction { _ in action() }, for: .touchUpInside)
            stack.setCustomSpacing(KCDesign.Space.sm, after: stack.arrangedSubviews.last!)
            stack.addArrangedSubview(button)
        }
        pin(stack, in: card)
        return card
    }

    func makeDisclaimer() -> UIView {
        label(
            FundamentosL10n.s("Respostas geradas por IA. Confira sempre as fontes."),
            font: KCDesign.caption(),
            color: .secondaryLabel
        )
    }

    func makeCredit() -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = KCDesign.Space.xs
        stack.alignment = .leading
        stack.addArrangedSubview(label(
            FundamentosL10n.s("Conteúdo do projeto Fundamentos, usado com autorização."),
            font: KCDesign.caption(),
            color: .secondaryLabel
        ))
        let links = FundamentosFlowView(spacing: KCDesign.Space.xs)
        links.addChip(makeChip(title: "fundamentos.me", symbol: "safari", url: Self.siteURL, id: "fundamentos.credit.site"))
        links.addChip(makeChip(title: FundamentosL10n.s("Canal no YouTube"), symbol: "play.rectangle", url: Self.channelURL, id: "fundamentos.credit.youtube"))
        stack.addArrangedSubview(links)
        stack.accessibilityIdentifier = "fundamentos.credit"
        return stack
    }

    // MARK: - Answer text (Bible refs as note pills)

    /// Answer text with per-lesson markers [1]; each Bible reference becomes the same colored pill
    /// used in notes (`NoteDocumentCodec.bibleRefPill`), carrying its passage payload.
    static func attributedAnswer(_ dto: NativeAPIClient.FundamentosAnswerDTO) -> NSAttributedString {
        let base: [NSAttributedString.Key: Any] = [
            .font: KCDesign.body(),
            .foregroundColor: UIColor.label,
        ]
        // The closing "Referências:" line ends with lesson markers ("[1, 2]."). After the refs
        // became wide pills, those markers wrapped alone onto the next line, so drop them there
        // (the numbered FONTES cards right below already say which lesson each part came from).
        let (answer, refs) = Self.droppingRefsLineMarkers(answer: dto.answer, refs: dto.bibleRefs)
        let out = NSMutableAttributedString(string: answer, attributes: base)
        let ns = answer as NSString
        if let regex = try? NSRegularExpression(pattern: "\\[\\d+(?:,\\s*\\d+)*\\]") {
            for match in regex.matches(in: answer, range: NSRange(location: 0, length: ns.length)) {
                out.addAttributes([
                    .font: KCDesign.preferred(.caption1, weight: .semibold),
                    .foregroundColor: KCDesign.accent,
                    .baselineOffset: 4,
                ], range: match.range)
            }
        }
        // Replace from the end so earlier UTF-16 offsets stay valid; skip overlaps.
        var nextStart = ns.length
        for ref in refs.sorted(by: { $0.start > $1.start }) {
            let range = NSRange(location: ref.start, length: ref.length)
            guard range.location >= 0, range.length > 0, NSMaxRange(range) <= nextStart else { continue }
            let payload = NoteDocumentCodec.BibleRefPayload(
                bookId: ref.bookId,
                chapter: ref.chapter,
                verseStart: ref.verseStart,
                verseEnd: ref.verseEnd,
                text: ref.text
            )
            out.replaceCharacters(in: range, with: NoteDocumentCodec.bibleRefPill(payload: payload, base: base))
            nextStart = range.location
        }
        return out
    }

    /// Removes the trailing lesson markers (and their final punctuation) from the closing
    /// "Referências:" / "References:" / "Referencias:" line, shifting `bibleRefs` UTF-16 offsets.
    static func droppingRefsLineMarkers(
        answer: String,
        refs: [NativeAPIClient.FundamentosBibleRefDTO]
    ) -> (String, [NativeAPIClient.FundamentosBibleRefDTO]) {
        let ns = answer as NSString
        guard let lineRegex = try? NSRegularExpression(
            pattern: "(?m)^[ \\t]*(?:Referências|References|Referencias)\\s*:.*$"
        ), let markerRegex = try? NSRegularExpression(
            pattern: "\\s*\\[\\d+(?:,\\s*\\d+)*\\]\\s*[.,;]?\\s*$"
        ) else { return (answer, refs) }
        guard let line = lineRegex.matches(in: answer, range: NSRange(location: 0, length: ns.length)).last,
              let marker = markerRegex.firstMatch(in: answer, range: line.range),
              marker.range.length > 0 else { return (answer, refs) }
        let cut = marker.range
        // Never cut into a Bible ref.
        if refs.contains(where: { $0.start < NSMaxRange(cut) && cut.location < $0.start + $0.length }) {
            return (answer, refs)
        }
        let cleaned = ns.replacingCharacters(in: cut, with: "")
        let shifted = refs.map { ref -> NativeAPIClient.FundamentosBibleRefDTO in
            var r = ref
            if r.start >= NSMaxRange(cut) { r.start -= cut.length }
            return r
        }
        return (cleaned, shifted)
    }

    /// Payloads of the pills in an attributed answer, in reading order.
    static func pillPayloads(in text: NSAttributedString) -> [NoteDocumentCodec.BibleRefPayload] {
        var out: [NoteDocumentCodec.BibleRefPayload] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let pill = value as? BibleRefPillAttachment { out.append(pill.payload) }
        }
        return out
    }

    func makeAnswerView(_ dto: NativeAPIClient.FundamentosAnswerDTO, index: Int) -> UIView {
        let card = makeCard()
        let text = FundamentosAnswerTextView()
        text.attributedText = Self.attributedAnswer(dto)
        text.accessibilityIdentifier = "fundamentos.answer.\(index)"
        text.onOpenRef = { [weak self] payload in self?.openBibleRef(payload) }
        text.accessibilityCustomActions = Self.pillPayloads(in: text.attributedText).map { payload in
            UIAccessibilityCustomAction(name: FundamentosL10n.s("Abrir \(NoteDocumentCodec.displayText(for: payload))")) { [weak self] _ in
                self?.openBibleRef(payload)
                return true
            }
        }
        pin(text, in: card)
        return card
    }

}


/// KA-25/26/27 — "Fundamentos" home: search ("lesson, cycle or pastor"), example questions,
/// the 15 cycles and the credit footer (only here). Asking opens the conversation full screen;
/// a cycle opens its lessons; the clock opens history. Browsing works signed out; asking needs a session.
final class FundamentosViewController: FundamentosBaseViewController, UISearchResultsUpdating, UISearchControllerDelegate {
    enum State: Equatable {
        case idle
        case signedOut
    }

    enum CatalogState: Equatable {
        case idle
        case loading
        case loaded
        case failed
    }

    private(set) var state: State = .idle
    private(set) var catalog: FundamentosCatalog?
    private(set) var catalogState: CatalogState = .idle
    private(set) var query = ""
    private var catalogTask: Task<Void, Never>?
    private let searchController = UISearchController(searchResultsController: nil)
    private let refresh = UIRefreshControl()

    private var isSearching: Bool {
        !FundamentosSearch.tokens(query).isEmpty
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = FundamentosL10n.s("Fundamentos")
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.backButtonTitle = FundamentosL10n.s("Fundamentos")
        // Back button on pushed screens is just "‹" so it never collides with their titles.
        navigationItem.backButtonDisplayMode = .minimal
        navigationController?.navigationBar.prefersLargeTitles = true
        view.accessibilityIdentifier = "fundamentos.screen"

        // Search installed FIRST, before any scroll surface enters the
        // hierarchy — the exact order Caderno uses. Installing it after
        // the scroll view + Ask bar left the bar's search placement
        // evaluated against a hierarchy that was still changing, and the
        // search bar stayed visible at rest instead of pull-to-reveal
        // (Beto, build 696).
        buildSearch()
        buildScroll()
        buildInputBar()

        refresh.addAction(UIAction { [weak self] _ in self?.loadCatalog(userInitiated: true) }, for: .valueChanged)
        scrollView.refreshControl = refresh

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionDidChange),
            name: .nativeSessionDidChange,
            object: nil
        )
        if !testing_disableAutoState {
            apply(NativeAPIClient.hasBearer ? .idle : .signedOut)
            if let cached = FundamentosCatalogStore.cached() {
                catalog = cached
                catalogState = .loaded
                renderContent()
            }
            loadCatalog(userInitiated: false)
        } else {
            apply(state)
        }
    }

    private func buildSearch() {
        searchController.searchResultsUpdater = self
        searchController.delegate = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = FundamentosL10n.s("Buscar lição, ciclo ou pastor")
        searchController.searchBar.searchTextField.accessibilityIdentifier = "fundamentos.search"
        searchController.searchBar.autocapitalizationType = .none
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = true
        definesPresentationContext = true
    }

    /// Set once the first-visit intro check ran — the intro auto-presents at
    /// most once per launch, so a swipe-dismiss without "Começar" does not
    /// re-present on the next appearance in the same session (the seen flag
    /// still governs the next launch).
    private var didCheckFundamentosIntro = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didCheckFundamentosIntro else { return }
        didCheckFundamentosIntro = true
        guard !testing_disableAutoState else { return }
        FundamentosIntroViewController.presentIfNeeded(from: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Pushed Fundamentos screens share this bar and settle it to an
        // inline configuration on the way in (FundamentosNavBar). Restate
        // the home's own search placement on every appearance: toggling
        // the hide-on-scroll flag off/on forces the bar to re-run its
        // pull-to-reveal evaluation instead of keeping whatever state
        // the round trip left behind (search stuck visible at rest).
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        if !searchController.isActive {
            navigationItem.hidesSearchBarWhenScrolling = false
            navigationItem.hidesSearchBarWhenScrolling = true
        }
    }

    func apply(_ newState: State) {
        state = newState
        guard isViewLoaded else { return }
        switch newState {
        case .signedOut:
            navigationItem.rightBarButtonItem = nil
        case .idle:
            navigationItem.rightBarButtonItem = makeHistoryButton()
        }
        renderContent()
    }

    /// Test seam: show a fixed catalog (and optional search text) without networking.
    func testing_show(catalog: FundamentosCatalog?, catalogState: CatalogState = .loaded, query: String = "") {
        loadViewIfNeeded()
        self.catalog = catalog
        self.catalogState = catalogState
        self.query = query
        renderContent()
    }

    // MARK: - Catalog

    func loadCatalog(userInitiated: Bool) {
        guard !testing_disableAutoState else {
            refresh.endRefreshing()
            return
        }
        catalogTask?.cancel()
        if catalog == nil {
            catalogState = .loading
            renderContent()
        }
        catalogTask = Task { @MainActor [weak self] in
            do {
                let fresh = try await FundamentosCatalogStore.refresh()
                guard let self, !Task.isCancelled else { return }
                let changed = fresh != self.catalog
                self.catalog = fresh
                self.catalogState = .loaded
                self.refresh.endRefreshing()
                if changed || userInitiated { self.renderContent() }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.refresh.endRefreshing()
                if self.catalog == nil {
                    self.catalogState = .failed
                    self.renderContent()
                }
            }
        }
    }

    // MARK: - Search

    func updateSearchResults(for searchController: UISearchController) {
        let text = searchController.searchBar.text ?? ""
        guard text != query else { return }
        let wasSearching = isSearching
        query = text
        if wasSearching || isSearching { renderContent() }
    }

    func willPresentSearchController(_ searchController: UISearchController) {
        inputBar.isHidden = true
        view.setNeedsLayout()
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        query = ""
        renderContent()
    }

    // MARK: - Render

    func renderContent() {
        guard isViewLoaded else { return }
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let searching = isSearching
        inputBar.isHidden = state == .signedOut || searchController.isActive

        if searching {
            renderSearchResults()
        } else {
            switch state {
            case .signedOut:
                contentStack.addArrangedSubview(makeNoticeCard(
                    symbol: "lock",
                    title: FundamentosL10n.s("Entre para perguntar"),
                    message: FundamentosL10n.s("Entre na sua conta para fazer perguntas e guardar suas conversas."),
                    actionTitle: FundamentosL10n.s("Entrar"),
                    action: { [weak self] in self?.presentSignIn { self?.apply(.idle) } }
                ))
            case .idle:
                break
            }
            renderCatalog()
            // Credit footer only on the home screen; conversations don't repeat it.
            contentStack.addArrangedSubview(makeCredit())
        }
        updateSendEnabled()
        view.setNeedsLayout()
    }

    private func renderCatalog() {
        guard let catalog, !catalog.cycles.isEmpty || !catalog.extras.isEmpty else {
            switch catalogState {
            case .loading: contentStack.addArrangedSubview(makeCatalogLoadingRow())
            case .failed: contentStack.addArrangedSubview(makeCatalogErrorCard())
            case .idle, .loaded: break
            }
            return
        }
        if !catalog.cycles.isEmpty {
            contentStack.addArrangedSubview(makeSectionLabel(FundamentosL10n.s("Ciclos")))
            let cards: [UIView] = catalog.cycles.map { cycle in
                let content = FundamentosCycleCardView(cycle: cycle)
                let card = FundamentosCardControl(content: content) { [weak self] in self?.openCycle(cycle) }
                card.accessibilityLabel = content.accessibilitySummary
                card.accessibilityIdentifier = "fundamentos.cycleRow.\(cycle.number)"
                return card
            }
            contentStack.addArrangedSubview(FundamentosCardGrid.make(
                cards: cards,
                columns: FundamentosCardGrid.columns(for: view),
                id: "fundamentos.cycles"
            ))
        }
    }

    private func renderSearchResults() {
        guard let catalog else {
            switch catalogState {
            case .failed: contentStack.addArrangedSubview(makeCatalogErrorCard())
            default: contentStack.addArrangedSubview(makeCatalogLoadingRow())
            }
            return
        }
        let results = FundamentosSearch.lessons(in: catalog, matching: query)
        guard !results.isEmpty else {
            contentStack.addArrangedSubview(makeNoticeCard(
                symbol: "magnifyingglass",
                title: FundamentosL10n.s("Nenhuma lição encontrada"),
                message: FundamentosL10n.s("Tente outro nome, número ou tema.")
            ))
            return
        }
        contentStack.addArrangedSubview(makeSectionLabel(FundamentosL10n.s("Resultados")))
        let shown = results.prefix(80).map { makeLessonRow($0, showCycle: true) }
        contentStack.addArrangedSubview(makeListCard(Array(shown), id: "fundamentos.results"))
    }

    private var rowInsets: NSDirectionalEdgeInsets {
        NSDirectionalEdgeInsets(top: KCDesign.Space.sm, leading: KCDesign.Space.md, bottom: KCDesign.Space.sm, trailing: KCDesign.Space.md)
    }

    private func makeLessonRow(_ lesson: FundamentosLesson, showCycle: Bool) -> UIView {
        let content = FundamentosLessonRowView()
        content.configure(lesson, showCycle: showCycle)
        let row = FundamentosTapRow(content: content, inset: rowInsets) { [weak self] in self?.openLesson(lesson) }
        row.accessibilityLabel = content.accessibilitySummary
        row.accessibilityIdentifier = "fundamentos.browse.\(lesson.lessonKey)"
        return row
    }

    /// Card holding tappable rows with hairline separators (highlight stays inside the corners).
    private func makeListCard(_ rows: [UIView], id: String) -> UIView {
        let card = makeCard()
        let clip = UIView()
        clip.layer.cornerRadius = KCDesign.Radius.lg
        clip.layer.cornerCurve = .continuous
        clip.clipsToBounds = true
        let stack = UIStackView()
        stack.axis = .vertical
        stack.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: clip.topAnchor),
            stack.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: clip.bottomAnchor),
        ])
        for (i, row) in rows.enumerated() {
            if i > 0 {
                let line = UIView()
                line.backgroundColor = KCDesign.separator
                line.translatesAutoresizingMaskIntoConstraints = false
                let wrap = UIView()
                wrap.addSubview(line)
                NSLayoutConstraint.activate([
                    line.heightAnchor.constraint(equalToConstant: 0.5),
                    line.topAnchor.constraint(equalTo: wrap.topAnchor),
                    line.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
                    line.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: KCDesign.Space.md),
                    line.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
                ])
                stack.addArrangedSubview(wrap)
            }
            stack.addArrangedSubview(row)
        }
        pin(clip, in: card, inset: 0)
        card.accessibilityIdentifier = id
        return card
    }

    private func makeCatalogLoadingRow() -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = KCDesign.Space.sm
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        row.addArrangedSubview(spinner)
        row.addArrangedSubview(label(FundamentosL10n.s("Carregando lições…"), font: KCDesign.body(), color: .secondaryLabel))
        row.accessibilityIdentifier = "fundamentos.catalog.loading"
        return row
    }

    private func makeCatalogErrorCard() -> UIView {
        let card = makeNoticeCard(
            symbol: "wifi.exclamationmark",
            title: FundamentosL10n.s("Não foi possível carregar as lições"),
            message: FundamentosL10n.s("Verifique sua conexão e tente novamente."),
            actionTitle: FundamentosL10n.s("Tentar novamente"),
            action: { [weak self] in self?.loadCatalog(userInitiated: true) }
        )
        card.accessibilityIdentifier = "fundamentos.catalog.error"
        return card
    }

    // MARK: - Navigation

    private func openCycle(_ cycle: FundamentosCycle) {
        let screen = FundamentosCycleViewController(cycle: cycle)
        screen.testing_disableAutoState = testing_disableAutoState
        navigationController?.pushViewController(screen, animated: true)
    }

    private func openLesson(_ lesson: FundamentosLesson) {
        let screen = FundamentosLessonViewController(lesson: lesson)
        screen.testing_disableAutoState = testing_disableAutoState
        navigationController?.pushViewController(screen, animated: true)
    }

    @objc private func sessionDidChange() {
        // The session notification can be posted from a background task (e.g. a 401 in a fetch).
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.sessionDidChange() }
            return
        }
        if !NativeAPIClient.hasBearer {
            if navigationController?.topViewController is FundamentosConversationViewController {
                navigationController?.popToRootViewController(animated: false)
            }
            apply(.signedOut)
        } else if case .signedOut = state {
            apply(.idle)
        }
    }

    override func submit(_ question: String) {
        guard NativeAPIClient.hasBearer || testing_disableAutoState else {
            apply(.signedOut)
            return
        }
        KCHaptics.light()
        clearInput()
        let conversation = FundamentosConversationViewController(initialQuestion: question)
        conversation.testing_disableAutoState = testing_disableAutoState
        navigationController?.pushViewController(conversation, animated: true)
    }

}

/// KA-26 — one Fundamentos conversation, full screen (native back button, tab bar hidden).
/// The server keeps the turns: each question sends only `conversationId` + the new text, so a
/// follow-up ("E crianças podem?") is understood in context. No credit footer here.
final class FundamentosConversationViewController: FundamentosBaseViewController {
    enum TurnState: Equatable {
        case loading
        /// Provisional answer text, still being generated (no sources yet; the
        /// validated final answer replaces it when the stream completes).
        case streaming(String)
        case answer(NativeAPIClient.FundamentosAnswerDTO)
        case limitReached(limit: Int?)
        case failed
    }

    struct Turn: Equatable {
        var question: String
        var state: TurnState
    }

    enum LoadState: Equatable {
        case ready
        case loading
        case failed
    }

    private(set) var turns: [Turn] = []
    private(set) var conversationId: String?
    private(set) var loadState: LoadState = .ready
    private var initialQuestion: String?
    private var prefill: String?
    private var task: Task<Void, Never>?
    private var questionViews: [UIView] = []

    override var isBusy: Bool {
        if loadState == .loading { return true }
        if case .loading? = turns.last?.state { return true }
        if case .streaming(_)? = turns.last?.state { return true }
        return false
    }

    /// New conversation that starts by asking `initialQuestion`.
    init(initialQuestion: String) {
        self.initialQuestion = initialQuestion
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    /// New, empty conversation with the question bar pre-filled (e.g. "About lesson 12, …: ").
    init(prefill: String) {
        self.prefill = prefill
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard let text = prefill else { return }
        prefill = nil
        inputField.text = text
        textViewDidChange(inputField)
        if !testing_disableAutoState { inputField.becomeFirstResponder() }
    }

    /// Reopen a stored conversation from history.
    init(conversationId: String) {
        self.conversationId = conversationId
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }


    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = FundamentosL10n.s("Conversa")
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = makeHistoryButton()
        view.accessibilityIdentifier = "fundamentos.conversation"
        buildScroll()
        buildInputBar()
        if let question = initialQuestion {
            // `ask` skips networking in test mode, so the pending turn still shows.
            initialQuestion = nil
            ask(question)
        } else if testing_disableAutoState {
            render()
        } else if conversationId != nil {
            loadConversation()
        } else {
            render()
        }
    }

    /// Test seam: show fixed turns without networking.
    func testing_show(turns: [Turn], conversationId: String? = nil, loadState: LoadState = .ready) {
        loadViewIfNeeded()
        self.turns = turns
        self.conversationId = conversationId
        self.loadState = loadState
        initialQuestion = nil
        render()
    }

    override func submit(_ question: String) {
        guard NativeAPIClient.hasBearer || testing_disableAutoState else {
            navigationController?.popToRootViewController(animated: true)
            return
        }
        KCHaptics.light()
        clearInput()
        ask(question)
    }

    // MARK: - Networking

    private func loadConversation() {
        guard let id = conversationId else { return }
        loadState = .loading
        render()
        task?.cancel()
        task = Task { @MainActor [weak self] in
            do {
                let dto = try await NativeAPIClient.fetchFundamentosConversation(id: id)
                guard let self, !Task.isCancelled else { return }
                self.turns = dto.turns.map { Turn(question: $0.question, state: .answer($0.response)) }
                self.loadState = .ready
                self.render()
                self.scrollToLatestQuestion(animated: false)
            } catch NativeAPIClient.APIError.unauthorized {
                self?.navigationController?.popToRootViewController(animated: true)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.loadState = .failed
                self.render()
            }
        }
    }

    func ask(_ question: String, replacingLast: Bool = false) {
        if replacingLast, !turns.isEmpty {
            turns[turns.count - 1] = Turn(question: question, state: .loading)
        } else {
            turns.append(Turn(question: question, state: .loading))
        }
        render()
        scrollToLatestQuestion(animated: true)
        guard !testing_disableAutoState else { return }
        task?.cancel()
        task = Task { @MainActor [weak self] in
            await self?.send(question, allowRestart: true)
        }
    }

    private func send(_ question: String, allowRestart: Bool) async {
        do {
            let result = try await NativeAPIClient.askFundamentosStreaming(
                question: question,
                conversationId: conversationId,
                onProvisional: { [weak self] text in self?.showProvisional(text) },
                onReset: { [weak self] in self?.clearProvisional() }
            )
            guard !Task.isCancelled else { return }
            switch result {
            case .answer(let dto):
                if let id = dto.conversationId { conversationId = id }
                finishLast(.answer(dto))
                NotificationCenter.default.post(name: .fundamentosHistoryDidChange, object: nil)
            case .limitReached(let limit, _):
                finishLast(.limitReached(limit: limit))
            }
        } catch NativeAPIClient.APIError.unauthorized {
            navigationController?.popToRootViewController(animated: true)
        } catch NativeAPIClient.APIError.http(404, _) where allowRestart && conversationId != nil {
            // Conversation deleted elsewhere: continue as a new conversation.
            conversationId = nil
            await send(question, allowRestart: false)
        } catch {
            guard !Task.isCancelled else { return }
            finishLast(.failed)
        }
    }

    private func finishLast(_ state: TurnState) {
        guard !turns.isEmpty else { return }
        turns[turns.count - 1].state = state
        render()
        scrollToLatestQuestion(animated: true)
    }

    /// Provisional streamed text: patch the visible label in place when it is
    /// already on screen (a full render per delta would be wasteful); the first
    /// delta and any state change go through render().
    private func showProvisional(_ text: String) {
        guard !turns.isEmpty, !Task.isCancelled else { return }
        var wasStreaming = false
        if case .streaming(_) = turns[turns.count - 1].state { wasStreaming = true }
        turns[turns.count - 1].state = .streaming(text)
        if wasStreaming, let streamingLabel = findStreamingLabel() {
            streamingLabel.text = text
        } else {
            render()
        }
    }

    /// A server retry is replacing the answer: back to the loading row.
    private func clearProvisional() {
        guard !turns.isEmpty, !Task.isCancelled else { return }
        turns[turns.count - 1].state = .loading
        render()
    }

    private func findStreamingLabel() -> UILabel? {
        func search(_ view: UIView) -> UILabel? {
            if let found = view as? UILabel, found.accessibilityIdentifier == "fundamentos.streaming" { return found }
            for sub in view.subviews {
                if let found = search(sub) { return found }
            }
            return nil
        }
        return search(contentStack)
    }

    private func makeStreamingView(_ text: String) -> UIView {
        let card = makeCard()
        let body = label(text, font: KCDesign.body())
        body.accessibilityIdentifier = "fundamentos.streaming"
        pin(body, in: card)
        return card
    }

    // MARK: - Rendering

    func render() {
        guard isViewLoaded else { return }
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        questionViews = []
        switch loadState {
        case .loading:
            contentStack.addArrangedSubview(makeStatusRow(FundamentosL10n.s("Abrindo a conversa…")))
        case .failed:
            contentStack.addArrangedSubview(makeNoticeCard(
                symbol: "wifi.exclamationmark",
                title: FundamentosL10n.s("Não foi possível abrir a conversa"),
                message: FundamentosL10n.s("Verifique a conexão e tente de novo."),
                actionTitle: FundamentosL10n.s("Tentar de novo"),
                action: { [weak self] in self?.loadConversation() }
            ))
        case .ready:
            break
        }
        var anyAnswer = false
        for (i, turn) in turns.enumerated() {
            let bubble = makeQuestionBubble(turn.question)
            questionViews.append(bubble)
            if i > 0 { contentStack.setCustomSpacing(KCDesign.Space.lg, after: contentStack.arrangedSubviews.last!) }
            contentStack.addArrangedSubview(bubble)
            switch turn.state {
            case .loading:
                contentStack.addArrangedSubview(makeLoadingRow())
            case .streaming(let text):
                contentStack.addArrangedSubview(makeStreamingView(text))
            case .answer(let dto):
                if dto.covered {
                    anyAnswer = true
                    contentStack.addArrangedSubview(makeAnswerView(dto, index: i))
                    if !dto.lessons.isEmpty {
                        contentStack.addArrangedSubview(makeSectionLabel(FundamentosL10n.s("Fontes")))
                        for lesson in dto.lessons {
                            contentStack.addArrangedSubview(makeLessonCard(lesson, showIndex: true))
                        }
                    }
                } else {
                    // Generic, warm refusal: the question goes to the unanswered log (content gaps).
                    let message = dto.suggestions.isEmpty
                        ? FundamentosL10n.s("Sua pergunta foi registrada e será considerada para conteúdos futuros.")
                        : FundamentosL10n.s("Sua pergunta foi registrada e será considerada para conteúdos futuros. Enquanto isso, veja se algum destes temas ajuda:")
                    contentStack.addArrangedSubview(makeNoticeCard(
                        symbol: "questionmark.circle",
                        title: FundamentosL10n.s("Ainda não tenho conteúdo sobre esse assunto"),
                        message: message
                    ))
                    if !dto.suggestions.isEmpty {
                        for lesson in dto.suggestions {
                            contentStack.addArrangedSubview(makeLessonCard(lesson, showIndex: false))
                        }
                    }
                }
            case .limitReached(let limit):
                let message: String
                if let limit {
                    message = FundamentosL10n.s("Você pode fazer até \(limit) perguntas por dia. Volte amanhã para continuar.")
                } else {
                    message = FundamentosL10n.s("Volte amanhã para continuar.")
                }
                contentStack.addArrangedSubview(makeNoticeCard(
                    symbol: "hourglass",
                    title: FundamentosL10n.s("Limite de hoje atingido"),
                    message: message
                ))
            case .failed:
                let isLast = i == turns.count - 1
                let question = turn.question
                var retry: (() -> Void)?
                if isLast {
                    retry = { [weak self] in self?.ask(question, replacingLast: true) }
                }
                contentStack.addArrangedSubview(makeNoticeCard(
                    symbol: "wifi.exclamationmark",
                    title: FundamentosL10n.s("Não foi possível responder agora"),
                    message: FundamentosL10n.s("Verifique a conexão e tente de novo."),
                    actionTitle: isLast ? FundamentosL10n.s("Tentar de novo") : nil,
                    action: retry
                ))
            }
        }
        if anyAnswer {
            contentStack.addArrangedSubview(makeDisclaimer())
        }
        updateSendEnabled()
    }

    private func makeStatusRow(_ text: String) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = KCDesign.Space.sm
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        row.addArrangedSubview(spinner)
        row.addArrangedSubview(label(text, font: KCDesign.body(), color: .secondaryLabel))
        row.accessibilityIdentifier = "fundamentos.conversation.loading"
        return row
    }

    /// Bring the newest question to the top so its answer reads from the start.
    func scrollToLatestQuestion(animated: Bool) {
        guard let last = questionViews.last else { return }
        view.layoutIfNeeded()
        let frame = last.convert(last.bounds, to: scrollView)
        let maxY = max(
            -scrollView.adjustedContentInset.top,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        )
        let target = min(maxY, frame.minY - KCDesign.Space.sm - scrollView.adjustedContentInset.top)
        scrollView.setContentOffset(CGPoint(x: 0, y: max(-scrollView.adjustedContentInset.top, target)), animated: animated)
    }
}

/// KA-26 — past Fundamentos conversations (newest first). Tap reopens and continues;
/// swipe deletes. Full screen like the conversation (tab bar hidden).
final class FundamentosHistoryViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let refresh = UIRefreshControl()
    private let empty = KCEmptyStateView()
    private(set) var conversations: [NativeAPIClient.FundamentosConversationSummaryDTO] = []
    private var task: Task<Void, Never>?
    private var didLoadOnce = false

    /// Test seam: skip networking (screenshots / unit tests).
    var testing_disableAutoState = false

    init() {
        super.init(nibName: nil, bundle: nil)
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }


    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = FundamentosL10n.s("Conversas")
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "fundamentos.historyList"

        tableView.translatesAutoresizingMaskIntoConstraints = false
        KCChrome.styleGroupedTable(tableView)
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(KCThemedTableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.accessibilityIdentifier = "fundamentos.history.table"
        if !testing_disableAutoState {
            refresh.addTarget(self, action: #selector(reload), for: .valueChanged)
            tableView.refreshControl = refresh
        }
        view.addSubview(tableView)

        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.isHidden = true
        view.addSubview(empty)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            empty.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            empty.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            empty.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(historyDidChange),
            name: .fundamentosHistoryDidChange,
            object: nil
        )
        if !testing_disableAutoState { reload() }
    }

    /// Test seam: show fixed rows without networking.
    func testing_show(_ items: [NativeAPIClient.FundamentosConversationSummaryDTO]) {
        loadViewIfNeeded()
        conversations = items
        didLoadOnce = true
        applyEmptyState(error: false)
        tableView.reloadData()
    }

    @objc private func historyDidChange() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.historyDidChange() }
            return
        }
        if !testing_disableAutoState, isViewLoaded { reload() }
    }

    @objc private func reload() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            do {
                let items = try await NativeAPIClient.listFundamentosConversations()
                guard let self, !Task.isCancelled else { return }
                self.conversations = items
                self.didLoadOnce = true
                self.refresh.endRefreshing()
                self.applyEmptyState(error: false)
                self.tableView.reloadData()
            } catch NativeAPIClient.APIError.unauthorized {
                self?.navigationController?.popToRootViewController(animated: true)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.didLoadOnce = true
                self.refresh.endRefreshing()
                self.applyEmptyState(error: self.conversations.isEmpty)
            }
        }
    }

    private func applyEmptyState(error: Bool) {
        if error {
            tableView.isHidden = true
            empty.show(
                symbol: "wifi.exclamationmark",
                title: FundamentosL10n.s("Não foi possível carregar as conversas"),
                message: FundamentosL10n.s("Verifique a conexão e tente de novo."),
                actionTitle: FundamentosL10n.s("Tentar de novo"),
                action: { [weak self] in self?.reload() }
            )
        } else if didLoadOnce, conversations.isEmpty {
            tableView.isHidden = true
            empty.show(
                symbol: "bubble.left.and.bubble.right",
                title: FundamentosL10n.s("Nenhuma conversa ainda"),
                message: FundamentosL10n.s("Suas perguntas ficam aqui para você retomar depois.")
            )
        } else {
            tableView.isHidden = false
            empty.hide()
        }
    }

    static func dateText(_ item: NativeAPIClient.FundamentosConversationSummaryDTO, now: Date = Date()) -> String? {
        guard let date = item.updatedDate else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = FundamentosL10n.locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    // MARK: - Table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        conversations.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        let item = conversations[indexPath.row]
        var content = UIListContentConfiguration.subtitleCell()
        content.text = item.title
        content.textProperties.numberOfLines = 2
        content.textProperties.font = KCDesign.preferred(.body, weight: .medium)
        content.secondaryText = Self.dateText(item)
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.font = KCDesign.caption()
        content.textToSecondaryTextVerticalPadding = 4
        content.image = UIImage(systemName: "bubble.left.and.text.bubble.right")
        content.imageProperties.tintColor = KCDesign.accent
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = "fundamentos.history.row.\(indexPath.row)"
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        KCHaptics.selection()
        let item = conversations[indexPath.row]
        let conversation = FundamentosConversationViewController(conversationId: item.id)
        conversation.testing_disableAutoState = testing_disableAutoState
        guard let nav = navigationController, let root = nav.viewControllers.first else { return }
        // Back from the reopened conversation returns to the Fundamentos home.
        nav.setViewControllers([root, conversation], animated: true)
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        let item = conversations[indexPath.row]
        let delete = UIContextualAction.kcIconOnly(
            style: .destructive,
            systemName: "trash",
            accessibilityLabel: FundamentosL10n.s("Apagar conversa")
        ) { [weak self] _, _, done in
            self?.delete(item, done: done)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }

    private func delete(_ item: NativeAPIClient.FundamentosConversationSummaryDTO, done: @escaping (Bool) -> Void) {
        Task { @MainActor [weak self] in
            do {
                try await NativeAPIClient.deleteFundamentosConversation(id: item.id)
                guard let self else { return done(true) }
                if let row = self.conversations.firstIndex(where: { $0.id == item.id }) {
                    self.conversations.remove(at: row)
                    self.tableView.deleteRows(at: [IndexPath(row: row, section: 0)], with: .automatic)
                }
                self.applyEmptyState(error: false)
                done(true)
            } catch {
                done(false)
            }
        }
    }
}

/// Read-only answer text. Taps on a Bible pill open the passage (same hit-test idea as the
/// note editor: the attachment glyph rect, slightly enlarged).
final class FundamentosAnswerTextView: UITextView {
    var onOpenRef: ((NoteDocumentCodec.BibleRefPayload) -> Void)?

    init() {
        super.init(frame: .zero, textContainer: nil)
        configure()
    }

    /// The lesson reader injects a container backed by the note editor's
    /// quote-chrome layout manager; pill hit-testing is shared.
    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        configure()
    }

    private func configure() {
        isEditable = false
        isSelectable = false
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        adjustsFontForContentSizeCategory = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Pill payload under `point` (text view coordinates), if any.
    func pillPayload(at point: CGPoint) -> NoteDocumentCodec.BibleRefPayload? {
        let storage = textStorage
        guard storage.length > 0 else { return nil }
        let p = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top)
        let manager = layoutManager
        let glyph = manager.glyphIndex(for: p, in: textContainer)
        let index = manager.characterIndexForGlyph(at: glyph)
        for i in max(0, index - 2)...min(storage.length - 1, index + 2) {
            guard let pill = storage.attribute(.attachment, at: i, effectiveRange: nil) as? BibleRefPillAttachment else { continue }
            let g = manager.glyphIndexForCharacter(at: i)
            let rect = manager.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: textContainer)
            if rect.insetBy(dx: -6, dy: -6).contains(p) { return pill.payload }
        }
        return nil
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        if let payload = pillPayload(at: gesture.location(in: self)) {
            onOpenRef?(payload)
        }
    }
}

/// Wraps its subviews (chips) onto as many lines as the available width needs, so nothing is
/// clipped at the trailing edge. Height follows the width via intrinsicContentSize.
final class FundamentosFlowView: UIView {
    private let spacing: CGFloat
    private var laidOutWidth: CGFloat = 0

    init(spacing: CGFloat) {
        self.spacing = spacing
        super.init(frame: .zero)
        setContentHuggingPriority(.required, for: .vertical)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func addChip(_ view: UIView) { addSubview(view) }

    private func arrange(width: CGFloat, apply: Bool) -> CGFloat {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for v in subviews {
            var size = v.intrinsicContentSize
            if size.width == UIView.noIntrinsicMetric { size = v.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) }
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            if apply { v.frame = CGRect(origin: CGPoint(x: x, y: y), size: size) }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return y + rowHeight
    }

    override var intrinsicContentSize: CGSize {
        let w = bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width - 2 * (KCDesign.Space.md + KCDesign.Space.md)
        return CGSize(width: UIView.noIntrinsicMetric, height: arrange(width: w, apply: false))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        _ = arrange(width: bounds.width, apply: true)
        // A chip that wrapped onto a new row after the first measurement grows past the height
        // Auto Layout gave this view: ask again so the credit footer reserves the full height.
        let needed = bounds.width > 0 ? arrange(width: bounds.width, apply: false) : 0
        if abs(bounds.width - laidOutWidth) > 0.5 || needed > bounds.height + 0.5 {
            laidOutWidth = bounds.width
            invalidateIntrinsicContentSize()
        }
    }
}

