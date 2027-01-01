import QuickLook
import UIKit

// KA-27 — Fundamentos browse: cycles → lessons → lesson detail (cover, teacher, description,
// native reading (KA-28, FundamentosLessonReader.swift), PDF via QuickLook, video / live /
// Spotify links, "ask about this lesson"). UIKit only.

typealias FundamentosLesson = NativeAPIClient.FundamentosCatalogLessonDTO
typealias FundamentosCycle = NativeAPIClient.FundamentosCycleDTO
typealias FundamentosCatalog = NativeAPIClient.FundamentosCatalogDTO

// MARK: - Catalog cache (memory + disk)

/// Opens instantly from memory or a small JSON file in Caches; the network refresh replaces both.
@MainActor
enum FundamentosCatalogStore {
    private static var memory: FundamentosCatalog?

    static var fileURL: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("fundamentos-catalog-v2-\(AppLocale.apiCode).json")
    }

    static func cached() -> FundamentosCatalog? {
        if let memory { return memory }
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let dto = try? NativeAPIClient.decodeFundamentosCatalog(data: data)
        else { return nil }
        memory = dto
        return dto
    }

    static func store(_ dto: FundamentosCatalog) {
        memory = dto
        guard let url = fileURL, let data = try? JSONEncoder().encode(dto) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func refresh() async throws -> FundamentosCatalog {
        let dto = try await NativeAPIClient.fetchFundamentosCatalog()
        store(dto)
        return dto
    }

    /// Test seam: forget the in-memory copy (the disk file is left alone).
    static func testing_resetMemory() { memory = nil }
}

// MARK: - Search

/// Accent/case-insensitive search over lesson number, title, teacher and cycle.
enum FundamentosSearch {
    private static let stopWords: Set<String> = [
        "licao", "licoes", "leccion", "lecciones", "lesson", "lessons", "ciclo", "ciclos", "cycle", "cycles", "pastor", "por", "by",
    ]

    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "pt_BR"))
            .lowercased()
    }

    static func tokens(_ query: String) -> [String] {
        fold(query)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { !stopWords.contains($0) }
    }

    static func lessons(in catalog: FundamentosCatalog, matching query: String) -> [FundamentosLesson] {
        let toks = tokens(query)
        guard !toks.isEmpty else { return [] }
        var out: [FundamentosLesson] = []
        for cycle in catalog.cycles {
            let cycleText = "\(cycle.number) \(cycle.title)"
            for lesson in cycle.lessons where matches(lesson, extra: cycleText, tokens: toks) {
                out.append(lesson)
            }
        }
        for lesson in catalog.extras where matches(lesson, extra: "", tokens: toks) {
            out.append(lesson)
        }
        return out
    }

    static func matches(_ lesson: FundamentosLesson, extra: String, tokens: [String]) -> Bool {
        let numberText = lesson.number.map { String($0) } ?? String(lesson.lessonKey.dropFirst())
        let haystack = fold([numberText, lesson.title, lesson.author ?? "", lesson.cycleTitle ?? "", extra].joined(separator: " "))
        let words = Set(haystack.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        return tokens.allSatisfy { token in
            // Numbers match whole words only ("10" must not hit lesson 105).
            token.allSatisfy(\.isNumber) ? words.contains(token) : haystack.contains(token)
        }
    }
}

// MARK: - Formatting

enum FundamentosFormat {
    static func cycleLabel(_ number: Int) -> String {
        FundamentosL10n.s("Ciclo \(number)")
    }

    static func cycleLine(number: Int?, title: String?) -> String? {
        let t = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch (number, t.isEmpty) {
        case let (n?, false): return FundamentosL10n.s("Ciclo \(n) · \(t)")
        case let (n?, true): return cycleLabel(n)
        case (nil, false): return t
        default: return nil
        }
    }

    static func lessonCount(_ count: Int) -> String {
        count == 1 ? FundamentosL10n.s("1 lição") : FundamentosL10n.s("\(count) lições")
    }

    /// "Lição 105", "Lição 1.1" (decimal records keep their key), nil for specials.
    static func lessonLabel(_ lesson: FundamentosLesson) -> String? {
        if let n = lesson.number { return FundamentosL10n.s("Lição \(n)") }
        let key = lesson.lessonKey
        guard key.hasPrefix("L") else { return nil }
        let rest = String(key.dropFirst())
        guard !rest.isEmpty, rest.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
        return FundamentosL10n.s("Lição \(rest)")
    }

    /// Title without the "1.1 · " prefix decimal records carry (the label already says it).
    static func displayTitle(_ lesson: FundamentosLesson) -> String {
        let title = lesson.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if lesson.number == nil, lesson.lessonKey.hasPrefix("L") {
            let prefix = String(lesson.lessonKey.dropFirst()) + " · "
            if title.hasPrefix(prefix) { return String(title.dropFirst(prefix.count)) }
        }
        return title
    }

    static func duration(_ seconds: Int?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .short
        var calendar = Calendar.current
        calendar.locale = FundamentosL10n.locale
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(max(seconds, 60)))
    }

    static func author(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return FundamentosL10n.s("por \(name)")
    }

    /// Text placed in the question bar by "Ask about this lesson".
    static func askPrefill(_ lesson: FundamentosLesson) -> String {
        let title = displayTitle(lesson)
        if let n = lesson.number { return FundamentosL10n.s("Sobre a lição \(n), “\(title)”: ") }
        return FundamentosL10n.s("Sobre “\(title)”: ")
    }
}

// MARK: - Images (memory + disk cache)

/// Cover/avatar loader with a real cache: NSCache in memory (costed, so a
/// cycle full of covers does not evict itself) backed by files in Caches, so
/// leaving a cycle and coming back — or relaunching the app — paints covers
/// and teacher photos instantly instead of re-downloading ~1 MB PNG covers
/// that carry no HTTP cache headers. The downscaled image is what is stored.
@MainActor
final class FundamentosImageLoader {
    static let shared = FundamentosImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private var inflight: [NSString: Task<UIImage?, Never>] = [:]
    var session: URLSession = .shared

    /// Test seam: redirect the disk cache (tests must not touch real Caches).
    static var testing_directory: URL?

    static var directory: URL {
        if let testing_directory { return testing_directory }
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("fundamentos-images-v1", isDirectory: true)
    }

