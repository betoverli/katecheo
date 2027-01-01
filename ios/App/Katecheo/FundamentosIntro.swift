import UIKit

/// Seen flag for the Fundamentos first-visit intro (v1.4.4). Per-device:
/// the intro explains the tab itself, not an account, so it is not synced.
enum FundamentosIntroStore {
    static let seenKey = "fundamentos.introSeen.v1"

    static func shouldPresent(defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: seenKey)
    }

    static func markSeen(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seenKey)
    }

    /// Unit-test seam — clear the flag without a process relaunch.
    static func resetForTesting(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: seenKey)
    }
}

/// First-visit intro for the Fundamentos tab: the stylized tree, what the
/// study is, and a single "Começar" that dismisses and marks the intro seen.
/// The same sheet is replayed on demand from Perfil → Configuração →
/// "Ver introdução" — the seen flag never blocks a manual replay.
final class FundamentosIntroViewController: UIViewController {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        KCChrome.styleScreen(view)
        view.accessibilityIdentifier = "fundamentos.intro"

        let tree = UIImageView(image: FundamentosTreeArtwork.image)
        tree.contentMode = .scaleAspectFit
        tree.tintColor = .label
        tree.accessibilityIdentifier = "fundamentos.intro.tree"
        tree.setContentHuggingPriority(.required, for: .vertical)

        let title = UILabel()
        title.text = String(localized: "Bem-vindo ao Fundamentos")
        title.font = KCDesign.screenTitle()
        title.textColor = .label
        title.textAlignment = .center
        title.numberOfLines = 0
        title.accessibilityIdentifier = "fundamentos.intro.title"

        let body = UILabel()
        body.text = String(localized: "Um estudo para construir a fé sobre bases firmes. São 15 ciclos de lições para caminhar passo a passo: ler a lição, meditar nas referências e responder ao quiz ao final de cada uma.")
        body.font = KCDesign.body()
        body.textColor = .secondaryLabel
        body.numberOfLines = 0
        body.accessibilityIdentifier = "fundamentos.intro.body"

        let startButton = UIButton(type: .system)
        // Catalog key "Começar no Fundamentos" carries pt "Começar" / en
        // "Start" / es "Empezar" — the plain "Começar" key is the onboarding
        // button, whose en text is "Get started".
        KCButtonStyle.applyPrimary(to: startButton, title: String(localized: "Começar no Fundamentos"))
        startButton.accessibilityIdentifier = "fundamentos.intro.start"
        startButton.addAction(UIAction { [weak self] _ in self?.startTapped() }, for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [tree, title, body, startButton])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = KCDesign.Space.md
        stack.setCustomSpacing(KCDesign.Space.lg, after: tree)
        stack.setCustomSpacing(KCDesign.Space.xl, after: body)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            tree.heightAnchor.constraint(equalToConstant: 88),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: KCDesign.Space.xl),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: KCDesign.Space.lg),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -KCDesign.Space.lg),
        ])
    }

    private func startTapped() {
        FundamentosIntroStore.markSeen(defaults: defaults)
        dismiss(animated: true)
    }

    /// Present the intro sheet (KCSheetPresenter is the app's standard sheet).
    static func present(from host: UIViewController, defaults: UserDefaults = .standard) {
        let intro = FundamentosIntroViewController(defaults: defaults)
        KCSheetPresenter.present(intro, from: host)
    }

    /// First-visit presentation: only while the seen flag is unset.
    /// Returns whether the sheet was presented.
    @discardableResult
    static func presentIfNeeded(from host: UIViewController, defaults: UserDefaults = .standard) -> Bool {
        guard FundamentosIntroStore.shouldPresent(defaults: defaults) else { return false }
        present(from: host, defaults: defaults)
        return true
    }
}

// MARK: - Fundamentos tree artwork

/// The approved stylized Fundamentos tree (from the official lesson-cover
/// art): white template artwork — branches carved transparent through the
/// canopy, trunk/roots as outline only. The PNG bytes ride in source as
/// base64 because the repo's GitHub write path (MCP push_files /
/// create_or_update_file) carries UTF-8 text only and cannot commit binary
/// assets; the decoded image is byte-identical to the approved @3x render
/// (80×75, scale 3 → ~27×25 pt). The base64 rides as an array of short
/// quoted chunks joined at first use: Swift does not concatenate adjacent
/// string literals, and one-chunk-per-line keeps the payload auditable.
enum FundamentosTreeArtwork {
    static let image: UIImage? = {
        guard let data = Data(base64Encoded: base64Chunks.joined()) else { return nil }
        return UIImage(data: data, scale: 3)?.withRenderingMode(.alwaysTemplate)
    }()

    private static let base64Chunks: [String] = [
        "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",
        "RU5ErkJggg==",
    ]
}
