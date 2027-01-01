import UIKit

/// Amigos → tap friend: read-only public profile (photo/initials, name, @handle) + ⋯ menu.
final class PublicProfileViewController: UIViewController {
    private var person: NativeAPIClient.LinkPersonDTO
    private var friendshipStatus: String
    private var quizBadges: [NativeAPIClient.PublicBadgeDTO]
    private var quizPoints: Int
    private let onRelationshipChanged: (() -> Void)?

    private let avatarView = KCAvatarView()
    private let nameLabel = UILabel()
    private let handleLabel = UILabel()
    private let stack = UIStackView()
    private let shelfStack = UIStackView()
    private var moreButton: UIBarButtonItem!
    private var loading = false

    init(
        person: NativeAPIClient.LinkPersonDTO,
        friendshipStatus: String = "accepted",
        quizBadges: [NativeAPIClient.PublicBadgeDTO] = [],
        quizPoints: Int = 0,
        onRelationshipChanged: (() -> Void)? = nil
    ) {
        self.person = person
        self.friendshipStatus = friendshipStatus
        self.quizBadges = quizBadges
        self.quizPoints = quizPoints
        self.onRelationshipChanged = onRelationshipChanged
        super.init(nibName: nil, bundle: nil)
    }

    convenience init(
        profile: NativeAPIClient.PublicProfileDTO,
        onRelationshipChanged: (() -> Void)? = nil
    ) {
        self.init(
            person: profile.asPerson,
            friendshipStatus: profile.status,
            quizBadges: profile.quizBadges,
            quizPoints: profile.quizPoints,
            onRelationshipChanged: onRelationshipChanged
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = String(localized: "Perfil")
        navigationItem.largeTitleDisplayMode = .never
        if let nav = navigationController {
            KCChrome.style(navigationController: nav)
        }

        moreButton = UIBarButtonItem(
            image: UIImage(systemName: "ellipsis.circle"),
            style: .plain,
            target: self,
            action: #selector(openMore)
        )
        moreButton.accessibilityLabel = String(localized: "Mais opções")
        navigationItem.rightBarButtonItem = moreButton

        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = KCDesign.Space.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isLayoutMarginsRelativeArrangement = true
        stack.layoutMargins = UIEdgeInsets(
            top: KCDesign.Space.xl,
            left: KCDesign.Space.lg,
            bottom: KCDesign.Space.lg,
            right: KCDesign.Space.lg
        )
        view.addSubview(stack)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatarView.widthAnchor.constraint(equalToConstant: 112),
            avatarView.heightAnchor.constraint(equalToConstant: 112),
        ])

        nameLabel.font = KCDesign.screenTitle()
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontForContentSizeCategory = true

        handleLabel.font = KCDesign.rowSubtitle()
        handleLabel.textColor = .secondaryLabel
        handleLabel.textAlignment = .center
        handleLabel.adjustsFontForContentSizeCategory = true

        stack.addArrangedSubview(avatarView)
        stack.addArrangedSubview(nameLabel)
        stack.addArrangedSubview(handleLabel)

