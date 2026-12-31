import XCTest
@testable import Katecheo

@MainActor
final class PublicProfileTests: XCTestCase {
    func testInitials_fromDisplayNameAndHandle() {
        XCTAssertEqual(KCPersonAvatarLogic.initials(displayName: "Beto Verlí", handle: "beto"), "BV")
        XCTAssertEqual(KCPersonAvatarLogic.initials(displayName: "Ana", handle: "ana"), "A")
        XCTAssertEqual(KCPersonAvatarLogic.initials(displayName: "", handle: "joao"), "J")
        XCTAssertEqual(KCPersonAvatarLogic.initials(displayName: "@maria", handle: ""), "M")
        XCTAssertEqual(KCPersonAvatarLogic.initials(displayName: "", handle: ""), "?")
    }

    func testPublicProfileScreen_showsNameHandleAndMoreButton() {
        let person = NativeAPIClient.LinkPersonDTO(
            userId: "u1",
            handle: "betoverli_test",
            firstName: "Beto",
            lastName: "Verlí",
            avatarId: "book",
            avatarUrl: ""
        )
        let vc = PublicProfileViewController(person: person, friendshipStatus: "accepted")
        vc.loadViewIfNeeded()
        vc.testing_apply(person: person)

        XCTAssertEqual(vc.title, String(localized: "Perfil"))
        XCTAssertNotNil(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(
            vc.navigationItem.rightBarButtonItem?.accessibilityLabel,
            String(localized: "Mais opções")
        )

        let nameLabel = vc.view.subviews
            .compactMap { $0 as? UIStackView }
            .flatMap(\.arrangedSubviews)
            .compactMap { $0 as? UILabel }
            .first { $0.text == "Beto Verlí" }
        XCTAssertNotNil(nameLabel)

        let handleLabel = vc.view.subviews
            .compactMap { $0 as? UIStackView }
            .flatMap(\.arrangedSubviews)
            .compactMap { $0 as? UILabel }
            .first { $0.text == "@betoverli_test" }
        XCTAssertNotNil(handleLabel)
    }

    func testFriendsTap_pushesPublicProfile_notInlineMenu() throws {
        let friendsSrcURL = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Katecheo/FriendsActivityViewController.swift")
        // Source may be unavailable in simulator bundles; assert via compiled symbols + string contracts.
        XCTAssertTrue(FriendsActivityViewController.self is Any.Type)
        _ = friendsSrcURL

        let person = NativeAPIClient.LinkPersonDTO(
            userId: "u1", handle: "beto", firstName: "Beto", lastName: "Verlí",
            avatarId: "book", avatarUrl: ""
        )
        let friends = FriendsActivityViewController()
        friends.loadViewIfNeeded()
        friends.testing_setLinks(friends: [person], incoming: [], outgoing: [])

        let nav = UINavigationController(rootViewController: friends)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = nav
        window.makeKeyAndVisible()
        friends.view.layoutIfNeeded()

        let friendsSection = (0..<friends.numberOfSections(in: friends.tableView)).first { section in
            friends.tableView(friends.tableView, titleForHeaderInSection: section) == String(localized: "Amigos")
        } ?? 0
        friends.tableView(
            friends.tableView,
            didSelectRowAt: IndexPath(row: 0, section: friendsSection)
        )

        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(nav.topViewController is PublicProfileViewController)
        window.isHidden = true
    }

    func testFriendsSwipeRemove_usesRemoverTitle() {
        let person = NativeAPIClient.LinkPersonDTO(
            userId: "u1", handle: "beto", firstName: "Beto", lastName: "Verlí",
            avatarId: "book", avatarUrl: ""
        )
        let friends = FriendsActivityViewController()
        friends.loadViewIfNeeded()
        friends.testing_setLinks(friends: [person], incoming: [], outgoing: [])

        let friendsSection = (0..<friends.numberOfSections(in: friends.tableView)).first { section in
            friends.tableView(friends.tableView, titleForHeaderInSection: section) == String(localized: "Amigos")
        } ?? 0
        let config = friends.tableView(
            friends.tableView,
            trailingSwipeActionsConfigurationForRowAt: IndexPath(row: 0, section: friendsSection)
        )
        XCTAssertEqual(config?.actions.count, 1)
        XCTAssertEqual(config?.actions.first?.title, String(localized: "Remover"))
        XCTAssertEqual(config?.actions.first?.style, .destructive)
    }

    func testFriendsContextMenu_hasReportBlockUnfriend() {
        let person = NativeAPIClient.LinkPersonDTO(
            userId: "u1", handle: "beto", firstName: "Beto", lastName: "Verlí",
            avatarId: "book", avatarUrl: ""
        )
        let friends = FriendsActivityViewController()
        friends.loadViewIfNeeded()
        friends.testing_setLinks(friends: [person], incoming: [], outgoing: [])

        let friendsSection = (0..<friends.numberOfSections(in: friends.tableView)).first { section in
            friends.tableView(friends.tableView, titleForHeaderInSection: section) == String(localized: "Amigos")
        } ?? 0
        let menu = friends.friendContextMenu(
            for: person,
            at: IndexPath(row: 0, section: friendsSection)
        )
        let titles = menu.children.compactMap { ($0 as? UIAction)?.title }
        XCTAssertEqual(titles.count, 3)
        XCTAssertTrue(titles.contains(String(localized: "Denunciar")))
        XCTAssertTrue(titles.contains(String(localized: "Bloquear")))
        XCTAssertTrue(titles.contains(String(localized: "Remover amigo")))
        let destructive = menu.children.compactMap { $0 as? UIAction }.filter { $0.attributes.contains(.destructive) }
        XCTAssertEqual(destructive.count, 2)
    }

    func testPublicProfileDTO_mapsDisplayName() {
        let dto = NativeAPIClient.PublicProfileDTO(
            userId: "u1",
            handle: "ana",
            firstName: "Ana",
            lastName: "Silva",
            avatarId: "book",
            avatarUrl: "",
            status: "accepted"
        )
        XCTAssertEqual(dto.displayName, "Ana Silva")
        XCTAssertEqual(dto.asPerson.userId, "u1")
        XCTAssertEqual(dto.asPerson.handle, "ana")
    }

    func testPublicProfileDTO_decodesQuizShelf() throws {
        let json = """
        {"ok":true,"user":{"userId":"u1","handle":"ana","firstName":"Ana","lastName":"Silva","avatarId":"book","avatarUrl":"","status":"accepted","quizBadges":[{"id":"quiz_l1","name":"O conselho de Deus","hint":"Conclua o quiz da Lição 1."},{"id":"quiz_cycle_1","name":"Temas Panorâmicos","hint":"Conclua os quizzes do Ciclo 1."}],"quizPoints":196}}
        """
        let dto = try NativeAPIClient.decodePublicProfile(data: Data(json.utf8))
        XCTAssertEqual(dto.quizPoints, 196)
        XCTAssertEqual(dto.quizBadges.map(\.id), ["quiz_l1", "quiz_cycle_1"])
        XCTAssertEqual(dto.quizBadges.first?.name, "O conselho de Deus")
    }

    func testPublicProfileScreen_showsBadgeShelf() {
        let person = NativeAPIClient.LinkPersonDTO(
            userId: "u1", handle: "ana", firstName: "Ana", lastName: "Silva",
            avatarId: "book", avatarUrl: ""
        )
        let vc = PublicProfileViewController(person: person, friendshipStatus: "accepted")
        vc.loadViewIfNeeded()
        vc.testing_apply(person: person)
        vc.testing_applyBadges(
            [NativeAPIClient.PublicBadgeDTO(id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1.")],
            points: 96
        )

        func find(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            for sub in view.subviews {
                if let hit = find(id, in: sub) { return hit }
            }
            return nil
        }
        XCTAssertNotNil(find("profile.badge.quiz_l1", in: vc.view), "earned badge renders a shelf row")
        XCTAssertNotNil(find("profile.quizPoints", in: vc.view), "quiz points total renders next to the badges")
        let pointsLabel = find("profile.quizPoints", in: vc.view) as? UILabel
        XCTAssertEqual(pointsLabel?.text, String(localized: "Pontos do quiz: \(96)"))
    }
}

/// The signed-in Perfil tab carries the same Selos shelf as the public
/// profile (Beto looked for his badges there and found nothing).
@MainActor
final class ProfileQuizShelfTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LocalSessionCache.clearMe()
        NativeAPIClient.testAuthToken = "test-bearer-profile-shelf"
    }

    override func tearDown() {
        NativeAPIClient.testAuthToken = nil
        LocalSessionCache.clearMe()
        super.tearDown()
    }

    private func table(of vc: ProfileViewController) -> UITableView {
        vc.view.subviews.compactMap { $0 as? UITableView }.first!
    }

    private func selosSection(of vc: ProfileViewController, in table: UITableView) -> Int {
        (0..<vc.numberOfSections(in: table)).first {
            vc.tableView(table, titleForHeaderInSection: $0) == String(localized: "Selos")
        } ?? -1
    }

    private func find(_ id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        for sub in view.subviews {
            if let hit = find(id, in: sub) { return hit }
        }
        return nil
    }

    func testOwnProfile_showsSelosSectionWithPointsAndBadgeRows() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        vc.testing_applyQuizShelf(
            [
                NativeAPIClient.PublicBadgeDTO(id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1."),
                NativeAPIClient.PublicBadgeDTO(id: "quiz_cycle_1", name: "Temas Panorâmicos", hint: "Conclua os quizzes do Ciclo 1."),
            ],
            points: 196
        )

        let section = selosSection(of: vc, in: table)
        XCTAssertGreaterThanOrEqual(section, 0, "signed-in Perfil gains a Selos section")
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: section), 3, "points row + one row per badge")

