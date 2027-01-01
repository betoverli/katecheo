import Foundation

/// Stale-while-revalidate helpers for native GET traffic.
/// Correctness: mutations invalidate; account switch clears account-scoped keys;
/// pull-to-refresh / `force` always hits the network; concurrent callers coalesce.
enum NativeSWR {
    enum Key: Hashable, CustomStringConvertible {
        case notes
        case speakers
        case granted
        case groups
        case groupNotes(String)
        case prefs
        case me
        case note(String)
        case bibleBooks(String)
        case authProviders
        case themesCatalog
        case readingCatalog
        case links
        case publicProfile(String)

        var description: String {
            switch self {
            case .notes: return "notes"
            case .speakers: return "speakers"
            case .granted: return "granted"
            case .groups: return "groups"
            case .groupNotes(let id): return "groupNotes:\(id)"
            case .prefs: return "prefs"
            case .me: return "me"
            case .note(let id): return "note:\(id)"
            case .bibleBooks(let locale): return "bibleBooks:\(locale)"
            case .authProviders: return "authProviders"
            case .themesCatalog: return "themesCatalog"
            case .readingCatalog: return "readingCatalog"
            case .links: return "links"
            case .publicProfile(let id): return "publicProfile:\(id)"
            }
        }

        var isAccountScoped: Bool {
            switch self {
            case .bibleBooks, .authProviders, .themesCatalog, .readingCatalog: return false
            default: return true
            }
        }
    }

    /// Sensible TTLs (seconds).
    enum TTL {
        static let lists: TimeInterval = 180 // notes / speakers / granted / groups
        /// Group detail notes — short throttle so re-open skips network (~30s).
        static let groupNotes: TimeInterval = 30
        static let prefs: TimeInterval = 180
        static let me: TimeInterval = 180
        /// Friends list (Perfil Amigos tab / FriendsActivity / activity sync).
        static let links: TimeInterval = 180
        /// Public profile payload (own Selos shelf + friend profiles).
        static let profile: TimeInterval = 180
        static let note: TimeInterval = 45
        /// Bible books never expire by time — only by `bibleBooksBundleVersion`.
        static let bibleBooks: TimeInterval = .greatestFiniteMagnitude
        static let authProviders: TimeInterval = 604_800 // 7 days
        static let activitySync: TimeInterval = 180
        /// Themes / reading catalog: treat as permanent until push / version bump / pull-to-refresh.
        static let catalogContent: TimeInterval = .greatestFiniteMagnitude
    }

    /// Must match `scripts/generate-bible-books-bundle.mjs` → `BIBLE_BOOKS_BUNDLE_VERSION`.
    static let bibleBooksBundleVersion = 1

    private static let lock = NSLock()
    private static var fetchedAt: [String: Date] = [:]
    private static var memory: [String: Any] = [:]
    private static var inFlight: [String: Any] = [:]
    /// Bumped on `invalidate` so in-flight GETs started before a mutation cannot
    /// `markFetched` / `saveDisk` with a pre-mutation snapshot (coalesce race).
    private static var epoch: [String: UInt64] = [:]
    private static var activityLastForceAt: Date?
    private static var activityLastSuccessAt: Date?
    /// Keys that returned disk/memory because the network failed (offline banner).
    private static var offlineFallbackKeys: Set<String> = []

    // MARK: - Probe (tests)

    /// When true, `NativeAPIClient.perform` records path hits for assertions.
    static var networkProbeEnabled = false
    private static var networkHits: [String] = []

    static func resetProbe() {
        lock.lock(); defer { lock.unlock() }
        networkHits = []
    }

    static func recordNetworkHit(_ path: String) {
        guard networkProbeEnabled else { return }
        lock.lock(); defer { lock.unlock() }
        networkHits.append(path)
    }

