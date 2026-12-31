import UIKit

// Lesson quiz (board idea #6 — pilot: Ciclo 1, pt). Card flow over the
// server-generated questions: one card per question, tap an option to lock
// it and move on; the server owns the answer key, scores the attempt and
// reveals correctness + justification in a review pass. All visuals reuse
// the Fundamentos card language (FundamentosCardControl shell +
// cycle-card content metrics) — no new style is introduced here.

typealias FundamentosQuizDTO = NativeAPIClient.FundamentosQuizDTO
typealias FundamentosQuizAttemptDTO = NativeAPIClient.FundamentosQuizAttemptDTO

/// Offline-outbox payload for a quiz attempt (NativeOutbox job type quizAttempt).
struct FundamentosQuizAttemptJob: Codable, Equatable {
    var lessonKey: String
    var answers: [Int?]
    var locale: String
}

// MARK: - Quiz cache (memory + disk, same pattern as the catalog store)

@MainActor
enum FundamentosQuizStore {
    private static var memory: [String: FundamentosQuizDTO] = [:]

    private static func key(lessonKey: String, locale: String) -> String { "\(lessonKey):\(locale)" }

    static func fileURL(lessonKey: String, locale: String) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("fundamentos-quiz-\(lessonKey)-\(locale)-v1.json")
    }

    static func cached(lessonKey: String, locale: String = AppLocale.apiCode) -> FundamentosQuizDTO? {
        if let hit = memory[key(lessonKey: lessonKey, locale: locale)] { return hit }
        guard let url = fileURL(lessonKey: lessonKey, locale: locale),
              let data = try? Data(contentsOf: url),
              let dto = try? NativeAPIClient.decodeFundamentosQuiz(data: data)
        else { return nil }
        memory[key(lessonKey: lessonKey, locale: locale)] = dto
        return dto
    }

    static func store(_ dto: FundamentosQuizDTO) {
        memory[key(lessonKey: dto.lessonKey, locale: dto.locale)] = dto
        guard let url = fileURL(lessonKey: dto.lessonKey, locale: dto.locale),
              let data = try? JSONEncoder().encode(dto)
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func refresh(lessonKey: String, locale: String = AppLocale.apiCode) async throws -> FundamentosQuizDTO {
        let dto = try await NativeAPIClient.fetchFundamentosQuiz(lessonKey: lessonKey, locale: locale)
        store(dto)
        return dto
    }

    /// Test seam: forget the in-memory copies (disk files are left alone).
    static func testing_resetMemory() { memory.removeAll() }
}

// MARK: - Option content (cycle-row metrics inside the card shell)

/// One answer option: letter badge in the accent well + text. State colors
/// live on this content view (the card shell owns its own highlight).
final class FundamentosQuizOptionView: UIView {
    private let textLabel = UILabel()

    init(letter: String, text: String) {
        super.init(frame: .zero)
        let badge = UILabel()
        badge.text = letter
        badge.font = KCDesign.preferred(.subheadline, weight: .bold)
        badge.adjustsFontForContentSizeCategory = true
        badge.textColor = KCDesign.accent
        badge.textAlignment = .center
        badge.backgroundColor = KCDesign.accentSoft
        badge.layer.cornerRadius = 16
        badge.layer.masksToBounds = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 32),
            badge.heightAnchor.constraint(equalToConstant: 32),
        ])

        textLabel.text = text
        textLabel.font = KCDesign.body()
        textLabel.adjustsFontForContentSizeCategory = true
        textLabel.textColor = .label
        textLabel.numberOfLines = 0

        let row = UIStackView(arrangedSubviews: [badge, textLabel])
        row.axis = .horizontal
        row.spacing = KCDesign.Space.sm
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
        accessibilitySummary = "\(letter). \(text)"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private(set) var accessibilitySummary = ""

    func applyState(_ state: FundamentosQuizOptionState) {
        switch state {
        case .plain:
            backgroundColor = .clear
        case .selected:
            backgroundColor = KCDesign.accentSoft
        case .correct:
            backgroundColor = UIColor.systemGreen.withAlphaComponent(0.16)
        case .wrongPick:
            backgroundColor = KCDesign.danger.withAlphaComponent(0.14)
        case .dimmed:
            backgroundColor = .clear
            textLabel.textColor = .secondaryLabel
        }
    }
}

enum FundamentosQuizOptionState {
    case plain, selected, correct, wrongPick, dimmed
}

// MARK: - Quiz screen

final class FundamentosQuizViewController: UIViewController {
    let lesson: FundamentosLesson
    var testing_disableAutoState = false

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var quiz: FundamentosQuizDTO?
    private var current = 0
    private var answers: [Int?] = []
    private var attempt: FundamentosQuizAttemptDTO?
    private var optionCards: [FundamentosCardControl] = []
    private var optionViews: [FundamentosQuizOptionView] = []

