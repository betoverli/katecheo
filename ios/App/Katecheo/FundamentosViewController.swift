import UIKit

/// Strings for the Fundamentos tab. `bundle` is swappable so screenshot tests can render en/es.
enum FundamentosL10n {
    static var bundle: Bundle = .main

    static func s(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: bundle)
    }
}

/// KA-25 — "Fundamentos": questions answered only from the Fundamentos project's lessons
/// (PDFs, edited videos and lives), with sources grouped per lesson and tappable Bible refs.
final class FundamentosViewController: UIViewController, UITextViewDelegate {
    enum State: Equatable {
        case idle
        case signedOut
        case loading(question: String)
        case answer(question: String, NativeAPIClient.FundamentosAnswerDTO)
        case limitReached(question: String, limit: Int?)
        case failed(question: String)
    }

    static let channelURL = URL(string: "https://www.youtube.com/@fundamentosme")!
    static let siteURL = URL(string: "https://www.fundamentos.me")!

    private(set) var state: State = .idle
    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let empty = KCEmptyStateView()
    private let inputBar = UIVisualEffectView(effect: nil)
    private let inputField = UITextView()
    private let placeholderLabel = UILabel()
    private let sendButton = UIButton(type: .system)
    private var inputHeight: NSLayoutConstraint?
    private var answerTextView: UITextView?
    private var answerRefs: [NativeAPIClient.FundamentosBibleRefDTO] = []
    private var task: Task<Void, Never>?

    /// Test seam: skip network + session checks (screenshots / unit tests).
    var testing_disableAutoState = false