        // Quiz badges: full-width, left-aligned block under the handle —
        // header, points total and the badge GRID (earned badges only —
        // trophy shelf). Hidden while the payload carries no EARNED badge.
        shelfStack.axis = .vertical
        shelfStack.alignment = .leading
        shelfStack.spacing = KCDesign.Space.sm
        shelfStack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(shelfStack)
        stack.setCustomSpacing(KCDesign.Space.lg, after: handleLabel)
        NSLayoutConstraint.activate([
            shelfStack.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * KCDesign.Space.lg),
        ])

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        applyPerson()
        applyBadges()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Task { await refreshFromServer() }
    }

    /// Test seam — apply fixture without network.
    func testing_apply(person: NativeAPIClient.LinkPersonDTO, status: String = "accepted") {
        self.person = person
        self.friendshipStatus = status
        applyPerson()
    }

    /// Test seam — apply a badge shelf fixture without network.
    func testing_applyBadges(_ badges: [NativeAPIClient.PublicBadgeDTO], points: Int) {
        self.quizBadges = badges
        self.quizPoints = points
        applyBadges()
    }

    /// Rebuild the badges block from the current payload: header, points
    /// box and the shared badge grid (read-only here — tapping a square
    /// shows the detail sheet without a navigation action).
    private func applyBadges() {
        shelfStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        // Trophy shelf: nothing earned → nothing to show. The whole block
        // (header, points, grid) hides, exactly like the no-badges-at-all
        // case — a shelf of locked squares is not a shelf.
        guard quizBadges.contains(where: { $0.earned }) else {
            shelfStack.isHidden = true
            return
        }
        shelfStack.isHidden = false

        let header = UILabel()
        header.text = String(localized: "Selos").uppercased(with: Locale.current)
        header.font = KCDesign.sectionHeader()
        header.adjustsFontForContentSizeCategory = true
        header.textColor = .secondaryLabel
        header.accessibilityTraits = .header
        shelfStack.addArrangedSubview(header)

        let points = QuizPointsBoxView(points: quizPoints)
        shelfStack.addArrangedSubview(points)
        NSLayoutConstraint.activate([
            points.widthAnchor.constraint(equalTo: shelfStack.widthAnchor),
        ])

        let grid = QuizBadgeGridView(badges: quizBadges) { [weak self] badge in
            guard let self else { return }
            let detail = QuizBadgeDetailViewController(badge: badge, badges: quizBadges, onOpenTarget: nil)
            KCSheetPresenter.present(detail, from: self)
        }
        shelfStack.addArrangedSubview(grid)
        NSLayoutConstraint.activate([
            grid.widthAnchor.constraint(equalTo: shelfStack.widthAnchor),
        ])
    }

    private func applyPerson() {
        let display = person.displayName.isEmpty ? String(localized: "Sem nome") : person.displayName
        nameLabel.text = display
        if person.handle.isEmpty {
            handleLabel.text = nil
            handleLabel.isHidden = true
        } else {
            handleLabel.text = "@\(person.handle)"
            handleLabel.isHidden = false
        }
        avatarView.configure(displayName: display, handle: person.handle, avatarUrl: person.avatarUrl)
    }

    private func refreshFromServer() async {
        guard NativeAPIClient.hasBearer, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let profile = try await NativeAPIClient.getPublicProfile(userId: person.userId)
            await MainActor.run {
                self.person = profile.asPerson
                self.friendshipStatus = profile.status
                self.quizBadges = profile.quizBadges
                self.quizPoints = profile.quizPoints
                self.applyPerson()
                self.applyBadges()
            }
        } catch {
            if case NativeAPIClient.APIError.http(404, _) = error {
                await MainActor.run {
                    self.presentUnavailableThenPop()
                }
            }
            // Soft-fail other errors — keep seeded friend row data on screen.
        }
    }

    private func presentUnavailableThenPop() {
        let alert = UIAlertController(
            title: String(localized: "Perfil indisponível"),
            message: String(localized: "Não é possível ver este perfil."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
            self?.navigationController?.popViewController(animated: true)
            self?.onRelationshipChanged?()
        })
        present(alert, animated: true)
    }

    @objc private func openMore() {
        let sheet = UIAlertController(title: person.displayName, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Denunciar"), style: .default) { [weak self] _ in
            guard let self else { return }
            ReportBlockSupport.presentReport(
                target: .user(userId: self.person.userId, displayName: self.person.displayName),
                from: self,
                barButtonItem: self.moreButton
            )
        })
        sheet.addAction(UIAlertAction(title: String(localized: "Bloquear"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            ReportBlockSupport.confirmBlock(
                userId: self.person.userId,
                displayName: self.person.displayName,
                from: self,
                barButtonItem: self.moreButton
            ) { [weak self] in
                guard let self else { return }
                self.onRelationshipChanged?()
                self.navigationController?.popViewController(animated: true)
            }
        })
        if friendshipStatus == "accepted" {
            sheet.addAction(UIAlertAction(title: String(localized: "Remover amigo"), style: .destructive) { [weak self] _ in
                self?.confirmRemoveFriend()
            })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
        KCConfirmation.presentActionSheet(sheet, from: self, barButtonItem: moreButton)
    }

    private func confirmRemoveFriend() {
        let sheet = UIAlertController(
            title: String(localized: "Remover amigo?"),
            message: String(localized: "Vocês deixam de ser amigos nos dois lados."),
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: String(localized: "Cancelar"), style: .cancel))
        sheet.addAction(UIAlertAction(title: String(localized: "Remover amigo"), style: .destructive) { [weak self] _ in
            Task { await self?.removeFriend() }
        })
        KCConfirmation.presentActionSheet(sheet, from: self, barButtonItem: moreButton)
    }

    private func removeFriend() async {
        let handle = person.handle
        guard !handle.isEmpty else { return }
        do {
            try await NativeAPIClient.removeLink(handle: handle)
            await MainActor.run {
                self.onRelationshipChanged?()
                self.navigationController?.popViewController(animated: true)
            }
        } catch {
            await MainActor.run {
                let alert = UIAlertController(
                    title: String(localized: "Erro"),
                    message: error.localizedDescription,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                self.present(alert, animated: true)
            }
        }
    }
}