    static func probeHits() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return networkHits
    }

    static func probeCount(containing fragment: String) -> Int {
        probeHits().filter { $0.contains(fragment) }.count
    }

    // MARK: - Freshness

    static func isFresh(_ key: Key, ttl: TimeInterval, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let at = fetchedAt[key.description] else { return false }
        return now.timeIntervalSince(at) < ttl
    }

    static func markFetched(_ key: Key, value: Any, at: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        fetchedAt[key.description] = at
        memory[key.description] = value
    }

    static func cachedValue<T>(_ key: Key) -> T? {
        lock.lock(); defer { lock.unlock() }
        return memory[key.description] as? T
    }

    static func invalidate(_ keys: Key...) {
        lock.lock(); defer { lock.unlock() }
        for key in keys {
            let k = key.description
            fetchedAt.removeValue(forKey: k)
            memory.removeValue(forKey: k)
            offlineFallbackKeys.remove(k)
            // Drop coalesce handle so the next fetch starts a post-mutation GET.
            // The old Task may still finish; `epoch` prevents it from writing cache.
            inFlight.removeValue(forKey: k)
            epoch[k, default: 0] &+= 1
        }
    }

    /// Drop every cached public-profile payload (memory + freshness).
    /// Used when the signed-in user's server-derived profile data changes
    /// (quiz attempt scored, profile edited): the payloads are keyed per
    /// user + locale, and the mutation paths don't know which cached
    /// profiles they affect, so all of them revalidate on next read.
    /// Disk mirrors are left in place — `fetch` only serves disk on a
    /// network failure or while a key is fresh, and freshness is gone.
    static func invalidatePublicProfiles() {
        lock.lock(); defer { lock.unlock() }
        let prefix = "publicProfile:"
        for k in fetchedAt.keys.filter({ $0.hasPrefix(prefix) }) {
            fetchedAt.removeValue(forKey: k)
            memory.removeValue(forKey: k)
            offlineFallbackKeys.remove(k)
            inFlight.removeValue(forKey: k)
            epoch[k, default: 0] &+= 1
        }
    }

    /// True when the last `fetch` for `key` served disk/memory after a network failure.
    static func consumeOfflineFallback(_ key: Key) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return offlineFallbackKeys.remove(key.description) != nil
    }

    static func markOfflineFallback(_ key: Key) {
        lock.lock(); defer { lock.unlock() }
        offlineFallbackKeys.insert(key.description)
    }

    private static func prefersDiskOnFailure(_ key: Key) -> Bool {
        switch key {
        case .notes, .note: return true
        default: return false
        }
    }

    /// Push a local owned-note edit into SWR memory so TTL hits do not revive stale server copies.
    /// Always marks the full `.notes` list as fetched (upsert from disk when memory is empty)
    /// so callers do not need `invalidate(.notes)` + refetch after a save.
    static func applyLocalNote(_ note: NativeAPIClient.NoteDocument) {
        let pack = NativeAPIClient.NotePack(note: note, speakers: LocalNoteCache.loadSpeakers(), via: "owned")
        let diskList = LocalNoteCache.loadNotes()
        lock.lock()
        let noteKey = Key.note(note.id).description
        let now = Date()
        memory[noteKey] = pack
        // Keep TTL freshness so we do not force a network round-trip after every keystroke,
        // but ensure the in-memory value matches disk.
        fetchedAt[noteKey] = now
        var list = (memory[Key.notes.description] as? [NativeAPIClient.NoteDocument]) ?? diskList
        // Prefer the longer baseline so a truncated memory snapshot cannot shrink the list.
        if diskList.count > list.count {
            list = diskList
        }
        if let index = list.firstIndex(where: { $0.id == note.id }) {
            list[index] = note
        } else {
            list.insert(note, at: 0)
        }
        list.sort(by: LocalNoteCache.compareNotesForList)
        memory[Key.notes.description] = list
        fetchedAt[Key.notes.description] = now
        lock.unlock()
    }

    static func invalidateNotesSubtree(noteId: String? = nil) {
        invalidate(.notes, .granted)
        if let noteId { invalidate(.note(noteId)) }
        // Drop every per-note entry when noteId omitted (bulk).
        if noteId == nil {
            let noteKeys = fetchedAt.keys.filter { $0.hasPrefix("note:") }
            for k in noteKeys {
                fetchedAt.removeValue(forKey: k)
                memory.removeValue(forKey: k)
            }
        }
    }

    static func clearAccountScoped() {
        lock.lock(); defer { lock.unlock() }
        let keys = fetchedAt.keys.filter { key in
            !(key.hasPrefix("bibleBooks:")
                || key == Key.authProviders.description
                || key == Key.themesCatalog.description
                || key == Key.readingCatalog.description)
        }
        for k in keys {
            fetchedAt.removeValue(forKey: k)
            memory.removeValue(forKey: k)
        }
        activityLastForceAt = nil
        activityLastSuccessAt = nil
        clearAccountDiskCaches()
        // Disk mirrors + outbox are account-owned (explore gap from SWR work).
        LocalNoteCache.clearAll()
        LocalGroupNotesCache.clearAll()
        NativeOutbox.clearAll()
    }

    static func resetAllForTests() {
        lock.lock(); defer { lock.unlock() }
        fetchedAt.removeAll()
        memory.removeAll()
        inFlight.removeAll()
        epoch.removeAll()
        offlineFallbackKeys.removeAll()
        activityLastForceAt = nil
        activityLastSuccessAt = nil
        networkHits = []
        networkProbeEnabled = false
        clearAccountDiskCaches()
        clearPublicDiskCaches()
        // Avoid leaking session mirrors / outbox / notes across XCTest cases.
        LocalNoteCache.clearAll()
        LocalGroupNotesCache.clearAll()
        NativeOutbox.clearAll()
        LocalSessionCache.clearMe()
        LocalSessionCache.clearGroups()
    }

    // MARK: - Activity debounce

    static func shouldSkipActivitySync(force: Bool, now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if force { return false }
        guard let last = activityLastSuccessAt else { return false }
        return now.timeIntervalSince(last) < TTL.activitySync
    }

    static func markActivitySyncSuccess(at: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        activityLastSuccessAt = at
    }

    // MARK: - Fetch with coalesce + TTL

    /// Return memory/disk if fresh (unless `force`); otherwise run `network` once and share among waiters.
    /// Callers that want instant paint should read disk themselves, then `await` this for the authoritative value.
    static func fetch<T>(
        key: Key,
        ttl: TimeInterval,
        force: Bool,
        loadDisk: (() -> T?)? = nil,
        saveDisk: ((T) -> Void)? = nil,
        network: @escaping () async throws -> T
    ) async throws -> T {
        // Owned notes: when disk is dirty/pending, prefer it over a fresh-but-stale memory hit.
        // Skip the network unless `force` (merge in saveDisk / uncached still protects dirty rows).
        if !force, prefersDiskOnFailure(key), let disk = loadDisk?(), shouldPreferDiskOverMemory(key: key, disk: disk) {
            markFetched(key, value: disk)
            return disk
        }
        if !force, isFresh(key, ttl: ttl), let mem: T = cachedValue(key) {
            return mem
        }
        if !force, isFresh(key, ttl: ttl), let disk = loadDisk?() {
            markFetched(key, value: disk)
            return disk
        }

        // Coalesce in-flight network work across concurrent screen transitions.
        let task: Task<T, Error> = {
            lock.lock()
            if let existing = inFlight[key.description] as? Task<T, Error> {
                lock.unlock()
                return existing
            }
            let startEpoch = epoch[key.description, default: 0]
            let preferDisk = prefersDiskOnFailure(key)
            let created = Task<T, Error> {
                do {
                    let value = try await network()
                    lock.lock()
                    let stale = epoch[key.description, default: 0] != startEpoch
                    inFlight.removeValue(forKey: key.description)
                    offlineFallbackKeys.remove(key.description)
                    if !stale {
                        fetchedAt[key.description] = Date()
                        memory[key.description] = value
                    }
                    lock.unlock()
                    if !stale {
                        saveDisk?(value)
                        return value
                    }
                    // Mutation won the race — keep post-mutation memory/disk.
                    if preferDisk, let disk = loadDisk?() { return disk }
                    if let mem: T = cachedValue(key) { return mem }
                    if let disk = loadDisk?() { return disk }
                    return value
                } catch {
                    lock.lock()
                    inFlight.removeValue(forKey: key.description)
                    offlineFallbackKeys.insert(key.description)
                    lock.unlock()
                    // Offline: for owned notes prefer disk over memory; otherwise memory then disk.
                    if preferDisk {
                        if let disk = loadDisk?() { return disk }
                        if let mem: T = cachedValue(key) { return mem }
                    } else {
                        if let mem: T = cachedValue(key) { return mem }
                        if let disk = loadDisk?() { return disk }
                    }
                    throw error
                }
            }
            inFlight[key.description] = created
            lock.unlock()
            return created
        }()

        return try await task.value
    }

    private static func shouldPreferDiskOverMemory<T>(key: Key, disk: T) -> Bool {
        switch key {
        case .notes:
            // Any dirty/pending owned note means disk may be ahead of memory —
            // but never paint a shorter disk snapshot over a fuller in-memory list
            // (defense if a single-note merge ever truncated notes-v1.json).
            guard LocalNoteCache.loadMeta().values.contains(where: { $0.dirty || $0.pendingSync }) else {
                return false
            }
            if let diskNotes = disk as? [NativeAPIClient.NoteDocument] {
                lock.lock()
                let memNotes = memory[Key.notes.description] as? [NativeAPIClient.NoteDocument]
                lock.unlock()
                if let memNotes, diskNotes.count < memNotes.count {
                    return false
                }
            }
            return true
        case .note(let id):
            return LocalNoteCache.isDirtyOrPending(id)
        default:
            return false
        }
    }

    // MARK: - Disk helpers (granted / prefs / bible / providers)

    private static var swrDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("NativeSWR", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func clearAccountDiskCaches() {
        let names = ["granted-v1.json", "prefs-v1.json", "links-v1.json"]
        for name in names {
            try? FileManager.default.removeItem(at: swrDirectory.appendingPathComponent(name))
        }
        removeSwrFiles(withPrefix: "profile-")
    }

    private static func clearPublicDiskCaches() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: swrDirectory, includingPropertiesForKeys: nil) else { return }
        for url in files where url.lastPathComponent.hasPrefix("bible-")
            || url.lastPathComponent.hasPrefix("auth-providers")
            || url.lastPathComponent.hasPrefix("themes-")
            || url.lastPathComponent.hasPrefix("reading-")
        {
            try? fm.removeItem(at: url)
        }
        UserDefaults.standard.removeObject(forKey: "katecheo.catalog.themesVersion")
        UserDefaults.standard.removeObject(forKey: "katecheo.catalog.readingVersion")
    }

    static func saveGranted(_ notes: [NativeAPIClient.NoteDocument]) {
        guard let data = try? JSONEncoder().encode(notes) else { return }
        try? data.write(to: swrDirectory.appendingPathComponent("granted-v1.json"), options: .atomic)
    }

    static func loadGranted() -> [NativeAPIClient.NoteDocument]? {
        guard let data = try? Data(contentsOf: swrDirectory.appendingPathComponent("granted-v1.json")),
              let notes = try? JSONDecoder().decode([NativeAPIClient.NoteDocument].self, from: data)
        else { return nil }
        return notes
    }

    static func savePrefs(_ prefs: NativeAPIClient.PrefsDTO) {
        guard let data = try? JSONEncoder().encode(prefs) else { return }
        try? data.write(to: swrDirectory.appendingPathComponent("prefs-v1.json"), options: .atomic)
    }

    static func loadPrefs() -> NativeAPIClient.PrefsDTO? {
        guard let data = try? Data(contentsOf: swrDirectory.appendingPathComponent("prefs-v1.json")),
              let prefs = try? JSONDecoder().decode(NativeAPIClient.PrefsDTO.self, from: data)
        else { return nil }
        return prefs
    }

    // MARK: - Links / public profile disk mirrors (account-scoped)

    /// Codable form of the `listLinks` tuple so it can ride SWR memory +
    /// the disk mirror (Perfil Amigos tab paints from this before the
    /// network answers — Beto, build 713: friends tab loaded slowly from
    /// an empty first paint).
    struct LinksPack: Codable, Equatable {
        var friends: [NativeAPIClient.LinkPersonDTO]
        var incoming: [NativeAPIClient.LinkPersonDTO]
        var outgoing: [NativeAPIClient.LinkPersonDTO]
    }

    static func saveLinks(_ pack: LinksPack) {
        guard let data = try? JSONEncoder().encode(pack) else { return }
        try? data.write(to: swrDirectory.appendingPathComponent("links-v1.json"), options: .atomic)
    }

    static func loadLinks() -> LinksPack? {
        guard let data = try? Data(contentsOf: swrDirectory.appendingPathComponent("links-v1.json")),
              let pack = try? JSONDecoder().decode(LinksPack.self, from: data)
        else { return nil }
        return pack
    }

    /// Public-profile payloads are keyed by user + locale, exactly like
    /// the themes/reading catalogs: badge names are localized server-side,
    /// so an unkeyed file would serve one language's badges under another.
    private static func publicProfileFileName(userId: String, locale: String) -> String {
        let safe = userId.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_"
                ? Character(scalar)
                : "_"
        }
        return "profile-\(String(safe))-\(locale)-v1.json"
    }

    static func savePublicProfile(_ profile: NativeAPIClient.PublicProfileDTO, userId: String, locale: String) {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        let name = publicProfileFileName(userId: userId, locale: locale)
        try? data.write(to: swrDirectory.appendingPathComponent(name), options: .atomic)
    }

    static func loadPublicProfile(userId: String, locale: String) -> NativeAPIClient.PublicProfileDTO? {
        let name = publicProfileFileName(userId: userId, locale: locale)
        guard let data = try? Data(contentsOf: swrDirectory.appendingPathComponent(name)),
              let profile = try? JSONDecoder().decode(NativeAPIClient.PublicProfileDTO.self, from: data)
        else { return nil }
        return profile
    }

    static func saveBibleBooks(_ books: [NativeAPIClient.BibleBookDTO], locale: String) {
        guard let data = try? JSONEncoder().encode(books) else { return }
        try? data.write(to: swrDirectory.appendingPathComponent("bible-\(locale)-v1.json"), options: .atomic)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "katecheo.swr.bibleFetched.\(locale)")
        UserDefaults.standard.set(bibleBooksBundleVersion, forKey: "katecheo.swr.bibleVersion.\(locale)")
    }

    static func loadBibleBooks(locale: String) -> [NativeAPIClient.BibleBookDTO]? {
        let storedVersion = UserDefaults.standard.integer(forKey: "katecheo.swr.bibleVersion.\(locale)")
        guard storedVersion == bibleBooksBundleVersion else { return nil }
        guard let data = try? Data(contentsOf: swrDirectory.appendingPathComponent("bible-\(locale)-v1.json")),
              let books = try? JSONDecoder().decode([NativeAPIClient.BibleBookDTO].self, from: data),
              !books.isEmpty
        else { return nil }
        return books
    }

    static func bibleFetchedAt(locale: String) -> Date? {
        let raw = UserDefaults.standard.double(forKey: "katecheo.swr.bibleFetched.\(locale)")
        guard raw > 0 else { return nil }
        return Date(timeIntervalSince1970: raw)
    }

    /// Localized book rows from the shipped `BibleBooksData.json` (offline from first launch).
    static func loadBundledBibleBooks(locale: String) -> [NativeAPIClient.BibleBookDTO]? {
        guard let url = Bundle.main.url(forResource: "BibleBooksData", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONDecoder().decode(BundledBibleRoot.self, from: data),
              root.version == bibleBooksBundleVersion
        else { return nil }
        let loc: String = {
            let lower = locale.lowercased()
            if lower.hasPrefix("en") { return "en" }
            if lower.hasPrefix("es") { return "es" }
            return "pt"
        }()
        return root.books.map { book in
            NativeAPIClient.BibleBookDTO(
                id: book.id,
                testament: book.testament,
                name: book.names[loc] ?? book.names["en"] ?? book.id,
                abbr: book.abbr[loc] ?? book.abbr["en"] ?? book.id,
                chapters: book.chapters,
                verses: book.verses
            )
        }
    }

    private struct BundledBibleRoot: Decodable {
        var version: Int
        var books: [BundledBibleBook]
    }

    private struct BundledBibleBook: Decodable {
        var id: String
        var testament: String
        var names: [String: String]
        var abbr: [String: String]
        var chapters: Int
        var verses: [Int]
    }

    // MARK: Themes / Reading catalog disk

    /// Catalog payloads are keyed by locale, exactly like the bible-books
    /// cache (`bible-<locale>-v1.json`): the payload's display names are
    /// localized server-side, so an unkeyed file serves one language's
    /// names under every other app language — the Temas categories stayed
    /// in English with the app in Portuguese because the permanent disk
    /// payload had been fetched under `en` (Beto, build 700).
    static func saveThemesPayload(_ data: Data, locale: String) {
        try? data.write(to: swrDirectory.appendingPathComponent("themes-\(locale)-v1.json"), options: .atomic)
    }

    static func loadThemesPayload(locale: String) -> Data? {
        try? Data(contentsOf: swrDirectory.appendingPathComponent("themes-\(locale)-v1.json"))
    }

    static func saveReadingPayload(_ data: Data, locale: String) {
        try? data.write(to: swrDirectory.appendingPathComponent("reading-\(locale)-v1.json"), options: .atomic)
    }

    static func loadReadingPayload(locale: String) -> Data? {
        try? Data(contentsOf: swrDirectory.appendingPathComponent("reading-\(locale)-v1.json"))
    }

    /// Removes every SWR file whose name starts with `prefix` (all locales
    /// of a catalog, plus the pre-keying legacy file).
    private static func removeSwrFiles(withPrefix prefix: String) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: swrDirectory, includingPropertiesForKeys: nil) else { return }
        for url in files where url.lastPathComponent.hasPrefix(prefix) {
            try? fm.removeItem(at: url)
        }
    }

    static var storedThemesVersion: String? {
        get { UserDefaults.standard.string(forKey: "katecheo.catalog.themesVersion") }
        set { UserDefaults.standard.set(newValue, forKey: "katecheo.catalog.themesVersion") }
    }

    static var storedReadingVersion: String? {
        get { UserDefaults.standard.string(forKey: "katecheo.catalog.readingVersion") }
        set { UserDefaults.standard.set(newValue, forKey: "katecheo.catalog.readingVersion") }
    }

    static func invalidateThemesCatalog() {
        invalidate(.themesCatalog)
        removeSwrFiles(withPrefix: "themes-")
        // Keep storedThemesVersion — silent push clears payload; version check owns the etag.
    }

    static func invalidateReadingCatalog() {
        invalidate(.readingCatalog)
        removeSwrFiles(withPrefix: "reading-")
    }

    static func saveAuthProvidersJSON(_ data: Data) {
        try? data.write(to: swrDirectory.appendingPathComponent("auth-providers-v1.json"), options: .atomic)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "katecheo.swr.authProvidersFetched")
    }

    static func loadAuthProvidersJSON() -> Data? {
        try? Data(contentsOf: swrDirectory.appendingPathComponent("auth-providers-v1.json"))
    }

    static func authProvidersFetchedAt() -> Date? {
        let raw = UserDefaults.standard.double(forKey: "katecheo.swr.authProvidersFetched")
        guard raw > 0 else { return nil }
        return Date(timeIntervalSince1970: raw)
    }
}