    private let examples: [String.LocalizationValue] = [
        "O que é a graça de Deus?",
        "Como devo orar?",
        "O que é o batismo?",
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = FundamentosL10n.s("Fundamentos")
        navigationItem.largeTitleDisplayMode = .always
        navigationController?.navigationBar.prefersLargeTitles = true
        view.accessibilityIdentifier = "fundamentos.screen"

        buildScroll()
        buildInputBar()
        buildEmpty()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionDidChange),
            name: .nativeSessionDidChange,
            object: nil
        )
        if !testing_disableAutoState {
            apply(NativeAPIClient.hasBearer ? .idle : .signedOut)
        } else {
            apply(state)
        }
    }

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

    private func buildScroll() {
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

    private func buildInputBar() {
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

    private func buildEmpty() {
        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.isHidden = true
        view.addSubview(empty)
        NSLayoutConstraint.activate([
            empty.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            empty.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            empty.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            empty.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    // MARK: - State

    func apply(_ newState: State) {
        state = newState
        guard isViewLoaded else { return }
        contentStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        answerTextView = nil
        answerRefs = []

        if case .signedOut = newState {
            scrollView.isHidden = true
            inputBar.isHidden = true
            empty.show(
                symbol: "lock",
                title: FundamentosL10n.s("Entre para perguntar"),
                message: FundamentosL10n.s("As respostas do Fundamentos ficam disponíveis para quem tem conta no Katecheo."),
                actionTitle: FundamentosL10n.s("Entrar"),
                action: { [weak self] in self?.presentSignIn() }
            )
            return
        }
        empty.hide()
        scrollView.isHidden = false
        inputBar.isHidden = false

        switch newState {
        case .idle, .signedOut:
            contentStack.addArrangedSubview(makeIntroCard())
        case .loading(let question):
            contentStack.addArrangedSubview(makeQuestionBubble(question))
            contentStack.addArrangedSubview(makeLoadingRow())
        case .answer(let question, let dto):
            contentStack.addArrangedSubview(makeQuestionBubble(question))
            if dto.covered {
                contentStack.addArrangedSubview(makeAnswerView(dto))
                if !dto.lessons.isEmpty {
                    contentStack.addArrangedSubview(makeSectionLabel(FundamentosL10n.s("Fontes")))
                    for lesson in dto.lessons {
                        contentStack.addArrangedSubview(makeLessonCard(lesson, showIndex: true))
                    }
                }
                contentStack.addArrangedSubview(makeDisclaimer())
            } else {
                contentStack.addArrangedSubview(makeNoticeCard(
                    symbol: "questionmark.circle",
                    title: FundamentosL10n.s("Não encontrei isso no Fundamentos"),
                    message: FundamentosL10n.s("Só respondo com base nas apostilas do projeto Fundamentos. Tente perguntar de outro jeito.")
                ))
                if !dto.suggestions.isEmpty {
                    contentStack.addArrangedSubview(makeSectionLabel(FundamentosL10n.s("Lições próximas")))
                    for lesson in dto.suggestions {
                        contentStack.addArrangedSubview(makeLessonCard(lesson, showIndex: false))
                    }
                }
            }
        case .limitReached(let question, let limit):
            contentStack.addArrangedSubview(makeQuestionBubble(question))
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
        case .failed(let question):
            contentStack.addArrangedSubview(makeQuestionBubble(question))
            contentStack.addArrangedSubview(makeNoticeCard(
                symbol: "wifi.exclamationmark",
                title: FundamentosL10n.s("Não foi possível responder agora"),
                message: FundamentosL10n.s("Verifique a conexão e tente de novo."),
                actionTitle: FundamentosL10n.s("Tentar de novo"),
                action: { [weak self] in self?.ask(question) }
            ))
        }
        contentStack.addArrangedSubview(makeCredit())
        let busy: Bool
        if case .loading = newState { busy = true } else { busy = false }
        inputField.isEditable = !busy
        updateSendEnabled()
    }

    @objc private func sessionDidChange() {
        // The session notification can be posted from a background task (e.g. a 401 in a fetch).
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.sessionDidChange() }
            return
        }
        if !NativeAPIClient.hasBearer {
            task?.cancel()
            apply(.signedOut)
        } else if case .signedOut = state {
            apply(.idle)
        }
    }

    // MARK: - Actions

    @objc private func sendTapped() {
        let question = inputField.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard question.count >= 3 else { return }
        ask(question)
    }

    func ask(_ question: String) {
        guard NativeAPIClient.hasBearer else {
            apply(.signedOut)
            return
        }
        KCHaptics.light()
        inputField.text = ""
        textViewDidChange(inputField)
        inputField.resignFirstResponder()
        apply(.loading(question: question))
        task?.cancel()
        task = Task { @MainActor [weak self] in
            do {
                let result = try await NativeAPIClient.askFundamentos(question: question)
                guard let self, !Task.isCancelled else { return }
                switch result {
                case .answer(let dto):
                    self.apply(.answer(question: question, dto))
                case .limitReached(let limit, _):
                    self.apply(.limitReached(question: question, limit: limit))
                }
            } catch NativeAPIClient.APIError.unauthorized {
                self?.apply(.signedOut)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.apply(.failed(question: question))
            }
        }
    }

    private func presentSignIn() {
        let signIn = NativeSignInViewController()
        signIn.onSignedIn = { [weak self] in
            NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
            self?.apply(.idle)
        }
        let nav = UINavigationController(rootViewController: signIn)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func open(_ url: URL) {
        KCHaptics.selection()
        UIApplication.shared.open(url)
    }

    func openBibleRef(_ ref: NativeAPIClient.FundamentosBibleRefDTO) {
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

    private func updateSendEnabled() {
        let busy: Bool
        if case .loading = state { busy = true } else { busy = false }
        sendButton.isEnabled = !busy && inputField.text.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
    }

    // MARK: - Builders

    private func makeCard() -> UIView {
        let card = UIView()
        card.backgroundColor = KCDesign.surface
        card.layer.cornerRadius = KCDesign.Radius.lg
        card.layer.cornerCurve = .continuous
        KCDesign.applyCardShadow(to: card.layer)
        return card
    }

    private func pin(_ inner: UIView, in card: UIView, inset: CGFloat = KCDesign.Space.md) {
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: inset),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: inset),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -inset),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -inset),
        ])
    }

    private func label(_ text: String, font: UIFont, color: UIColor = .label, lines: Int = 0) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = font
        l.textColor = color
        l.numberOfLines = lines
        l.adjustsFontForContentSizeCategory = true
        return l
    }

    private func makeIntroCard() -> UIView {
        let card = makeCard()
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = KCDesign.Space.sm
        stack.alignment = .leading

        let icon = UIImageView(image: UIImage(systemName: "text.book.closed"))
        icon.tintColor = KCDesign.accent
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .title2)
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(label(FundamentosL10n.s("Pergunte ao Fundamentos"), font: KCDesign.headline()))
        stack.addArrangedSubview(label(
            FundamentosL10n.s("Respondo só com o conteúdo das apostilas do projeto Fundamentos e mostro a página de onde veio cada parte."),
            font: KCDesign.body(),
            color: .secondaryLabel
        ))
        stack.setCustomSpacing(KCDesign.Space.md, after: stack.arrangedSubviews.last!)
        for (i, example) in examples.enumerated() {
            let text = FundamentosL10n.s(example)
            var config = KCButtonStyle.glassConfiguration()
            config.title = text
            config.image = UIImage(systemName: "sparkle.magnifyingglass")
            config.imagePadding = KCDesign.Space.xs
            config.cornerStyle = .capsule
            config.titleLineBreakMode = .byWordWrapping
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = KCDesign.preferred(.subheadline, weight: .medium)
                return out
            }
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                self?.ask(text)
            })
            button.accessibilityIdentifier = "fundamentos.example.\(i)"
            button.contentHorizontalAlignment = .leading
            stack.addArrangedSubview(button)
        }
        pin(stack, in: card)
        return card
    }

    private func makeQuestionBubble(_ question: String) -> UIView {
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

    private func makeLoadingRow() -> UIView {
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

    private func makeSectionLabel(_ text: String) -> UIView {
        let l = label(text.uppercased(with: Locale.current), font: KCDesign.sectionHeader(), color: .secondaryLabel)
        l.accessibilityTraits = .header
        return l
    }

    /// Answer text with per-lesson markers [1] and tappable Bible references.
    static func attributedAnswer(_ dto: NativeAPIClient.FundamentosAnswerDTO) -> NSAttributedString {
        let body = KCDesign.body()
        let out = NSMutableAttributedString(string: dto.answer, attributes: [
            .font: body,
            .foregroundColor: UIColor.label,
        ])
        let ns = dto.answer as NSString
        if let regex = try? NSRegularExpression(pattern: "\\[\\d+(?:,\\s*\\d+)*\\]") {
            for match in regex.matches(in: dto.answer, range: NSRange(location: 0, length: ns.length)) {
                out.addAttributes([
                    .font: KCDesign.preferred(.caption1, weight: .semibold),
                    .foregroundColor: KCDesign.accent,
                    .baselineOffset: 4,
                ], range: match.range)
            }
        }
        for ref in dto.bibleRefs {
            let range = NSRange(location: ref.start, length: ref.length)
            guard range.location >= 0, NSMaxRange(range) <= ns.length else { continue }
            out.addAttributes([
                .foregroundColor: KCDesign.accent,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
                .font: KCDesign.preferred(.body, weight: .semibold),
            ], range: range)
        }
        return out
    }

    private func makeAnswerView(_ dto: NativeAPIClient.FundamentosAnswerDTO) -> UIView {
        let card = makeCard()
        let text = UITextView()
        text.isEditable = false
        text.isSelectable = true
        text.isScrollEnabled = false
        text.backgroundColor = .clear
        text.textContainerInset = .zero
        text.textContainer.lineFragmentPadding = 0
        text.adjustsFontForContentSizeCategory = true
        text.attributedText = Self.attributedAnswer(dto)
        text.accessibilityIdentifier = "fundamentos.answer"
        let tap = UITapGestureRecognizer(target: self, action: #selector(answerTapped(_:)))
        text.addGestureRecognizer(tap)
        answerTextView = text
        answerRefs = dto.bibleRefs
        text.accessibilityCustomActions = dto.bibleRefs.map { ref in
            UIAccessibilityCustomAction(name: FundamentosL10n.s("Abrir \(ref.text)")) { [weak self] _ in
                self?.openBibleRef(ref)
                return true
            }
        }
        pin(text, in: card)
        return card
    }

    @objc private func answerTapped(_ gesture: UITapGestureRecognizer) {
        guard let text = answerTextView else { return }
        var point = gesture.location(in: text)
        point.x -= text.textContainerInset.left
        point.y -= text.textContainerInset.top
        let manager = text.layoutManager
        let glyph = manager.glyphIndex(for: point, in: text.textContainer)
        let rect = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: text.textContainer)
        guard rect.insetBy(dx: -4, dy: -4).contains(point) else { return }
        let index = manager.characterIndexForGlyph(at: glyph)
        if let ref = answerRefs.first(where: { index >= $0.start && index < $0.start + $0.length }) {
            openBibleRef(ref)
        }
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

    private func makeChip(title: String, symbol: String, url: URL, id: String) -> UIButton {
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

    private func makeLessonCard(_ lesson: NativeAPIClient.FundamentosLessonDTO, showIndex: Bool) -> UIView {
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

    private func makeNoticeCard(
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

    private func makeDisclaimer() -> UIView {
        label(
            FundamentosL10n.s("Respostas geradas por IA. Confira sempre as fontes."),
            font: KCDesign.caption(),
            color: .secondaryLabel
        )
    }

    private func makeCredit() -> UIView {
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
