import XCTest
@testable import Katecheo

/// App Store screenshots at exact required pixel sizes, light mode, realistic content.
/// Gated by KATECHEO_STORE_SHOTS=1 so regular CI skips them.
/// Filenames: store-{locale}-{device}-{screen}.png
@MainActor
final class AppStoreScreenshotTests: XCTestCase {
    private var hostWindow: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        LocalNoteCache.saveNotes([])
        LocalNoteCache.saveSpeakers([])
        LocalSessionCache.clearGroups()
        LocalGroupNotesCache.clearAll()
        OnboardingStore.markSeenForTesting()
        OnboardingStore.markSettingsGuideSeenForTesting()
        OnboardingStore.skipAutoSignInForTesting()
    }

    override func tearDown() async throws {
        hostWindow?.rootViewController?.dismiss(animated: false)
        hostWindow?.rootViewController = nil
        hostWindow?.isHidden = true
        hostWindow = nil
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        LocalNoteCache.saveNotes([])
        LocalNoteCache.saveSpeakers([])
        LocalSessionCache.clearGroups()
        LocalGroupNotesCache.clearAll()
        NativeAPIClient.testAuthToken = nil
        try await super.tearDown()
    }

    func testCapture_appStoreScreenshots_lightRealistic() throws {
        let pack = Copy.current()
        seed(pack)

        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let specs: [Spec] = isPad
            ? [Spec.ipad13Portrait, Spec.ipad13Landscape]
            : [Spec.iphone69, Spec.iphone61]

        for spec in specs {
            captureCadernoAndNote(spec: spec, pack: pack)
            captureGrupos(spec: spec, pack: pack)
            captureProfile(spec: spec, pack: pack)
        }
    }

    // MARK: - Scenes

    private func captureCadernoAndNote(spec: Spec, pack: Copy) {
        let tabs = NativeRootTabBarController()
        let window = attachWindow(root: tabs, spec: spec)
        tabs.loadViewIfNeeded()
        tabs.view.layoutIfNeeded()
        tabs.selectedIndex = 0
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        if let split = tabs.viewControllers?.first as? NotebookSplitViewController {
            split.listViewController.loadViewIfNeeded()
            split.listViewController.testing_scrollToTopForLargeTitle()
        } else if let nav = tabs.viewControllers?.first as? UINavigationController,
                  let list = nav.viewControllers.first as? NotebookListViewController {
            list.loadViewIfNeeded()
            list.testing_scrollToTopForLargeTitle()
        }
        tabs.view.layoutIfNeeded()
        write(render(tabs.view, spec: spec), spec: spec, screen: "caderno")

        if let split = tabs.viewControllers?.first as? NotebookSplitViewController {
            let list = split.listViewController
            list.loadViewIfNeeded()
            list.beginAppearanceTransition(true, animated: false)
            list.endAppearanceTransition()
            list.view.layoutIfNeeded()
            if let featured = pack.notes.first {
                split.showNote(NoteDetailViewController(noteId: featured.id, initial: featured), animated: false)
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                if isPadSpec(spec) {
                    PadChrome.ensureSecondaryContentClearsPrimary(on: split)
                }
                tabs.view.layoutIfNeeded()
                if let detail = (split.viewController(for: .secondary) as? UINavigationController)?
                    .topViewController as? NoteDetailViewController
                    ?? (split.viewControllers.last as? UINavigationController)?.topViewController as? NoteDetailViewController
                    ?? findDetail(in: tabs)
                {
                    detail.ensureEditorContentVisible()
                    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
                    write(render(tabs.view, spec: spec, priming: detail), spec: spec, screen: "nota")
                } else {
                    write(render(tabs.view, spec: spec), spec: spec, screen: "nota")
                }
            }
        } else if let nav = tabs.viewControllers?.first as? UINavigationController,
                  let list = nav.viewControllers.first as? NotebookListViewController,
                  let featured = pack.notes.first
        {
            list.loadViewIfNeeded()
            let detail = NoteDetailViewController(noteId: featured.id, initial: featured)
            nav.pushViewController(detail, animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            detail.ensureEditorContentVisible()
            write(render(tabs.view, spec: spec, priming: detail), spec: spec, screen: "nota")
        }

        window.isHidden = true
    }

    private func captureGrupos(spec: Spec, pack: Copy) {
        let tabs = NativeRootTabBarController()
        let window = attachWindow(root: tabs, spec: spec)
        tabs.loadViewIfNeeded()
        tabs.selectedIndex = 1
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        tabs.view.layoutIfNeeded()

        guard let group = pack.group, let groupNote = pack.groupNote, let author = pack.author else {
            write(render(tabs.view, spec: spec), spec: spec, screen: "grupos")
            window.isHidden = true
            return
        }
        let card = NativeAPIClient.GroupNoteCardDTO(
            note: .init(
                id: groupNote.id,
                title: groupNote.title,
                happenedAt: groupNote.happenedAt,
                updatedAt: groupNote.updatedAt
            ),
            author: author,
            owned: true,
            document: groupNote
        )

        if isPadSpec(spec), let split = tabs.viewControllers?[1] as? GroupsSplitViewController {
            split.groupsListViewController.loadViewIfNeeded()
            split.groupsListViewController.testing_replaceGroups([group])
            split.showGroup(group, animated: false)
            if let groupList = split.openGroupNotesList {
                groupList.loadViewIfNeeded()
                groupList.testing_replaceGroupCards([card])
                groupList.testing_selectRow(at: 0)
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                tabs.view.layoutIfNeeded()
                if let detail = (split.viewController(for: .secondary) as? UINavigationController)?
                    .topViewController as? NoteDetailViewController
                {
                    detail.ensureEditorContentVisible()
                    PadChrome.ensureSecondaryContentClearsPrimary(on: split)
                    write(render(tabs.view, spec: spec, priming: detail), spec: spec, screen: "grupos")
                } else {
                    write(render(tabs.view, spec: spec), spec: spec, screen: "grupos")
                }
            } else {
                write(render(tabs.view, spec: spec), spec: spec, screen: "grupos")
            }
        } else if let nav = tabs.viewControllers?[1] as? UINavigationController,
                  let list = nav.viewControllers.first as? GroupsListViewController
        {
            list.loadViewIfNeeded()
            list.testing_replaceGroups([group])
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            write(render(tabs.view, spec: spec), spec: spec, screen: "grupos")
        } else {
            write(render(tabs.view, spec: spec), spec: spec, screen: "grupos")
        }
        window.isHidden = true
    }

    private func captureProfile(spec: Spec, pack: Copy) {
        let tabs = NativeRootTabBarController()
        let window = attachWindow(root: tabs, spec: spec)
        tabs.loadViewIfNeeded()
        if isPadSpec(spec) {
            tabs.presentProfileSheet(animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.7))
            if let presented = tabs.presentedViewController {
                presented.view.layoutIfNeeded()
            }
            write(snapshotWindow(window, spec: spec), spec: spec, screen: "perfil")
            tabs.dismiss(animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } else {
            tabs.selectedIndex = 3
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            tabs.view.layoutIfNeeded()
            write(render(tabs.view, spec: spec), spec: spec, screen: "perfil")
        }
        window.isHidden = true
    }

    // MARK: - Seed

    private func seed(_ pack: Copy) {
        LocalSessionCache.saveMe(pack.me)
        LocalNoteCache.saveSpeakers([pack.speaker])
        LocalNoteCache.saveNotes(pack.notes)
        if let group = pack.group {
            LocalSessionCache.saveGroups([group])
        }
        if let group = pack.group, let groupNote = pack.groupNote, let author = pack.author {
            let card = NativeAPIClient.GroupNoteCardDTO(
                note: .init(
                    id: groupNote.id,
                    title: groupNote.title,
                    happenedAt: groupNote.happenedAt,
                    updatedAt: groupNote.updatedAt
                ),
                author: author,
                owned: true,
                document: groupNote
            )
            LocalGroupNotesCache.save(userId: pack.me.id, groupId: group.id, notes: [card], etag: "store")
            NativeSWR.markFetched(.me, value: pack.me)
            NativeSWR.markFetched(.notes, value: pack.notes)
            NativeSWR.markFetched(.groups, value: [group])
            NativeSWR.markFetched(.groupNotes(group.id), value: [card])
        } else {
            NativeSWR.markFetched(.me, value: pack.me)
            NativeSWR.markFetched(.notes, value: pack.notes)
        }
    }

    // MARK: - Capture helpers

    private func attachWindow(root: UIViewController, spec: Spec) -> UIWindow {
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(origin: .zero, size: spec.points)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: spec.points))
        }
        window.tintColor = KCDesign.accent
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = root
        window.makeKeyAndVisible()
        hostWindow = window
        dismissPresented(from: root)
        return window
    }

    private func dismissPresented(from root: UIViewController) {
        if root.presentedViewController != nil {
            root.dismiss(animated: false)
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
    }

    private func render(_ view: UIView, spec: Spec, priming: NoteDetailViewController? = nil) -> UIImage {
        view.bounds = CGRect(origin: .zero, size: spec.points)
        view.layoutIfNeeded()
        if let priming {
            priming.ensureEditorContentVisible()
            CATransaction.flush()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            view.layoutIfNeeded()
        }
        if let window = view.window {
            CATransaction.flush()
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            return snapshotWindow(window, spec: spec)
        }
        return snapshot(view, spec: spec)
    }

    private func snapshotWindow(_ window: UIWindow, spec: Spec) -> UIImage {
        window.bounds = CGRect(origin: .zero, size: spec.points)
        window.layoutIfNeeded()
        CATransaction.flush()
        let format = UIGraphicsImageRendererFormat()
        format.scale = spec.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: spec.points, format: format)
        return renderer.image { _ in
            _ = window.drawHierarchy(in: CGRect(origin: .zero, size: spec.points), afterScreenUpdates: false)
        }
    }

    private func snapshot(_ view: UIView, spec: Spec) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = spec.scale
        format.opaque = true
        CATransaction.flush()
        view.layoutIfNeeded()
        let renderer = UIGraphicsImageRenderer(size: spec.points, format: format)
        return renderer.image { ctx in
            view.layer.render(in: ctx.cgContext)
        }
    }

    private func write(_ image: UIImage, spec: Spec, screen: String) {
        let locale = Copy.localeTag()
        let name = "store-\(locale)-\(spec.slug)-\(screen)"
        XCTAssertEqual(
            Int(image.size.width * image.scale),
            spec.pixels.width,
            "\(name) width"
        )
        XCTAssertEqual(
            Int(image.size.height * image.scale),
            spec.pixels.height,
            "\(name) height"
        )
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let data = image.pngData() else { return }
        let filename = "\(name).png"
        var dirs = [
            URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("katecheo-store", isDirectory: true),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("artifacts", isDirectory: true),
        ]
        if FileManager.default.isWritableFile(atPath: "/opt/cursor")
            || FileManager.default.fileExists(atPath: "/opt/cursor/artifacts")
        {
            dirs.append(URL(fileURLWithPath: "/opt/cursor/artifacts", isDirectory: true))
        }
        for dir in dirs {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appendingPathComponent(filename))
        }
    }

    private func isPadSpec(_ spec: Spec) -> Bool {
        spec.slug.hasPrefix("ipad")
    }

    private func findDetail(in root: UIViewController) -> NoteDetailViewController? {
        if let detail = root as? NoteDetailViewController { return detail }
        for child in root.children {
            if let found = findDetail(in: child) { return found }
        }
        if let presented = root.presentedViewController {
            return findDetail(in: presented)
        }
        return nil
    }

    private func findGroupsSplit(in root: UIViewController) -> GroupsSplitViewController? {
        if let split = root as? GroupsSplitViewController { return split }
        for child in root.children {
            if let found = findGroupsSplit(in: child) { return found }
        }
        return nil
    }
}

