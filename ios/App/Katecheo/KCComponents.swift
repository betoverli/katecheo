import UIKit

// MARK: - Empty / error / loading

/// Centered empty/error/loading state with SF Symbol + pt-BR copy.
final class KCEmptyStateView: UIView {
    private let stack = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private var actionHandler: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = false
        translatesAutoresizingMaskIntoConstraints = false
        isHidden = true

        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = KCDesign.Space.sm
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let iconWrap = UIView()
        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.backgroundColor = KCDesign.accentSoft
        iconWrap.layer.cornerRadius = KCDesign.Radius.lg
        iconWrap.layer.cornerCurve = .continuous

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = KCDesign.accent
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 28, weight: .medium)
        iconWrap.addSubview(iconView)

        titleLabel.font = KCDesign.headline()
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true

        messageLabel.font = KCDesign.rowSubtitle()
        messageLabel.textColor = .secondaryLabel
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.adjustsFontForContentSizeCategory = true

        var config = KCButtonStyle.prominentConfiguration()
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.headline()
            return out
        }
        actionButton.configuration = config
        actionButton.addTarget(self, action: #selector(tapAction), for: .touchUpInside)
        actionButton.isHidden = true

        stack.addArrangedSubview(iconWrap)
        stack.addArrangedSubview(titleLabel)
        stack.addArrangedSubview(messageLabel)
        stack.addArrangedSubview(actionButton)
        stack.setCustomSpacing(KCDesign.Space.md, after: messageLabel)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -12),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: KCDesign.Space.lg),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -KCDesign.Space.lg),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 320),

            iconWrap.widthAnchor.constraint(equalToConstant: 72),
            iconWrap.heightAnchor.constraint(equalToConstant: 72),
            iconView.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(
        symbol: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        // Empty/error states must be static — clear any leftover loading spin
        // (Avisos empty icon was left rotating after showLoading → show).
        stopIconAnimation()
        iconView.image = UIImage(systemName: symbol)
        titleLabel.text = title
        messageLabel.text = message
        messageLabel.isHidden = message.isEmpty
        actionHandler = action
        if let actionTitle, action != nil {
            actionButton.configuration?.title = actionTitle
            actionButton.isHidden = false
            actionButton.accessibilityLabel = actionTitle
        } else {
            actionButton.isHidden = true
            actionHandler = nil
        }
        accessibilityElements = [iconView, titleLabel, messageLabel, actionButton].filter { !$0.isHidden }
        iconView.isAccessibilityElement = true
        iconView.accessibilityLabel = title
        isHidden = false
        alpha = 0
        transform = CGAffineTransform(translationX: 0, y: 8)
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.alpha = 1
            self.transform = .identity
        }
    }

    func showLoading(message: String = String(localized: "Carregando…")) {
        show(symbol: "arrow.triangle.2.circlepath", title: message, message: "")
        // One-shot loading spinner only — cleared again by show()/hide().
        stopIconAnimation()
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = CGFloat.pi * 2
        spin.duration = 1.1
        spin.repeatCount = .infinity
        iconView.layer.add(spin, forKey: "spin")
    }

    func hide() {
        stopIconAnimation()
        isHidden = true
        alpha = 1
        transform = .identity
    }

    /// Test/read hook — true while the loading spin is attached.
    var testing_isIconSpinning: Bool {
        iconView.layer.animation(forKey: "spin") != nil
    }

    private func stopIconAnimation() {
        iconView.layer.removeAnimation(forKey: "spin")
        iconView.layer.transform = CATransform3DIdentity
    }

    @objc private func tapAction() {
        KCHaptics.light()
        actionHandler?()
    }
}

// MARK: - Status banner

final class KCStatusBanner: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        font = KCDesign.caption()
        textColor = .secondaryLabel
        textAlignment = .center
        numberOfLines = 2
        adjustsFontForContentSizeCategory = true
        accessibilityTraits = .updatesFrequently
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setStatus(_ text: String?, kind: Kind = .neutral) {
        self.text = text
        switch kind {
        case .neutral: textColor = .secondaryLabel
        case .success: textColor = KCDesign.accent
        case .warning: textColor = .systemOrange
        case .error: textColor = KCDesign.danger
        }
    }

    enum Kind { case neutral, success, warning, error }
}

// MARK: - Primary / secondary buttons

enum KCButtonStyle {
    /// Primary CTA — iOS 26 `prominentGlass` (app accent tint); older OS `borderedProminent`.
    static func applyPrimary(to button: UIButton, title: String) {
        var config = Self.prominentConfiguration()
        config.title = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 18)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.headline()
            return out
        }
        button.configuration = config
        button.accessibilityLabel = title
    }

    /// Secondary CTA — iOS 26 `glass`; older OS `gray`. System foreground, no custom fill.
    static func applySecondary(to button: UIButton, title: String) {
        var config = Self.glassConfiguration()
        config.title = title
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 18, bottom: 14, trailing: 18)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.headline()
            return out
        }
        button.configuration = config
        button.accessibilityLabel = title
    }

    /// Native iOS 26 glass button configuration (fallback: `.gray()`).
    static func glassConfiguration() -> UIButton.Configuration {
        if #available(iOS 26.0, *) {
            return .glass()
        }
        return .gray()
    }

    /// Native iOS 26 prominent glass — primary action only (fallback: `.borderedProminent()`).
    static func prominentConfiguration() -> UIButton.Configuration {
        if #available(iOS 26.0, *) {
            return .prominentGlass()
        }
        return .borderedProminent()
    }
}

// MARK: - Pull-to-refresh

/// Pull-to-refresh is the stock `UIRefreshControl` everywhere — no subclass,
/// no timers. A previous custom control deferred `endRefreshing()` by 0.8s
/// after the load had already finished, which decoupled the top-inset
/// collapse from the gesture: the data reloaded instantly under the finger,
/// the spinner hung, then the inset (and the nav search bar driven by it)
/// snapped shut instead of settling with the rubber-band. Stock behavior:
/// the refresh ends when the load actually finishes.

/// Serializes a screen's load/refresh cycles so one pull produces exactly
/// one refresh cycle. List screens used to spawn an unguarded `Task` per
/// reload invocation — and reload has many triggers (pull `.valueChanged`,
/// `viewWillAppear`, a parent's `reloadFromParent`, session / note / catalog
/// notifications, search callbacks), several of which routinely fire while
/// another load is still in flight. Every task carried its own
/// `defer { endRefreshing() }`, so the first (often cache-fast) task to
/// finish killed the spinner mid-load, the surviving task repainted after
/// the top inset had already collapsed, and a later trigger started the
/// whole thing over — the spinner visibly flickered on Caderno and
/// Ferramentas. The gate runs one cycle at a time, coalesces extra
/// invocations into a single trailing run (latest wins), and hands each
/// cycle a generation token: a screen ends its refresh control only when
/// its cycle is still the latest requested. Result: the spinner begins
/// once, spins steadily, and ends once, when the load actually finishes.
@MainActor
final class KCRefreshGate {
    private var latestGeneration = 0
    private var inFlight = false
    private var pending: (generation: Int, work: @MainActor (Int) async -> Void)?

    /// True when `generation` is the most recently requested cycle — the
    /// only one allowed to end the refresh control.
    func isCurrent(_ generation: Int) -> Bool { generation == latestGeneration }

