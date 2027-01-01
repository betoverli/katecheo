import XCTest
@testable import Katecheo

/// v1.4.4 — Fundamentos tree tab icon + first-visit intro sheet:
/// (a) the tab uses the tree template image, not the SF symbol;
/// (b) the intro auto-presents only while the seen flag is unset, and
///     "Começar" sets it;
/// (c) Configuração → "Ver introdução" presents the intro even with the
///     flag set.
@MainActor
final class FundamentosIntroTests: XCTestCase {

    // MARK: (a) Tab icon

    func testFundamentosTab_usesTreeImageNotSFSymbol() {
        let tabs = NativeRootTabBarController()
        tabs.loadViewIfNeeded()
        let item = tabs.viewControllers?[NativeRootTabBarController.fundamentosIndex].tabBarItem
        let tree = FundamentosTreeArtwork.image
        XCTAssertNotNil(tree, "the embedded Fundamentos tree artwork must decode")
        // Compare pixels (pngData), never UIImage identity: UITabBarItem
        // read-back does not preserve instance identity — UIKit can hand
        // back a different UIImage instance for `image`/`selectedImage`
        // even when production passed one shared instance (Codemagic
        // build index 40 failed on exactly that identity assertion).
        // The product invariant is "both tab states render the approved
        // tree artwork" — a pixel claim, not an identity claim. Do not
        // "fix" this back to XCTAssertEqual on the UIImages themselves.
        let treePNG = tree?.pngData()
        XCTAssertNotNil(treePNG, "the tree artwork encodes to PNG")
        XCTAssertEqual(item?.image?.pngData(), treePNG, "tab image is the stylized tree")
        XCTAssertEqual(item?.selectedImage?.pngData(), treePNG, "selected image is the same tree artwork")
        XCTAssertEqual(item?.image?.pngData(), item?.selectedImage?.pngData(), "both tab states render identical pixels")
        XCTAssertEqual(item?.image?.renderingMode, .alwaysTemplate, "template image — the tab bar tints it like the SF symbols it replaces")
        XCTAssertEqual(item?.selectedImage?.renderingMode, .alwaysTemplate, "selected image is also a template image")
        XCTAssertEqual(item?.image?.size, item?.selectedImage?.size, "both states share the artwork's size")
        XCTAssertNotEqual(item?.image?.pngData(), UIImage(systemName: "text.book.closed")?.pngData(), "not the old SF symbol")
        XCTAssertEqual(item?.accessibilityIdentifier, "tab.fundamentos")
        XCTAssertEqual(item?.accessibilityLabel, "Fundamentos")
    }

    // MARK: (b) First-visit gating

    func testIntroStore_flagGatesPresentation() {
        let defaults = UserDefaults(suiteName: "test.fundamentosIntro.\(UUID().uuidString)")!
        XCTAssertTrue(FundamentosIntroStore.shouldPresent(defaults: defaults), "unset flag → present")
        FundamentosIntroStore.markSeen(defaults: defaults)
        XCTAssertFalse(FundamentosIntroStore.shouldPresent(defaults: defaults), "seen flag → never auto-present again")
    }

    func testIntro_presentIfNeeded_presentsOnlyWhenFlagUnset_andStartMarksSeen() throws {
        let defaults = UserDefaults(suiteName: "test.fundamentosIntro.\(UUID().uuidString)")!
        let host = UIViewController()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.loadViewIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        XCTAssertTrue(
            FundamentosIntroViewController.presentIfNeeded(from: host, defaults: defaults),
            "first visit presents the intro"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let sheetNav = try XCTUnwrap(host.presentedViewController as? UINavigationController, "the intro is presented in the standard sheet nav")
        let intro = try XCTUnwrap(sheetNav.viewControllers.first as? FundamentosIntroViewController, "the presented sheet's root is the Fundamentos intro")
        intro.loadViewIfNeeded()

        // "Começar" sets the flag and dismisses.
        let start = try XCTUnwrap(Self.find("fundamentos.intro.start", in: intro.view) as? UIButton, "intro carries the Começar button")
        start.sendActions(for: .touchUpInside)
        XCTAssertFalse(
            FundamentosIntroStore.shouldPresent(defaults: defaults),
            "Começar marks the intro seen"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertNil(host.presentedViewController, "Começar dismisses the sheet")

        XCTAssertFalse(
            FundamentosIntroViewController.presentIfNeeded(from: host, defaults: defaults),
            "with the flag set, the intro never auto-presents again"
        )
        window.isHidden = true
    }

    // MARK: (c) Settings replay

    func testSettingsIntroRow_invokesReplayClosure() {
        var called = false
        let settings = ProfileSettingsViewController(
            meProvider: { nil },
            onChanged: {},
            onReplayIntro: { called = true }
        )
        settings.loadViewIfNeeded()
        // Row order: Aparência, Idioma, App da Bíblia, Avisos, Ver introdução, Sobre e ajuda.
        settings.tableView(settings.tableView, didSelectRowAt: IndexPath(row: 4, section: 0))
        XCTAssertTrue(called, "the Introdução row fires the replay closure")
    }

    func testProfile_presentFundamentosIntro_evenWhenFlagSeen() {
        let key = FundamentosIntroStore.seenKey
        let prior = UserDefaults.standard.object(forKey: key)
        defer {
            if let prior {
                UserDefaults.standard.set(prior, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        FundamentosIntroStore.markSeen()
        XCTAssertFalse(FundamentosIntroStore.shouldPresent(), "precondition: flag set")

        let profile = ProfileViewController()
        let nav = UINavigationController(rootViewController: profile)
        KCChrome.style(navigationController: nav)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        profile.loadViewIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))

        profile.presentFundamentosIntro()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let sheetNav = profile.presentedViewController as? UINavigationController
        XCTAssertTrue(
            sheetNav?.viewControllers.first is FundamentosIntroViewController,
            "the settings replay presents the intro regardless of the seen flag"
        )
        profile.dismiss(animated: false)
        window.isHidden = true
    }

    // MARK: Helpers

    private static func find(_ identifier: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == identifier { return view }
        for sub in view.subviews {
            if let hit = find(identifier, in: sub) { return hit }
        }
        return nil
    }
}