// MARK: - Size specs (point size × scale = App Store pixels)

private struct Spec {
    let slug: String
    let points: CGSize
    let scale: CGFloat
    var pixels: (width: Int, height: Int) {
        (Int((points.width * scale).rounded()), Int((points.height * scale).rounded()))
    }

    /// iPhone 16/17 Pro Max 6.9" — 1320×2868
    static let iphone69 = Spec(slug: "iphone69", points: CGSize(width: 440, height: 956), scale: 3)
    /// iPhone 16 Pro 6.3" / Dynamic Island medium — 1206×2622 (currently required)
    static let iphone61 = Spec(slug: "iphone61", points: CGSize(width: 402, height: 874), scale: 3)
    /// iPad Pro 13" (M4) portrait — 2064×2752
    static let ipad13Portrait = Spec(slug: "ipad13-portrait", points: CGSize(width: 1032, height: 1376), scale: 2)
    /// iPad Pro 13" (M4) landscape — 2752×2064
    static let ipad13Landscape = Spec(slug: "ipad13-landscape", points: CGSize(width: 1376, height: 1032), scale: 2)
}

// MARK: - Localized realistic copy

private struct Copy {
    var notes: [NativeAPIClient.NoteDocument]
    var speaker: NativeAPIClient.SpeakerDTO
    var group: NativeAPIClient.GroupDTO?
    var groupNote: NativeAPIClient.NoteDocument?
    var author: NativeAPIClient.GroupAuthorDTO?
    var me: NativeAPIClient.MeDTO