    init() {
        cache.countLimit = 400
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    private func key(_ url: URL, _ maxPixel: CGFloat) -> NSString {
        "\(Int(maxPixel))|\(url.absoluteString)" as NSString
    }

    /// Stable file name for a cache key (FNV-1a; collisions just re-download).
    static func diskFileName(forKey key: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return String(hash, radix: 16) + ".jpg"
    }

    private func diskURL(_ url: URL, _ maxPixel: CGFloat) -> URL {
        Self.directory.appendingPathComponent(
            Self.diskFileName(forKey: key(url, maxPixel) as String)
        )
    }

    private func remember(_ image: UIImage, forKey k: NSString) {
        let cost = Int(image.size.width * image.scale * image.size.height * image.scale) * 4
        cache.setObject(image, forKey: k, cost: max(cost, 1))
    }

    func cachedImage(_ url: URL, maxPixel: CGFloat) -> UIImage? {
        let k = key(url, maxPixel)
        if let hit = cache.object(forKey: k) { return hit }
        // Disk hit paints synchronously on re-entry — no placeholder flash.
        guard let data = try? Data(contentsOf: diskURL(url, maxPixel)),
              let image = UIImage(data: data)
        else { return nil }
        remember(image, forKey: k)
        return image
    }

    /// Test seam / write path: persist the downscaled image for later visits.
    func storeOnDisk(_ image: UIImage, url: URL, maxPixel: CGFloat) {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        let file = diskURL(url, maxPixel)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? data.write(to: file, options: .atomic)
        }
    }

    func image(_ url: URL, maxPixel: CGFloat) async -> UIImage? {
        let k = key(url, maxPixel)
        if let hit = cachedImage(url, maxPixel: maxPixel) { return hit }
        if let running = inflight[k] { return await running.value }
        let session = self.session
        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url)
            // Covers/avatars are effectively immutable; our disk cache above
            // is the authority, HTTP revalidation only adds latency.
            request.cachePolicy = .returnCacheDataElseLoad
            guard let result = try? await session.data(for: request),
                  let http = result.1 as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = UIImage(data: result.0)
            else { return nil }
            let pixelWidth = image.size.width * image.scale
            guard pixelWidth > maxPixel, image.size.width > 0 else { return image }
            // maxPixel is pixels; byPreparingThumbnail takes points.
            let scale = max(UIScreen.main.scale, 1)
            let target = CGSize(
                width: maxPixel / scale,
                height: (maxPixel * image.size.height / image.size.width / scale).rounded()
            )
            return await image.byPreparingThumbnail(ofSize: target) ?? image
        }
        inflight[k] = task
        let result = await task.value
        inflight[k] = nil
        if let result {
            remember(result, forKey: k)
            storeOnDisk(result, url: url, maxPixel: maxPixel)
        }
        return result
    }

    /// Test seam: forget in-memory copies (disk files are left alone).
    func testing_resetMemory() { cache.removeAllObjects() }
}

/// Image view that loads a remote image once (cached), with a quiet symbol placeholder.
class FundamentosRemoteImageView: UIImageView {
    private var task: Task<Void, Never>?
    private(set) var currentURL: URL?
    var maxPixel: CGFloat = 300
    var placeholderSymbol = "photo"

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        isAccessibilityElement = false
        showPlaceholder()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func setURL(_ url: URL?) {
        if let url, url == currentURL, contentMode == .scaleAspectFill { return }
        task?.cancel()
        currentURL = url
        guard let url else {
            showPlaceholder()
            return
        }
        if let hit = FundamentosImageLoader.shared.cachedImage(url, maxPixel: maxPixel) {
            show(hit)
            return
        }
        showPlaceholder()
        let pixels = maxPixel
        task = Task { @MainActor [weak self] in
            let loaded = await FundamentosImageLoader.shared.image(url, maxPixel: pixels)
            guard let self, !Task.isCancelled, self.currentURL == url, let loaded else { return }
            UIView.transition(with: self, duration: 0.18, options: .transitionCrossDissolve) {
                self.show(loaded)
            }
        }
    }

    func showPlaceholder() {
        backgroundColor = .secondarySystemFill
        tintColor = .tertiaryLabel
        contentMode = .center
        image = UIImage(systemName: placeholderSymbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .body))
    }

    private func show(_ loaded: UIImage) {
        backgroundColor = .clear
        contentMode = .scaleAspectFill
        image = loaded
    }
}

/// Circular teacher photo.
final class FundamentosAvatarView: FundamentosRemoteImageView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        placeholderSymbol = "person.fill"
        maxPixel = 192
        showPlaceholder()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

// MARK: - Rows

/// Tappable row container (cycle or lesson) used inside the home cards.
final class FundamentosTapRow: UIControl {
    private let action: () -> Void

    init(content: UIView, inset: NSDirectionalEdgeInsets, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: inset.top),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset.leading),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset.trailing),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset.bottom),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? KCDesign.accentSoft : .clear }
    }

    @objc private func tapped() {
        KCHaptics.selection()
        action()
    }
}

/// Cycle row: number badge, title, lesson count, chevron.
final class FundamentosCycleRowView: UIView {
    let titleLabel = UILabel()
    let countLabel = UILabel()