// MARK: - Quiz badge grid (shared: public profile + own Perfil tab)

/// One badge square of the profile grid. Layout mirrors
/// FundamentosMaterialCardView metric for metric (40pt well, Radius.sm,
/// 14pt padding, Space.sm under the well) — only the fields differ: the
/// well carries the badge glyph and the text slot carries ONLY the lesson
/// number (the badge's name and story live in the detail sheet).
final class QuizBadgeCardView: UIView {
    private(set) var accessibilitySummary = ""
    private let well = UIView()
    private let number = UILabel()
    private let stack = UIStackView()

    init(badge: NativeAPIClient.PublicBadgeDTO) {
        super.init(frame: .zero)

        well.backgroundColor = badge.earned ? KCDesign.accentSoft : KCDesign.groupedBackground
        well.layer.cornerRadius = KCDesign.Radius.sm
        well.layer.cornerCurve = .continuous
        well.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(systemName: Self.glyph(for: badge)))
        icon.tintColor = badge.earned ? KCDesign.accent : KCDesign.spine
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(icon)

        number.text = Self.numberText(for: badge)
        number.font = KCDesign.preferred(.title2, weight: .bold)
        number.adjustsFontForContentSizeCategory = true
        number.textColor = .label
        number.numberOfLines = 1

        // Unearned dimming touches ONLY the content (well + glyph +
        // number): the card surface behind this view keeps full strength,
        // so locked squares don't go muddy against the screen background.
        let contentAlpha: CGFloat = badge.earned ? 1 : 0.5
        well.alpha = contentAlpha
        number.alpha = contentAlpha