    /// Runs `work` now when idle; while a cycle is in flight the call is
    /// coalesced into one trailing run (a newer call replaces an older
    /// pending one). The closure receives its cycle's generation token.
    /// `nonisolated` so reload entry points reached from any thread (e.g.
    /// NotificationCenter selectors) can call it directly — the hop to the
    /// main actor happens inside, and cycles are ordered by arrival there.
    nonisolated func run(_ work: @escaping @MainActor (Int) async -> Void) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            latestGeneration += 1
            let generation = latestGeneration
            if inFlight {
                pending = (generation, work)
                return
            }
            inFlight = true
            await work(generation)
            while let next = pending {
                pending = nil
                await next.work(next.generation)
            }
            inFlight = false
        }
    }
}

// MARK: - In-content header hosts (Ferramentas type selector)

/// Hosts a header view inside a table's scroll content as `tableHeaderView`
/// — the Fundamentos/Perfil pattern: the header scrolls with the list (never
/// a pinned sibling above it), the container is built once, and
/// `tableHeaderView` is only reassigned when the fitted size actually
/// changes. Reassigning resets the table's layout, so it must never happen
/// on a same-size layout pass (that is what used to ghost/snap mid-gesture).
final class KCTableToolsHeaderHost {
    private let container = UIView()
    private(set) var installedHeader: UIView?

    func install(_ header: UIView, in tableView: UITableView) {
        if installedHeader === header {
            refit(in: tableView)
            return
        }
        uninstall(from: tableView)
        installedHeader = header
        header.removeFromSuperview()
        header.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            header.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        refit(in: tableView)
    }

    func uninstall(from tableView: UITableView) {
        guard installedHeader != nil else { return }
        installedHeader?.removeFromSuperview()
        installedHeader = nil
        if tableView.tableHeaderView === container {
            tableView.tableHeaderView = nil
        }
    }

    /// Reassigns `tableHeaderView` only on a real size change (rotation /
    /// split resize); a no-op while the size is unchanged.
    func refit(in tableView: UITableView) {
        guard installedHeader != nil else { return }
        let width = max(tableView.bounds.width, 1)
        container.frame = CGRect(x: 0, y: 0, width: width, height: container.frame.height)
        container.setNeedsLayout()
        container.layoutIfNeeded()
        let height = container.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        if tableView.tableHeaderView === container,
           abs(container.frame.height - height) <= 0.5,
           abs(container.frame.width - width) <= 0.5
        {
            return
        }
        container.frame = CGRect(x: 0, y: 0, width: width, height: height)
        tableView.tableHeaderView = container
    }
}

/// Hosts the Ferramentas type selector AND the first section's header as
/// ONE compositional-layout boundary supplementary item at the top of
/// section 0 — the collection view's equivalent of `tableHeaderView`: the
/// layout reserves the combined height, the header scrolls with the
/// content, and nothing touches `contentInset` by hand.
///
/// Why combined: PR #179 shipped the chips as their own boundary item
/// next to the section's `elementKindSectionHeader` item. Two `.top`
/// boundary items on one section are positioned on top of each other at
/// the section's top edge instead of stacking, so the section label (and
/// the Livros Siglas/Nomes toggle) rendered underneath the chips strip —
/// Beto, build 698: "os botões estão por baixo do nome da seção". One
/// item, one view, two stacked slots: chips on top, section header
/// below, order guaranteed by plain Auto Layout inside the view.
final class KCToolsCombinedHeaderView: UICollectionReusableView {
    static let elementKind = "kc.toolsCombinedHeader"
    static let reuseId = "KCToolsCombinedHeaderView"

