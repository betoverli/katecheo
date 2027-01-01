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
/// (80×75, scale 3 → ~27×25 pt).
enum FundamentosTreeArtwork {
    static let image: UIImage? = {
        guard let data = Data(base64Encoded: base64PNG) else { return nil }
        return UIImage(data: data, scale: 3)?.withRenderingMode(.alwaysTemplate)
    }()

    private static let base64PNG =
        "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"
        "odA1ULNoowAAAABJRU5ErkJggg=="
}