        // Centered composition: well on top, number directly below, both
        // on the card's vertical axis (the tall cycle-card framing with
        // top-left content is what Beto rejected as "enquadramento feio").
        stack.addArrangedSubview(well)
        stack.addArrangedSubview(number)
        stack.axis = .vertical
        stack.spacing = 4
        stack.alignment = .center
        stack.setCustomSpacing(KCDesign.Space.sm, after: well)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 40),
            well.heightAnchor.constraint(equalToConstant: 40),
            icon.centerXAnchor.constraint(equalTo: well.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: well.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 20),
            icon.heightAnchor.constraint(equalToConstant: 20),
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -14),
        ])
        accessibilitySummary = badge.earned
            ? "\(badge.name), \(String(localized: "Conquistado"))"
            : "\(badge.name), \(String(localized: "Não conquistado"))"
    }

    // Test seams.
    var testing_wellAlpha: CGFloat { well.alpha }
    var testing_numberAlpha: CGFloat { number.alpha }
    var testing_stackAlignment: UIStackView.Alignment { stack.alignment }
    var testing_stackIsCentered: Bool {
        constraints.contains {
            $0.firstItem === stack && $0.firstAttribute == .centerX
                && $0.secondItem === self && $0.secondAttribute == .centerX
        } && constraints.contains {
            $0.firstItem === stack && $0.firstAttribute == .centerY
                && $0.secondItem === self && $0.secondAttribute == .centerY
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Lesson badges carry the rosette; the cycle badge carries the books
    /// glyph the Fundamentos cycle cards use — distinct at a glance.
    static func glyph(for badge: NativeAPIClient.PublicBadgeDTO) -> String {
        badge.lessonKey == nil ? "books.vertical.fill" : "rosette"
    }

    /// The cycle number a cycle badge belongs to, parsed from its id
    /// ("quiz_cycle_2" → 2; ids are minted by badges.ts,
    /// QUIZ_CYCLE_BADGE_BY_CYCLE). Nil for lesson badges and unknown ids.
    static func cycleNumber(for badge: NativeAPIClient.PublicBadgeDTO) -> Int? {
        guard badge.lessonKey == nil else { return nil }
        guard badge.id.hasPrefix("quiz_cycle_") else { return nil }
        return Int(badge.id.dropFirst("quiz_cycle_".count))
    }

    /// The only text in the square: the lesson number ("1"…"5"). The cycle
    /// square has no lesson number, so it carries the cycle label instead —
    /// with the badge's OWN cycle number (the Ciclo 2 badge used to render
    /// "Ciclo 1" here from a hard-coded literal).
    static func numberText(for badge: NativeAPIClient.PublicBadgeDTO) -> String {
        guard let lessonKey = badge.lessonKey else {
            if let n = cycleNumber(for: badge) {
                return String(localized: "Ciclo \(n)")
            }
            return badge.name
        }
        return String(lessonKey.drop { !$0.isNumber }.prefix { $0.isNumber || $0 == "." })
    }
}

/// Quiz points summary as a slim thin-outline box — the app's outline
/// metrics (1pt KCDesign.separator border, Radius.md corner, no fill),
/// label on the left, value on the right. Replaces the filled full-width
/// slab the points used to render as above the badge grid.
///
/// The outline is an explicit CAShapeLayer stroke of the rounded rect of
/// the view's OWN bounds — never the backing layer's border. On build 714
/// the box sat flush against the top edge of its table row and the top
/// border rendered as a straight hairline running wider than the box,
/// its top corners square while the bottom corners rounded (Beto): the
/// backing-layer border is drawn by the layer tree at the cell boundary,
/// where the table's own first-row hairline geometry takes over. A shape
/// path is one continuous rounded rectangle by construction, and its
/// frame is pinned to the bounds on every layout pass.
final class QuizPointsBoxView: UIView {
    private let label = UILabel()
    private let value = UILabel()
    private let borderLayer = CAShapeLayer()

    init(points: Int) {
        super.init(frame: .zero)
        backgroundColor = .clear
        borderLayer.fillColor = UIColor.clear.cgColor
        borderLayer.lineWidth = 1
        borderLayer.strokeColor = KCDesign.separator.cgColor
        layer.addSublayer(borderLayer)
        accessibilityIdentifier = "profile.quizPoints"

        label.text = String(localized: "Pontos do quiz")
        label.font = KCDesign.preferred(.subheadline, weight: .semibold)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .label
        label.numberOfLines = 1

        value.text = String(format: String(localized: "%lld pts"), points)
        value.font = KCDesign.preferred(.subheadline, weight: .regular)
        value.adjustsFontForContentSizeCategory = true
        value.textColor = .secondaryLabel
        value.numberOfLines = 1

        let row = UIStackView(arrangedSubviews: [label, UIView(), value])
        row.axis = .horizontal
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: KCDesign.Space.md),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -KCDesign.Space.md),
            row.topAnchor.constraint(equalTo: topAnchor, constant: KCDesign.Space.xs),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -KCDesign.Space.xs),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The border layer IS the bounds: frame pinned every layout, path
        // = the rounded rect inset by half the stroke width so the full
        // 1pt stroke lands inside the view on all four sides.
        borderLayer.frame = bounds
        let rect = bounds.insetBy(dx: borderLayer.lineWidth / 2, dy: borderLayer.lineWidth / 2)
        borderLayer.path = UIBezierPath(
            roundedRect: rect,
            cornerRadius: max(KCDesign.Radius.md - borderLayer.lineWidth / 2, 0)
        ).cgPath
        // Re-resolve the dynamic separator color against the current trait.
        borderLayer.strokeColor = KCDesign.separator.cgColor
    }

    // Test seams.
    var testing_labelText: String? { label.text }
    var testing_valueText: String? { value.text }
    var testing_borderWidth: CGFloat { borderLayer.lineWidth }
    var testing_borderLayerFrame: CGRect { borderLayer.frame }
    var testing_borderPathBounds: CGRect { borderLayer.path?.boundingBox ?? .zero }
    var testing_layerBorderWidth: CGFloat { layer.borderWidth }
}