    static func localeTag() -> String {
        if let forced = ProcessInfo.processInfo.environment["KATECHEO_STORE_LOCALE"], !forced.isEmpty {
            return forced
        }
        let preferred = (Bundle.main.preferredLocalizations.first ?? Locale.current.identifier)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        if preferred.hasPrefix("es") { return "es-MX" }
        if preferred.hasPrefix("en") { return "en-US" }
        return "pt-BR"
    }

    static func current() -> Copy {
        switch localeTag() {
        case "en-US": return english()
        case "es-MX": return spanish()
        default: return portuguese()
        }
    }

    private static func portuguese() -> Copy {
        let speaker = makeSpeaker(id: "spk-lucas", name: "Pr. Lucas")
        let notes = [
            makeNote(
                id: "store-note-joao15",
                title: "Permanecer em Cristo",
                happenedAt: "2026-11-29",
                tags: ["estudo", "domingo"],
                speakerId: speaker.id,
                intro: "O Pai é o agricultor, e nós somos os ramos. Sem Ele, não podemos fazer nada.",
                ref: Ref(text: "João 15:1–8", bookId: "JHN", chapter: 15, start: 1, end: 8),
                quote: "Permanecei em mim, e eu permanecerei em vós.",
                closer: "Pergunta para a semana: o que está impedindo os ramos de dar fruto?"
            ),
            makeNote(
                id: "store-note-salmo23",
                title: "O Senhor é o meu pastor",
                happenedAt: "2026-11-26",
                tags: ["salmos"],
                speakerId: nil,
                intro: "Descanso, direção e cuidado — um salmo para ler devagar.",
                ref: Ref(text: "Salmo 23", bookId: "PSA", chapter: 23, start: 1, end: 6),
                quote: "Ainda que eu ande pelo vale da sombra da morte, não temerei mal algum.",
                closer: "Anotar onde o cuidado do Pastor aparece nesta semana."
            ),
            makeNote(
                id: "store-note-pastor",
                title: "O bom pastor",
                happenedAt: "2026-11-23",
                tags: ["sermão"],
                speakerId: speaker.id,
                intro: "Ele conhece as ovelhas pelo nome e dá a vida por elas.",
                ref: Ref(text: "João 10:11–16", bookId: "JHN", chapter: 10, start: 11, end: 16),
                quote: "Eu sou o bom pastor; o bom pastor dá a vida pelas ovelhas.",
                closer: "Contraste com o mercenário: o que isso muda na forma de cuidar do grupo?"
            ),
        ]
        let groupNote = makeNote(
            id: "store-group-note",
            title: "Permanecer em Cristo",
            happenedAt: "2026-11-29",
            tags: ["grupo"],
            speakerId: speaker.id,
            intro: "Notas compartilhadas depois do estudo de João 15.",
            ref: Ref(text: "João 15:1–8", bookId: "JHN", chapter: 15, start: 1, end: 8),
            quote: "Nisto é glorificado meu Pai: que deis muito fruto.",
            closer: "Cada um traz um exemplo de fruto desta semana."
        )
        return Copy(
            notes: notes,
            speaker: speaker,
            group: makeGroup(name: "Grupo de estudo", description: "Estudo semanal do Evangelho de João"),
            groupNote: groupNote,
            author: .init(userId: "store-ana", handle: "ana", firstName: "Ana", lastName: "Silva"),
            me: makeMe(locale: "pt", first: "Ana", last: "Silva", handle: "ana")
        )
    }