    init(cycle: FundamentosCycle) {
        super.init(frame: .zero)
        cycleName = FundamentosFormat.cycleLabel(cycle.number)
        let badge = UILabel()
        badge.text = "\(cycle.number)"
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

        titleLabel.text = cycle.title.trimmingCharacters(in: .whitespacesAndNewlines)
        titleLabel.font = KCDesign.preferred(.body, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 0
        titleLabel.textColor = .label
        countLabel.text = FundamentosFormat.lessonCount(cycle.lessons.count)
        countLabel.font = KCDesign.caption()
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = .secondaryLabel

        let texts = UIStackView(arrangedSubviews: [titleLabel, countLabel])
        texts.axis = .vertical
        texts.spacing = 2

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.tintColor = .tertiaryLabel
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [badge, texts, chevron])
        row.axis = .horizontal
        row.spacing = KCDesign.Space.sm
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    var accessibilitySummary: String {
        [cycleName, titleLabel.text, countLabel.text]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var cycleName = ""
}

/// Lesson row: cover thumbnail, "Lição N" overline, title, teacher (photo + name), what is available.
final class FundamentosLessonRowView: UIView {
    let thumb = FundamentosRemoteImageView(frame: .zero)
    let overline = UILabel()
    let titleLabel = UILabel()
    let avatar = FundamentosAvatarView(frame: .zero)
    let authorLabel = UILabel()
    private let authorRow = UIStackView()
    private let badges = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        thumb.maxPixel = 300
        thumb.layer.cornerRadius = KCDesign.Radius.sm
        thumb.layer.cornerCurve = .continuous
        thumb.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            thumb.widthAnchor.constraint(equalToConstant: 96),
            thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0 / 16.0),
        ])

        overline.font = KCDesign.preferred(.caption1, weight: .semibold)
        overline.adjustsFontForContentSizeCategory = true
        overline.textColor = KCDesign.accent
        overline.numberOfLines = 0
        titleLabel.font = KCDesign.preferred(.subheadline, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 0
        authorLabel.font = KCDesign.caption()
        authorLabel.adjustsFontForContentSizeCategory = true
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 0

        avatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 20),
            avatar.heightAnchor.constraint(equalToConstant: 20),
        ])
        authorRow.axis = .horizontal
        authorRow.spacing = 6
        authorRow.alignment = .center
        authorRow.addArrangedSubview(avatar)
        authorRow.addArrangedSubview(authorLabel)

        badges.axis = .horizontal
        badges.spacing = KCDesign.Space.xs
        badges.alignment = .center

        let texts = UIStackView(arrangedSubviews: [overline, titleLabel, authorRow, badges])
        texts.axis = .vertical
        texts.spacing = 4
        texts.alignment = .leading

        let row = UIStackView(arrangedSubviews: [thumb, texts])
        row.axis = .horizontal
        row.spacing = KCDesign.Space.sm
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func configure(_ lesson: FundamentosLesson, showCycle: Bool) {
        var top = [FundamentosFormat.lessonLabel(lesson)]
        if showCycle, let n = lesson.cycleNumber { top.append(FundamentosFormat.cycleLabel(n)) }
        let overlineText = top.compactMap { $0 }.joined(separator: " · ")
        overline.text = overlineText
        overline.isHidden = overlineText.isEmpty
        titleLabel.text = FundamentosFormat.displayTitle(lesson)
        if let author = lesson.author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            authorLabel.text = author
            avatar.setURL(NativeAPIClient.fundamentosAssetURL(lesson.authorAvatarUrl))
            authorRow.isHidden = false
        } else {
            authorRow.isHidden = true
        }
        thumb.setURL(NativeAPIClient.fundamentosAssetURL(lesson.thumbUrl))

        badges.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var available: [String] = []
        func badge(_ symbol: String, _ name: String) {
            let icon = UIImageView(image: UIImage(systemName: symbol))
            icon.tintColor = .tertiaryLabel
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption1)
            icon.isAccessibilityElement = false
            badges.addArrangedSubview(icon)
            available.append(name)
        }
        if lesson.pdfUrl != nil { badge("doc.text", FundamentosL10n.s("Apostila")) }
        if lesson.source("edited") != nil { badge("play.rectangle", FundamentosL10n.s("Vídeo")) }
        if lesson.source("live") != nil { badge("dot.radiowaves.left.and.right", FundamentosL10n.s("Live")) }
        badges.isHidden = badges.arrangedSubviews.isEmpty
        accessibilitySummary = ([overlineText, titleLabel.text ?? "", authorRow.isHidden ? "" : (authorLabel.text ?? "")] + available)
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    private(set) var accessibilitySummary = ""
}

/// Table cell wrapping a lesson row (cycle screen).
final class FundamentosLessonCell: UITableViewCell {
    static let reuseID = "fundamentos.lessonCell"
    let row = FundamentosLessonRowView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        kcApplyThemedGroupedCell()
        accessoryType = .disclosureIndicator
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: margins.topAnchor, constant: 2),
            row.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        kcApplyWarmSelectionBackground(style: .grouped, state: state)
    }

    func configure(_ lesson: FundamentosLesson, showCycle: Bool = false) {
        row.configure(lesson, showCycle: showCycle)
        accessibilityLabel = row.accessibilitySummary
        accessibilityIdentifier = "fundamentos.browse.\(lesson.lessonKey)"
    }
}


// MARK: - Reading-style cards (icon + name grid, like the Reading tab)

/// Tappable surface card (Reading category-card language: surface, Radius.lg, no shadow).
final class FundamentosCardControl: UIControl {
    private let action: () -> Void

    init(content: UIView, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        backgroundColor = KCDesign.surface
        layer.cornerRadius = KCDesign.Radius.lg
        layer.cornerCurve = .continuous
        clipsToBounds = true
        content.isUserInteractionEnabled = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? KCDesign.accentSoft : KCDesign.surface }
    }

    @objc private func tapped() {
        KCHaptics.selection()
        action()
    }
}

/// Cycle card: icon well, "Ciclo N" overline, title, lesson count.
final class FundamentosCycleCardView: UIView {
    private(set) var accessibilitySummary = ""

    init(cycle: FundamentosCycle) {
        super.init(frame: .zero)
        let well = UIView()
        well.backgroundColor = KCDesign.groupedBackground
        well.layer.cornerRadius = KCDesign.Radius.sm
        well.layer.cornerCurve = .continuous
        well.translatesAutoresizingMaskIntoConstraints = false
        let icon = UIImageView(image: UIImage(systemName: "books.vertical"))
        icon.tintColor = KCDesign.accent
        icon.contentMode = .scaleAspectFit
        icon.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(icon)

        let overline = UILabel()
        overline.text = FundamentosFormat.cycleLabel(cycle.number)
        overline.font = KCDesign.preferred(.caption1, weight: .semibold)
        overline.adjustsFontForContentSizeCategory = true
        overline.textColor = KCDesign.accent

        let title = UILabel()
        title.text = cycle.title.trimmingCharacters(in: .whitespacesAndNewlines)
        title.font = KCDesign.preferred(.subheadline, weight: .semibold)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .label
        title.numberOfLines = 3

        let count = UILabel()
        count.text = FundamentosFormat.lessonCount(cycle.lessons.count)
        count.font = KCDesign.caption()
        count.adjustsFontForContentSizeCategory = true
        count.textColor = .secondaryLabel

        let stack = UIStackView(arrangedSubviews: [well, overline, title, count])
        stack.axis = .vertical
        stack.spacing = 4
        stack.alignment = .leading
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
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 132),
        ])
        accessibilitySummary = [overline.text, title.text, count.text]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
}