    /// The single boundary item for section 0: chips strip + that
    /// section's own header height, reserved as one block.
    static func layoutItem(sectionHeaderHeight: CGFloat) -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .absolute(KCFilterChipsView.height + sectionHeaderHeight)
            ),
            elementKind: elementKind,
            alignment: .top
        )
    }

    private let chipsHost = UIView()
    private let sectionHost = UIView()
    private var chipsLeadingConstraint: NSLayoutConstraint?
    private var chipsTrailingConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        chipsHost.translatesAutoresizingMaskIntoConstraints = false
        sectionHost.translatesAutoresizingMaskIntoConstraints = false
        addSubview(chipsHost)
        addSubview(sectionHost)
        let chipsLeading = chipsHost.leadingAnchor.constraint(equalTo: leadingAnchor)
        let chipsTrailing = chipsHost.trailingAnchor.constraint(equalTo: trailingAnchor)
        chipsLeadingConstraint = chipsLeading
        chipsTrailingConstraint = chipsTrailing
        NSLayoutConstraint.activate([
            chipsHost.topAnchor.constraint(equalTo: topAnchor),
            chipsLeading,
            chipsTrailing,
            chipsHost.heightAnchor.constraint(equalToConstant: KCFilterChipsView.height),

            sectionHost.topAnchor.constraint(equalTo: chipsHost.bottomAnchor),
            sectionHost.leadingAnchor.constraint(equalTo: leadingAnchor),
            sectionHost.trailingAnchor.constraint(equalTo: trailingAnchor),
            sectionHost.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Widens ONLY the chips slot past this view's horizontal edges by the
    /// owning section's content inset, so the selector strip spans the
    /// full screen width and its first chip lands on the same leading
    /// line as Caderno's filter strip (the strip's own 16pt inset from
    /// the screen edge). Boundary items are laid out inside the section's
    /// content area, so without the bleed the strip started at
    /// sectionInset + 16 while every other tab's strip starts at 16 —
    /// the Ferramentas row floated right of the title/grid line and read
    /// as centered (Beto, build 700). The section-header slot keeps the
    /// section's inset: its label already aligns with the grid.
    func setChipsBleed(_ bleed: CGFloat) {
        chipsLeadingConstraint?.constant = -bleed
        chipsTrailingConstraint?.constant = bleed
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Embeds the shared type selector in the top slot.
    func hostChips(_ header: UIView) {
        embed(header, in: chipsHost)
    }

    /// Embeds the owning screen's section-0 header view in the bottom
    /// slot (below the chips, above the section's items).
    func hostSectionHeader(_ view: UIView) {
        embed(view, in: sectionHost)
    }

    private func embed(_ view: UIView, in host: UIView) {
        // The hosted views are single shared instances owned by the view
        // controllers (the selector is reparented between tools); always
        // re-embed so a recycled combined header can never show a stale
        // copy left in a previous host.
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
    }
}

// MARK: - Refined list rows

/// Note row with warm spine accent, title, subtitle and optional tags.
final class KCNoteRowCell: UITableViewCell {
    static let reuseId = "KCNoteRowCell"

    private let spine = UIView()
    private let titleLabel = UILabel()
    private let dateLabel = UILabel()
    private let titleRow = UIStackView()
    /// Speaker chip: UIView fill (`layer.backgroundColor`) + plain UILabel with Auto Layout insets.
    /// Avoids custom UILabel drawText/textRect + pill radius=999 which reserved width but painted nothing.
    private let speakerPill = KCSpeakerChipView()
    private let subtitleLabel = UILabel()
    private let tagsLabel = UILabel()
    private let stack = UIStackView()
    /// Speaker pill + #tags, left-aligned with the title (below the full-width preview).
    private let tagsRow = UIStackView()
    /// iPad plain sidebar vs iPhone insetGrouped — drives warm selection background.
    private var usesPadSidebarStyle = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .default
        backgroundColor = KCDesign.surface
        accessoryType = .disclosureIndicator
        // Fallback for any path that still reads selectedBackgroundView.
        let selected = UIView()
        selected.backgroundColor = KCDesign.accentSoft
        selectedBackgroundView = selected

        spine.translatesAutoresizingMaskIntoConstraints = false
        spine.backgroundColor = KCDesign.spine
        spine.layer.cornerRadius = 2
        spine.layer.cornerCurve = .continuous
        contentView.addSubview(spine)

        titleLabel.font = KCDesign.rowTitle()
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.adjustsFontForContentSizeCategory = true

        dateLabel.font = KCDesign.caption()
        dateLabel.textColor = .secondaryLabel
        dateLabel.numberOfLines = 1
        dateLabel.textAlignment = .right
        dateLabel.setContentHuggingPriority(.required, for: .horizontal)
        dateLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        dateLabel.adjustsFontForContentSizeCategory = true

        titleRow.axis = .horizontal
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 8
        titleRow.addArrangedSubview(titleLabel)
        titleRow.addArrangedSubview(dateLabel)

        speakerPill.setContentHuggingPriority(.required, for: .horizontal)
        speakerPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        speakerPill.isHidden = true
        speakerPill.applyColors(with: traitCollection)

        subtitleLabel.font = KCDesign.rowSubtitle()
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        tagsLabel.font = KCDesign.caption()
        tagsLabel.textColor = KCDesign.accent
        tagsLabel.numberOfLines = 1
        tagsLabel.lineBreakMode = .byTruncatingTail
        tagsLabel.adjustsFontForContentSizeCategory = true
        tagsLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        tagsLabel.isHidden = true

        tagsRow.axis = .horizontal
        tagsRow.alignment = .center
        tagsRow.spacing = 8
        // Insert speakerPill only when a name is present (configure) — keeps reuse correct.
        tagsRow.addArrangedSubview(tagsLabel)
        // Flexible spacer absorbs leftover width so a lone speaker pill (no tags)
        // keeps its intrinsic width instead of stretching across the row.
        let tagsSpacer = UIView()
        tagsSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tagsSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tagsRow.addArrangedSubview(tagsSpacer)
        tagsRow.isHidden = true

        stack.axis = .vertical
        stack.spacing = 3
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(titleRow)
        stack.addArrangedSubview(subtitleLabel)
        stack.addArrangedSubview(tagsRow)
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            spine.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            spine.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            spine.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
            spine.widthAnchor.constraint(equalToConstant: 4),

            stack.leadingAnchor.constraint(equalTo: spine.trailingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, subtitle: String, tags: [String], speakerName: String? = nil, date: String? = nil) {
        titleLabel.text = title
        let dateText = date?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        dateLabel.text = dateText.isEmpty ? nil : dateText
        dateLabel.isHidden = dateText.isEmpty
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty

        // UIStackView often keeps reserved width when only toggling `isHidden` on an
        // arranged subview that was already hidden — remove/insert instead.
        let trimmedSpeaker = speakerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedSpeaker.isEmpty {
            speakerPill.setName(trimmedSpeaker)
            speakerPill.applyColors(with: traitCollection)
            // Unhide before insert so the stack never reserves a hidden gap.
            speakerPill.isHidden = false
            speakerPill.label.isHidden = false
            if speakerPill.superview !== tagsRow {
                tagsRow.insertArrangedSubview(speakerPill, at: 0)
            }
        } else {
            speakerPill.setName(nil)
            speakerPill.isHidden = true
            speakerPill.label.isHidden = true
            if speakerPill.superview != nil {
                tagsRow.removeArrangedSubview(speakerPill)
                speakerPill.removeFromSuperview()
            }
        }

        if tags.isEmpty {
            tagsLabel.isHidden = true
            tagsLabel.text = nil
        } else {
            tagsLabel.isHidden = false
            tagsLabel.text = tags.map { "#\($0)" }.joined(separator: "  ")
        }
        // Show the lower row when there is a speaker and/or tags (pill alone is OK).
        tagsRow.isHidden = (speakerPill.superview == nil) && tagsLabel.isHidden

        accessibilityLabel = [title, dateText.isEmpty ? nil : dateText, trimmedSpeaker.isEmpty ? nil : trimmedSpeaker, subtitle, tagsLabel.text]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ". ")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        titleLabel.text = nil
        dateLabel.text = nil
        dateLabel.isHidden = true
        subtitleLabel.text = nil
        subtitleLabel.isHidden = false
        speakerPill.setName(nil)
        speakerPill.isHidden = true
        speakerPill.label.isHidden = true
        if speakerPill.superview != nil {
            tagsRow.removeArrangedSubview(speakerPill)
            speakerPill.removeFromSuperview()
        }
        tagsLabel.text = nil
        tagsLabel.isHidden = true
        tagsRow.isHidden = true
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            speakerPill.applyColors(with: traitCollection)
            tagsLabel.textColor = KCDesign.accent
            setNeedsUpdateConfiguration()
        }
    }

    /// iPad Caderno/Grupos sidebar: no chevron, clear fill so rows read edge-to-edge like Notes.
    func applySidebarStyle(isPadSidebar: Bool) {
        usesPadSidebarStyle = isPadSidebar
        if isPadSidebar {
            accessoryType = .none
            backgroundColor = .clear
            contentView.backgroundColor = .clear
        } else {
            accessoryType = .disclosureIndicator
            backgroundColor = KCDesign.surface
            contentView.backgroundColor = KCDesign.surface
        }
        setNeedsUpdateConfiguration()
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        kcApplyWarmSelectionBackground(
            style: usesPadSidebarStyle ? .plainSidebar : .grouped,
            state: state
        )
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        setNeedsUpdateConfiguration()
        if highlighted || isSelected {
            paintWarmSelectionActive()
        }
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        setNeedsUpdateConfiguration()
        if selected || isHighlighted {
            paintWarmSelectionActive()
        }
    }

    private func paintWarmSelectionActive() {
        var bg: UIBackgroundConfiguration = usesPadSidebarStyle ? .listPlainCell() : .listGroupedCell()
        if usesPadSidebarStyle { bg.cornerRadius = 10 }
        bg.backgroundColor = KCDesign.accentSoft
        backgroundConfiguration = bg
        selectedBackgroundView?.backgroundColor = KCDesign.accentSoft
        contentView.backgroundColor = .clear
    }

    // MARK: - Testing hooks

    var testing_titleLabel: UILabel { titleLabel }
    var testing_dateLabel: UILabel { dateLabel }
    var testing_subtitleLabel: UILabel { subtitleLabel }
    var testing_tagsLabel: UILabel { tagsLabel }
    var testing_tagsRow: UIStackView { tagsRow }
    /// Inner name label (text / font). Prefer `testing_speakerChip` for frame / fill paint.
    var testing_speakerPill: UILabel { speakerPill.label }
    var testing_speakerChip: UIView { speakerPill }
    var testing_speakerPillInTagsRow: Bool { speakerPill.superview === tagsRow }
    var testing_usesPadSidebarStyle: Bool { usesPadSidebarStyle }
    var testing_backgroundConfigurationColor: UIColor? { backgroundConfiguration?.backgroundColor }
}

/// Note-list speaker chip: fill via `layer.backgroundColor` (survives cell highlight) + plain UILabel.
private final class KCSpeakerChipView: UIView {
    let label = UILabel()
    private let contentInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isUserInteractionEnabled = false

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = KCDesign.preferred(.caption2, weight: .semibold)
        label.textAlignment = .center
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.adjustsFontForContentSizeCategory = true
        addSubview(label)

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: contentInsets.top),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: contentInsets.left),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -contentInsets.bottom),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -contentInsets.right),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize {
        let labelSize = label.intrinsicContentSize
        guard labelSize.width > 0, labelSize.height > 0 else {
            return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
        }
        return CGSize(
            width: labelSize.width + contentInsets.left + contentInsets.right,
            height: labelSize.height + contentInsets.top + contentInsets.bottom
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height > 0 ? bounds.height / 2 : 0
        layer.cornerCurve = .continuous
    }

    func applyColors(with traits: UITraitCollection) {
        label.textColor = KCDesign.accent.resolvedColor(with: traits)
        // layer.backgroundColor survives UITableViewCell highlight clearing UIView.backgroundColor.
        layer.backgroundColor = KCDesign.accentSoft.resolvedColor(with: traits).cgColor
    }

    func setName(_ text: String?) {
        label.text = text
        invalidateIntrinsicContentSize()
    }
}