    private static func english() -> Copy {
        let speaker = makeSpeaker(id: "spk-lucas", name: "Pastor Lucas")
        let notes = [
            makeNote(
                id: "store-note-joao15",
                title: "Abide in Christ",
                happenedAt: "2026-11-29",
                tags: ["study", "sunday"],
                speakerId: speaker.id,
                intro: "The Father is the gardener, and we are the branches. Apart from Him we can do nothing.",
                ref: Ref(text: "John 15:1–8", bookId: "JHN", chapter: 15, start: 1, end: 8),
                quote: "Abide in me, and I in you.",
                closer: "Question for the week: what is keeping the branches from bearing fruit?"
            ),
            makeNote(
                id: "store-note-salmo23",
                title: "The Lord is my shepherd",
                happenedAt: "2026-11-26",
                tags: ["psalms"],
                speakerId: nil,
                intro: "Rest, guidance, and care — a psalm to read slowly.",
                ref: Ref(text: "Psalm 23", bookId: "PSA", chapter: 23, start: 1, end: 6),
                quote: "Even though I walk through the valley of the shadow of death, I will fear no evil.",
                closer: "Note where the Shepherd’s care shows up this week."
            ),
            makeNote(
                id: "store-note-pastor",
                title: "The good shepherd",
                happenedAt: "2026-11-23",
                tags: ["sermon"],
                speakerId: speaker.id,
                intro: "He knows the sheep by name and lays down his life for them.",
                ref: Ref(text: "John 10:11–16", bookId: "JHN", chapter: 10, start: 11, end: 16),
                quote: "I am the good shepherd. The good shepherd lays down his life for the sheep.",
                closer: "Contrast with the hired hand: how does this change the way we care for the group?"
            ),
        ]
        let groupNote = makeNote(
            id: "store-group-note",
            title: "Abide in Christ",
            happenedAt: "2026-11-29",
            tags: ["group"],
            speakerId: speaker.id,
            intro: "Shared notes after our study of John 15.",
            ref: Ref(text: "John 15:1–8", bookId: "JHN", chapter: 15, start: 1, end: 8),
            quote: "By this my Father is glorified, that you bear much fruit.",
            closer: "Each person brings one example of fruit this week."
        )
        return Copy(
            notes: notes,
            speaker: speaker,
            group: makeGroup(name: "Study group", description: "Weekly study in the Gospel of John"),
            groupNote: groupNote,
            author: .init(userId: "store-ana", handle: "ana", firstName: "Ana", lastName: "Silva"),
            me: makeMe(locale: "en", first: "Ana", last: "Silva", handle: "ana")
        )
    }