/// Material action card: icon well, title, optional subtitle — the same card
/// language as the Fundamentos cycle cards, for the lesson detail grid.
final class FundamentosMaterialCardView: UIView {
    private(set) var accessibilitySummary = ""
    private let titleText: String
    private let wellView = UIView()
    private let iconView = UIImageView()
    private let subtitleLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private(set) var currentSymbol: String

    init(title: String, subtitle: String?, symbol: String) {
        titleText = title
        currentSymbol = symbol
        super.init(frame: .zero)
        let well = wellView
        well.backgroundColor = KCDesign.groupedBackground
        well.layer.cornerRadius = KCDesign.Radius.sm
        well.layer.cornerCurve = .continuous
        well.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(systemName: symbol)
        iconView.tintColor = KCDesign.accent
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(iconView)
        spinner.color = KCDesign.accent
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(spinner)

        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = KCDesign.preferred(.subheadline, weight: .semibold)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 3

        subtitleLabel.font = KCDesign.caption()
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2
        setSubtitle(subtitle)

        let stack = UIStackView(arrangedSubviews: [well, titleLabel, subtitleLabel])
        stack.axis = .vertical
        stack.spacing = 4
        stack.alignment = .leading
        stack.setCustomSpacing(KCDesign.Space.sm, after: well)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            well.widthAnchor.constraint(equalToConstant: 40),
            well.heightAnchor.constraint(equalToConstant: 40),
            iconView.centerXAnchor.constraint(equalTo: well.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: well.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 20),
            iconView.heightAnchor.constraint(equalToConstant: 20),
            spinner.centerXAnchor.constraint(equalTo: well.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: well.centerYAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func setSubtitle(_ text: String?) {
        subtitleLabel.text = text
        subtitleLabel.isHidden = (text ?? "").isEmpty
        accessibilitySummary = [titleText, text].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// PDF download state: the spinner takes the icon's place inside the well.
    func setBusy(_ busy: Bool) {
        if busy {
            iconView.isHidden = true
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
            iconView.isHidden = false
        }
    }

    /// Accent treatment for a special card (the lesson quiz): the icon well
    /// takes the soft accent fill the app already uses for selected chips
    /// and icon badges, so the card stands out from the neutral material
    /// cards in both light and dark mode.
    func setWellAccent(_ on: Bool) {
        wellView.backgroundColor = on ? KCDesign.accentSoft : KCDesign.groupedBackground
    }

    /// Swap the well symbol (a completed quiz shows the seal check).
    func setSymbol(_ symbol: String) {
        currentSymbol = symbol
        iconView.image = UIImage(systemName: symbol)
    }

    // Test seams.
    var testing_wellBackgroundColor: UIColor? { wellView.backgroundColor }
    var testing_currentSymbol: String { currentSymbol }
}

/// Lesson card: cover thumbnail, "Lição N" overline, title, teacher, availability badges.
final class FundamentosLessonCardView: UIView {
    private(set) var accessibilitySummary = ""
    private var baseSummary = ""
    private var hasAvailabilityBadges = false
    private let badgesRow = UIStackView()
    private let quizDoneIcon = UIImageView()

    init(lesson: FundamentosLesson) {
        super.init(frame: .zero)
        let thumb = FundamentosRemoteImageView(frame: .zero)
        thumb.maxPixel = 560
        thumb.translatesAutoresizingMaskIntoConstraints = false
        thumb.setURL(NativeAPIClient.fundamentosAssetURL(lesson.thumbUrl))

        let overline = UILabel()
        overline.text = FundamentosFormat.lessonLabel(lesson)
        overline.font = KCDesign.preferred(.caption1, weight: .semibold)
        overline.adjustsFontForContentSizeCategory = true
        overline.textColor = KCDesign.accent
        overline.isHidden = overline.text == nil

        let title = UILabel()
        title.text = FundamentosFormat.displayTitle(lesson)
        title.font = KCDesign.preferred(.subheadline, weight: .semibold)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .label
        title.numberOfLines = 3

        let authorRow = UIStackView()
        authorRow.axis = .horizontal
        authorRow.spacing = 6
        authorRow.alignment = .center
        let avatar = FundamentosAvatarView(frame: .zero)
        avatar.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 20),
            avatar.heightAnchor.constraint(equalToConstant: 20),
        ])
        let author = UILabel()
        author.font = KCDesign.caption()
        author.adjustsFontForContentSizeCategory = true
        author.textColor = .secondaryLabel
        author.numberOfLines = 1
        if let name = lesson.author?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            author.text = name
            avatar.setURL(NativeAPIClient.fundamentosAssetURL(lesson.authorAvatarUrl))
            authorRow.addArrangedSubview(avatar)
            authorRow.addArrangedSubview(author)
        } else {
            authorRow.isHidden = true
        }