    init(lesson: FundamentosLesson) {
        self.lesson = lesson
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = FundamentosL10n.s("Quiz da lição")
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "fundamentos.quiz"

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        KCChrome.styleScrollSurface(scrollView)
        view.addSubview(scrollView)
        stack.axis = .vertical
        stack.spacing = KCDesign.Space.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: KCDesign.Space.sm, leading: KCDesign.Space.md, bottom: KCDesign.Space.xl, trailing: KCDesign.Space.md
        )
        scrollView.addSubview(stack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])

        if let cached = FundamentosQuizStore.cached(lessonKey: lesson.lessonKey) {
            show(quiz: cached)
        } else {
            renderLoading()
            if !testing_disableAutoState { load() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        FundamentosNavBar.settleInlineBarAfterTransition(for: self)
    }

    /// Test seam: render a quiz without any network.
    func testing_show(quiz: FundamentosQuizDTO) {
        loadViewIfNeeded()
        show(quiz: quiz)
    }

    // MARK: Loading

    private func load() {
        renderLoading()
        let key = lesson.lessonKey
        Task { @MainActor [weak self] in
            do {
                let dto = try await FundamentosQuizStore.refresh(lessonKey: key)
                guard let self else { return }
                self.show(quiz: dto)
            } catch {
                guard let self else { return }
                if let cached = FundamentosQuizStore.cached(lessonKey: key) {
                    self.show(quiz: cached)
                } else {
                    self.renderFailed()
                }
            }
        }
    }

    private func show(quiz: FundamentosQuizDTO) {
        self.quiz = quiz
        answers = Array(repeating: nil, count: quiz.questions.count)
        current = 0
        attempt = nil
        renderCard()
    }

    // MARK: Rendering helpers

    private func clearStack() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        optionCards = []
        optionViews = []
    }

    private func label(_ text: String, font: UIFont, color: UIColor = .label) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = font
        l.textColor = color
        l.numberOfLines = 0
        l.adjustsFontForContentSizeCategory = true
        return l
    }

    private func makeAction(
        title: String,
        subtitle: String? = nil,
        symbol: String? = nil,
        prominent: Bool = false,
        id: String,
        action: @escaping () -> Void
    ) -> UIButton {
        var config = prominent ? KCButtonStyle.prominentConfiguration() : KCButtonStyle.glassConfiguration()
        config.title = title
        config.subtitle = subtitle
        if let symbol { config.image = UIImage(systemName: symbol) }
        config.imagePadding = KCDesign.Space.sm
        config.imagePlacement = .leading
        config.titleAlignment = .leading
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.preferred(.body, weight: .semibold)
            return out
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = id
        return button
    }

    private func progressHeader(index: Int, total: Int) -> UIView {
        let text = label(
            FundamentosL10n.s("Carta \(index + 1) de \(total)").uppercased(with: FundamentosL10n.locale),
            font: KCDesign.sectionHeader(),
            color: .secondaryLabel
        )
        text.accessibilityIdentifier = "fundamentos.quiz.progress"
        let bar = UIProgressView(progressViewStyle: .default)
        bar.progress = total > 0 ? Float(index) / Float(total) : 0
        bar.progressTintColor = KCDesign.accent
        bar.trackTintColor = KCDesign.accentSoft
        let group = UIStackView(arrangedSubviews: [text, bar])
        group.axis = .vertical
        group.spacing = KCDesign.Space.xs
        return group
    }

    /// Reference pill: short reference only ("Mt 28:18-20") — the app never
    /// shows Bible text; the pill is the same accent chip language as the
    /// rest of Fundamentos.
    private func refPill(_ ref: String) -> UIView {
        let text = UILabel()
        text.text = ref
        text.font = KCDesign.preferred(.caption1, weight: .semibold)
        text.adjustsFontForContentSizeCategory = true
        text.textColor = KCDesign.accent
        let pill = UIView()
        pill.backgroundColor = KCDesign.accentSoft
        pill.layer.cornerRadius = KCDesign.Radius.pill
        pill.layer.cornerCurve = .continuous
        text.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(text)
        NSLayoutConstraint.activate([
            text.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
            text.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 10),
            text.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -10),
            text.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
        ])
        pill.accessibilityIdentifier = "fundamentos.quiz.ref"
        let row = UIStackView(arrangedSubviews: [pill])
        row.axis = .horizontal
        row.alignment = .leading
        return row
    }

    private func questionCard(prompt: String, ref: String?) -> UIView {
        let card = UIView()
        card.backgroundColor = KCDesign.surface
        card.layer.cornerRadius = KCDesign.Radius.lg
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        let promptLabel = label(prompt, font: KCDesign.preferred(.body, weight: .semibold))
        promptLabel.accessibilityIdentifier = "fundamentos.quiz.prompt"
        var rows: [UIView] = [promptLabel]
        if let ref, !ref.isEmpty { rows.append(refPill(ref)) }
        let inner = UIStackView(arrangedSubviews: rows)
        inner.axis = .vertical
        inner.spacing = KCDesign.Space.sm
        inner.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            inner.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            inner.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            inner.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -14),
        ])
        return card
    }

    // MARK: States

    private func renderLoading() {
        clearStack()
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = KCDesign.accent
        spinner.startAnimating()
        spinner.accessibilityIdentifier = "fundamentos.quiz.loading"
        stack.addArrangedSubview(spinner)
        stack.setCustomSpacing(KCDesign.Space.xl, after: spinner)
    }

    private func renderFailed() {
        clearStack()
        let message = label(FundamentosL10n.s("O quiz desta lição ainda não está disponível."), font: KCDesign.body(), color: .secondaryLabel)
        message.accessibilityIdentifier = "fundamentos.quiz.unavailable"
        stack.addArrangedSubview(message)
        stack.addArrangedSubview(makeAction(
            title: FundamentosL10n.s("Tente novamente"),
            symbol: "arrow.clockwise",
            id: "fundamentos.quiz.retry"
        ) { [weak self] in self?.load() })
    }

    private func renderCard() {
        guard let quiz, quiz.questions.indices.contains(current) else { return }
        clearStack()
        let q = quiz.questions[current]
        stack.addArrangedSubview(progressHeader(index: current, total: quiz.questions.count))
        stack.addArrangedSubview(questionCard(prompt: q.prompt, ref: q.ref))
        let letters = ["A", "B", "C", "D"]
        for (index, option) in q.options.enumerated() {
            let content = FundamentosQuizOptionView(letter: letters[index], text: option)
            let card = FundamentosCardControl(content: content) { [weak self] in
                self?.choose(index)
            }
            card.accessibilityLabel = content.accessibilitySummary
            card.accessibilityIdentifier = "fundamentos.quiz.option.\(index)"
            optionCards.append(card)
            optionViews.append(content)
            stack.addArrangedSubview(card)
        }
    }

    private func choose(_ index: Int) {
        guard let quiz else { return }
        answers[current] = index
        optionViews[index].applyState(.selected)
        KCHaptics.selection()
        if current + 1 < quiz.questions.count {
            current += 1
            renderCard()
        } else {
            submit()
        }
    }

    // MARK: Submission

    private func submit() {
        guard let quiz else { return }
        clearStack()
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = KCDesign.accent
        spinner.startAnimating()
        stack.addArrangedSubview(spinner)
        let sending = label(FundamentosL10n.s("Enviando suas respostas…"), font: KCDesign.body(), color: .secondaryLabel)
        stack.addArrangedSubview(sending)
        let snapshot = answers
        let key = lesson.lessonKey
        Task { @MainActor [weak self] in
            do {
                let result = try await NativeAPIClient.submitFundamentosQuizAttempt(lessonKey: key, answers: snapshot)
                guard let self else { return }
                self.attempt = result
                self.renderResult()
            } catch {
                guard let self else { return }
                // Offline (or server unreachable): keep the attempt in the
                // outbox — it syncs by itself when the connection returns.
                NativeOutbox.enqueueQuizAttempt(FundamentosQuizAttemptJob(
                    lessonKey: key,
                    answers: snapshot,
                    locale: quiz.locale
                ))
                Task { await NativeOutbox.flushIfPossible() }
                self.renderPendingSync()
            }
        }
    }

    private func renderPendingSync() {
        clearStack()
        let title = label(FundamentosL10n.s("Tentativa registrada"), font: KCDesign.preferred(.title2, weight: .bold))
        title.accessibilityIdentifier = "fundamentos.quiz.pending"
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(label(
            FundamentosL10n.s("Sem conexão: sua tentativa foi salva neste aparelho e será enviada quando a conexão voltar."),
            font: KCDesign.body(),
            color: .secondaryLabel
        ))
        stack.addArrangedSubview(makeAction(
            title: FundamentosL10n.s("Voltar à lição"),
            prominent: true,
            id: "fundamentos.quiz.back"
        ) { [weak self] in self?.navigationController?.popViewController(animated: true) })
    }

    private func renderResult() {
        guard let quiz, let attempt else { return }
        clearStack()
        let total = quiz.questions.count
        let symbol = UIImageView(image: UIImage(systemName: attempt.completed ? "checkmark.seal.fill" : "arrow.counterclockwise.circle.fill"))
        symbol.tintColor = attempt.completed ? KCDesign.accent : .secondaryLabel
        symbol.contentMode = .scaleAspectFit
        symbol.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            symbol.widthAnchor.constraint(equalToConstant: 44),
            symbol.heightAnchor.constraint(equalToConstant: 44),
        ])
        let symbolRow = UIStackView(arrangedSubviews: [symbol])
        symbolRow.alignment = .center
        stack.addArrangedSubview(symbolRow)

        let headline = label(
            attempt.completed ? FundamentosL10n.s("Lição concluída!") : FundamentosL10n.s("Ainda não foi desta vez"),
            font: KCDesign.preferred(.title2, weight: .bold)
        )
        headline.textAlignment = .center
        headline.accessibilityIdentifier = "fundamentos.quiz.result"
        stack.addArrangedSubview(headline)

        let score = label(
            FundamentosL10n.s("Você acertou \(attempt.correctCount) de \(total)"),
            font: KCDesign.preferred(.body, weight: .semibold),
            color: .secondaryLabel
        )
        score.textAlignment = .center
        stack.addArrangedSubview(score)
        let points = label(
            FundamentosL10n.s("Você ganhou \(attempt.points) pontos"),
            font: KCDesign.body(),
            color: .secondaryLabel
        )
        points.textAlignment = .center
        stack.addArrangedSubview(points)
        if !attempt.completed {
            let hint = label(
                FundamentosL10n.s("Releia a lição e tente de novo — concluir é acertar pelo menos 9 de 12."),
                font: KCDesign.caption(),
                color: .secondaryLabel
            )
            hint.textAlignment = .center
            stack.addArrangedSubview(hint)
        }
        stack.addArrangedSubview(makeAction(
            title: FundamentosL10n.s("Revisar respostas"),
            symbol: "rectangle.stack",
            prominent: true,
            id: "fundamentos.quiz.review"
        ) { [weak self] in
            self?.current = 0
            self?.renderReview()
        })
        stack.addArrangedSubview(makeAction(
            title: FundamentosL10n.s("Refazer o quiz"),
            subtitle: FundamentosL10n.s("Refazer vale metade dos pontos."),
            symbol: "arrow.clockwise",
            id: "fundamentos.quiz.retake"
        ) { [weak self] in self?.show(quiz: quiz) })
        stack.addArrangedSubview(makeAction(
            title: FundamentosL10n.s("Voltar à lição"),
            id: "fundamentos.quiz.back"
        ) { [weak self] in self?.navigationController?.popViewController(animated: true) })
    }

    // MARK: Review (the reveal: correctness + justification per card)

    private func renderReview() {
        guard let quiz, let attempt, quiz.questions.indices.contains(current) else { return }
        clearStack()
        let q = quiz.questions[current]
        let reveal = attempt.perQuestion[current]
        stack.addArrangedSubview(progressHeader(index: current, total: quiz.questions.count))
        let verdict = label(
            reveal.correct ? FundamentosL10n.s("Resposta certa!") : FundamentosL10n.s("Não foi desta vez."),
            font: KCDesign.preferred(.headline, weight: .bold),
            color: reveal.correct ? KCDesign.accent : KCDesign.danger
        )
        verdict.accessibilityIdentifier = "fundamentos.quiz.verdict"
        stack.addArrangedSubview(verdict)
        stack.addArrangedSubview(questionCard(prompt: q.prompt, ref: q.ref))
        let letters = ["A", "B", "C", "D"]
        for (index, option) in q.options.enumerated() {
            let content = FundamentosQuizOptionView(letter: letters[index], text: option)
            if index == reveal.correctIndex {
                content.applyState(.correct)
            } else if answers[current] == index {
                content.applyState(.wrongPick)
            } else {
                content.applyState(.dimmed)
            }
            let card = FundamentosCardControl(content: content) {}
            card.isEnabled = false
            card.accessibilityLabel = content.accessibilitySummary
            card.accessibilityIdentifier = "fundamentos.quiz.option.\(index)"
            optionCards.append(card)
            optionViews.append(content)
            stack.addArrangedSubview(card)
        }
        let justification = label(reveal.justification, font: KCDesign.body(), color: .secondaryLabel)
        justification.accessibilityIdentifier = "fundamentos.quiz.justification"
        stack.addArrangedSubview(justification)
        let isLast = current + 1 >= quiz.questions.count
        stack.addArrangedSubview(makeAction(
            title: isLast ? FundamentosL10n.s("Ver resultado") : FundamentosL10n.s("Próxima carta"),
            symbol: isLast ? "checkmark" : "arrow.right",
            prominent: true,
            id: "fundamentos.quiz.next"
        ) { [weak self] in
            guard let self else { return }
            if isLast {
                self.renderResult()
            } else {
                self.current += 1
                self.renderReview()
            }
        })
    }
}