/// Group row with icon badge + warm surface.
final class KCGroupRowCell: UITableViewCell {
    static let reuseId = "KCGroupRowCell"

    private let badge = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let unreadDot = UIView()
    private var usesPadSidebarStyle = false

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = KCDesign.surface
        accessoryType = .disclosureIndicator
        selectionStyle = .default
        let selected = UIView()
        selected.backgroundColor = KCDesign.accentSoft
        selectedBackgroundView = selected

        let badgeWrap = UIView()
        badgeWrap.translatesAutoresizingMaskIntoConstraints = false
        badgeWrap.backgroundColor = KCDesign.accentSoft
        badgeWrap.layer.cornerRadius = KCDesign.Radius.sm
        badgeWrap.layer.cornerCurve = .continuous
        contentView.addSubview(badgeWrap)

        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.tintColor = KCDesign.accent
        badge.contentMode = .scaleAspectFit
        badge.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        badgeWrap.addSubview(badge)

        titleLabel.font = KCDesign.rowTitle()
        titleLabel.textColor = .label
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = KCDesign.rowSubtitle()
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        unreadDot.translatesAutoresizingMaskIntoConstraints = false
        unreadDot.backgroundColor = KCDesign.accent
        unreadDot.layer.cornerRadius = 4
        unreadDot.isHidden = true
        unreadDot.isAccessibilityElement = true
        unreadDot.accessibilityLabel = String(localized: "Não lido")

        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(unreadDot)

        NSLayoutConstraint.activate([
            badgeWrap.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            badgeWrap.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            badgeWrap.widthAnchor.constraint(equalToConstant: 36),
            badgeWrap.heightAnchor.constraint(equalToConstant: 36),

            badge.centerXAnchor.constraint(equalTo: badgeWrap.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: badgeWrap.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: badgeWrap.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: unreadDot.leadingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),

            unreadDot.widthAnchor.constraint(equalToConstant: 8),
            unreadDot.heightAnchor.constraint(equalToConstant: 8),
            unreadDot.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            unreadDot.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applySidebarStyle(isPadSidebar: Bool) {
        usesPadSidebarStyle = isPadSidebar
        if isPadSidebar {
            accessoryType = .none
            backgroundColor = .clear
            contentView.backgroundColor = .clear
        } else {
            accessoryType = .disclosureIndicator
            backgroundColor = KCDesign.surface
            contentView.backgroundColor = KCDesign.surface
        }
        setNeedsUpdateConfiguration()
    }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        kcApplyWarmSelectionBackground(
            style: usesPadSidebarStyle ? .plainSidebar : .grouped,
            state: state
        )
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        setNeedsUpdateConfiguration()
        // Force warm wash immediately — configurationState can lag on iPad split lists.
        if highlighted || isSelected {
            paintWarmSelectionActive()
        }
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        setNeedsUpdateConfiguration()
        if selected || isHighlighted {
            paintWarmSelectionActive()
        }
    }

    private func paintWarmSelectionActive() {
        var bg: UIBackgroundConfiguration = usesPadSidebarStyle ? .listPlainCell() : .listGroupedCell()
        if usesPadSidebarStyle { bg.cornerRadius = 10 }
        bg.backgroundColor = KCDesign.accentSoft
        backgroundConfiguration = bg
        selectedBackgroundView?.backgroundColor = KCDesign.accentSoft
        contentView.backgroundColor = .clear
    }

    func configure(_ group: NativeAPIClient.GroupDTO, unread: Bool = false) {
        titleLabel.text = group.name
        let visibility = group.visibility == "listed" ? String(localized: "Listado") : String(localized: "Privado")
        let pending = group.myStatus == "pending" ? String(localized: " · pedido pendente") : ""
        subtitleLabel.text = String(localized: "\(group.memberCount) membros · \(visibility)\(pending)")
        badge.image = UIImage(systemName: group.visibility == "listed" ? "globe" : "lock.fill")
        unreadDot.isHidden = !unread
        accessibilityLabel = "\(group.name). \(subtitleLabel.text ?? "")"
        if unread {
            accessibilityValue = String(localized: "Não lido")
        } else {
            accessibilityValue = nil
        }
        setNeedsUpdateConfiguration()
    }

    var testing_backgroundConfigurationColor: UIColor? { backgroundConfiguration?.backgroundColor }
}

// MARK: - Section header helper

final class KCSectionHeaderLabel: UILabel {
    convenience init(text: String) {
        self.init(frame: .zero)
        self.text = text.uppercased()
        font = KCDesign.sectionHeader()
        textColor = .secondaryLabel
        adjustsFontForContentSizeCategory = true
    }
}

extension UITableViewController {
    /// Profile-matched screen fill + grouped table (insetGrouped settings / pickers).
    /// Kills the system bluish grouped template: screenBackground page + surface cells.
    func kcApplyGroupedChrome() {
        KCChrome.styleScreen(view)
        KCChrome.styleGroupedTable(tableView)
        tableView.tintColor = KCDesign.accent
        view.tintColor = KCDesign.accent
        tableView.contentInsetAdjustmentBehavior = .automatic
        if let nav = navigationController {
            KCChrome.applyNavigationBarAppearance(to: nav.navigationBar)
            nav.view.backgroundColor = KCDesign.screenBackground
        }
    }

    /// Subclasses call `super` then this from `viewDidLayoutSubviews` when hosted in a tab.
    func kcApplyTabBarScrollClearanceIfNeeded() {
        kcApplyTabBarScrollClearance(to: tableView)
    }
}

extension UIListContentConfiguration {
    /// Brand fonts + accent-tinted SF Symbol (avoids default system blue).
    mutating func kcApplyBrandListStyle(symbol: String? = nil) {
        textProperties.font = KCDesign.preferred(.body, weight: .regular)
        textProperties.color = .label
        secondaryTextProperties.font = KCDesign.caption()
        secondaryTextProperties.color = .secondaryLabel
        if let symbol {
            image = UIImage(systemName: symbol)
            imageProperties.tintColor = KCDesign.accent
            imageProperties.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        } else if image != nil {
            imageProperties.tintColor = KCDesign.accent
        }
    }
}

extension UITableViewCell {
    /// Idle vs highlight/selected fills for Katecheo lists (light + dark).
    enum KCWarmSelectionStyle {
        /// insetGrouped cards (iPhone Caderno/Grupos).
        case grouped
        /// Plain sidebar rows (iPad Caderno/Grupos) — clear idle, rounded warm selected.
        case plainSidebar
    }

    /// iOS 15+: `backgroundConfiguration` overrides `selectedBackgroundView`. Drive the warm
    /// beige/brown wash here so taps never flash system blue-gray.
    func kcApplyWarmSelectionBackground(style: KCWarmSelectionStyle, state: UICellConfigurationState) {
        var bg: UIBackgroundConfiguration
        switch style {
        case .grouped:
            bg = .listGroupedCell()
        case .plainSidebar:
            bg = .listPlainCell()
            bg.cornerRadius = 10
        }
        let active = state.isSelected || state.isHighlighted
        if active {
            bg.backgroundColor = KCDesign.accentSoft
        } else if style == .plainSidebar {
            bg.backgroundColor = .clear
        } else {
            bg.backgroundColor = KCDesign.surface
        }
        backgroundConfiguration = bg
        // Keep legacy selectedBackgroundView in sync for older highlight paths / tests.
        if selectedBackgroundView == nil {
            let v = UIView()
            selectedBackgroundView = v
        }
        selectedBackgroundView?.backgroundColor = KCDesign.accentSoft
        contentView.backgroundColor = .clear
        tintColor = KCDesign.accent
    }