        let badges = badgesRow
        badges.axis = .horizontal
        badges.spacing = KCDesign.Space.xs
        badges.alignment = .center
        var available: [String] = []
        func badge(_ symbol: String, _ name: String) {
            let icon = UIImageView(image: UIImage(systemName: symbol))
            icon.tintColor = .tertiaryLabel
            icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption1)
            icon.isAccessibilityElement = false
            badges.addArrangedSubview(icon)
            available.append(name)
        }
        if lesson.pdfUrl != nil { badge("doc.text", FundamentosL10n.s("Apostila")) }
        if lesson.source("edited") != nil { badge("play.rectangle", FundamentosL10n.s("Vídeo")) }
        if lesson.source("live") != nil { badge("dot.radiowaves.left.and.right", FundamentosL10n.s("Live")) }
        hasAvailabilityBadges = !available.isEmpty
        // Quiz completion rides the same badges row: an accent check that
        // only appears once the server-side progress says the lesson's
        // quiz is concluded (set via setQuizCompleted).
        quizDoneIcon.image = UIImage(systemName: "checkmark.circle.fill")
        quizDoneIcon.tintColor = KCDesign.accent
        quizDoneIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .caption1)
        quizDoneIcon.isAccessibilityElement = false
        quizDoneIcon.accessibilityIdentifier = "fundamentos.lesson.quizDone"
        quizDoneIcon.isHidden = true
        badges.addArrangedSubview(quizDoneIcon)
        badges.isHidden = !hasAvailabilityBadges

        let texts = UIStackView(arrangedSubviews: [overline, title, authorRow, badges])
        texts.axis = .vertical
        texts.spacing = 4
        texts.alignment = .leading
        texts.translatesAutoresizingMaskIntoConstraints = false

        addSubview(thumb)
        addSubview(texts)
        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor),
            thumb.leadingAnchor.constraint(equalTo: leadingAnchor),
            thumb.trailingAnchor.constraint(equalTo: trailingAnchor),
            thumb.heightAnchor.constraint(equalTo: thumb.widthAnchor, multiplier: 9.0 / 16.0),
            texts.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: KCDesign.Space.sm),
            texts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            texts.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            texts.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
        ])
        baseSummary = ([overline.text ?? "", title.text ?? "", author.text ?? ""] + available)
            .filter { !$0.isEmpty }.joined(separator: ", ")
        accessibilitySummary = baseSummary
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// Show/hide the accent quiz check in the badges row. Driven by the
    /// server-side quiz progress the cycle screen fetches — the card
    /// itself never decides completion.
    func setQuizCompleted(_ completed: Bool) {
        quizDoneIcon.isHidden = !completed
        badgesRow.isHidden = !(hasAvailabilityBadges || completed)
        let quizWord = FundamentosL10n.s("Quiz concluído")
        accessibilitySummary = completed
            ? (baseSummary.isEmpty ? quizWord : baseSummary + ", " + quizWord)
            : baseSummary
    }

    // Test seam.
    var testing_quizDoneHidden: Bool { quizDoneIcon.isHidden }
}

/// Equal-width card grid (2 columns, 3 on wide screens — same breakpoints as Reading).
enum FundamentosCardGrid {
    static func columns(for view: UIView) -> Int {
        view.bounds.width > 700 ? 3 : 2
    }

    static func make(cards: [UIView], columns: Int, id: String) -> UIView {
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = KCDesign.Space.sm
        grid.alignment = .fill
        grid.accessibilityIdentifier = id
        var index = 0
        while index < cards.count {
            let rowCards = Array(cards[index..<min(index + columns, cards.count)])
            let row = UIStackView(arrangedSubviews: rowCards)
            row.axis = .horizontal
            row.spacing = KCDesign.Space.sm
            row.alignment = .fill
            row.distribution = .fillEqually
            if rowCards.count < columns {
                for _ in rowCards.count..<columns { row.addArrangedSubview(UIView()) }
            }
            grid.addArrangedSubview(row)
            index += columns
        }
        return grid
    }
}

// MARK: - Cycle screen

final class FundamentosCycleViewController: UIViewController {
    let cycle: FundamentosCycle
    var testing_disableAutoState = false
    private var lessonCardViews: [String: FundamentosLessonCardView] = [:]

    init(cycle: FundamentosCycle) {
        self.cycle = cycle
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = FundamentosFormat.cycleLabel(cycle.number)
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
        view.accessibilityIdentifier = "fundamentos.cycle.\(cycle.number)"

        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.accessibilityIdentifier = "fundamentos.cycle.table"
        view.addSubview(scroll)

        let headerTitle = UILabel()
        headerTitle.text = cycle.title.trimmingCharacters(in: .whitespacesAndNewlines)
        headerTitle.font = KCDesign.preferred(.title2, weight: .bold)
        headerTitle.adjustsFontForContentSizeCategory = true
        headerTitle.numberOfLines = 0
        headerTitle.textColor = .label
        headerTitle.accessibilityTraits = .header
        let count = UILabel()
        count.text = FundamentosFormat.lessonCount(cycle.lessons.count)
        count.font = KCDesign.rowSubtitle()
        count.adjustsFontForContentSizeCategory = true
        count.textColor = .secondaryLabel

        let cards: [UIView] = cycle.lessons.map { lesson in
            let content = FundamentosLessonCardView(lesson: lesson)
            lessonCardViews[lesson.lessonKey] = content
            let card = FundamentosCardControl(content: content) { [weak self] in
                guard let self else { return }
                let detail = FundamentosLessonViewController(lesson: lesson)
                detail.testing_disableAutoState = self.testing_disableAutoState
                self.navigationController?.pushViewController(detail, animated: true)
            }
            card.accessibilityLabel = content.accessibilitySummary
            card.accessibilityIdentifier = "fundamentos.browse.\(lesson.lessonKey)"
            return card
        }
        let grid = FundamentosCardGrid.make(
            cards: cards,
            columns: FundamentosCardGrid.columns(for: view),
            id: "fundamentos.cycle.lessons"
        )

        let stack = UIStackView(arrangedSubviews: [headerTitle, count, grid])
        stack.axis = .vertical
        stack.spacing = 4
        stack.setCustomSpacing(KCDesign.Space.md, after: count)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: KCDesign.Space.sm),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: KCDesign.Space.md),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -KCDesign.Space.md),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -KCDesign.Space.lg),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshQuizCompletion()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        FundamentosNavBar.settleInlineBarAfterTransition(for: self)
    }

    /// Mark the lessons whose quiz the signed-in user already concluded —
    /// the accent check on the lesson card comes from the server-side
    /// progress, refreshed every time the cycle comes back into view.
    private func refreshQuizCompletion() {
        guard NativeAPIClient.hasBearer, !testing_disableAutoState else { return }
        Task { @MainActor [weak self] in
            guard let progress = try? await NativeAPIClient.fetchFundamentosQuizProgress() else { return }
            for row in progress.lessons where row.completed {
                self?.lessonCardViews[row.lessonKey]?.setQuizCompleted(true)
            }
        }
    }
}

// MARK: - PDF cache