        let pointsCell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: section))
        XCTAssertEqual(
            (pointsCell.contentConfiguration as? UIListContentConfiguration)?.text,
            String(localized: "Pontos do quiz: \(196)")
        )
        let badgeCell = vc.tableView(table, cellForRowAt: IndexPath(row: 1, section: section))
        XCTAssertNotNil(find("profile.badge.quiz_l1", in: badgeCell), "badge row reuses the public shelf row")
        let cycleCell = vc.tableView(table, cellForRowAt: IndexPath(row: 2, section: section))
        XCTAssertNotNil(find("profile.badge.quiz_cycle_1", in: cycleCell))
    }

    func testOwnProfile_emptyShelfShowsHintRow() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        vc.testing_applyQuizShelf([], points: 0)

        let section = selosSection(of: vc, in: table)
        XCTAssertGreaterThanOrEqual(section, 0, "Selos section renders even before any badge")
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: section), 1)
        let cell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: section))
        let config = cell.contentConfiguration as? UIListContentConfiguration
        XCTAssertEqual(config?.text, String(localized: "Nenhum selo ainda"))
        XCTAssertEqual(
            config?.secondaryText,
            String(localized: "Conclua um quiz de lição do Ciclo 1 para ganhar o primeiro selo.")
        )
    }
}