/// The badge grid: the app's existing card grid (FundamentosCardGrid +
/// FundamentosCardControl shells) at 3 columns on compact width — Beto's
/// call — scaling up on regular widths through the same breakpoint the
/// Fundamentos grids use (FundamentosCardGrid.columns(for:) + 1, since
/// badge squares are smaller than lesson cards). TROPHY SHELF (Beto,
/// 1 Jan 2027, superseding the v1.4.0 show-all spec): only EARNED badges
/// render — with every cycle registered the full inventory runs to ~180
/// mostly-empty squares, and the profile is a shelf of what was actually
/// conquered. The filter lives here, at grid construction, so both
/// profiles (own Selos tab, public profile) share it; the payload keeps
/// sending every badge with its earned flag, and the cache-first paint
/// filters the cached payload the same way. Every cell is square
/// (height = width) and renders in full accent. Rebuilds itself when
/// the column count changes (rotation / iPad sheet resizing).
final class QuizBadgeGridView: UIView {
    private let badges: [NativeAPIClient.PublicBadgeDTO]
    private let onTap: (NativeAPIClient.PublicBadgeDTO) -> Void
    private var builtColumns = 0

    init(
        badges: [NativeAPIClient.PublicBadgeDTO],
        onTap: @escaping (NativeAPIClient.PublicBadgeDTO) -> Void
    ) {
        // Earned-only, per the trophy-shelf spec in the class docstring.
        self.badges = badges.filter { $0.earned }
        self.onTap = onTap
        super.init(frame: .zero)
        // Build eagerly so the cards exist before the first layout pass
        // (tests, first frame); layoutSubviews corrects the column count
        // as soon as the real width is known.
        let initial = FundamentosCardGrid.columns(for: self) + 1
        builtColumns = initial
        rebuild(columns: initial)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let columns = FundamentosCardGrid.columns(for: self) + 1
        guard columns != builtColumns else { return }
        builtColumns = columns
        rebuild(columns: columns)
    }

    private func rebuild(columns: Int) {
        subviews.forEach { $0.removeFromSuperview() }
        let cards: [UIView] = badges.map { badge in
            let content = QuizBadgeCardView(badge: badge)
            let card = FundamentosCardControl(content: content) { [weak self] in self?.onTap(badge) }
            card.accessibilityLabel = content.accessibilitySummary
            card.accessibilityIdentifier = "profile.badge.\(badge.id)"
            // Square cells: height follows the grid-driven width. No
            // card-level alpha — dimming lives inside the content view.
            card.heightAnchor.constraint(equalTo: card.widthAnchor).isActive = true
            return card
        }
        let grid = FundamentosCardGrid.make(cards: cards, columns: columns, id: "profile.badgeGrid")
        grid.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: topAnchor),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // Test seam.
    var testing_builtColumns: Int { builtColumns }
}

/// Shared quiz constants for the badge UI.
enum QuizBadgeGrid {
    /// Server rule (quiz.ts QUIZ_QUESTIONS_PER_LESSON): 12 questions, ≥9 to complete.
    static let questionsPerLesson = 12
}

/// Badge detail sheet: name, how to earn it, and — for earned badges —
/// when it was earned and the best score. With `onOpenTarget` set (own
/// profile) it also offers the jump to the lesson / cycle; on public
/// profiles it is read-only.
final class QuizBadgeDetailViewController: UIViewController {
    private let badge: NativeAPIClient.PublicBadgeDTO
    private let badges: [NativeAPIClient.PublicBadgeDTO]
    private let onOpenTarget: ((NativeAPIClient.PublicBadgeDTO) -> Void)?