/// Downloads a lesson PDF once into Caches/fundamentos-pdf with a readable file name
/// (that name is what QuickLook and the share sheet show).
enum FundamentosPDFCache {
    static var directory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("fundamentos-pdf", isDirectory: true)
    }

    static func fileName(for lesson: FundamentosLesson) -> String {
        var parts = ["Fundamentos"]
        if let label = FundamentosFormat.lessonLabel(lesson) { parts.append(label) }
        parts.append(FundamentosFormat.displayTitle(lesson))
        let raw = parts.joined(separator: " - ")
        let banned = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = raw.unicodeScalars.map { banned.contains($0) ? "-" : String($0) }.joined()
        return String(cleaned.prefix(120)).trimmingCharacters(in: .whitespaces) + ".pdf"
    }

    static func localFile(for lesson: FundamentosLesson) -> URL? {
        let url = directory.appendingPathComponent(fileName(for: lesson))
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
              size.intValue > 1024
        else { return nil }
        return url
    }

    static func download(_ lesson: FundamentosLesson, session: URLSession = .shared) async throws -> URL {
        if let existing = localFile(for: lesson) { return existing }
        guard let raw = lesson.pdfUrl, let remote = NativeAPIClient.fundamentosAssetURL(raw) else {
            throw URLError(.badURL)
        }
        let (temp, response) = try await session.download(from: remote)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        let handle = try FileHandle(forReadingFrom: temp)
        let head = try handle.read(upToCount: 5) ?? Data()
        try? handle.close()
        guard head.starts(with: Array("%PDF".utf8)) else { throw URLError(.cannotDecodeContentData) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dest = directory.appendingPathComponent(fileName(for: lesson))
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: temp, to: dest)
        return dest
    }
}

/// Pushed Fundamentos screens use an inline title. When pushed straight from the home (large title +
/// search bar) after the home was restored by a pop, iOS 26 can leave the bar background at the
/// home's large-title + search height, covering the top of the pushed screen. Re-laying out the bar
/// once the push settled collapses it to the inline height.
@MainActor
enum FundamentosNavBar {
    static func settleInlineBar(for vc: UIViewController) {
        guard let nav = vc.navigationController, nav.topViewController === vc else { return }
        let bar = nav.navigationBar
        // Make the bar re-evaluate its height for the inline item. The bar keeps preferring large
        // titles so the home still shows its large title when the user goes back.
        let preferred = bar.prefersLargeTitles
        vc.navigationItem.largeTitleDisplayMode = .never
        bar.prefersLargeTitles = false
        bar.setNeedsLayout()
        bar.layoutIfNeeded()
        bar.prefersLargeTitles = preferred
        bar.setNeedsLayout()
        bar.layoutIfNeeded()
        nav.view.setNeedsLayout()
        nav.view.layoutIfNeeded()
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
    }

    static func settleInlineBarAfterTransition(for vc: UIViewController) {
        settleInlineBar(for: vc)
        DispatchQueue.main.async { [weak vc] in
            guard let vc else { return }
            settleInlineBar(for: vc)
        }
    }
}

// MARK: - Lesson detail

final class FundamentosLessonViewController: UIViewController, QLPreviewControllerDataSource {
    let lesson: FundamentosLesson
    var testing_disableAutoState = false
    /// Test seam: overrides the catalog's quiz pilot-cycle list.
    var testing_quizPilotCycles: [Int]? = nil

    /// Fallback pilot cycles when the catalog has not loaded or was cached
    /// before the server stamped the field — mirrors the server default
    /// (fundConfig.quizPilotCycles: Ciclos 1–2).
    static let fallbackQuizPilotCycles = [1, 2]

    /// The pilot cycles that gate the quiz card: test seam → the cached
    /// catalog's server-stamped list → the fallback above.
    var quizPilotCycles: [Int] {
        testing_quizPilotCycles
            ?? FundamentosCatalogStore.cached()?.quizPilotCycles
            ?? Self.fallbackQuizPilotCycles
    }

    /// Pure gate decision (testable): the quiz card exists exactly for
    /// lessons whose cycle the server serves draft quizzes for.
    static func showsQuizCard(cycleNumber: Int?, pilotCycles: [Int]) -> Bool {
        guard let cycleNumber else { return false }
        return pilotCycles.contains(cycleNumber)
    }

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var pdfCard: FundamentosCardControl?
    private var pdfCardContent: FundamentosMaterialCardView?
    private var shareCard: FundamentosCardControl?
    private var quizCardContent: FundamentosMaterialCardView?
    private var previewURL: URL?
    private var pdfTask: Task<Void, Never>?

    init(lesson: FundamentosLesson) {
        self.lesson = lesson
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        title = FundamentosFormat.lessonLabel(lesson) ?? FundamentosL10n.s("Fundamentos")
        navigationItem.largeTitleDisplayMode = .never
        view.accessibilityIdentifier = "fundamentos.lessonDetail"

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
        build()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        FundamentosNavBar.settleInlineBarAfterTransition(for: self)
        refreshQuizProgress()
    }

    // MARK: Layout

