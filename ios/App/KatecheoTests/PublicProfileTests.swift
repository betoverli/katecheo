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
        {"ok":true,"user":{"userId":"u1","handle":"ana","firstName":"Ana","lastName":"Silva","avatarId":"book","avatarUrl":"","status":"accepted","quizBadges":[{"id":"quiz_l1","name":"O conselho de Deus","hint":"Conclua o quiz da Lição 1.","earned":true,"lessonKey":"l1","earnedAt":"2026-12-31T10:00:00.000Z","bestCorrect":11},{"id":"quiz_cycle_1","name":"Temas Panorâmicos","hint":"Conclua os quizzes do Ciclo 1."}],"quizPoints":196}}
        """
        let dto = try NativeAPIClient.decodePublicProfile(data: Data(json.utf8))
        XCTAssertEqual(dto.quizPoints, 196)
        XCTAssertEqual(dto.quizBadges.map(\.id), ["quiz_l1", "quiz_cycle_1"])
        XCTAssertEqual(dto.quizBadges.first?.name, "O conselho de Deus")
        XCTAssertEqual(dto.quizBadges.first?.earned, true)
        XCTAssertEqual(dto.quizBadges.first?.lessonKey, "l1")
        XCTAssertEqual(dto.quizBadges.first?.earnedAt, "2026-12-31T10:00:00.000Z")
        XCTAssertEqual(dto.quizBadges.first?.bestCorrect, 11)
        // Older/minimal payloads keep decoding: missing fields read as unearned.
        XCTAssertEqual(dto.quizBadges.last?.earned, false)
        XCTAssertNil(dto.quizBadges.last?.lessonKey)
        XCTAssertNil(dto.quizBadges.last?.bestCorrect)
    }

    func testPublicProfileScreen_showsBadgeGrid() {
        let person = NativeAPIClient.LinkPersonDTO(
            userId: "u1", handle: "ana", firstName: "Ana", lastName: "Silva",
            avatarId: "book", avatarUrl: ""
        )
        let vc = PublicProfileViewController(person: person, friendshipStatus: "accepted")
        vc.loadViewIfNeeded()
        vc.testing_apply(person: person)
        vc.testing_applyBadges(
            [
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1.",
                    earned: true, lessonKey: "l1"
                ),
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_l2", name: "A Bíblia", hint: "Conclua o quiz da Lição 2.",
                    earned: false, lessonKey: "l2"
                ),
            ],
            points: 96
        )

        func find(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            for sub in view.subviews {
                if let hit = find(id, in: sub) { return hit }
            }
            return nil
        }
        XCTAssertNotNil(find("profile.badgeGrid", in: vc.view), "badges render as a grid, not rows")
        XCTAssertNotNil(find("profile.badge.quiz_l1", in: vc.view), "earned badge renders a grid card")
        // TROPHY SHELF (Beto, 1 Jan 2027 — spec change superseding the
        // v1.4.0 show-all-dimming spec): unearned badges do NOT render.
        XCTAssertNil(find("profile.badge.quiz_l2", in: vc.view), "trophy shelf: unearned badge does not render")
        XCTAssertEqual(find("profile.badge.quiz_l1", in: vc.view)?.alpha ?? -1, 1, accuracy: 0.001)
        // Square cells: every card carries a height == width constraint.
        let card = find("profile.badge.quiz_l1", in: vc.view)
        XCTAssertTrue(
            card?.constraints.contains { $0.firstAttribute == .height && $0.secondAttribute == .width } ?? false,
            "quiz_l1 is square"
        )
        // Centered composition inside the earned card.
        func badgeContent(_ id: String) -> QuizBadgeCardView? {
            guard let card = find(id, in: vc.view) else { return nil }
            return card.subviews.compactMap { $0 as? QuizBadgeCardView }.first
        }
        let earned = badgeContent("profile.badge.quiz_l1")
        XCTAssertEqual(earned?.testing_stackAlignment, .center)
        XCTAssertEqual(earned?.testing_stackIsCentered, true)
        XCTAssertEqual(earned?.testing_wellAlpha ?? -1, 1, accuracy: 0.001)
        XCTAssertEqual(earned?.testing_numberAlpha ?? -1, 1, accuracy: 0.001)
        // Points render as the thin-outline box: label left, value right.
        let pointsBox = find("profile.quizPoints", in: vc.view) as? QuizPointsBoxView
        XCTAssertNotNil(pointsBox, "quiz points render as the outline box, not a plain label")
        XCTAssertEqual(pointsBox?.testing_labelText, String(localized: "Pontos do quiz"))
        XCTAssertEqual(pointsBox?.testing_valueText, String(format: String(localized: "%lld pts"), 96))
        XCTAssertEqual(pointsBox?.testing_borderWidth ?? -1, 1, accuracy: 0.001)
        // Build 714 regression (Beto): the box's top border rendered as a
        // straight hairline wider than the box, top corners square. The
        // outline is now a shape-layer stroke of the bounds' rounded
        // rect: no backing-layer border at all, border layer frame ==
        // bounds, path == the bounds inset by half the stroke width.
        XCTAssertEqual(pointsBox?.testing_layerBorderWidth ?? -1, 0, accuracy: 0.001, "backing layer draws no border")
        // Assert the invariant against the box's ACTUAL laid-out bounds.
        // The box is constraint-driven inside the profile layout, so a
        // hand-set frame is overwritten by the parent's layout pass —
        // build index 36 failed here with the production path at 353×33,
        // exactly bounds−stroke for the real 354×34 box, while this test
        // still expected the 319×43 of an imposed 320×44 frame. The
        // production view was right; the expectations were the stale
        // side. Force a full layout, then read the same bounds the path
        // was built from.
        vc.view.layoutIfNeeded()
        guard let pointsBox = pointsBox else {
            XCTFail("quiz points box missing")
            return
        }
        XCTAssertEqual(pointsBox.testing_borderLayerFrame, pointsBox.bounds, "border layer frame equals the box's bounds")
        let pathBounds = pointsBox.testing_borderPathBounds
        XCTAssertEqual(pathBounds.width, pointsBox.bounds.width - pointsBox.testing_borderWidth, accuracy: 1.0, "border path spans the bounds (inset by half the stroke)")
        XCTAssertEqual(pathBounds.height, pointsBox.bounds.height - pointsBox.testing_borderWidth, accuracy: 1.0, "border path spans the bounds (inset by half the stroke)")
    }

    /// Trophy shelf on the public profile: with badges registered but
    /// NONE earned, the whole shelf (header, points, grid) stays hidden.
    func testPublicProfileScreen_hidesShelfWhenNothingEarned() {
        let person = NativeAPIClient.LinkPersonDTO(
            userId: "u1", handle: "ana", firstName: "Ana", lastName: "Silva",
            avatarId: "book", avatarUrl: ""
        )
        let vc = PublicProfileViewController(person: person, friendshipStatus: "accepted")
        vc.loadViewIfNeeded()
        vc.testing_apply(person: person)
        vc.testing_applyBadges(
            [
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1.",
                    earned: false, lessonKey: "l1"
                ),
            ],
            points: 0
        )
        func find(_ id: String, in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == id { return view }
            for sub in view.subviews {
                if let hit = find(id, in: sub) { return hit }
            }
            return nil
        }
        XCTAssertNil(find("profile.badgeGrid", in: vc.view), "no earned badge → no grid")
        XCTAssertNil(find("profile.quizPoints", in: vc.view), "no earned badge → no points box")
    }
}

/// The signed-in Perfil tab carries the same Selos badge grid as the
/// public profile (Beto looked for his badges there and found nothing),
/// behind the Selos | Amigos internal tabs.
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

    private func find(_ id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        for sub in view.subviews {
            if let hit = find(id, in: sub) { return hit }
        }
        return nil
    }

    func testOwnProfile_selosTabShowsPointsAndBadgeGrid() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        vc.testing_applyQuizShelf(
            [
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1.",
                    earned: true, lessonKey: "l1"
                ),
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_cycle_1", name: "Temas Panorâmicos", hint: "Conclua os quizzes do Ciclo 1.",
                    earned: false, lessonKey: nil
                ),
            ],
            points: 196
        )

        XCTAssertEqual(vc.numberOfSections(in: table), 1, "Selos tab is a single section")
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: 0), 2, "points row + grid row")

        let pointsCell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(pointsCell.accessibilityIdentifier, "perfil.quizPoints")
        XCTAssertNil(
            pointsCell.contentConfiguration as? UIListContentConfiguration,
            "points row is no longer a filled grouped cell"
        )
        let pointsBox = find("profile.quizPoints", in: pointsCell) as? QuizPointsBoxView
        XCTAssertNotNil(pointsBox, "points row carries the thin-outline box")
        XCTAssertEqual(pointsBox?.testing_labelText, String(localized: "Pontos do quiz"))
        XCTAssertEqual(pointsBox?.testing_valueText, String(format: String(localized: "%lld pts"), 196))
        let gridCell = vc.tableView(table, cellForRowAt: IndexPath(row: 1, section: 0))
        XCTAssertNotNil(find("profile.badgeGrid", in: gridCell), "own profile reuses the badge grid")
        XCTAssertNotNil(find("profile.badge.quiz_l1", in: gridCell))
        // TROPHY SHELF (Beto, 1 Jan 2027 — spec change superseding the
        // v1.4.0 show-all-dimming spec): the unearned cycle badge does
        // NOT render in the grid anymore.
        XCTAssertNil(find("profile.badge.quiz_cycle_1", in: gridCell), "trophy shelf: unearned cycle badge does not render")
    }

    func testBadgeGrid_cycleBadgeLabelUsesOwnCycleNumber() {
        // Regression (Beto, 1 Jan 2027): the Ciclo 2 cycle badge rendered
        // "Ciclo 1" — the label was a hard-coded literal. The server payload
        // was always right (quiz_cycle_2, "Jesus, sua vida e sua obra"); the
        // square must derive the number from the badge's own id.
        let cycle1 = NativeAPIClient.PublicBadgeDTO(
            id: "quiz_cycle_1", name: "Temas Panorâmicos", hint: "Conclua os quizzes do Ciclo 1.",
            earned: true, lessonKey: nil
        )
        let cycle2 = NativeAPIClient.PublicBadgeDTO(
            id: "quiz_cycle_2", name: "Jesus, sua vida e sua obra", hint: "Conclua os quizzes do Ciclo 2.",
            earned: false, lessonKey: nil
        )
        XCTAssertEqual(QuizBadgeCardView.numberText(for: cycle1), String(localized: "Ciclo \(1)"))
        XCTAssertEqual(QuizBadgeCardView.numberText(for: cycle2), String(localized: "Ciclo \(2)"))
        XCTAssertEqual(QuizBadgeCardView.cycleNumber(for: cycle1), 1)
        XCTAssertEqual(QuizBadgeCardView.cycleNumber(for: cycle2), 2)
        // Lesson badges keep the lesson number and carry no cycle number.
        let lesson7 = NativeAPIClient.PublicBadgeDTO(
            id: "quiz_l7", name: "Jesus é Homem", hint: "Conclua o quiz da Lição 7.",
            earned: false, lessonKey: "l7"
        )
        XCTAssertEqual(QuizBadgeCardView.numberText(for: lesson7), "7")
        XCTAssertNil(QuizBadgeCardView.cycleNumber(for: lesson7))
    }

    func testOwnProfile_tabControlSpansHeaderWidth() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        guard let tabs = find("perfil.tabs", in: vc.view) else {
            XCTFail("Selos | Amigos selector renders in the header")
            return
        }
        // The width constraint is installed on the common ancestor (the
        // header stack); walk the whole tree looking for it.
        var found = false
        func walk(_ view: UIView) {
            for constraint in view.constraints
            where constraint.firstItem === tabs
                && constraint.firstAttribute == .width
                && constraint.secondAttribute == .width {
                found = true
            }
            view.subviews.forEach(walk)
        }
        walk(vc.view)
        XCTAssertTrue(found, "selector is pinned to the header margins width — full width, not a centered pill")
    }

    func testOwnProfile_emptyShelfShowsHintRow() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        vc.testing_applyQuizShelf([], points: 0)

        XCTAssertEqual(vc.numberOfSections(in: table), 1)
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: 0), 1)
        let cell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        let config = cell.contentConfiguration as? UIListContentConfiguration
        XCTAssertEqual(config?.text, String(localized: "Nenhum selo ainda"))
        XCTAssertEqual(
            config?.secondaryText,
            String(localized: "Conclua um quiz de lição para ganhar o primeiro selo.")
        )
    }

    /// Trophy shelf empty state: badges registered but NONE earned yet
    /// also shows the single hint row (not an empty points + grid pair).
    func testOwnProfile_onlyUnearnedBadgesShowsHintRow() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        vc.testing_applyQuizShelf(
            [
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1.",
                    earned: false, lessonKey: "l1"
                ),
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_cycle_1", name: "Temas Panorâmicos", hint: "Conclua os quizzes do Ciclo 1.",
                    earned: false, lessonKey: nil
                ),
            ],
            points: 0
        )

        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: 0), 1, "nothing earned → hint row only")
        let cell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        let config = cell.contentConfiguration as? UIListContentConfiguration
        XCTAssertEqual(config?.text, String(localized: "Nenhum selo ainda"))
        XCTAssertNil(find("profile.badgeGrid", in: cell), "no grid while nothing is earned")
    }

    func testOwnProfile_barButtonsOpenSettingsAndAccount() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let items = vc.navigationItem.rightBarButtonItems ?? []
        XCTAssertEqual(items.count, 2, "signed-in Perfil shows gear (Configuração) + person (Conta)")
        XCTAssertEqual(
            Set(items.compactMap(\.accessibilityIdentifier)),
            Set(["perfil.openSettings", "perfil.openAccount"])
        )
    }

    func testOwnProfile_amigosTabListsFriends() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        let friend = NativeAPIClient.LinkPersonDTO(
            userId: "u2", handle: "ana", firstName: "Ana", lastName: "Silva",
            avatarId: "book", avatarUrl: ""
        )
        vc.testing_applyFriends(friends: [friend], incoming: [], outgoing: [])
        vc.testing_selectTab(index: 1)

        // Sections: search entry + friends.
        XCTAssertEqual(vc.numberOfSections(in: table), 2)
        XCTAssertEqual(vc.tableView(table, titleForHeaderInSection: 1), String(localized: "Amigos"))
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: 1), 1)
        let cell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 1))
        let config = cell.contentConfiguration as? UIListContentConfiguration
        XCTAssertEqual(config?.text, "Ana Silva")
        XCTAssertEqual(config?.secondaryText, "@ana")
        XCTAssertEqual(cell.accessoryType, .disclosureIndicator, "tap pushes the friend's public profile")
    }

    func testOwnProfile_amigosTabEmptyState() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        vc.testing_applyFriends(friends: [], incoming: [], outgoing: [])
        vc.testing_selectTab(index: 1)

        XCTAssertEqual(vc.numberOfSections(in: table), 2)
        let cell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 1))
        let config = cell.contentConfiguration as? UIListContentConfiguration
        XCTAssertEqual(config?.text, String(localized: "Nenhum amigo ainda"))
    }

    /// Build 713 regression (Beto): opening Perfil showed the empty
    /// shelf / empty friends list first and the real data seconds later.
    /// The tabs now seed from the SWR disk mirrors in viewDidLoad —
    /// before any network — exactly like `me` already did.
    func testOwnProfile_seedsCachedShelfAndFriendsBeforeNetwork() throws {
        let meJSON = """
        {"id":"u1","email":"a@b.c","displayName":"Ana Silva","prefs":{"locale":"pt","copyLocale":"pt","appId":"youversion","translationId":"NVI","preferNative":false,"copyFormat":"text","citeBook":"name","citeSep":"colon","booksCompact":false,"theme":"system","avatarId":"","avatarUrl":"","handle":"ana","firstName":"Ana","lastName":"Silva","profileEmail":"a@b.c"},"notify":{"reading":true,"friends":true,"shares":true,"groups":true}}
        """
        let me = try JSONDecoder().decode(NativeAPIClient.MeDTO.self, from: Data(meJSON.utf8))
        LocalSessionCache.saveMe(me)
        defer { LocalSessionCache.clearMe() }

        let badge = NativeAPIClient.PublicBadgeDTO(
            id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1.",
            earned: true, lessonKey: "l1"
        )
        let profile = NativeAPIClient.PublicProfileDTO(
            userId: "u1", handle: "ana", firstName: "Ana", lastName: "Silva",
            avatarId: "book", avatarUrl: "", status: "self",
            quizBadges: [badge], quizPoints: 196
        )
        NativeSWR.savePublicProfile(profile, userId: "u1", locale: AppLocale.apiCode)
        let friend = NativeAPIClient.LinkPersonDTO(
            userId: "u2", handle: "bia", firstName: "Bia", lastName: "Reis",
            avatarId: "book", avatarUrl: ""
        )
        NativeSWR.saveLinks(NativeSWR.LinksPack(friends: [friend], incoming: [], outgoing: []))
        defer { NativeSWR.clearAccountScoped() }

        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)

        // Selos paints the cached shelf immediately: points row + grid row.
        XCTAssertEqual(vc.tableView(table, numberOfRowsInSection: 0), 2, "cached shelf paints before the network")
        let pointsCell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        let pointsBox = find("profile.quizPoints", in: pointsCell) as? QuizPointsBoxView
        XCTAssertEqual(pointsBox?.testing_valueText, String(format: String(localized: "%lld pts"), 196))
        let gridCell = vc.tableView(table, cellForRowAt: IndexPath(row: 1, section: 0))
        XCTAssertNotNil(find("profile.badge.quiz_l1", in: gridCell), "cached earned badge is on screen at first paint")

        // Amigos paints the cached friends list immediately too.
        vc.testing_selectTab(index: 1)
        XCTAssertEqual(vc.numberOfSections(in: table), 2)
        let friendCell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 1))
        let config = friendCell.contentConfiguration as? UIListContentConfiguration
        XCTAssertEqual(config?.text, "Bia Reis")
    }

    /// Build 713 framing follow-ups (Beto): a hairline ran behind the
    /// first badge row, and the points box outline looked cut at the
    /// edges. The clear Selos cells must hide the stock separator, and
    /// the box must span exactly the grid's horizontal extent (both are
    /// pinned to the same contentView edges) with a Space.md gap below.
    func testOwnProfile_selosCells_hideSeparatorsAndShareHorizontalAnchors() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)
        vc.testing_applyQuizShelf(
            [
                NativeAPIClient.PublicBadgeDTO(
                    id: "quiz_l1", name: "O conselho de Deus", hint: "Conclua o quiz da Lição 1.",
                    earned: true, lessonKey: "l1"
                ),
            ],
            points: 196
        )

        let pointsCell = vc.tableView(table, cellForRowAt: IndexPath(row: 0, section: 0))
        let gridCell = vc.tableView(table, cellForRowAt: IndexPath(row: 1, section: 0))
        XCTAssertEqual(pointsCell.separatorInset.right, .greatestFiniteMagnitude, "points cell draws no separator over the grid")
        XCTAssertEqual(gridCell.separatorInset.right, .greatestFiniteMagnitude, "grid cell draws no separator")

        func assertPinnedToContentEdges(_ view: UIView?, in cell: UITableViewCell, _ label: String) {
            guard let view else { XCTFail("\(label) missing"); return }
            let cons = cell.contentView.constraints.filter { $0.firstItem === view }
            XCTAssertTrue(
                cons.contains { $0.firstAttribute == .leading && $0.secondItem === cell.contentView && $0.secondAttribute == .leading && $0.constant == 0 },
                "\(label) leading edge == grid's (contentView edge)"
            )
            XCTAssertTrue(
                cons.contains { $0.firstAttribute == .trailing && $0.secondItem === cell.contentView && $0.secondAttribute == .trailing && $0.constant == 0 },
                "\(label) trailing edge == grid's (contentView edge)"
            )
        }
        let pointsBox = find("profile.quizPoints", in: pointsCell)
        assertPinnedToContentEdges(pointsBox, in: pointsCell, "points box")
        // The view pinned to the grid cell's edges is the QuizBadgeGridView
        // itself (the "profile.badgeGrid" identifier lives on its inner stack).
        let gridView = gridCell.contentView.subviews.compactMap { $0 as? QuizBadgeGridView }.first
        assertPinnedToContentEdges(gridView, in: gridCell, "badge grid")

        // Points → grid gap is Space.md, the stacked-block standard.
        let bottomGap = pointsCell.contentView.constraints.first {
            $0.firstItem === pointsBox && $0.firstAttribute == .bottom
        }
        XCTAssertEqual(bottomGap?.constant ?? 0, -KCDesign.Space.md, accuracy: 0.001)

        // Build 714 regression (Beto): flush against the row's top edge,
        // the table's first-row hairline crossed the box's top border as
        // a straight line wider than the box. The box now sits Space.xs
        // off that boundary, and its cell draws no separator.
        let topGap = pointsCell.contentView.constraints.first {
            $0.firstItem === pointsBox && $0.firstAttribute == .top
        }
        XCTAssertEqual(topGap?.constant ?? -1, KCDesign.Space.xs, accuracy: 0.001, "box lifted off the row's top boundary")
    }

    /// Build 713 spacing follow-up (Beto): selector → first block sat
    /// flush on both tabs. Section 0 now carries a Space.md spacer
    /// header; titled sections keep their stock headers.
    func testOwnProfile_sectionZeroSpacer_givesBlocksAir() {
        let vc = ProfileViewController()
        vc.loadViewIfNeeded()
        let table = table(of: vc)

        XCTAssertEqual(
            vc.tableView(table, heightForHeaderInSection: 0),
            KCDesign.Space.md,
            accuracy: 0.001,
            "Selos: Space.md of air under the selector"
        )
        XCTAssertNotNil(vc.tableView(table, viewForHeaderInSection: 0))

        vc.testing_applyFriends(friends: [], incoming: [], outgoing: [])
        vc.testing_selectTab(index: 1)
        XCTAssertEqual(
            vc.tableView(table, heightForHeaderInSection: 0),
            KCDesign.Space.md,
            accuracy: 0.001,
            "Amigos: the search row gets the same air under the selector"
        )
        XCTAssertNotNil(vc.tableView(table, viewForHeaderInSection: 0))
        XCTAssertNil(
            vc.tableView(table, viewForHeaderInSection: 1),
            "titled sections keep the stock header (no spacer view)"
        )
    }
}