    /// Warm surface cell on `screenBackground` lists (not system bluish grouped fill).
    func kcApplyThemedGroupedCell() {
        // Prefer backgroundConfiguration so defaultContentConfiguration cells don't
        // keep UIKit's bluish insetGrouped template fill.
        var bg = UIBackgroundConfiguration.listGroupedCell()
        bg.backgroundColor = KCDesign.surface
        backgroundConfiguration = bg
        backgroundColor = KCDesign.surface
        contentView.backgroundColor = .clear
        tintColor = KCDesign.accent
        selectionStyle = selectionStyle == .none ? .none : .default
        selectedBackgroundView = {
            let v = UIView()
            v.backgroundColor = KCDesign.accentSoft
            return v
        }()
    }

    func kcApplyBrandChrome() {
        kcApplyThemedGroupedCell()
    }
}

/// Grouped list cell that paints warm accent selection (for Profile / Tools system rows).
final class KCThemedTableViewCell: UITableViewCell {
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .default
        kcApplyThemedGroupedCell()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard selectionStyle != .none else { return }
        kcApplyWarmSelectionBackground(style: .grouped, state: state)
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        setNeedsUpdateConfiguration()
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        super.setSelected(selected, animated: animated)
        setNeedsUpdateConfiguration()
    }
}

// MARK: - Filter chips (icon-only ↔ icon + name)

struct KCFilterChip: Equatable {
    let id: String
    let title: String
    let systemImage: String?
}

/// Shared pill row under large titles (Caderno + Ferramentas).
/// Unselected pills show only the icon; the selected pill expands to icon + name.
final class KCFilterChipsView: UIView {
    /// Fixed strip height (also the Ferramentas tools-header layout height).
    static let height: CGFloat = 44

    /// Called with the newly selected id, or `nil` when the selection was cleared.
    var onSelect: ((String?) -> Void)?
    /// When true, tapping the selected pill clears selection (default / all).
    var allowsDeselect = true

    private let scroll = UIScrollView()
    private let stack = UIStackView()
    /// Trailing spacer that absorbs any width the layout grants the stack
    /// beyond the chips' natural width. The stack is pinned to both edges
    /// of the scroll view's content guide, so when the chips are narrower
    /// than the strip (Ferramentas: 4 selector pills) the solver may widen
    /// the stack to the frame and `.fill` distribution stretches a chip —
    /// the row then reads as spread/centered instead of packed at the
    /// leading edge like Caderno's filter strip (Beto, build 700). With
    /// the lowest hugging/compression priorities, the spacer takes all of
    /// that slack and the chips always keep their natural widths, packed
    /// from the leading inset.
    private let trailingSpacer: UIView = {
        let view = UIView()
        view.isAccessibilityElement = false
        view.isUserInteractionEnabled = false
        view.setContentHuggingPriority(.init(1), for: .horizontal)
        view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return view
    }()
    private var chips: [KCFilterChip] = []
    private(set) var selectedId: String?
    private var buttons: [String: UIButton] = [:]
    private var badgedIds: Set<String> = []
    private var badgeViews: [String: UIView] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.contentInset = UIEdgeInsets(top: 0, left: KCDesign.Space.md, bottom: 0, right: KCDesign.Space.md)
        addSubview(scroll)

        stack.axis = .horizontal
        stack.spacing = KCDesign.Space.xs
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),

            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(chips: [KCFilterChip], selectedId: String?, badgedIds: Set<String> = []) {
        self.chips = chips
        self.selectedId = selectedId
        self.badgedIds = badgedIds
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        badgeViews.removeAll()
        for chip in chips {
            let button = makeButton(chip: chip, selected: chip.id == selectedId)
            buttons[chip.id] = button
            stack.addArrangedSubview(button)
            attachBadge(to: button, chipId: chip.id)
        }
        // Always last: soaks up any slack width so the chips stay packed
        // against the leading edge (see trailingSpacer).
        stack.addArrangedSubview(trailingSpacer)
    }

    /// Convenience for call sites that always pass a non-optional id.
    func configure(chips: [KCFilterChip], selectedId: String, badgedIds: Set<String> = []) {
        configure(chips: chips, selectedId: Optional(selectedId), badgedIds: badgedIds)
    }

    func setBadgedIds(_ ids: Set<String>) {
        badgedIds = ids
        for (id, badge) in badgeViews {
            let on = ids.contains(id)
            badge.isHidden = !on
            badge.accessibilityElementsHidden = !on
        }
    }

    private func attachBadge(to button: UIButton, chipId: String) {
        let dot = UIView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = KCDesign.accent
        dot.layer.cornerRadius = 4
        dot.isUserInteractionEnabled = false
        dot.isAccessibilityElement = true
        dot.accessibilityLabel = String(localized: "Não lido")
        button.addSubview(dot)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            dot.topAnchor.constraint(equalTo: button.topAnchor, constant: 4),
            dot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
        ])
        let on = badgedIds.contains(chipId)
        dot.isHidden = !on
        badgeViews[chipId] = dot
    }

    func setSelected(_ id: String?, animated: Bool = true) {
        selectedId = id
        let updates = {
            for chip in self.chips {
                self.applyStyle(to: self.buttons[chip.id], chip: chip, selected: chip.id == id)
            }
            self.stack.layoutIfNeeded()
            self.scroll.layoutIfNeeded()
        }
        if animated {
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseInOut, .allowUserInteraction], animations: updates)
        } else {
            updates()
        }
        if let id, let button = buttons[id] {
            scroll.scrollRectToVisible(button.frame.insetBy(dx: -24, dy: 0), animated: animated)
        }
    }

    private func makeButton(chip: KCFilterChip, selected: Bool) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.tag = chips.firstIndex(where: { $0.id == chip.id }) ?? 0
        button.accessibilityLabel = chip.title
        button.addTarget(self, action: #selector(tap(_:)), for: .touchUpInside)
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        // Floor width so icon-only pills stay clearly capsule-shaped (~2× icon width).
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true
        applyStyle(to: button, chip: chip, selected: selected)
        return button
    }

    private func applyStyle(to button: UIButton?, chip: KCFilterChip, selected: Bool) {
        guard let button else { return }
        // Every chip (Caderno filters, Ferramentas Livros/Temas/Listas/Leitura) uses the
        // same native glass; selection = icon + name. No custom fill / forced colors.
        var config = KCButtonStyle.glassConfiguration()
        // Selected → icon + name; unselected → icon only (title stays for VoiceOver).
        config.title = selected ? chip.title : nil
        if let systemImage = chip.systemImage {
            config.image = UIImage(systemName: systemImage)
            config.imagePadding = selected ? 6 : 0
            config.imagePlacement = .leading
        }
        config.cornerStyle = .capsule
        // Unselected icon-only pills need generous horizontal inset so they read as
        // capsules (wider than tall — roughly 2× the icon), not near-circles.
        let horizontal: CGFloat = selected ? 16 : 24
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: horizontal, bottom: 7, trailing: horizontal)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.preferred(.subheadline, weight: .semibold)
            return out
        }
        button.configuration = config
        button.accessibilityLabel = chip.title
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }

    @objc private func tap(_ sender: UIButton) {
        guard sender.tag >= 0, sender.tag < chips.count else { return }
        let chip = chips[sender.tag]
        let next: String?
        if chip.id == selectedId, allowsDeselect {
            next = nil
        } else {
            next = chip.id
        }
        setSelected(next, animated: true)
        KCHaptics.selection()
        onSelect?(next)
    }
}