    private func label(_ text: String, font: UIFont, color: UIColor = .label) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = font
        l.textColor = color
        l.numberOfLines = 0
        l.adjustsFontForContentSizeCategory = true
        return l
    }

    private func build() {
        if let thumbURL = NativeAPIClient.fundamentosAssetURL(lesson.thumbUrl) {
            let cover = FundamentosRemoteImageView(frame: .zero)
            cover.maxPixel = 1400
            cover.layer.cornerRadius = KCDesign.Radius.lg
            cover.layer.cornerCurve = .continuous
            cover.translatesAutoresizingMaskIntoConstraints = false
            cover.heightAnchor.constraint(equalTo: cover.widthAnchor, multiplier: 9.0 / 16.0).isActive = true
            cover.accessibilityIdentifier = "fundamentos.lesson.cover"
            cover.setURL(thumbURL)
            stack.addArrangedSubview(cover)
            stack.setCustomSpacing(KCDesign.Space.md, after: cover)
        }

        if let cycle = FundamentosFormat.cycleLine(number: lesson.cycleNumber, title: lesson.cycleTitle) {
            stack.addArrangedSubview(label(cycle, font: KCDesign.preferred(.footnote, weight: .semibold), color: KCDesign.accent))
        }
        let titleLabel = label(FundamentosFormat.displayTitle(lesson), font: KCDesign.preferred(.title2, weight: .bold))
        titleLabel.accessibilityTraits = .header
        titleLabel.accessibilityIdentifier = "fundamentos.lesson.title"
        stack.addArrangedSubview(titleLabel)

        if let author = FundamentosFormat.author(lesson.author) {
            let avatar = FundamentosAvatarView(frame: .zero)
            avatar.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                avatar.widthAnchor.constraint(equalToConstant: 36),
                avatar.heightAnchor.constraint(equalToConstant: 36),
            ])
            avatar.setURL(NativeAPIClient.fundamentosAssetURL(lesson.authorAvatarUrl))
            let name = label(author, font: KCDesign.rowSubtitle(), color: .secondaryLabel)
            let row = UIStackView(arrangedSubviews: [avatar, name])
            row.axis = .horizontal
            row.spacing = KCDesign.Space.xs
            row.alignment = .center
            row.isAccessibilityElement = true
            row.accessibilityLabel = author
            stack.addArrangedSubview(row)
        }

        if let description = lesson.description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
            let text = label(description, font: KCDesign.body())
            text.accessibilityIdentifier = "fundamentos.lesson.description"
            stack.setCustomSpacing(KCDesign.Space.md, after: stack.arrangedSubviews.last ?? titleLabel)
            stack.addArrangedSubview(text)
        }

        let section = label(
            FundamentosL10n.s("Material da lição").uppercased(with: FundamentosL10n.locale),
            font: KCDesign.sectionHeader(),
            color: .secondaryLabel
        )
        section.accessibilityTraits = .header
        stack.setCustomSpacing(KCDesign.Space.lg, after: stack.arrangedSubviews.last ?? titleLabel)
        stack.addArrangedSubview(section)

        // Native reading is the primary action; the PDF stays as the secondary one.
        stack.addArrangedSubview(makeAction(
            title: FundamentosL10n.s("Ler lição"),
            subtitle: FundamentosL10n.s("Texto completo da apostila"),
            symbol: "text.book.closed",
            prominent: true,
            id: "fundamentos.lesson.read"
        ) { [weak self] in self?.openReader() })

        // Secondary actions live in a grid of the same cards the Fundamentos
        // home uses (FundamentosCardControl + cycle-card content), so the
        // section takes far less vertical space than the old pill list.
        var tiles: [UIView] = []
        if lesson.pdfUrl != nil {
            let pdfContent = FundamentosMaterialCardView(
                title: FundamentosL10n.s("Ver apostila (PDF)"),
                subtitle: FundamentosL10n.s("Abrir, salvar ou compartilhar"),
                symbol: "doc.richtext"
            )
            let pdf = FundamentosCardControl(content: pdfContent) { [weak self] in self?.openPDF() }
            pdf.accessibilityLabel = pdfContent.accessibilitySummary
            pdf.accessibilityIdentifier = "fundamentos.lesson.pdf"
            pdfCard = pdf
            pdfCardContent = pdfContent
            tiles.append(pdf)
            let share = makeMaterialCard(
                title: FundamentosL10n.s("Compartilhar PDF"),
                subtitle: nil,
                symbol: "square.and.arrow.up",
                id: "fundamentos.lesson.share"
            ) { [weak self] in self?.sharePDF() }
            shareCard = share
            tiles.append(share)
        } else {
            let none = label(FundamentosL10n.s("Esta lição ainda não tem apostila em PDF."), font: KCDesign.caption(), color: .secondaryLabel)
            none.accessibilityIdentifier = "fundamentos.lesson.noPdf"
            stack.addArrangedSubview(none)
        }

        if let video = lesson.source("edited"), let url = URL(string: video.url) {
            tiles.append(makeMaterialCard(
                title: FundamentosL10n.s("Assistir ao vídeo"),
                subtitle: FundamentosFormat.duration(video.durationS),
                symbol: "play.rectangle",
                id: "fundamentos.lesson.video"
            ) { [weak self] in self?.open(url) })
        }
        if let live = lesson.source("live"), let url = URL(string: live.url) {
            tiles.append(makeMaterialCard(
                title: FundamentosL10n.s("Assistir à live"),
                subtitle: FundamentosFormat.duration(live.durationS),
                symbol: "dot.radiowaves.left.and.right",
                id: "fundamentos.lesson.live"
            ) { [weak self] in self?.open(url) })
        }
        if let spotify = NativeAPIClient.fundamentosAssetURL(lesson.spotifyUrl) {
            tiles.append(makeMaterialCard(
                title: FundamentosL10n.s("Ouvir no Spotify"),
                subtitle: nil,
                symbol: "headphones",
                id: "fundamentos.lesson.spotify"
            ) { [weak self] in self?.open(spotify) })
        }
        tiles.append(makeMaterialCard(
            title: FundamentosL10n.s("Perguntar sobre esta lição"),
            subtitle: nil,
            symbol: "sparkle.magnifyingglass",
            id: "fundamentos.lesson.ask"
        ) { [weak self] in self?.ask() })
        // Quiz pilot (board idea #6): the card shows for the cycles the
        // SERVER marks as pilot in the catalog (quizPilotCycles) — the
        // same list the quiz endpoints enforce, so the gate is data-driven
        // and a new cycle opens without an app update. The fallback matches
        // the server default for catalogs cached before the field existed.
        if Self.showsQuizCard(cycleNumber: lesson.cycleNumber, pilotCycles: quizPilotCycles) {
            let quizContent = FundamentosMaterialCardView(
                title: FundamentosL10n.s("Quiz da lição"),
                subtitle: FundamentosL10n.s("12 perguntas · ganhe o badge da lição"),
                symbol: "rectangle.stack"
            )
            // The quiz is the one material card that is a game with a badge
            // at stake: it carries the accent well so it does not blend in
            // with the neutral document/media cards around it.
            quizContent.setWellAccent(true)
            let quiz = FundamentosCardControl(content: quizContent) { [weak self] in self?.openQuiz() }
            quiz.accessibilityLabel = quizContent.accessibilitySummary
            quiz.accessibilityIdentifier = "fundamentos.lesson.quiz"
            quizCardContent = quizContent
            tiles.append(quiz)
        }
        if !tiles.isEmpty {
            stack.addArrangedSubview(FundamentosCardGrid.make(
                cards: tiles,
                columns: FundamentosCardGrid.columns(for: view),
                id: "fundamentos.lesson.materialGrid"
            ))
        }

        let credit = label(
            FundamentosL10n.s("Conteúdo do projeto Fundamentos, usado com autorização."),
            font: KCDesign.caption(),
            color: .secondaryLabel
        )
        stack.setCustomSpacing(KCDesign.Space.lg, after: stack.arrangedSubviews.last ?? credit)
        stack.addArrangedSubview(credit)
    }

    private func makeAction(
        title: String,
        subtitle: String?,
        symbol: String,
        prominent: Bool = false,
        id: String,
        action: @escaping () -> Void
    ) -> UIButton {
        var config = prominent ? KCButtonStyle.prominentConfiguration() : KCButtonStyle.glassConfiguration()
        config.title = title
        config.subtitle = subtitle
        config.image = UIImage(systemName: symbol)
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
        config.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = KCDesign.caption()
            return out
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        button.contentHorizontalAlignment = .leading
        button.accessibilityIdentifier = id
        return button
    }

    /// Secondary actions reuse the Fundamentos home card pattern end to end:
    /// FundamentosMaterialCardView content (cycle-card metrics) inside the
    /// FundamentosCardControl shell, laid out by FundamentosCardGrid.
    private func makeMaterialCard(
        title: String,
        subtitle: String?,
        symbol: String,
        id: String,
        action: @escaping () -> Void
    ) -> FundamentosCardControl {
        let content = FundamentosMaterialCardView(title: title, subtitle: subtitle, symbol: symbol)
        let card = FundamentosCardControl(content: content, action: action)
        card.accessibilityLabel = content.accessibilitySummary
        card.accessibilityIdentifier = id
        return card
    }

    // MARK: Actions

    private func open(_ url: URL) {
        KCHaptics.selection()
        UIApplication.shared.open(url)
    }

    private func openReader() {
        KCHaptics.light()
        let reader = FundamentosLessonReaderViewController(lesson: lesson)
        reader.testing_disableAutoState = testing_disableAutoState
        navigationController?.pushViewController(reader, animated: true)
    }

    private func ask() {
        KCHaptics.light()
        let prefill = FundamentosFormat.askPrefill(lesson)
        let push: () -> Void = { [weak self] in
            guard let self else { return }
            let conversation = FundamentosConversationViewController(prefill: prefill)
            conversation.testing_disableAutoState = self.testing_disableAutoState
            self.navigationController?.pushViewController(conversation, animated: true)
        }
        guard NativeAPIClient.hasBearer || testing_disableAutoState else {
            let signIn = NativeSignInViewController()
            signIn.onSignedIn = {
                NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
                push()
            }
            let nav = UINavigationController(rootViewController: signIn)
            nav.modalPresentationStyle = .fullScreen
            present(nav, animated: true)
            return
        }
        push()
    }

    /// Quiz entry: points and progress belong to an account, so it takes
    /// the same sign-in gate as "ask about this lesson".
    private func openQuiz() {
        KCHaptics.light()
        let push: () -> Void = { [weak self] in
            guard let self else { return }
            let quiz = FundamentosQuizViewController(lesson: lesson)
            quiz.testing_disableAutoState = self.testing_disableAutoState
            self.navigationController?.pushViewController(quiz, animated: true)
        }
        guard NativeAPIClient.hasBearer || testing_disableAutoState else {
            let signIn = NativeSignInViewController()
            signIn.onSignedIn = {
                NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
                push()
            }
            let nav = UINavigationController(rootViewController: signIn)
            nav.modalPresentationStyle = .fullScreen
            present(nav, animated: true)
            return
        }
        push()
    }

    /// The quiz card subtitle mirrors the server-side progress (best score,
    /// completion) whenever the lesson screen comes back into view.
    private func refreshQuizProgress() {
        guard let content = quizCardContent,
              NativeAPIClient.hasBearer, !testing_disableAutoState
        else { return }
        let key = lesson.lessonKey
        Task { @MainActor [weak self] in
            guard let progress = try? await NativeAPIClient.fetchFundamentosQuizProgress(),
                  let self,
                  let row = progress.lessons.first(where: { $0.lessonKey == key })
            else { return }
            if row.completed {
                // Unmistakable completion: seal check in the accent well and
                // "Concluído" leading the subtitle with score and points.
                content.setSymbol("checkmark.seal.fill")
                content.setSubtitle(FundamentosL10n.s("Concluído · \(row.bestCorrect) de 12 · \(row.bestPoints) pts"))
            } else if row.attempts > 0 {
                content.setSubtitle(FundamentosL10n.s("Melhor: \(row.bestCorrect) de 12"))
            }
        }
    }

    private func setPDFBusy(_ busy: Bool) {
        pdfCardContent?.setBusy(busy)
        pdfCardContent?.setSubtitle(busy ? FundamentosL10n.s("Baixando apostila…") : FundamentosL10n.s("Abrir, salvar ou compartilhar"))
        pdfCard?.isEnabled = !busy
        shareCard?.isEnabled = !busy
    }

    private func withPDF(_ then: @escaping (URL) -> Void) {
        guard pdfTask == nil else { return }
        if let local = FundamentosPDFCache.localFile(for: lesson) {
            then(local)
            return
        }
        setPDFBusy(true)
        let lesson = self.lesson
        pdfTask = Task { @MainActor [weak self] in
            do {
                let url = try await FundamentosPDFCache.download(lesson)
                guard let self else { return }
                self.pdfTask = nil
                self.setPDFBusy(false)
                then(url)
            } catch {
                guard let self else { return }
                self.pdfTask = nil
                self.setPDFBusy(false)
                if !(error is CancellationError) { self.showPDFError() }
            }
        }
    }

    private func openPDF() {
        KCHaptics.selection()
        withPDF { [weak self] url in
            guard let self else { return }
            self.previewURL = url
            let preview = QLPreviewController()
            preview.dataSource = self
            self.present(preview, animated: true)
        }
    }

    private func sharePDF() {
        KCHaptics.selection()
        withPDF { [weak self] url in
            guard let self else { return }
            let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            if let popover = activity.popoverPresentationController {
                popover.sourceView = self.shareCard ?? self.view
                popover.sourceRect = (self.shareCard ?? self.view).bounds
            }
            self.present(activity, animated: true)
        }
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