    init(
        badge: NativeAPIClient.PublicBadgeDTO,
        badges: [NativeAPIClient.PublicBadgeDTO],
        onOpenTarget: ((NativeAPIClient.PublicBadgeDTO) -> Void)?
    ) {
        self.badge = badge
        self.badges = badges
        self.onOpenTarget = onOpenTarget
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Selo")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        if let nav = navigationController {
            KCChrome.style(navigationController: nav)
        }
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: String(localized: "Pronto"),
            style: .done,
            target: self,
            action: #selector(dismissSheet)
        )

        let well = UIView()
        well.backgroundColor = badge.earned ? KCDesign.accentSoft : KCDesign.groupedBackground
        well.layer.cornerRadius = KCDesign.Radius.md
        well.layer.cornerCurve = .continuous
        well.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(systemName: QuizBadgeCardView.glyph(for: badge)))
        icon.tintColor = badge.earned ? KCDesign.accent : KCDesign.spine
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(icon)

        let name = UILabel()
        name.text = badge.name
        name.font = KCDesign.preferred(.title2, weight: .bold)
        name.adjustsFontForContentSizeCategory = true
        name.textColor = .label
        name.textAlignment = .center
        name.numberOfLines = 0
        name.accessibilityIdentifier = "profile.badgeDetail.name"

        let hint = UILabel()
        hint.text = badge.hint
        hint.font = KCDesign.body()
        hint.adjustsFontForContentSizeCategory = true
        hint.textColor = .secondaryLabel
        hint.textAlignment = .center
        hint.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [well, name, hint])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = KCDesign.Space.sm
        stack.setCustomSpacing(KCDesign.Space.md, after: well)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 64),
            well.heightAnchor.constraint(equalToConstant: 64),
            icon.centerXAnchor.constraint(equalTo: well.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: well.centerYAnchor),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: KCDesign.Space.lg),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: KCDesign.Space.lg),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -KCDesign.Space.lg),
        ])

        if badge.earned {
            if let earnedText = Self.earnedText(for: badge) {
                let earned = UILabel()
                earned.text = earnedText
                earned.font = KCDesign.rowSubtitle()
                earned.adjustsFontForContentSizeCategory = true
                earned.textColor = .secondaryLabel
                earned.textAlignment = .center
                earned.numberOfLines = 0
                earned.accessibilityIdentifier = "profile.badgeDetail.earned"
                stack.addArrangedSubview(earned)
            }
            if let best = badge.bestCorrect {
                let total = badge.lessonKey == nil
                    ? QuizBadgeGrid.questionsPerLesson * badges.filter { $0.lessonKey != nil }.count
                    : QuizBadgeGrid.questionsPerLesson
                let bestLabel = UILabel()
                bestLabel.text = String(localized: "Melhor: \(best) de \(total)")
                bestLabel.font = KCDesign.rowSubtitle()
                bestLabel.adjustsFontForContentSizeCategory = true
                bestLabel.textColor = .secondaryLabel
                bestLabel.textAlignment = .center
                bestLabel.accessibilityIdentifier = "profile.badgeDetail.best"
                stack.addArrangedSubview(bestLabel)
            }
        }

        if let onOpenTarget {
            var config = KCButtonStyle.prominentConfiguration()
            config.title = badge.lessonKey == nil
                ? String(localized: "Ir para o ciclo")
                : String(localized: "Ir para a lição")
            config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                self.dismiss(animated: true) { onOpenTarget(self.badge) }
            })
            button.accessibilityIdentifier = "profile.badgeDetail.openTarget"
            stack.setCustomSpacing(KCDesign.Space.md, after: stack.arrangedSubviews.last ?? hint)
            stack.addArrangedSubview(button)
        }
    }

    @objc private func dismissSheet() {
        dismiss(animated: true)
    }

    /// "Conquistado em 28 de dez. de 2026" from the server ISO timestamp.
    static func earnedText(for badge: NativeAPIClient.PublicBadgeDTO) -> String? {
        guard let raw = badge.earnedAt, !raw.isEmpty else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: raw) ?? {
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            return plain.date(from: raw)
        }()
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return String(localized: "Conquistado em \(formatter.string(from: date))")
    }
}