    private static func spanish() -> Copy {
        let speaker = makeSpeaker(id: "spk-lucas", name: "Pr. Lucas")
        let notes = [
            makeNote(
                id: "store-note-joao15",
                title: "Permanecer en Cristo",
                happenedAt: "2026-11-29",
                tags: ["estudio", "domingo"],
                speakerId: speaker.id,
                intro: "El Padre es el labrador, y nosotros somos los pámpanos. Apartados de Él, nada podemos hacer.",
                ref: Ref(text: "Juan 15:1–8", bookId: "JHN", chapter: 15, start: 1, end: 8),
                quote: "Permaneced en mí, y yo en vosotros.",
                closer: "Pregunta para la semana: ¿qué impide que los pámpanos den fruto?"
            ),
            makeNote(
                id: "store-note-salmo23",
                title: "El Señor es mi pastor",
                happenedAt: "2026-11-26",
                tags: ["salmos"],
                speakerId: nil,
                intro: "Descanso, dirección y cuidado: un salmo para leer con calma.",
                ref: Ref(text: "Salmo 23", bookId: "PSA", chapter: 23, start: 1, end: 6),
                quote: "Aunque ande en valle de sombra de muerte, no temeré mal alguno.",
                closer: "Anotar dónde se ve el cuidado del Pastor esta semana."
            ),
            makeNote(
                id: "store-note-pastor",
                title: "El buen pastor",
                happenedAt: "2026-11-23",
                tags: ["sermón"],
                speakerId: speaker.id,
                intro: "Conoce a las ovejas por nombre y da la vida por ellas.",
                ref: Ref(text: "Juan 10:11–16", bookId: "JHN", chapter: 10, start: 11, end: 16),
                quote: "Yo soy el buen pastor; el buen pastor su vida da por las ovejas.",
                closer: "Contraste con el jornalero: ¿cómo cambia esto el cuidado del grupo?"
            ),
        ]
        let groupNote = makeNote(
            id: "store-group-note",
            title: "Permanecer en Cristo",
            happenedAt: "2026-11-29",
            tags: ["grupo"],
            speakerId: speaker.id,
            intro: "Notas compartidas después del estudio de Juan 15.",
            ref: Ref(text: "Juan 15:1–8", bookId: "JHN", chapter: 15, start: 1, end: 8),
            quote: "En esto es glorificado mi Padre, en que llevéis mucho fruto.",
            closer: "Cada uno trae un ejemplo de fruto de esta semana."
        )
        return Copy(
            notes: notes,
            speaker: speaker,
            group: makeGroup(name: "Grupo de estudio", description: "Estudio semanal del Evangelio de Juan"),
            groupNote: groupNote,
            author: .init(userId: "store-ana", handle: "ana", firstName: "Ana", lastName: "Silva"),
            me: makeMe(locale: "es", first: "Ana", last: "Silva", handle: "ana")
        )
    }
}