// MARK: - Segmented mode toggle (Siglas / Nomes)

final class KCModeToggle: UIView {
    var onChange: ((Bool) -> Void)?
    /// When true → compact abbreviations.
    private(set) var isCompact = false
    private let compactButton = UIButton(type: .system)
    private let namesButton = UIButton(type: .system)
    private let wrap = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.backgroundColor = KCDesign.surface
        wrap.layer.cornerRadius = KCDesign.Radius.pill
        wrap.layer.cornerCurve = .continuous
        wrap.layer.borderWidth = 0.5
        wrap.layer.borderColor = KCDesign.separator.cgColor
        addSubview(wrap)

        for (button, title) in [(compactButton, String(localized: "Siglas")), (namesButton, String(localized: "Nomes"))] {
            button.translatesAutoresizingMaskIntoConstraints = false
            var config = UIButton.Configuration.plain()
            config.title = title
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = KCDesign.preferred(.footnote, weight: .semibold)
                return out
            }
            button.configuration = config
            button.layer.cornerRadius = KCDesign.Radius.pill
            button.layer.cornerCurve = .continuous
            button.clipsToBounds = true
            wrap.addSubview(button)
        }
        compactButton.addTarget(self, action: #selector(tapCompact), for: .touchUpInside)
        namesButton.addTarget(self, action: #selector(tapNames), for: .touchUpInside)
        compactButton.accessibilityLabel = String(localized: "Siglas")
        namesButton.accessibilityLabel = String(localized: "Nomes")

        NSLayoutConstraint.activate([
            wrap.topAnchor.constraint(equalTo: topAnchor),
            wrap.trailingAnchor.constraint(equalTo: trailingAnchor),
            wrap.bottomAnchor.constraint(equalTo: bottomAnchor),
            wrap.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            heightAnchor.constraint(equalToConstant: 34),

            compactButton.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 3),
            compactButton.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 3),
            compactButton.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -3),

            namesButton.leadingAnchor.constraint(equalTo: compactButton.trailingAnchor, constant: 2),
            namesButton.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -3),
            namesButton.topAnchor.constraint(equalTo: wrap.topAnchor, constant: 3),
            namesButton.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -3),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setCompact(_ compact: Bool) {
        isCompact = compact
        refresh()
    }

    private func refresh() {
        style(compactButton, selected: isCompact)
        style(namesButton, selected: !isCompact)
        compactButton.accessibilityTraits = isCompact ? [.button, .selected] : .button
        namesButton.accessibilityTraits = !isCompact ? [.button, .selected] : .button
    }

    private func style(_ button: UIButton, selected: Bool) {
        let previous = button.configuration
        var config = selected ? KCButtonStyle.glassConfiguration() : UIButton.Configuration.plain()
        config.title = previous?.title
        config.image = previous?.image
        config.imagePadding = previous?.imagePadding ?? 0
        config.contentInsets = previous?.contentInsets ?? config.contentInsets
        config.titleTextAttributesTransformer = previous?.titleTextAttributesTransformer
        config.preferredSymbolConfigurationForImage = previous?.preferredSymbolConfigurationForImage
        config.cornerStyle = .capsule
        if !selected {
            config.baseForegroundColor = .secondaryLabel
        }
        button.configuration = config
    }

    @objc private func tapCompact() {
        let changed = !isCompact
        isCompact = true
        refresh()
        if changed { KCHaptics.selection() }
        // Always notify so the parent can resync layout if selection and content drifted.
        onChange?(true)
    }

    @objc private func tapNames() {
        let changed = isCompact
        isCompact = false
        refresh()
        if changed { KCHaptics.selection() }
        onChange?(false)
    }
}

// MARK: - Shared Bible book grid cells (Versículos + note “Add reference”)

/// Abbreviation square used by Versículos (Siglas) and the note bible-ref insert picker.
final class KCBookAbbrCell: UICollectionViewCell {
    static let reuseId = "KCBookAbbrCell"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = KCDesign.surface
        contentView.layer.cornerRadius = KCDesign.Radius.sm
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = KCDesign.separator.cgColor

        label.font = KCDesign.preferred(.footnote, weight: .semibold)
        label.textColor = .label
        label.textAlignment = .center
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -2),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(abbr: String, accessibilityName: String) {
        label.text = abbr
        accessibilityLabel = accessibilityName
    }
}

/// Name + abbr row cell used by Versículos (Nomes mode).
final class KCBookNameCell: UICollectionViewCell {
    static let reuseId = "KCBookNameCell"
    private let nameLabel = UILabel()
    private let abbrLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = KCDesign.surface
        contentView.layer.cornerRadius = KCDesign.Radius.sm
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = KCDesign.separator.cgColor

        nameLabel.font = KCDesign.preferred(.subheadline, weight: .medium)
        nameLabel.textColor = .label
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        abbrLabel.font = KCDesign.caption()
        abbrLabel.textColor = .secondaryLabel
        abbrLabel.setContentHuggingPriority(.required, for: .horizontal)
        abbrLabel.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(nameLabel)
        contentView.addSubview(abbrLabel)
        NSLayoutConstraint.activate([
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            nameLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            abbrLabel.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 6),
            abbrLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            abbrLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(name: String, abbr: String) {
        nameLabel.text = name
        abbrLabel.text = abbr
        accessibilityLabel = "\(name), \(abbr)"
    }
}

final class KCBookSectionHeaderView: UICollectionReusableView {
    static let reuseId = "KCBookSectionHeaderView"
    private let label = UILabel()
    private let trailingHost = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = KCDesign.sectionHeader()
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        trailingHost.translatesAutoresizingMaskIntoConstraints = false
        trailingHost.setContentHuggingPriority(.required, for: .horizontal)
        trailingHost.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(label)
        addSubview(trailingHost)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingHost.leadingAnchor, constant: -8),

            trailingHost.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            trailingHost.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingHost.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            trailingHost.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// `trailing` is typically the Siglas/Nomes toggle on the Old Testament header row.
    func configure(title: String, trailing: UIView? = nil) {
        label.text = title.uppercased()
        for sub in trailingHost.subviews {
            sub.removeFromSuperview()
        }
        guard let trailing else { return }
        trailing.translatesAutoresizingMaskIntoConstraints = false
        trailingHost.addSubview(trailing)
        NSLayoutConstraint.activate([
            trailing.leadingAnchor.constraint(equalTo: trailingHost.leadingAnchor),
            trailing.trailingAnchor.constraint(equalTo: trailingHost.trailingAnchor),
            trailing.topAnchor.constraint(equalTo: trailingHost.topAnchor),
            trailing.bottomAnchor.constraint(equalTo: trailingHost.bottomAnchor),
        ])
    }
}

enum KCBookGridLayout {
    /// Horizontal section inset — also the Ferramentas combined header's
    /// chips bleed (the boundary item sits inside this inset; the chips
    /// slot bleeds back out by the same amount to reach the screen edge).
    static let sectionHorizontalInset: CGFloat = 12
    /// Compositional layout matching Versículos Siglas/Nomes grids.
    /// Pass a provider so Siglas/Nomes toggles can `invalidateLayout()` without rebuilding.
    static func make(
        isCompact: @escaping () -> Bool,
        hasToolsHeader: @escaping () -> Bool = { false }
    ) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { sectionIndex, env in
            let compact = isCompact()
            let width = env.container.effectiveContentSize.width
            let columns = max(1, Int(compact ? (width > 500 ? 8 : 5) : 2))
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1 / CGFloat(columns)),
                heightDimension: .absolute(compact ? 52 : 56)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            item.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .absolute(compact ? 52 : 56)
            )
            // `repeatingSubitem:` needs iOS 16+; deployment target is 15.0.
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: groupSize,
                subitem: item,
                count: columns
            )
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: sectionHorizontalInset, bottom: 12, trailing: sectionHorizontalInset)
            // Taller OT header so Siglas/Nomes can sit on the same row inside the scroll view.
            let headerHeight: CGFloat = sectionIndex == 0 ? 44 : 32
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(headerHeight)),
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            )
            // Ferramentas: when the type selector is installed, section 0
            // gets ONE combined boundary item (chips + this section's
            // header in a single view). Two `.top` boundary items overlap
            // at the section's top edge instead of stacking — the header
            // label rendered underneath the chips (Beto, build 698).
            if sectionIndex == 0, hasToolsHeader() {
                section.boundarySupplementaryItems = [
                    KCToolsCombinedHeaderView.layoutItem(sectionHeaderHeight: headerHeight)
                ]
            } else {
                section.boundarySupplementaryItems = [header]
            }
            return section
        }
    }

    static func make(compact: Bool) -> UICollectionViewCompositionalLayout {
        make(isCompact: { compact })
    }
}

// MARK: - Number grid (chapter / verse pickers)

enum KCNumberGridLayout {
    static func make(columns: Int = 5) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { _, env in
            let width = env.container.effectiveContentSize.width
            let cols = max(4, width > 500 ? min(10, columns + 3) : columns)
            let itemSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1 / CGFloat(cols)),
                heightDimension: .absolute(48)
            )
            let item = NSCollectionLayoutItem(layoutSize: itemSize)
            item.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
            let groupSize = NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .absolute(48)
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: groupSize,
                subitem: item,
                count: cols
            )
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 16, trailing: 12)
            return section
        }
    }
}

final class KCNumberCell: UICollectionViewCell {
    static let reuseId = "KCNumberCell"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = KCDesign.Radius.sm
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.layer.borderColor = KCDesign.separator.cgColor

        label.font = KCDesign.preferred(.subheadline, weight: .semibold)
        label.textAlignment = .center
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply(style: .plain)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    enum Style { case plain, edge, inRange }

    func configure(number: Int, style: Style) {
        label.text = "\(number)"
        accessibilityLabel = "\(number)"
        apply(style: style)
    }

    private func apply(style: Style) {
        switch style {
        case .plain:
            contentView.backgroundColor = KCDesign.surface
            label.textColor = .label
            contentView.layer.borderWidth = 0.5
        case .edge:
            contentView.backgroundColor = KCDesign.accent
            label.textColor = .white
            contentView.layer.borderWidth = 0
        case .inRange:
            contentView.backgroundColor = KCDesign.accentSoft
            label.textColor = .label
            contentView.layer.borderWidth = 0
        }
    }
}

// MARK: - Tools home cards

final class KCToolCardCell: UICollectionViewCell {
    static let reuseId = "KCToolCardCell"
    private let card = UIView()
    private let iconWrap = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = KCDesign.surface
        card.layer.cornerRadius = KCDesign.Radius.lg
        card.layer.cornerCurve = .continuous
        KCDesign.applyCardShadow(to: card.layer)
        contentView.addSubview(card)

        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.backgroundColor = KCDesign.accentSoft
        iconWrap.layer.cornerRadius = KCDesign.Radius.md
        iconWrap.layer.cornerCurve = .continuous
        card.addSubview(iconWrap)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = KCDesign.accent
        iconWrap.addSubview(iconView)

        titleLabel.font = KCDesign.preferred(.headline, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = KCDesign.caption()
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(titleLabel)
        card.addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            iconWrap.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            iconWrap.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            iconWrap.widthAnchor.constraint(equalToConstant: 44),
            iconWrap.heightAnchor.constraint(equalToConstant: 44),

            iconView.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),

            titleLabel.topAnchor.constraint(equalTo: iconWrap.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            subtitleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -16),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String, subtitle: String, systemImage: String) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        iconView.image = UIImage(systemName: systemImage)
        accessibilityLabel = "\(title). \(subtitle)"
    }
}

// MARK: - Bible app logo tile

final class KCBibleAppLogoCell: UICollectionViewCell {
    static let reuseId = "KCBibleAppLogoCell"
    private let logo = UIImageView()
    private let nameLabel = UILabel()
    private let ring = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = KCDesign.surface
        contentView.layer.cornerRadius = KCDesign.Radius.md
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 1
        contentView.layer.borderColor = KCDesign.separator.cgColor

        ring.translatesAutoresizingMaskIntoConstraints = false
        ring.backgroundColor = .clear
        ring.layer.cornerRadius = 14
        ring.layer.cornerCurve = .continuous
        ring.clipsToBounds = true
        contentView.addSubview(ring)

        logo.translatesAutoresizingMaskIntoConstraints = false
        logo.contentMode = .scaleAspectFill
        logo.clipsToBounds = true
        logo.layer.cornerRadius = 12
        logo.layer.cornerCurve = .continuous
        ring.addSubview(logo)

        nameLabel.font = KCDesign.caption()
        nameLabel.textColor = .secondaryLabel
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(nameLabel)

        NSLayoutConstraint.activate([
            ring.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            ring.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            ring.widthAnchor.constraint(equalToConstant: 56),
            ring.heightAnchor.constraint(equalToConstant: 56),

            logo.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
            logo.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
            logo.widthAnchor.constraint(equalToConstant: 52),
            logo.heightAnchor.constraint(equalToConstant: 52),

            nameLabel.topAnchor.constraint(equalTo: ring.bottomAnchor, constant: 8),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
            nameLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -8),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(name: String, image: UIImage?, selected: Bool) {
        nameLabel.text = name
        logo.image = image
        accessibilityLabel = name
        accessibilityTraits = selected ? [.button, .selected] : .button
        if selected {
            contentView.layer.borderWidth = 2
            contentView.layer.borderColor = KCDesign.accent.cgColor
            contentView.backgroundColor = KCDesign.accentSoft
            nameLabel.textColor = KCDesign.accent
            nameLabel.font = KCDesign.preferred(.caption1, weight: .semibold)
        } else {
            contentView.layer.borderWidth = 1
            contentView.layer.borderColor = KCDesign.separator.cgColor
            contentView.backgroundColor = KCDesign.surface
            nameLabel.textColor = .secondaryLabel
            nameLabel.font = KCDesign.caption()
        }
    }
}

// MARK: - Branded create-name form (Lists / Themes — no system-blue alerts)

/// Polished form sheet for naming a new list or theme. Replaces default UIAlertController create flows.
final class KCNamedCreateViewController: UIViewController, UITextFieldDelegate {
    enum Kind {
        case list
        case theme

        var title: String {
            switch self {
            case .list: return String(localized: "Nova lista")
            case .theme: return String(localized: "Novo tema")
            }
        }

        var placeholder: String {
            switch self {
            case .list: return String(localized: "Nome da lista")
            case .theme: return String(localized: "Nome do tema")
            }
        }

        var lead: String {
            switch self {
            case .list: return String(localized: "Dê um nome curto para a sua lista de versículos.")
            case .theme: return String(localized: "Dê um nome curto para o seu tema pessoal.")
            }
        }