private struct Ref {
    var text: String
    var bookId: String
    var chapter: Int
    var start: Int
    var end: Int
}

private func newId() -> String {
    UUID().uuidString.replacingOccurrences(of: "-", with: "")
}

private func makeSpeaker(id: String, name: String) -> NativeAPIClient.SpeakerDTO {
    NativeAPIClient.SpeakerDTO(id: id, name: name, color: "#8B6914", updatedAt: "2026-11-20T12:00:00Z")
}

private func makeGroup(name: String, description: String) -> NativeAPIClient.GroupDTO {
    NativeAPIClient.GroupDTO(
        id: "store-group",
        name: name,
        description: description,
        visibility: "private",
        postPolicy: "members",
        createdBy: "store-ana",
        memberCount: 6,
        myRole: "admin",
        myStatus: "accepted",
        updatedAt: "2026-11-28T00:00:00Z",
        published: nil
    )
}

private func makeMe(locale: String, first: String, last: String, handle: String) -> NativeAPIClient.MeDTO {
    NativeAPIClient.MeDTO(
        id: "store-ana",
        email: "ana@katecheo.app",
        displayName: "\(first) \(last)",
        prefs: NativeAPIClient.PrefsDTO(
            locale: locale,
            copyLocale: locale,
            appId: "youversion",
            translationId: locale == "en" ? "niv" : (locale == "es" ? "nvi-es" : "nvi-pt"),
            preferNative: true,
            copyFormat: "default",
            citeBook: "abbr",
            citeSep: ":",
            booksCompact: false,
            theme: "light",
            activePlans: nil,
            planProgress: nil,
            avatarId: "",
            avatarUrl: "",
            handle: handle,
            firstName: first,
            lastName: last,
            profileEmail: "ana@katecheo.app"
        ),
        notify: NativeAPIClient.NotifyPrefsDTO(
            reading: true,
            friends: true,
            shares: true,
            groups: true,
            apnsDevices: 1
        )
    )
}

private func makeNote(
    id: String,
    title: String,
    happenedAt: String,
    tags: [String],
    speakerId: String?,
    intro: String,
    ref: Ref,
    quote: String,
    closer: String
) -> NativeAPIClient.NoteDocument {
    func paragraph(_ text: String) -> NativeAPIClient.LineBlock {
        NativeAPIClient.LineBlock(
            id: newId(),
            type: "paragraph",
            spans: [
                .init(type: "text", text: text, marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)
            ],
            speakerId: nil,
            title: nil,
            collapsed: nil,
            checked: nil,
            blocks: nil
        )
    }
    func quoteBlock(_ text: String) -> NativeAPIClient.LineBlock {
        NativeAPIClient.LineBlock(
            id: newId(),
            type: "quote",
            spans: [
                .init(type: "text", text: text, marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)
            ],
            speakerId: nil,
            title: nil,
            collapsed: nil,
            checked: nil,
            blocks: nil
        )
    }
    func introWithRef(_ text: String, _ ref: Ref) -> NativeAPIClient.LineBlock {
        NativeAPIClient.LineBlock(
            id: newId(),
            type: "paragraph",
            spans: [
                .init(type: "text", text: text + " ", marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil),
                .init(
                    type: "bibleRef",
                    text: ref.text,
                    marks: nil,
                    bookId: ref.bookId,
                    chapter: ref.chapter,
                    verseStart: ref.start,
                    verseEnd: ref.end,
                    href: nil
                ),
            ],
            speakerId: nil,
            title: nil,
            collapsed: nil,
            checked: nil,
            blocks: nil
        )
    }
    var note = NativeAPIClient.emptyNote(id: id)
    note.title = title
    note.happenedAt = happenedAt
    note.tags = tags
    note.noteSpeakerId = speakerId
    note.updatedAt = "\(happenedAt)T18:00:00Z"
    note.body = NativeAPIClient.NoteBody(blocks: [
        introWithRef(intro, ref),
        quoteBlock(quote),
        paragraph(closer),
    ])
    return note
}