        var confirmTitle: String {
            switch self {
            case .list: return String(localized: "Criar lista")
            case .theme: return String(localized: "Criar tema")
            }
        }

        var symbol: String {
            switch self {
            case .list: return "bookmark.fill"
            case .theme: return "tag.fill"
            }
        }
    }

    private let kind: Kind
    private let onConfirm: (String) -> Void
    private let nameField = UITextField()
    private let confirmButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private var busy = false

    init(kind: Kind, onConfirm: @escaping (String) -> Void) {
        self.kind = kind
        self.onConfirm = onConfirm
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = kind.title
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: String(localized: "Cancelar"),
            style: .plain,
            target: self,
            action: #selector(cancel)
        )
        if let nav = navigationController {
            KCChrome.applyNavigationBarAppearance(to: nav.navigationBar)
        }

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = KCDesign.Space.md
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let iconWrap = UIView()
        iconWrap.translatesAutoresizingMaskIntoConstraints = false
        iconWrap.backgroundColor = KCDesign.accentSoft
        iconWrap.layer.cornerRadius = KCDesign.Radius.lg
        iconWrap.layer.cornerCurve = .continuous

        let icon = UIImageView(image: UIImage(systemName: kind.symbol))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = KCDesign.accent
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 28, weight: .semibold)
        iconWrap.addSubview(icon)

        let lead = UILabel()
        lead.text = kind.lead
        lead.font = KCDesign.rowSubtitle()
        lead.textColor = .secondaryLabel
        lead.numberOfLines = 0
        lead.adjustsFontForContentSizeCategory = true

        styleField(nameField, placeholder: kind.placeholder)
        nameField.delegate = self
        nameField.returnKeyType = .done
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        nameField.becomeFirstResponder()

        KCButtonStyle.applyPrimary(to: confirmButton, title: kind.confirmTitle)
        confirmButton.addTarget(self, action: #selector(confirm), for: .touchUpInside)
        confirmButton.isEnabled = false
        confirmButton.alpha = 0.45

        statusLabel.font = KCDesign.caption()
        statusLabel.textColor = KCDesign.danger
        statusLabel.numberOfLines = 0
        statusLabel.isHidden = true

        let iconRow = UIView()
        iconRow.translatesAutoresizingMaskIntoConstraints = false
        iconRow.addSubview(iconWrap)
        NSLayoutConstraint.activate([
            iconWrap.leadingAnchor.constraint(equalTo: iconRow.leadingAnchor),
            iconWrap.topAnchor.constraint(equalTo: iconRow.topAnchor),
            iconWrap.bottomAnchor.constraint(equalTo: iconRow.bottomAnchor),
            iconWrap.widthAnchor.constraint(equalToConstant: 64),
            iconWrap.heightAnchor.constraint(equalToConstant: 64),
            icon.centerXAnchor.constraint(equalTo: iconWrap.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconWrap.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 30),
            icon.heightAnchor.constraint(equalToConstant: 30),
        ])

        stack.addArrangedSubview(iconRow)
        stack.addArrangedSubview(lead)
        stack.addArrangedSubview(nameField)
        stack.addArrangedSubview(confirmButton)
        stack.addArrangedSubview(statusLabel)
        stack.setCustomSpacing(KCDesign.Space.lg, after: lead)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: KCDesign.Space.lg),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: KCDesign.Space.lg),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -KCDesign.Space.lg),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -KCDesign.Space.xl),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -KCDesign.Space.lg * 2),

            nameField.heightAnchor.constraint(equalToConstant: 52),
        ])
    }

    private func styleField(_ field: UITextField, placeholder: String) {
        field.placeholder = placeholder
        field.borderStyle = .none
        field.backgroundColor = KCDesign.surface
        field.layer.cornerRadius = KCDesign.Radius.md
        field.layer.cornerCurve = .continuous
        field.layer.borderWidth = 1
        field.layer.borderColor = KCDesign.separator.cgColor
        field.font = KCDesign.body()
        field.tintColor = KCDesign.accent
        field.clearButtonMode = .whileEditing
        field.autocapitalizationType = .sentences
        field.returnKeyType = .done
        let pad = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.leftView = pad
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        field.rightViewMode = .always
        field.accessibilityLabel = placeholder
    }

    @objc private func nameChanged() {
        let ok = !(nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        confirmButton.isEnabled = ok && !busy
        confirmButton.alpha = ok && !busy ? 1 : 0.45
        statusLabel.isHidden = true
    }

    @objc private func cancel() {
        dismiss(animated: true)
    }

    @objc private func confirm() {
        let name = (nameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !busy else { return }
        busy = true
        confirmButton.isEnabled = false
        confirmButton.alpha = 0.45
        nameField.resignFirstResponder()
        onConfirm(name)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        confirm()
        return true
    }

    func presentFailure(_ message: String) {
        busy = false
        nameChanged()
        statusLabel.text = message
        statusLabel.isHidden = false
    }

    func finishSuccess() {
        dismiss(animated: true)
    }
}

// MARK: - Person avatar (photo or initials)

/// Pure initials helper — unit-tested (Amigos → public profile).
enum KCPersonAvatarLogic {
    /// Up to two letters from display name; falls back to handle; else "?".
    static func initials(displayName: String, handle: String = "") -> String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = name
            .split(whereSeparator: { $0.isWhitespace || $0 == "@" })
            .map(String.init)
            .filter { !$0.isEmpty }
        if parts.count >= 2 {
            let a = parts[0].first.map(String.init) ?? ""
            let b = parts[1].first.map(String.init) ?? ""
            let pair = (a + b).uppercased()
            if !pair.isEmpty { return pair }
        }
        if let first = parts.first, let ch = first.first {
            return String(ch).uppercased()
        }
        let handleClean = handle.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "@", with: "")
        if let ch = handleClean.first {
            return String(ch).uppercased()
        }
        return "?"
    }
}

/// Circular avatar matching Perfil chrome: photo when available, otherwise initials.
final class KCAvatarView: UIView {
    private let imageView = UIImageView()
    private let initialsLabel = UILabel()
    private var loadTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = KCDesign.accentSoft
        layer.borderWidth = 2
        layer.borderColor = KCDesign.spine.withAlphaComponent(0.35).cgColor
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Foto do perfil")

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        addSubview(imageView)

        initialsLabel.translatesAutoresizingMaskIntoConstraints = false
        initialsLabel.textAlignment = .center
        initialsLabel.textColor = KCDesign.accent
        initialsLabel.font = KCDesign.preferred(.title1, weight: .semibold)
        initialsLabel.adjustsFontForContentSizeCategory = true
        initialsLabel.isHidden = true
        addSubview(initialsLabel)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            initialsLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            initialsLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            initialsLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            initialsLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.width, bounds.height) / 2
        let side = min(bounds.width, bounds.height)
        if side > 0 {
            let pointSize = max(14, side * 0.36)
            initialsLabel.font = .systemFont(ofSize: pointSize, weight: .semibold)
        }
    }

    func configure(displayName: String, handle: String, avatarUrl: String) {
        loadTask?.cancel()
        let initials = KCPersonAvatarLogic.initials(displayName: displayName, handle: handle)
        initialsLabel.text = initials
        showInitials()

        let trimmed = avatarUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), !trimmed.isEmpty else { return }
        loadTask = Task { [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard !Task.isCancelled, let image = UIImage(data: data) else { return }
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.imageView.image = image
                    self.imageView.isHidden = false
                    self.initialsLabel.isHidden = true
                }
            } catch {
                // Keep initials.
            }
        }
    }

    private func showInitials() {
        imageView.image = nil
        imageView.isHidden = true
        initialsLabel.isHidden = false
    }
}
