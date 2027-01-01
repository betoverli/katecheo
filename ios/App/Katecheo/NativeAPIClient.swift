import Foundation

/// URLSession client for `/api/native/v1` using the Keychain bearer.
/// Payloads are **NoteDocumentV1** (never HTML).
enum NativeAPIClient {
    /// Canonical Katecheo origin (katecheo.app).
    static var baseURL: URL { AppSite.baseURL }

    enum APIError: Error, LocalizedError {
        case unauthorized
        case http(Int, String)
        case decoding
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .unauthorized: return String(localized: "Sessão expirada. Entre novamente.")
            case .http(let code, let body): return "HTTP \(code): \(body)"
            case .decoding: return String(localized: "Resposta inválida.")
            case .invalidResponse: return String(localized: "Sem resposta.")
            }
        }
    }

    /// Replaceable for tests (URLProtocol / mock session).
    static var session: URLSession = .shared

    /// Test-only bearer so AppTests don't depend on the Keychain entitlement.
    /// Production code never sets this; `handleUnauthorized` clears it.
    static var testAuthToken: String?

    /// Clear Keychain bearer and notify UI to re-login. Idempotent.
    /// Only call for explicit 401 / invalid token — never for transport/network failures.
    static func handleUnauthorized() {
        // Never wipe XCUITest seed data if a stray request still 401s.
        if UITestSeed.isActive { return }
        testAuthToken = nil
        KeychainStore.deleteBearerToken()
        LocalSessionCache.clearAll()
        NativeSWR.clearAccountScoped()
        LocalSessionCache.showOfflineHint = false
        NotificationCenter.default.post(name: .nativeSessionDidExpire, object: nil)
        NotificationCenter.default.post(name: .nativeSessionDidChange, object: nil)
    }

    private static func throwIfUnauthorized(_ status: Int) throws {
        if status == 401 {
            handleUnauthorized()
            throw APIError.unauthorized
        }
    }

    // MARK: - NoteDocumentV1 (wire)

    struct TextSpan: Codable, Equatable {
        var type: String
        var text: String?
        var marks: [String]?
        var bookId: String?
        var chapter: Int?
        var verseStart: Int?
        var verseEnd: Int?
        var href: String?
    }

    struct LineBlock: Codable, Equatable {
        var id: String
        var type: String
        var spans: [TextSpan]?
        var speakerId: String?
        var title: String?
        var collapsed: Bool?
        var checked: Bool?
        var blocks: [LineBlock]?
    }

    struct NoteBody: Codable, Equatable {
        var blocks: [LineBlock]
    }

    struct NoteDocument: Codable, Equatable {
        var schemaVersion: Int
        var id: String
        var title: String
        var happenedAt: String
        var tags: [String]
        var noteSpeakerId: String?
        var visibility: String
        var updatedAt: String
        var body: NoteBody

        var preview: String {
            var parts: [String] = []
            for block in body.blocks {
                if block.type == "speakerSection" {
                    for child in block.blocks ?? [] {
                        parts.append(spanText(child.spans))
                    }
                } else {
                    parts.append(spanText(block.spans))
                }
                if parts.joined().count > 160 { break }
            }
            let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? String(localized: "Sem texto") : text
        }

        /// Notebook list second line: plain body text only (no bible refs, no speaker headers).
        var listBodyPreview: String {
            var parts: [String] = []
            for block in body.blocks {
                if block.type == "speakerSection" {
                    // Skip the section header itself; only walk child body lines.
                    for child in block.blocks ?? [] {
                        let plain = plainSpanText(child.spans)
                        if !plain.isEmpty { parts.append(plain) }
                    }
                } else {
                    let plain = plainSpanText(block.spans)
                    if !plain.isEmpty { parts.append(plain) }
                }
                if parts.joined(separator: " ").count > 200 { break }
            }
            let collapsed = parts
                .joined(separator: " ")
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return collapsed
        }

        private func spanText(_ spans: [TextSpan]?) -> String {
            // Caderno preview: keep readable bible labels (e.g. "João 15:1–8"), not raw pills.
            (spans ?? []).compactMap { span in
                if span.type == "bibleRef" {
                    return Self.bibleRefPreviewLabel(span)
                }
                let text = span.text ?? ""
                return text.isEmpty ? nil : text
            }.joined()
        }

        /// Plain text spans only — bibleRef attachments and empty runs are omitted.
        private func plainSpanText(_ spans: [TextSpan]?) -> String {
            (spans ?? []).compactMap { span -> String? in
                if span.type == "bibleRef" { return nil }
                let text = (span.text ?? "")
                    .replacingOccurrences(of: "\u{200B}", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }.joined(separator: " ")
        }

        /// Prefer stored display text; otherwise format from bookId / chapter / verses.
        static func bibleRefPreviewLabel(_ span: TextSpan) -> String? {
            if let text = span.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
            guard let bookId = span.bookId, let chapter = span.chapter else { return nil }
            let formatted = BibleBookCatalog.formatPassage(
                bookId: bookId,
                chapter: chapter,
                verseStart: span.verseStart,
                verseEnd: span.verseEnd
            )
            return formatted.isEmpty ? nil : formatted
        }

        /// True when title and body text are empty (tags/speaker may still be set).
        /// Used so the first getNote can still paint after screenBufferIsSourceOfTruth locks.
        var kcIsSparseEditorSeed: Bool {
            let titleEmpty = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let bodyEmpty = listBodyPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return titleEmpty && bodyEmpty
        }

        /// True when the seed is missing title and/or body that a fuller document may supply.
        /// Broader than `kcIsSparseEditorSeed` so title-only or body-only seeds still accept getNote.
        var kcIsIncompleteEditorSeed: Bool {
            let titleEmpty = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let bodyEmpty = listBodyPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return titleEmpty || bodyEmpty
        }
    }

    struct SpeakerDTO: Codable, Equatable {
        var id: String
        var name: String
        var color: String
        var updatedAt: String
    }

    struct NotesResponse: Decodable {
        let ok: Bool?
        let notes: [NoteDocument]?
        let error: String?
    }

    struct NoteResponse: Decodable {
        let ok: Bool?
        let note: NoteDocument?
        let speakers: [SpeakerDTO]?
        /// `owned` | `grant` — grants are read-only and must not enter the owned LocalNoteCache.
        let via: String?
        let error: String?
    }

    struct LinkPersonDTO: Codable, Equatable {
        var userId: String
        var handle: String
        var firstName: String
        var lastName: String
        var avatarId: String
        var avatarUrl: String

        var displayName: String {
            let name = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
            if !name.isEmpty { return name }
            if !handle.isEmpty { return "@\(handle)" }
            return String(localized: "Amigo")
        }
    }

    struct LinksResponse: Decodable {
        let ok: Bool?
        let friends: [LinkPersonDTO]?
        let incoming: [LinkPersonDTO]?
        let outgoing: [LinkPersonDTO]?
        let error: String?
    }

    struct InboxItemDTO: Codable, Equatable {
        var id: String
        var kind: String
        var title: String
        var body: String
        var href: String
        var read: Bool
        var createdAt: String
    }

    struct NotificationsResponse: Decodable {
        let ok: Bool?
        let items: [InboxItemDTO]?
        let nextCursor: String?
        let unread: Int?
        let byKind: [String: Int]?
        let error: String?
    }

    struct PeopleHitDTO: Codable, Equatable {
        var userId: String
        var handle: String
        var firstName: String
        var lastName: String
        var avatarId: String
        var avatarUrl: String
        var status: String

        var asPerson: LinkPersonDTO {
            LinkPersonDTO(
                userId: userId, handle: handle, firstName: firstName, lastName: lastName,
                avatarId: avatarId, avatarUrl: avatarUrl
            )
        }
    }

    struct PeopleSearchResponse: Decodable {
        let ok: Bool?
        let people: [PeopleHitDTO]?
        let error: String?
    }

    /// One quiz badge of the profile grid, copy localized by the server.
    /// The grid always carries every badge; `earned` separates conquered
    /// (full accent) from locked (dimmed). Newer fields decode with
    /// defaults so older payloads keep working.
    struct PublicBadgeDTO: Codable, Equatable {
        var id: String
        var name: String
        var hint: String
        var earned: Bool = false
        /// Lesson the badge belongs to ("L1"…); nil for the cycle badge.
        var lessonKey: String? = nil
        /// ISO timestamp of the conquest; nil while unearned.
        var earnedAt: String? = nil
        /// Best correct answers behind the badge; nil while unearned.
        var bestCorrect: Int? = nil

        private enum CodingKeys: String, CodingKey {
            case id, name, hint, earned, lessonKey, earnedAt, bestCorrect
        }

        init(
            id: String,
            name: String,
            hint: String,
            earned: Bool = false,
            lessonKey: String? = nil,
            earnedAt: String? = nil,
            bestCorrect: Int? = nil
        ) {
            self.id = id
            self.name = name
            self.hint = hint
            self.earned = earned
            self.lessonKey = lessonKey
            self.earnedAt = earnedAt
            self.bestCorrect = bestCorrect
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            hint = try container.decode(String.self, forKey: .hint)
            earned = try container.decodeIfPresent(Bool.self, forKey: .earned) ?? false
            lessonKey = try container.decodeIfPresent(String.self, forKey: .lessonKey)
            earnedAt = try container.decodeIfPresent(String.self, forKey: .earnedAt)
            bestCorrect = try container.decodeIfPresent(Int.self, forKey: .bestCorrect)
        }
    }

    /// Read-only public profile (`GET /users/:userId`). Blocks → 404 / missing.
    struct PublicProfileDTO: Codable, Equatable {
        var userId: String
        var handle: String
        var firstName: String
        var lastName: String
        var avatarId: String
        var avatarUrl: String
        /// `none` | `self` | `incoming` | `outgoing` | `accepted`
        var status: String
        /// Quiz badges derived server-side from the user's quiz progress.
        var quizBadges: [PublicBadgeDTO] = []
        /// Sum of the user's best quiz points per lesson.
        var quizPoints: Int = 0

        var displayName: String {
            let name = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
            if !name.isEmpty { return name }
            if !handle.isEmpty { return "@\(handle)" }
            return String(localized: "Usuário")
        }

        var asPerson: LinkPersonDTO {
            LinkPersonDTO(
                userId: userId, handle: handle, firstName: firstName, lastName: lastName,
                avatarId: avatarId, avatarUrl: avatarUrl
            )
        }
    }

    struct PublicProfileResponse: Decodable {
        let ok: Bool?
        let user: PublicProfileDTO?
        let error: String?
    }

    struct LinkActionResponse: Decodable {
        let ok: Bool?
        let error: String?
        let status: String?
    }

    struct BlockedPersonDTO: Codable, Equatable {
        var userId: String
        var handle: String
        var firstName: String
        var lastName: String
        var avatarId: String
        var avatarUrl: String
        var blockedAt: String

        var displayName: String {
            let name = [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ")
            if !name.isEmpty { return name }
            if !handle.isEmpty { return "@\(handle)" }
            return String(localized: "Usuário")
        }
    }

    struct BlocksResponse: Decodable {
        let ok: Bool?
        let blocks: [BlockedPersonDTO]?
        let error: String?
    }

    struct ReportResponse: Decodable {
        let ok: Bool?
        let id: String?
        let error: String?
    }

    struct SpeakersResponse: Decodable {
        let ok: Bool?
        let speakers: [SpeakerDTO]?
        let error: String?
    }

    struct SessionResponse: Decodable {
        let ok: Bool?
        let user: SessionUser?
        let error: String?
    }

    struct SessionUser: Decodable {
        let id: String
        let email: String?
    }

    struct GroupDTO: Codable, Equatable {
        var id: String
        var name: String
        var description: String
        var visibility: String
        var postPolicy: String
        var createdBy: String
        var memberCount: Int
        var myRole: String?
        var myStatus: String?
        var updatedAt: String
        var published: Bool?

        var isAdmin: Bool { myRole == "admin" && myStatus == "accepted" }
        var isAccepted: Bool { myStatus == "accepted" }
        var canPost: Bool {
            guard isAccepted else { return false }
            if postPolicy == "admins" { return isAdmin }
            return true
        }
    }

    struct GroupAuthorDTO: Codable, Equatable {
        var userId: String
        var handle: String
        var firstName: String
        var lastName: String

        var displayName: String {
            let full = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
            if !full.isEmpty { return full }
            if !handle.isEmpty { return "@\(handle)" }
            return String(localized: "Membro")
        }
    }

    struct GroupNoteCardDTO: Codable, Equatable {
        struct NoteMeta: Codable, Equatable {
            var id: String
            var title: String
            var happenedAt: String
            var updatedAt: String
        }

        var note: NoteMeta
        var author: GroupAuthorDTO
        var owned: Bool
        var document: NoteDocument?
    }

    struct GroupsResponse: Decodable {
        let ok: Bool?
        let groups: [GroupDTO]?
        let error: String?
    }

    struct GroupResponse: Decodable {
        let ok: Bool?
        let group: GroupDTO?
        let error: String?
    }

    struct GroupNotesResponse: Decodable {
        let ok: Bool?
        let notes: [GroupNoteCardDTO]?
        /// When true, `notes` is a delta since `updatedSince` — merge into cache.
        let incremental: Bool?
        let error: String?
    }

    struct GroupMemberDTO: Codable, Equatable {
        var userId: String
        var handle: String
        var firstName: String
        var lastName: String
        var avatarId: String
        var avatarUrl: String
        var role: String
        var status: String

        var displayName: String {
            let full = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
            if !full.isEmpty { return full }
            if !handle.isEmpty { return "@\(handle)" }
            return String(localized: "Membro")
        }

        var isAdmin: Bool { role == "admin" }
        var isPending: Bool { status == "pending" }
    }

    struct GroupMembersResponse: Decodable {
        let ok: Bool?
        let members: [GroupMemberDTO]?
        let error: String?
    }

    struct GroupInvitePersonDTO: Codable, Equatable {
        var userId: String
        var handle: String
        var firstName: String
        var lastName: String
        var avatarId: String
        var avatarUrl: String

        var displayName: String {
            let full = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
            if !full.isEmpty { return full }
            if !handle.isEmpty { return "@\(handle)" }
            return String(localized: "Amigo")
        }

        var asLinkPerson: LinkPersonDTO {
            LinkPersonDTO(
                userId: userId,
                handle: handle,
                firstName: firstName,
                lastName: lastName,
                avatarId: avatarId,
                avatarUrl: avatarUrl
            )
        }
    }

    struct GroupInviteDTO: Codable, Equatable {
        var id: String
        var groupId: String
        var groupName: String
        var status: String
        var createdAt: String
        var inviter: GroupInvitePersonDTO

        var isPending: Bool { status == "pending" }
    }

    struct GroupInviteFriendsResponse: Decodable {
        let ok: Bool?
        let friends: [GroupInvitePersonDTO]?
        let error: String?
    }

    struct GroupInvitesCreateResponse: Decodable {
        let ok: Bool?
        let invited: Int?
        let inviteIds: [String]?
        let error: String?
    }

    struct GroupInvitesInboxResponse: Decodable {
        let ok: Bool?
        let invites: [GroupInviteDTO]?
        let error: String?
    }

    struct GroupInviteResponse: Decodable {
        let ok: Bool?
        let invite: GroupInviteDTO?
        let error: String?
    }

    struct GroupInviteRespondResponse: Decodable {
        let ok: Bool?
        let group: GroupDTO?
        let error: String?
    }

    // MARK: - Profile / prefs (Phase 3)

    struct PrefsDTO: Codable, Equatable {
        var locale: String
        var copyLocale: String
        var appId: String
        var translationId: String
        var preferNative: Bool
        var copyFormat: String
        var citeBook: String
        var citeSep: String
        var booksCompact: Bool
        var theme: String
        var activePlans: [String]?
        var planProgress: [String: [Int]]?
        var avatarId: String
        var avatarUrl: String
        var handle: String
        var firstName: String
        var lastName: String
        var profileEmail: String

        var displayName: String {
            let full = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespaces)
            if !full.isEmpty { return full }
            if !handle.isEmpty { return "@\(handle)" }
            return profileEmail
        }
    }

    struct NotifyPrefsDTO: Codable, Equatable {
        var reading: Bool
        var friends: Bool
        var shares: Bool
        var groups: Bool
        var apnsDevices: Int?
    }

    struct MeDTO: Codable, Equatable {
        var id: String
        var email: String?
        var displayName: String
        var prefs: PrefsDTO
        var notify: NotifyPrefsDTO
    }

    struct MeResponse: Decodable {
        let ok: Bool?
        let me: MeDTO?
        let error: String?
    }

    struct PrefsResponse: Decodable {
        let ok: Bool?
        let prefs: PrefsDTO?
        let error: String?
    }

    struct NotifyPrefsResponse: Decodable {
        let ok: Bool?
        let notify: NotifyPrefsDTO?
        let error: String?
    }

    // MARK: - Requests

    private static func authorizedRequest(
        path: String,
        method: String,
        body: Data? = nil,
        query: [URLQueryItem] = []
    ) throws -> URLRequest {
        let token = (testAuthToken?.isEmpty == false ? testAuthToken : nil)
            ?? KeychainStore.bearerToken()
        guard let token, !token.isEmpty else {
            throw APIError.unauthorized
        }
        var url = baseURL
        for part in path.split(separator: "/") {
            url = url.appendingPathComponent(String(part))
        }
        if !query.isEmpty, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            comps.queryItems = query
            if let withQuery = comps.url { url = withQuery }
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private static func perform(_ request: URLRequest) async throws -> (Int, Data) {
        let (status, data, _) = try await performDetailed(request)
        return (status, data)
    }

    private static func performDetailed(_ request: URLRequest) async throws -> (Int, Data, HTTPURLResponse?) {
        if let path = request.url?.path {
            NativeSWR.recordNetworkHit(path)
        }
        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            return (status, data, http)
        } catch {
            // katecheo.app is the only API host — no legacy-domain retry.
            _ = AppSite.considerFallback(after: error, for: request.url)
            throw error
        }
    }

    static var hasBearer: Bool {
        if let testAuthToken, !testAuthToken.isEmpty { return true }
        return !(KeychainStore.bearerToken() ?? "").isEmpty
    }

    static func getSession() async throws -> SessionUser {
        let request = try authorizedRequest(path: "api/native/v1/session", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(SessionResponse.self, from: data),
              let user = decoded.user
        else { throw APIError.decoding }
        return user
    }

    static func listNotes(force: Bool = false) async throws -> [NoteDocument] {
        if UITestSeed.isActive { return LocalNoteCache.loadNotes() }
        return try await NativeSWR.fetch(
            key: .notes,
            ttl: NativeSWR.TTL.lists,
            force: force,
            loadDisk: { LocalNoteCache.loadNotes() },
            // Merge happens once on the raw server payload inside `listNotesUncached`.
            // Do not re-merge here — a second pass would see already-local rows and skip backups.
            saveDisk: nil,
            network: { try await listNotesUncached() }
        )
    }

    private static func listNotesUncached() async throws -> [NoteDocument] {
        let request = try authorizedRequest(path: "api/native/v1/notes", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NotesResponse.self, from: data),
              let notes = decoded.notes
        else { throw APIError.decoding }
        // Single merge on the raw server payload (stores serverBackup for dirty locals).
        return LocalNoteCache.mergeServerNotes(notes)
    }

    struct NotePack: Equatable {
        var note: NoteDocument
        var speakers: [SpeakerDTO]
        var via: String
    }

    static func getNote(id: String, force: Bool = false) async throws -> (note: NoteDocument, speakers: [SpeakerDTO], via: String) {
        if UITestSeed.isActive {
            let note = LocalNoteCache.note(id: id) ?? emptyNote(id: id)
            return (note, LocalNoteCache.loadSpeakers(), "owned")
        }
        let pack: NotePack = try await NativeSWR.fetch(
            key: .note(id),
            ttl: NativeSWR.TTL.note,
            force: force,
            loadDisk: {
                // Owned notes only — grants must not be served from Caderno disk cache.
                guard let note = LocalNoteCache.note(id: id) else { return nil }
                return NotePack(note: note, speakers: LocalNoteCache.loadSpeakers(), via: "owned")
            },
            // Merge of the raw server note happens once inside `getNoteUncached`.
            saveDisk: { pack in
                if pack.via != "grant" {
                    _ = LocalNoteCache.mergeSpeakers(pack.speakers)
                }
            },
            network: { try await getNoteUncached(id: id) }
        )
        return (pack.note, pack.speakers, pack.via)
    }

    private static func getNoteUncached(id: String) async throws -> NotePack {
        let request = try authorizedRequest(path: "api/native/v1/notes/\(id)", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            // Offline-created / pending notes are not on the server yet — keep the dirty disk copy
            // so a forced refresh cannot wipe the editor.
            if status == 404,
               let disk = LocalNoteCache.note(id: id),
               LocalNoteCache.isDirtyOrPending(id) || LocalNoteCache.isAwaitingFirstSync(id)
            {
                return NotePack(note: disk, speakers: LocalNoteCache.loadSpeakers(), via: "owned")
            }
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NoteResponse.self, from: data),
              let note = decoded.note
        else { throw APIError.decoding }
        let via = decoded.via ?? "owned"
        // Note payload only includes speakers used by this note — merge, never replace
        // the full catalog cache (TF200 #3 empty picker).
        let noteSpeakers = decoded.speakers ?? []
        // Grants must not pollute the owned Caderno cache.
        if via != "grant" {
            // Single merge on the raw server note (stores serverBackup when local is dirty).
            let merged = LocalNoteCache.mergeServerNote(note)
            _ = LocalNoteCache.mergeSpeakers(noteSpeakers)
            return NotePack(note: merged, speakers: noteSpeakers, via: via)
        }
        return NotePack(note: note, speakers: noteSpeakers, via: via)
    }

    static func listGrantedNotes(force: Bool = false) async throws -> [NoteDocument] {
        try await NativeSWR.fetch(
            key: .granted,
            ttl: NativeSWR.TTL.lists,
            force: force,
            loadDisk: { NativeSWR.loadGranted() },
            saveDisk: { NativeSWR.saveGranted($0) },
            network: { try await listGrantedNotesUncached() }
        )
    }

    private static func listGrantedNotesUncached() async throws -> [NoteDocument] {
        let request = try authorizedRequest(path: "api/native/v1/notes/granted", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NotesResponse.self, from: data),
              let notes = decoded.notes
        else { throw APIError.decoding }
        NativeSWR.saveGranted(notes)
        return notes
    }

    /// Friends / pending links, SWR-cached (memory + disk mirror) so the
    /// Perfil Amigos tab and FriendsActivity paint the last-known lists
    /// instantly and revalidate in the background. Link mutations
    /// (accept / decline / remove / request / block) invalidate the key.
    static func listLinks(force: Bool = false) async throws -> (friends: [LinkPersonDTO], incoming: [LinkPersonDTO], outgoing: [LinkPersonDTO]) {
        let pack = try await NativeSWR.fetch(
            key: .links,
            ttl: NativeSWR.TTL.links,
            force: force,
            loadDisk: { NativeSWR.loadLinks() },
            saveDisk: { NativeSWR.saveLinks($0) },
            network: { try await listLinksUncached() }
        )
        return (pack.friends, pack.incoming, pack.outgoing)
    }

    private static func listLinksUncached() async throws -> NativeSWR.LinksPack {
        let request = try authorizedRequest(path: "api/native/v1/links", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(LinksResponse.self, from: data) else {
            throw APIError.decoding
        }
        return NativeSWR.LinksPack(
            friends: decoded.friends ?? [],
            incoming: decoded.incoming ?? [],
            outgoing: decoded.outgoing ?? []
        )
    }

    static func acceptLink(handle: String) async throws {
        struct Body: Encodable { let handle: String }
        let body = try JSONEncoder().encode(Body(handle: handle))
        let request = try authorizedRequest(path: "api/native/v1/links/accept", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        NativeSWR.invalidate(.links)
    }

    static func declineLink(handle: String) async throws {
        struct Body: Encodable { let handle: String }
        let body = try JSONEncoder().encode(Body(handle: handle))
        let request = try authorizedRequest(path: "api/native/v1/links/decline", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        NativeSWR.invalidate(.links)
    }

    /// Unfriend — deletes the accepted link for both users (+ shared grants).
    static func removeLink(handle: String) async throws {
        struct Body: Encodable { let handle: String }
        let body = try JSONEncoder().encode(Body(handle: handle))
        let request = try authorizedRequest(path: "api/native/v1/links/remove", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        NativeSWR.invalidate(.links)
    }

    /// Web `requestLink` — by @handle. Errors: missing / limit / rate (no user enumeration beyond web).
    @discardableResult
    static func requestLink(handle: String) async throws -> String {
        struct Body: Encodable { let handle: String }
        let body = try JSONEncoder().encode(Body(handle: handle))
        let request = try authorizedRequest(path: "api/native/v1/links/request", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        let decoded = try? JSONDecoder().decode(LinkActionResponse.self, from: data)
        guard status >= 200, status < 300, decoded?.ok == true else {
            let err = decoded?.error ?? (String(data: data, encoding: .utf8) ?? "")
            throw APIError.http(status, err)
        }
        NativeSWR.invalidate(.links)
        return decoded?.status ?? "outgoing"
    }

    static func reportContent(
        targetType: String,
        targetId: String,
        reason: String,
        details: String = ""
    ) async throws {
        struct Body: Encodable {
            let targetType: String
            let targetId: String
            let reason: String
            let details: String
        }
        let body = try JSONEncoder().encode(
            Body(targetType: targetType, targetId: targetId, reason: reason, details: details)
        )
        let request = try authorizedRequest(path: "api/native/v1/report", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func blockUser(userId: String) async throws {
        let request = try authorizedRequest(path: "api/native/v1/block/\(userId)", method: "POST")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        NativeSWR.invalidate(.links)
        NativeSWR.invalidatePublicProfiles()
    }

    static func unblockUser(userId: String) async throws {
        let request = try authorizedRequest(path: "api/native/v1/block/\(userId)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        NativeSWR.invalidate(.links)
        NativeSWR.invalidatePublicProfiles()
    }

    static func listBlockedUsers() async throws -> [BlockedPersonDTO] {
        let request = try authorizedRequest(path: "api/native/v1/blocks", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(BlocksResponse.self, from: data),
              let blocks = decoded.blocks
        else { throw APIError.decoding }
        return blocks
    }

    static func searchPeople(query: String) async throws -> [PeopleHitDTO] {
        let request = try authorizedRequest(
            path: "api/native/v1/links/search",
            method: "GET",
            query: [URLQueryItem(name: "q", value: query)]
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(PeopleSearchResponse.self, from: data) else {
            throw APIError.decoding
        }
        return decoded.people ?? []
    }

    static func decodePublicProfile(data: Data) throws -> PublicProfileDTO {
        guard let decoded = try? JSONDecoder().decode(PublicProfileResponse.self, from: data),
              let user = decoded.user
        else { throw APIError.decoding }
        return user
    }

    /// Public profile for another user. Missing / blocked → `APIError.http(404, …)`.
    /// SWR-cached per user + locale (badge names are localized server-side):
    /// the Perfil Selos tab paints the last-known badges/points instantly
    /// and revalidates in the background instead of flashing the empty
    /// shelf on every open (Beto, build 713).
    static func getPublicProfile(userId: String, force: Bool = false) async throws -> PublicProfileDTO {
        let locale = AppLocale.apiCode
        return try await NativeSWR.fetch(
            key: .publicProfile("\(userId)|\(locale)"),
            ttl: NativeSWR.TTL.profile,
            force: force,
            loadDisk: { NativeSWR.loadPublicProfile(userId: userId, locale: locale) },
            saveDisk: { NativeSWR.savePublicProfile($0, userId: userId, locale: locale) },
            network: { try await getPublicProfileUncached(userId: userId) }
        )
    }

    private static func getPublicProfileUncached(userId: String) async throws -> PublicProfileDTO {
        let encoded = userId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? userId
        let request = try authorizedRequest(
            path: "api/native/v1/users/\(encoded)",
            method: "GET",
            query: [URLQueryItem(name: "locale", value: AppLocale.apiCode)]
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        if status == 404 {
            throw APIError.http(404, String(data: data, encoding: .utf8) ?? "missing")
        }
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        return try decodePublicProfile(data: data)
    }

    static func listNotifications(
        cursor: String? = nil,
        limit: Int? = nil,
        unreadOnly: Bool = false
    ) async throws -> (items: [InboxItemDTO], nextCursor: String?, unread: Int) {
        var query: [URLQueryItem] = []
        if let cursor, !cursor.isEmpty { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let limit { query.append(URLQueryItem(name: "limit", value: String(limit))) }
        if unreadOnly { query.append(URLQueryItem(name: "unreadOnly", value: "1")) }
        let request = try authorizedRequest(path: "api/native/v1/notifications", method: "GET", query: query)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NotificationsResponse.self, from: data) else {
            throw APIError.decoding
        }
        return (decoded.items ?? [], decoded.nextCursor, decoded.unread ?? 0)
    }

    /// Fetches every unread page (for correct dot aggregation beyond page 1).
    static func listAllUnreadNotifications(pageLimit: Int = 50, maxPages: Int = 40) async throws -> [InboxItemDTO] {
        var all: [InboxItemDTO] = []
        var cursor: String? = nil
        for _ in 0..<maxPages {
            let page = try await listNotifications(cursor: cursor, limit: pageLimit, unreadOnly: true)
            all.append(contentsOf: page.items)
            guard let next = page.nextCursor, !next.isEmpty else { break }
            cursor = next
        }
        return all
    }

    static func notificationsSummary() async throws -> (items: [InboxItemDTO], nextCursor: String?, unread: Int, byKind: [String: Int]) {
        let request = try authorizedRequest(path: "api/native/v1/notifications/summary", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NotificationsResponse.self, from: data) else {
            throw APIError.decoding
        }
        return (decoded.items ?? [], decoded.nextCursor, decoded.unread ?? 0, decoded.byKind ?? [:])
    }

    static func markNotificationsRead(id: String? = nil) async throws {
        // Zod `id.optional()` rejects JSON null — omit the key for mark-all.
        let body: Data
        if let id, !id.isEmpty {
            struct Body: Encodable { let id: String }
            body = try JSONEncoder().encode(Body(id: id))
        } else {
            body = Data("{}".utf8)
        }
        let request = try authorizedRequest(path: "api/native/v1/notifications/read", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Deletes one alert. Connection requests in Friends are unaffected.
    static func deleteNotification(id: String) async throws {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trimmed
        let request = try authorizedRequest(path: "api/native/v1/notifications/\(encoded)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Clears the entire alerts inbox on the server.
    static func clearNotifications() async throws {
        let request = try authorizedRequest(path: "api/native/v1/notifications/clear", method: "POST")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    /// Creates/updates a note. When `publishToGroupId` is set, the note is associated with
    /// that notebook group in the same sync (body `groupId` + local group-notes cache).
    ///
    /// `updatedAt` is treated as the edit-time stamp from the client (and outbox payload).
    /// Only fill it here when the caller left it empty.
    static func upsertNote(_ note: NoteDocument, publishToGroupId: String? = nil) async throws -> NoteDocument {
        var payload = note
        payload.schemaVersion = 1
        if payload.updatedAt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            payload.updatedAt = LocalNoteCache.editTimestamp()
        }
        let sentUpdatedAt = payload.updatedAt
        // Only treat the current meta revision as "synced" when this payload is that edit.
        // Outbox may flush an older coalesced payload while a newer local edit already landed.
        let sentRevision: Int? = {
            guard let meta = LocalNoteCache.syncMeta(for: payload.id) else { return nil }
            return meta.localUpdatedAt == payload.updatedAt ? meta.localRevision : nil
        }()
        let groupId = publishToGroupId?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let body: Data
        if let groupId, !groupId.isEmpty {
            // NoteDocument stays free of group fields; attach groupId only on the wire.
            guard var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any] else {
                throw APIError.decoding
            }
            obj["groupId"] = groupId
            body = try JSONSerialization.data(withJSONObject: obj)
        } else {
            body = try JSONEncoder().encode(payload)
        }
        let request = try authorizedRequest(path: "api/native/v1/notes", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            if status == 409 {
                LocalNoteCache.markSyncLimitReached(id: payload.id)
            }
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NoteResponse.self, from: data),
              let saved = decoded.note
        else { throw APIError.decoding }
        // Only adopt the server copy when no newer local edit landed during the round-trip.
        let metaNow = LocalNoteCache.syncMeta(for: saved.id)
        let hasNewerLocal: Bool = {
            if let sentRevision, let metaNow {
                return metaNow.localRevision > sentRevision
            }
            if let localAt = metaNow?.localUpdatedAt {
                return LocalNoteCache.isUpdatedAt(localAt, newerThan: sentUpdatedAt)
            }
            return false
        }()
        if !hasNewerLocal {
            // Keep the client edit stamp so Caderno sort does not jump when the server
            // echoes the same edit with a differently formatted `updatedAt`.
            var toStore = saved
            if !sentUpdatedAt.isEmpty {
                toStore.updatedAt = LocalNoteCache.maxUpdatedAt(sentUpdatedAt, saved.updatedAt)
            }
            LocalNoteCache.upsertNote(toStore)
            // applyLocalNote upserts the row and marks the full `.notes` list fetched —
            // do not invalidate(.notes) (that forced a needless list refetch / flicker).
            NativeSWR.applyLocalNote(toStore)
        }
        LocalNoteCache.clearDirtyIfNotNewer(
            id: saved.id,
            syncedUpdatedAt: sentUpdatedAt,
            syncedRevision: sentRevision
        )
        NativeSWR.markFetched(.note(saved.id), value: NotePack(
            note: LocalNoteCache.note(id: saved.id) ?? saved,
            speakers: LocalNoteCache.loadSpeakers(),
            via: "owned"
        ))
        if let groupId, !groupId.isEmpty {
            // Server associates via body `groupId` when supported; confirm with publish
            // (idempotent) so older backends and racey caches still land in the group.
            try await publishNote(noteId: saved.id, toGroupId: groupId, document: saved)
        }
        return LocalNoteCache.note(id: saved.id) ?? saved
    }

    static func deleteNote(id: String) async throws {
        // Never-synced local notes: drop disk/SWR/outbox upsert only — never DELETE on the server.
        if LocalNoteCache.isAwaitingFirstSync(id) {
            discardLocalOnlyNote(id: id)
            return
        }
        let request = try authorizedRequest(path: "api/native/v1/notes/\(id)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        LocalNoteCache.removeNote(id: id)
        NativeSWR.invalidateNotesSubtree(noteId: id)
    }

    /// Remove an offline-created note that never reached the server (no DELETE outbox job).
    static func discardLocalOnlyNote(id: String) {
        let groupId = LocalNoteCache.publishGroupId(for: id)
        LocalNoteCache.removeNote(id: id)
        NativeOutbox.dropJobs(forNoteId: id)
        NativeSWR.invalidateNotesSubtree(noteId: id)
        if let groupId, let userId = LocalSessionCache.loadMe()?.id {
            if var cached = LocalGroupNotesCache.load(userId: userId, groupId: groupId) {
                cached.removeAll { $0.note.id == id }
                LocalGroupNotesCache.save(userId: userId, groupId: groupId, notes: cached, etag: nil)
            }
            NativeSWR.invalidate(.groupNotes(groupId))
        }
    }

    static func listSpeakers(force: Bool = false) async throws -> [SpeakerDTO] {
        try await NativeSWR.fetch(
            key: .speakers,
            ttl: NativeSWR.TTL.lists,
            force: force,
            loadDisk: { LocalNoteCache.loadSpeakers() },
            saveDisk: { LocalNoteCache.saveSpeakers($0) },
            network: { try await listSpeakersUncached() }
        )
    }

    private static func listSpeakersUncached() async throws -> [SpeakerDTO] {
        let request = try authorizedRequest(path: "api/native/v1/speakers", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(SpeakersResponse.self, from: data),
              let speakers = decoded.speakers
        else { throw APIError.decoding }
        LocalNoteCache.saveSpeakers(speakers)
        return speakers
    }

    static func upsertSpeaker(_ speaker: SpeakerDTO) async throws {
        let body = try JSONEncoder().encode(speaker)
        let request = try authorizedRequest(path: "api/native/v1/speakers", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        // Keep the picker catalog complete even before the next listSpeakers (TF194 #8).
        _ = LocalNoteCache.mergeSpeakers([speaker])
        NativeSWR.invalidate(.speakers)
    }

    static func deleteSpeaker(id: String) async throws {
        let request = try authorizedRequest(path: "api/native/v1/speakers/\(id)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        LocalNoteCache.removeSpeaker(id: id)
        NativeSWR.invalidate(.speakers)
    }

    static func emptyNote(id: String = UUID().uuidString.replacingOccurrences(of: "-", with: "")) -> NoteDocument {
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        let now = ISO8601DateFormatter().string(from: Date())
        return NoteDocument(
            schemaVersion: 1,
            id: id,
            title: "",
            happenedAt: day.string(from: Date()),
            tags: [],
            noteSpeakerId: nil,
            visibility: "private",
            updatedAt: now,
            body: NoteBody(blocks: [
                LineBlock(id: UUID().uuidString.replacingOccurrences(of: "-", with: ""), type: "paragraph", spans: [], speakerId: nil, title: nil, collapsed: nil, checked: nil, blocks: nil),
            ])
        )
    }

    // MARK: - Groups (Phase 2)

    static func listGroups(force: Bool = false) async throws -> [GroupDTO] {
        if UITestSeed.isActive { return LocalSessionCache.loadGroups() }
        return try await NativeSWR.fetch(
            key: .groups,
            ttl: NativeSWR.TTL.lists,
            force: force,
            loadDisk: { LocalSessionCache.loadGroups() },
            saveDisk: { LocalSessionCache.saveGroups($0) },
            network: { try await listGroupsUncached() }
        )
    }

    private static func listGroupsUncached() async throws -> [GroupDTO] {
        let request = try authorizedRequest(path: "api/native/v1/groups", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupsResponse.self, from: data),
              let groups = decoded.groups
        else { throw APIError.decoding }
        LocalSessionCache.saveGroups(groups)
        LocalSessionCache.showOfflineHint = false
        return groups
    }

    static func getGroup(id: String) async throws -> GroupDTO {
        let request = try authorizedRequest(path: "api/native/v1/groups/\(id)", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupResponse.self, from: data),
              let group = decoded.group
        else { throw APIError.decoding }
        return group
    }

    static func createGroup(name: String, visibility: String = "private", description: String = "") async throws -> GroupDTO {
        struct Body: Encodable {
            let name: String
            let visibility: String
            let description: String
        }
        let body = try JSONEncoder().encode(Body(name: name, visibility: visibility, description: description))
        let request = try authorizedRequest(path: "api/native/v1/groups", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupResponse.self, from: data),
              let group = decoded.group
        else { throw APIError.decoding }
        NativeSWR.invalidate(.groups)
        return group
    }

    static func updateGroup(id: String, name: String?, visibility: String? = nil, description: String? = nil) async throws -> GroupDTO {
        var payload: [String: String] = [:]
        if let name { payload["name"] = name }
        if let visibility { payload["visibility"] = visibility }
        if let description { payload["description"] = description }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let request = try authorizedRequest(path: "api/native/v1/groups/\(id)", method: "PATCH", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupResponse.self, from: data),
              let group = decoded.group
        else { throw APIError.decoding }
        NativeSWR.invalidate(.groups)
        return group
    }

    static func deleteGroup(id: String) async throws {
        let request = try authorizedRequest(path: "api/native/v1/groups/\(id)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        NativeSWR.invalidate(.groups)
    }

    /// Group notes with on-device SWR (~30s throttle), ETag/304, and optional `updatedSince`.
    /// Pull-to-refresh passes `force: true`. Cache is keyed by signed-in user + group id.
    static func listGroupNotes(groupId: String, force: Bool = false) async throws -> [GroupNoteCardDTO] {
        let userId = LocalSessionCache.loadMe()?.id ?? ""
        if UITestSeed.isActive {
            return LocalGroupNotesCache.load(userId: userId, groupId: groupId) ?? []
        }
        return try await NativeSWR.fetch(
            key: .groupNotes(groupId),
            ttl: NativeSWR.TTL.groupNotes,
            force: force,
            loadDisk: { LocalGroupNotesCache.load(userId: userId, groupId: groupId) },
            saveDisk: { notes in
                let etag = LocalGroupNotesCache.etag(userId: userId, groupId: groupId)
                LocalGroupNotesCache.save(userId: userId, groupId: groupId, notes: notes, etag: etag)
            },
            network: { try await listGroupNotesUncached(groupId: groupId, force: force) }
        )
    }

    private static func listGroupNotesUncached(groupId: String, force: Bool) async throws -> [GroupNoteCardDTO] {
        let userId = LocalSessionCache.loadMe()?.id ?? ""
        let cachedEntry = LocalGroupNotesCache.loadEntry(userId: userId, groupId: groupId)
        var query: [URLQueryItem] = []
        // Conditional: ask only for notes newer than the cached watermark (server may still
        // return the full list; client merges by note id).
        if !force, let since = cachedEntry.flatMap({ entry -> String? in
            entry.notes.map(\.note.updatedAt).max()
        }), !since.isEmpty {
            query.append(URLQueryItem(name: "updatedSince", value: since))
        }

        var request = try authorizedRequest(
            path: "api/native/v1/groups/\(groupId)/notes",
            method: "GET",
            query: query
        )
        if !force, let etag = cachedEntry?.etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (status, data, http) = try await performDetailed(request)
        try throwIfUnauthorized(status)

        // Unchanged — keep disk cache, refresh SWR freshness.
        if status == 304, let cached = cachedEntry?.notes {
            return cached
        }

        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupNotesResponse.self, from: data),
              let remote = decoded.notes
        else { throw APIError.decoding }

        let base: [GroupNoteCardDTO]
        if decoded.incremental == true, let prior = cachedEntry?.notes {
            base = mergeGroupNotes(prior: prior, delta: remote)
        } else {
            base = remote
        }
        // Full (and incremental) refresh must not drop dirty/pending locals for this group.
        let merged = unionPendingGroupLocals(groupId: groupId, remote: base)

        let responseEtag = http?.value(forHTTPHeaderField: "ETag")
        LocalGroupNotesCache.save(
            userId: userId,
            groupId: groupId,
            notes: merged,
            etag: responseEtag ?? cachedEntry?.etag
        )
        return merged
    }

    /// Merge incremental group-note deltas into the prior cache (by note id), newest first.
    static func mergeGroupNotes(
        prior: [GroupNoteCardDTO],
        delta: [GroupNoteCardDTO]
    ) -> [GroupNoteCardDTO] {
        var byId: [String: GroupNoteCardDTO] = [:]
        for card in prior { byId[card.note.id] = card }
        for card in delta { byId[card.note.id] = card }
        return byId.values.sorted(by: groupNoteSort)
    }

    /// Like `LocalNoteCache.mergeServerNotes` for a notebook group: keep dirty/pending locals
    /// tagged with `publishGroupId` (or already mirrored in the group disk cache).
    static func unionPendingGroupLocals(
        groupId: String,
        remote: [GroupNoteCardDTO]
    ) -> [GroupNoteCardDTO] {
        var byId: [String: GroupNoteCardDTO] = [:]
        for card in remote { byId[card.note.id] = card }

        let meta = LocalNoteCache.loadMeta()
        let priorCards = LocalGroupNotesCache.load(
            userId: LocalSessionCache.loadMe()?.id ?? "",
            groupId: groupId
        ) ?? []
        var priorById: [String: GroupNoteCardDTO] = [:]
        for card in priorCards { priorById[card.note.id] = card }

        for note in LocalNoteCache.loadNotes() {
            guard let entry = meta[note.id], entry.dirty || entry.pendingSync else { continue }
            let taggedGroup = entry.publishGroupId?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let belongsToGroup = taggedGroup == groupId || priorById[note.id] != nil
            guard belongsToGroup else { continue }

            if let remoteCard = byId[note.id] {
                if LocalNoteCache.isUpdatedAt(note.updatedAt, newerThan: remoteCard.note.updatedAt) {
                    byId[note.id] = groupCard(from: note, fallingBackTo: remoteCard)
                }
            } else {
                byId[note.id] = groupCard(from: note, fallingBackTo: priorById[note.id])
            }
        }

        return byId.values.sorted(by: groupNoteSort)
    }

    private static func groupNoteSort(_ lhs: GroupNoteCardDTO, _ rhs: GroupNoteCardDTO) -> Bool {
        // Mirror Caderno: Date-parsed happenedAt, then updatedAt (cards have no sync meta).
        switch (
            LocalNoteCache.parseHappenedAt(lhs.note.happenedAt),
            LocalNoteCache.parseHappenedAt(rhs.note.happenedAt)
        ) {
        case let (l?, r?) where l != r:
            return l > r
        case let (l?, r?) where l == r:
            break
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            if lhs.note.happenedAt != rhs.note.happenedAt {
                return lhs.note.happenedAt > rhs.note.happenedAt
            }
        }
        return LocalNoteCache.isUpdatedAt(lhs.note.updatedAt, newerThan: rhs.note.updatedAt)
    }

    private static func groupCard(
        from note: NoteDocument,
        fallingBackTo prior: GroupNoteCardDTO?
    ) -> GroupNoteCardDTO {
        if var prior {
            prior.note = .init(
                id: note.id,
                title: note.title,
                happenedAt: note.happenedAt,
                updatedAt: note.updatedAt
            )
            prior.document = note
            prior.owned = true
            return prior
        }
        let me = LocalSessionCache.loadMe()
        return GroupNoteCardDTO(
            note: .init(
                id: note.id,
                title: note.title,
                happenedAt: note.happenedAt,
                updatedAt: note.updatedAt
            ),
            author: .init(
                userId: me?.id ?? "",
                handle: me?.prefs.handle ?? "",
                firstName: me?.prefs.firstName ?? "",
                lastName: me?.prefs.lastName ?? ""
            ),
            owned: true,
            document: note
        )
    }

    static func publishNote(noteId: String, toGroupId groupId: String, document: NoteDocument? = nil) async throws {
        struct Body: Encodable { let noteId: String }
        let body = try JSONEncoder().encode(Body(noteId: noteId))
        let request = try authorizedRequest(path: "api/native/v1/groups/\(groupId)/notes", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        let doc = document ?? LocalNoteCache.loadNotes().first(where: { $0.id == noteId })
        if let doc {
            rememberPublishedNote(doc, inGroupId: groupId)
        } else {
            NativeSWR.invalidate(.groupNotes(groupId))
            // Clear ETag so the next GET cannot 304 against a pre-publish snapshot.
            if let userId = LocalSessionCache.loadMe()?.id,
               let cached = LocalGroupNotesCache.load(userId: userId, groupId: groupId)
            {
                LocalGroupNotesCache.save(userId: userId, groupId: groupId, notes: cached, etag: nil)
            }
        }
    }

    /// Insert/replace a group note card on disk + SWR memory so the group list paints immediately.
    static func rememberPublishedNote(_ note: NoteDocument, inGroupId groupId: String) {
        guard let me = LocalSessionCache.loadMe() else {
            NativeSWR.invalidate(.groupNotes(groupId))
            return
        }
        let card = GroupNoteCardDTO(
            note: .init(
                id: note.id,
                title: note.title,
                happenedAt: note.happenedAt,
                updatedAt: note.updatedAt
            ),
            author: .init(
                userId: me.id,
                handle: me.prefs.handle,
                firstName: me.prefs.firstName,
                lastName: me.prefs.lastName
            ),
            owned: true,
            document: note
        )
        var cards = LocalGroupNotesCache.load(userId: me.id, groupId: groupId) ?? []
        cards.removeAll { $0.note.id == note.id }
        cards.insert(card, at: 0)
        cards = mergeGroupNotes(prior: cards, delta: [])
        // etag nil → next conditional GET cannot 304 a pre-publish list.
        LocalGroupNotesCache.save(userId: me.id, groupId: groupId, notes: cards, etag: nil)
        NativeSWR.invalidate(.groupNotes(groupId))
        NativeSWR.markFetched(.groupNotes(groupId), value: cards)
    }

    static func unpublishNote(noteId: String, fromGroupId groupId: String) async throws {
        let request = try authorizedRequest(path: "api/native/v1/groups/\(groupId)/notes/\(noteId)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        NativeSWR.invalidate(.groupNotes(groupId))
        if let userId = LocalSessionCache.loadMe()?.id {
            // Drop the removed card from disk so next open doesn't flash a ghost row.
            if var cached = LocalGroupNotesCache.load(userId: userId, groupId: groupId) {
                cached.removeAll { $0.note.id == noteId }
                LocalGroupNotesCache.save(
                    userId: userId,
                    groupId: groupId,
                    notes: cached,
                    etag: nil
                )
            }
        }
    }

    static func listGroupsForNote(noteId: String) async throws -> [GroupDTO] {
        let request = try authorizedRequest(path: "api/native/v1/notes/\(noteId)/groups", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupsResponse.self, from: data),
              let groups = decoded.groups
        else { throw APIError.decoding }
        return groups
    }

    static func listGroupMembers(groupId: String) async throws -> [GroupMemberDTO] {
        let request = try authorizedRequest(path: "api/native/v1/groups/\(groupId)/members", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupMembersResponse.self, from: data),
              let members = decoded.members
        else { throw APIError.decoding }
        return members
    }

    static func decideGroupMember(groupId: String, userId: String, accept: Bool) async throws {
        struct Body: Encodable {
            let userId: String
            let accept: Bool
        }
        let body = try JSONEncoder().encode(Body(userId: userId, accept: accept))
        let request = try authorizedRequest(path: "api/native/v1/groups/\(groupId)/members/decide", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func setGroupMemberRole(groupId: String, userId: String, role: String) async throws {
        struct Body: Encodable {
            let userId: String
            let role: String
        }
        let body = try JSONEncoder().encode(Body(userId: userId, role: role))
        let request = try authorizedRequest(path: "api/native/v1/groups/\(groupId)/members/role", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func removeGroupMember(groupId: String, userId: String) async throws {
        let request = try authorizedRequest(path: "api/native/v1/groups/\(groupId)/members/\(userId)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func listGroupInviteFriends(groupId: String, query: String = "") async throws -> [GroupInvitePersonDTO] {
        var items: [URLQueryItem] = []
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.count >= 1 {
            items.append(URLQueryItem(name: "q", value: q))
        }
        let request = try authorizedRequest(
            path: "api/native/v1/groups/\(groupId)/invite-friends",
            method: "GET",
            query: items
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupInviteFriendsResponse.self, from: data),
              let friends = decoded.friends
        else { throw APIError.decoding }
        return friends
    }

    static func createGroupInvites(groupId: String, userIds: [String]) async throws -> Int {
        struct Body: Encodable { let userIds: [String] }
        let body = try JSONEncoder().encode(Body(userIds: userIds))
        let request = try authorizedRequest(
            path: "api/native/v1/groups/\(groupId)/invites",
            method: "POST",
            body: body
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupInvitesCreateResponse.self, from: data),
              decoded.ok != false
        else { throw APIError.decoding }
        return decoded.invited ?? 0
    }

    static func listMyGroupInvites() async throws -> [GroupInviteDTO] {
        let request = try authorizedRequest(path: "api/native/v1/groups/invites", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupInvitesInboxResponse.self, from: data),
              let invites = decoded.invites
        else { throw APIError.decoding }
        return invites
    }

    static func getGroupInvite(id: String) async throws -> GroupInviteDTO {
        let request = try authorizedRequest(path: "api/native/v1/groups/invites/\(id)", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupInviteResponse.self, from: data),
              let invite = decoded.invite
        else { throw APIError.decoding }
        return invite
    }

    @discardableResult
    static func respondGroupInvite(id: String, accept: Bool) async throws -> GroupDTO? {
        struct Body: Encodable { let accept: Bool }
        let body = try JSONEncoder().encode(Body(accept: accept))
        let request = try authorizedRequest(
            path: "api/native/v1/groups/invites/\(id)/respond",
            method: "POST",
            body: body
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(GroupInviteRespondResponse.self, from: data),
              decoded.ok != false
        else { throw APIError.decoding }
        if accept {
            NativeSWR.invalidate(.groups)
        }
        return decoded.group
    }

    // MARK: - Profile (Phase 3)

    static func getMe(force: Bool = false) async throws -> MeDTO {
        try await NativeSWR.fetch(
            key: .me,
            ttl: NativeSWR.TTL.me,
            force: force,
            loadDisk: { LocalSessionCache.loadMe() },
            saveDisk: { LocalSessionCache.saveMe($0) },
            network: { try await getMeUncached() }
        )
    }

    private static func getMeUncached() async throws -> MeDTO {
        let request = try authorizedRequest(path: "api/native/v1/me", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(MeResponse.self, from: data),
              let me = decoded.me
        else { throw APIError.decoding }
        LocalSessionCache.saveMe(me)
        LocalSessionCache.showOfflineHint = false
        await MainActor.run { AppAppearance.sync(from: me.prefs) }
        return me
    }

    static func patchMe(_ patch: [String: Any]) async throws -> MeDTO {
        let body = try JSONSerialization.data(withJSONObject: patch)
        let request = try authorizedRequest(path: "api/native/v1/me", method: "PATCH", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(MeResponse.self, from: data),
              let me = decoded.me
        else { throw APIError.decoding }
        LocalSessionCache.saveMe(me)
        NativeSWR.invalidate(.me, .prefs)
        // The public-profile payload mirrors name / handle / avatar —
        // a profile edit must not leave the cached copy painting stale.
        NativeSWR.invalidatePublicProfiles()
        NativeSWR.markFetched(.me, value: me)
        NativeSWR.markFetched(.prefs, value: me.prefs)
        NativeSWR.savePrefs(me.prefs)
        await MainActor.run { AppAppearance.sync(from: me.prefs) }
        return me
    }

    static func getPrefs(force: Bool = false) async throws -> PrefsDTO {
        try await NativeSWR.fetch(
            key: .prefs,
            ttl: NativeSWR.TTL.prefs,
            force: force,
            loadDisk: { NativeSWR.loadPrefs() ?? LocalSessionCache.loadMe()?.prefs },
            saveDisk: { NativeSWR.savePrefs($0) },
            network: { try await getPrefsUncached() }
        )
    }

    private static func getPrefsUncached() async throws -> PrefsDTO {
        let request = try authorizedRequest(path: "api/native/v1/prefs", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(PrefsResponse.self, from: data),
              let prefs = decoded.prefs
        else { throw APIError.decoding }
        ReferencePrefs.sync(from: prefs)
        NativeSWR.savePrefs(prefs)
        await MainActor.run { AppAppearance.sync(from: prefs) }
        return prefs
    }

    static func patchPrefs(_ patch: [String: Any]) async throws -> PrefsDTO {
        let body = try JSONSerialization.data(withJSONObject: patch)
        let request = try authorizedRequest(path: "api/native/v1/prefs", method: "PATCH", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(PrefsResponse.self, from: data),
              let prefs = decoded.prefs
        else { throw APIError.decoding }
        ReferencePrefs.sync(from: prefs)
        NativeSWR.savePrefs(prefs)
        NativeSWR.invalidate(.prefs, .me)
        NativeSWR.markFetched(.prefs, value: prefs)
        await MainActor.run { AppAppearance.sync(from: prefs) }
        return prefs
    }

    static func getNotifyPrefs() async throws -> NotifyPrefsDTO {
        let request = try authorizedRequest(path: "api/native/v1/notify-prefs", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NotifyPrefsResponse.self, from: data),
              let notify = decoded.notify
        else { throw APIError.decoding }
        return notify
    }

    static func patchNotifyPrefs(_ patch: [String: Bool]) async throws -> NotifyPrefsDTO {
        let body = try JSONSerialization.data(withJSONObject: patch)
        let request = try authorizedRequest(path: "api/native/v1/notify-prefs", method: "PATCH", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(NotifyPrefsResponse.self, from: data),
              let notify = decoded.notify
        else { throw APIError.decoding }
        return notify
    }

    static func exportAccount() async throws -> Data {
        let request = try authorizedRequest(path: "api/native/v1/account/export", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    // MARK: - Contas conectadas

    static func listIdentities() async throws -> ConnectedIdentitiesResponse {
        let request = try authorizedRequest(path: "api/native/v1/auth/identities", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(ConnectedIdentitiesResponse.self, from: data) else {
            throw APIError.decoding
        }
        return decoded
    }

    static func linkAppleIdentity(body: [String: Any]) async throws {
        let request = try authorizedRequest(
            path: "api/native/v1/auth/identities/link/apple",
            method: "POST",
            body: try JSONSerialization.data(withJSONObject: body)
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func linkGoogleIdentity(code: String, verifier: String) async throws {
        let request = try authorizedRequest(
            path: "api/native/v1/auth/identities/link/google",
            method: "POST",
            body: try JSONSerialization.data(withJSONObject: ["code": code, "verifier": verifier])
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func setIdentityPassword(password: String, currentPassword: String?) async throws {
        var body: [String: Any] = ["password": password]
        if let currentPassword, !currentPassword.isEmpty {
            body["currentPassword"] = currentPassword
        }
        let request = try authorizedRequest(
            path: "api/native/v1/auth/identities/set-password",
            method: "POST",
            body: try JSONSerialization.data(withJSONObject: body)
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func unlinkIdentity(provider: ConnectedIdentityProvider) async throws {
        let request = try authorizedRequest(
            path: "api/native/v1/auth/identities/unlink/\(provider.unlinkPathValue)",
            method: "DELETE"
        )
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func deleteAccount() async throws {
        let request = try authorizedRequest(path: "api/native/v1/account/delete", method: "POST")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    // Phase 0 smoke helpers
    static func getNotes() async throws -> (status: Int, body: Data) {
        let request = try authorizedRequest(path: "api/native/v1/notes", method: "GET")
        return try await perform(request)
    }

    static func parseNotesCount(_ data: Data) -> Int? {
        guard let decoded = try? JSONDecoder().decode(NotesResponse.self, from: data) else { return nil }
        return decoded.notes?.count
    }

    // MARK: - Verses / bible (Phase 4)

    struct BibleBookDTO: Codable, Equatable {
        var id: String
        var testament: String
        var name: String
        var abbr: String
        var chapters: Int
        var verses: [Int]
    }

    struct BibleAppDTO: Codable, Equatable {
        var id: String
        var name: String
        var blurb: String?
        var hasWeb: Bool?
        var hasNative: Bool?
        var usesTranslation: Bool?
    }

    struct BibleTranslationDTO: Codable, Equatable {
        var id: String
        var locale: String?
        var abbr: String
        var name: String
    }

    struct PassageDTO: Codable, Equatable {
        var bookId: String
        var chapter: Int
        var verseStart: Int?
        var verseEnd: Int?

        var labelHint: String {
            BibleBookCatalog.formatPassage(
                bookId: bookId,
                chapter: chapter,
                verseStart: verseStart,
                verseEnd: verseEnd
            )
        }
    }

    struct LinkItemDTO: Codable, Equatable {
        var input: String?
        var label: String
        var url: String
        var markdown: String?
        var html: String?
        var plain: String?
    }

    struct ThemeCardDTO: Codable, Equatable {
        var id: String
        var name: String
        var count: Int?
        var snippet: String?
    }

    struct CategoryCardDTO: Codable, Equatable {
        var id: String
        var name: String
        var count: Int?
    }

    struct ThemePassageDTO: Codable, Equatable {
        var bookId: String
        var chapter: Int
        var verseStart: Int?
        var verseEnd: Int?
        var label: String?
        var snippet: String?

        var asPassage: PassageDTO {
            PassageDTO(bookId: bookId, chapter: chapter, verseStart: verseStart, verseEnd: verseEnd)
        }
    }

    struct UserCollectionDTO: Codable, Equatable {
        var id: String
        var title: String
        var slug: String?
        var visibility: String?
        var sourceId: String?
        var passages: [PassageDTO]?
        var updatedAt: String?
    }

    private struct BooksResponse: Decodable {
        let ok: Bool?
        let books: [BibleBookDTO]?
        let error: String?
    }

    private struct AppsResponse: Decodable {
        let ok: Bool?
        let apps: [BibleAppDTO]?
        let translations: [BibleTranslationDTO]?
        let error: String?
    }

    private struct LinkResponse: Decodable {
        let ok: Bool?
        let items: [LinkItemDTO]?
        let plain: String?
        let markdown: String?
        let error: String?
    }

    private struct ThemesIndexResponse: Decodable {
        let ok: Bool?
        let kind: String?
        let themeTotal: Int?
        let categories: [CategoryCardDTO]?
        let themes: [ThemeCardDTO]?
        let theme: ThemeCardDTO?
        let passages: [ThemePassageDTO]?
        let items: [LinkItemDTO]?
        let error: String?
    }

    private struct AppendVerseResponse: Decodable {
        let ok: Bool?
        let note: NoteDocument?
        let label: String?
        let error: String?
    }

    private struct CollectionsResponse: Decodable {
        let ok: Bool?
        let collections: [UserCollectionDTO]?
        let collection: UserCollectionDTO?
        let error: String?
    }

    private static func publicRequest(path: String, method: String = "GET", body: Data? = nil, query: [URLQueryItem] = []) throws -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = KeychainStore.bearerToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = body
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func fetchBibleBooks(locale: String = AppLocale.apiCode, force: Bool = false) async throws -> [BibleBookDTO] {
        // Permanent on-device catalog: memory → disk → bundled JSON.
        // Network only if missing/corrupt or `NativeSWR.bibleBooksBundleVersion` changed.
        // `force` re-reads disk/bundle; it does NOT trigger a daily/periodic refetch.
        if !force, let mem: [BibleBookDTO] = NativeSWR.cachedValue(.bibleBooks(locale)), !mem.isEmpty {
            return mem
        }
        if let cached = NativeSWR.loadBibleBooks(locale: locale) {
            NativeSWR.markFetched(.bibleBooks(locale), value: cached)
            return cached
        }
        if let bundled = NativeSWR.loadBundledBibleBooks(locale: locale) {
            NativeSWR.saveBibleBooks(bundled, locale: locale)
            NativeSWR.markFetched(.bibleBooks(locale), value: bundled)
            return bundled
        }
        return try await NativeSWR.fetch(
            key: .bibleBooks(locale),
            ttl: NativeSWR.TTL.bibleBooks,
            force: true,
            loadDisk: { NativeSWR.loadBibleBooks(locale: locale) },
            saveDisk: { NativeSWR.saveBibleBooks($0, locale: locale) },
            network: { try await fetchBibleBooksFromNetwork(locale: locale) }
        )
    }

    private static func fetchBibleBooksFromNetwork(locale: String) async throws -> [BibleBookDTO] {
        let request = try publicRequest(
            path: "api/native/v1/bible/books",
            query: [URLQueryItem(name: "locale", value: locale)]
        )
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(BooksResponse.self, from: data),
              let books = decoded.books, !books.isEmpty
        else { throw APIError.decoding }
        return books
    }

    static func fetchBibleApps(locale: String = AppLocale.apiCode) async throws -> (apps: [BibleAppDTO], translations: [BibleTranslationDTO]) {
        let request = try publicRequest(
            path: "api/native/v1/bible/apps",
            query: [URLQueryItem(name: "locale", value: locale)]
        )
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(AppsResponse.self, from: data),
              let apps = decoded.apps
        else { throw APIError.decoding }
        return (apps, decoded.translations ?? [])
    }

    static func resolveBibleLink(
        passage: PassageDTO,
        appId: String? = nil,
        translationId: String? = nil,
        preferNative: Bool? = nil,
        timeout: TimeInterval = 60
    ) async throws -> LinkItemDTO {
        var payload: [String: Any] = [
            "ref": passage.labelHint.replacingOccurrences(of: "–", with: "-"),
            "locale": AppLocale.apiCode,
        ]
        // Prefer structured fields via refs that parse — also send book-style via label.
        if let appId { payload["app"] = appId }
        if let translationId { payload["translation"] = translationId }
        if let preferNative { payload["native"] = preferNative }
        // Use POST with bookId-style ref string João… Prefer building from ids:
        payload["refs"] = [formatRefForLink(passage)]
        let body = try JSONSerialization.data(withJSONObject: payload)
        var request = try publicRequest(path: "api/native/v1/bible/link", method: "POST", body: body)
        request.timeoutInterval = timeout
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(LinkResponse.self, from: data),
              let item = decoded.items?.first
        else { throw APIError.decoding }
        return item
    }

    static func formatRefForLink(_ passage: PassageDTO) -> String {
        // OSIS-ish English ids parse poorly for pt locale; send "JHN 3:16" which parseReference accepts.
        if let verseStart = passage.verseStart {
            if let verseEnd = passage.verseEnd, verseEnd != verseStart {
                return "\(passage.bookId) \(passage.chapter):\(verseStart)-\(verseEnd)"
            }
            return "\(passage.bookId) \(passage.chapter):\(verseStart)"
        }
        return "\(passage.bookId) \(passage.chapter)"
    }

    static func fetchThemes(
        categoryId: String? = nil,
        themeId: String? = nil,
        query: String? = nil,
        force: Bool = false
    ) async throws -> ThemesIndexResponseProxy {
        let isIndex = categoryId == nil && themeId == nil && (query == nil || query?.isEmpty == true)
        // One locale for the request AND its disk cache key — the payload's
        // names are localized, so the cache must never cross languages.
        let locale = AppLocale.apiCode
        if isIndex, !force,
           let cached = NativeSWR.loadThemesPayload(locale: locale),
           let decoded = try? JSONDecoder().decode(ThemesIndexResponse.self, from: cached)
        {
            NativeSWR.markFetched(.themesCatalog, value: true)
            return themesProxy(from: decoded)
        }
        var items: [URLQueryItem] = [URLQueryItem(name: "locale", value: locale)]
        if let categoryId { items.append(URLQueryItem(name: "category", value: categoryId)) }
        if let themeId { items.append(URLQueryItem(name: "id", value: themeId)) }
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        let request = try publicRequest(path: "api/native/v1/bible/themes", query: items)
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(ThemesIndexResponse.self, from: data) else {
            throw APIError.decoding
        }
        if isIndex {
            NativeSWR.saveThemesPayload(data, locale: locale)
            NativeSWR.markFetched(.themesCatalog, value: true)
        }
        return themesProxy(from: decoded)
    }

    private static func themesProxy(from decoded: ThemesIndexResponse) -> ThemesIndexResponseProxy {
        ThemesIndexResponseProxy(
            kind: decoded.kind ?? "",
            themeTotal: decoded.themeTotal,
            categories: decoded.categories ?? [],
            themes: decoded.themes ?? [],
            theme: decoded.theme,
            passages: decoded.passages ?? [],
            items: decoded.items ?? []
        )
    }

    struct ThemesIndexResponseProxy {
        var kind: String
        var themeTotal: Int?
        var categories: [CategoryCardDTO]
        var themes: [ThemeCardDTO]
        var theme: ThemeCardDTO?
        var passages: [ThemePassageDTO]
        var items: [LinkItemDTO]
    }

    static func appendVerse(_ passage: PassageDTO, noteId: String? = nil) async throws -> (note: NoteDocument, label: String) {
        var payload: [String: Any] = [
            "bookId": passage.bookId,
            "chapter": passage.chapter,
        ]
        if let verseStart = passage.verseStart { payload["verseStart"] = verseStart }
        if let verseEnd = passage.verseEnd { payload["verseEnd"] = verseEnd }
        if let noteId { payload["noteId"] = noteId }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let request = try authorizedRequest(path: "api/native/v1/verses/append", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(AppendVerseResponse.self, from: data),
              let note = decoded.note
        else { throw APIError.decoding }
        LocalNoteCache.upsertNote(note)
        NotificationCenter.default.post(name: .nativeNoteDidChange, object: note.id)
        return (note, decoded.label ?? passage.labelHint)
    }

    static func listMyCollections() async throws -> [UserCollectionDTO] {
        let request = try authorizedRequest(path: "api/native/v1/my-collections", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(CollectionsResponse.self, from: data),
              let collections = decoded.collections
        else { throw APIError.decoding }
        return collections
    }

    static func createMyCollection(title: String) async throws -> UserCollectionDTO {
        let body = try JSONSerialization.data(withJSONObject: ["title": title, "passages": []])
        let request = try authorizedRequest(path: "api/native/v1/my-collections", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(CollectionsResponse.self, from: data),
              let collection = decoded.collection
        else { throw APIError.decoding }
        return collection
    }

    /// Idempotent upsert for legacy import / outbox — preserves client `id` when possible.
    static func upsertMyCollection(_ collection: UserCollectionDTO) async throws -> UserCollectionDTO {
        var payload: [String: Any] = [
            "id": collection.id,
            "title": collection.title,
            "passages": (collection.passages ?? []).map { passage -> [String: Any] in
                var row: [String: Any] = ["bookId": passage.bookId, "chapter": passage.chapter]
                if let verseStart = passage.verseStart { row["verseStart"] = verseStart }
                if let verseEnd = passage.verseEnd { row["verseEnd"] = verseEnd }
                return row
            },
        ]
        if let visibility = collection.visibility { payload["visibility"] = visibility }
        if let sourceId = collection.sourceId { payload["sourceId"] = sourceId }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let request = try authorizedRequest(path: "api/native/v1/my-collections", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            // If POST-with-id isn't understood by an older deploy, attempt PATCH then create.
            if !collection.id.isEmpty {
                let patchBody = try JSONSerialization.data(withJSONObject: payload)
                let patchReq = try authorizedRequest(
                    path: "api/native/v1/my-collections/\(collection.id)",
                    method: "PATCH",
                    body: patchBody
                )
                let (patchStatus, patchData) = try await perform(patchReq)
                try throwIfUnauthorized(patchStatus)
                if patchStatus >= 200, patchStatus < 300,
                   let decoded = try? JSONDecoder().decode(CollectionsResponse.self, from: patchData),
                   let saved = decoded.collection
                {
                    return saved
                }
            }
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(CollectionsResponse.self, from: data),
              let saved = decoded.collection
        else { throw APIError.decoding }
        return saved
    }

    static func savePassageToCollection(passage: PassageDTO, collectionId: String? = nil, title: String? = nil) async throws -> UserCollectionDTO {
        var passageObj: [String: Any] = [
            "bookId": passage.bookId,
            "chapter": passage.chapter,
        ]
        if let verseStart = passage.verseStart { passageObj["verseStart"] = verseStart }
        if let verseEnd = passage.verseEnd { passageObj["verseEnd"] = verseEnd }
        var payload: [String: Any] = ["passage": passageObj]
        if let collectionId { payload["collectionId"] = collectionId }
        if let title { payload["title"] = title }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let request = try authorizedRequest(path: "api/native/v1/my-collections/save", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(CollectionsResponse.self, from: data),
              let collection = decoded.collection
        else { throw APIError.decoding }
        return collection
    }

    // MARK: - APNs devices (Phase 5 — native, no Capacitor)

    static func saveApnsDevice(token: String, deviceId: String, sandbox: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "token": token,
            "deviceId": deviceId,
            "sandbox": sandbox,
            "environment": sandbox ? "sandbox" : "production",
        ])
        let request = try authorizedRequest(path: "api/native/v1/devices/apns", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func dropApnsDevice(token: String, deviceId: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "token": token,
            "deviceId": deviceId,
        ])
        let request = try authorizedRequest(path: "api/native/v1/devices/apns", method: "DELETE", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    // MARK: - Reading plans (Leitura)

    struct PlanCardDTO: Codable, Equatable {
        var id: String
        var name: String
        var days: Int
        var chapters: Int?
        var description: String?
        var categoryIds: [String]?
    }

    struct PlanCategoryDTO: Codable, Equatable {
        var id: String
        var name: String
        var count: Int?
    }

    struct PlanDayDTO: Codable, Equatable {
        var day: Int
        var labels: [String]
    }

    struct PlansIndexResponse: Decodable {
        let ok: Bool?
        let kind: String?
        let planTotal: Int?
        let categories: [PlanCategoryDTO]?
        let plans: [PlanCardDTO]?
        let plan: PlanCardDTO?
        let days: [PlanDayDTO]?
        let day: Int?
        let labels: [String]?
        let items: [LinkItemDTO]?
        let error: String?
    }

    struct PlansIndexProxy {
        var kind: String
        var planTotal: Int?
        var categories: [PlanCategoryDTO]
        var plans: [PlanCardDTO]
        var plan: PlanCardDTO?
        var days: [PlanDayDTO]
        var day: Int?
        var labels: [String]
        var items: [LinkItemDTO]
    }

    static func fetchReadingPlans(
        query: String? = nil,
        categoryId: String? = nil,
        planId: String? = nil,
        day: Int? = nil,
        force: Bool = false
    ) async throws -> PlansIndexProxy {
        let isIndex = categoryId == nil && planId == nil && day == nil && (query == nil || query?.isEmpty == true)
        // Same locale keying as the themes catalog — names are localized.
        let locale = AppLocale.apiCode
        if isIndex, !force,
           let cached = NativeSWR.loadReadingPayload(locale: locale),
           let decoded = try? JSONDecoder().decode(PlansIndexResponse.self, from: cached)
        {
            NativeSWR.markFetched(.readingCatalog, value: true)
            return plansProxy(from: decoded)
        }
        var items: [URLQueryItem] = [URLQueryItem(name: "locale", value: locale)]
        if let query, !query.isEmpty { items.append(URLQueryItem(name: "q", value: query)) }
        if let categoryId { items.append(URLQueryItem(name: "category", value: categoryId)) }
        if let planId { items.append(URLQueryItem(name: "id", value: planId)) }
        if let day { items.append(URLQueryItem(name: "day", value: String(day))) }
        let request = try publicRequest(path: "api/native/v1/plans", query: items)
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(PlansIndexResponse.self, from: data) else {
            throw APIError.decoding
        }
        if isIndex {
            NativeSWR.saveReadingPayload(data, locale: locale)
            NativeSWR.markFetched(.readingCatalog, value: true)
        }
        return plansProxy(from: decoded)
    }

    private static func plansProxy(from decoded: PlansIndexResponse) -> PlansIndexProxy {
        PlansIndexProxy(
            kind: decoded.kind ?? "",
            planTotal: decoded.planTotal,
            categories: decoded.categories ?? [],
            plans: decoded.plans ?? [],
            plan: decoded.plan,
            days: decoded.days ?? [],
            day: decoded.day,
            labels: decoded.labels ?? [],
            items: decoded.items ?? []
        )
    }

    struct CatalogVersionsDTO: Decodable {
        var bibleBooks: String?
        var themes: String?
        var reading: String?
    }

    static func fetchCatalogVersions() async throws -> CatalogVersionsDTO {
        let request = try publicRequest(path: "api/native/v1/catalog/versions")
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(CatalogVersionsDTO.self, from: data) else {
            throw APIError.decoding
        }
        return decoded
    }

    static func startReadingPlan(_ planId: String) async throws -> PrefsDTO {
        let body = try JSONSerialization.data(withJSONObject: ["planId": planId])
        let request = try authorizedRequest(path: "api/native/v1/plans/start", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        struct Resp: Decodable { let ok: Bool?; let prefs: PrefsDTO? }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data), let prefs = decoded.prefs else {
            throw APIError.decoding
        }
        return prefs
    }

    static func stopReadingPlan(_ planId: String) async throws -> PrefsDTO {
        let body = try JSONSerialization.data(withJSONObject: ["planId": planId])
        let request = try authorizedRequest(path: "api/native/v1/plans/stop", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        struct Resp: Decodable { let ok: Bool?; let prefs: PrefsDTO? }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data), let prefs = decoded.prefs else {
            throw APIError.decoding
        }
        return prefs
    }

    static func markReadingPlanDay(planId: String, day: Int, on: Bool) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["planId": planId, "day": day, "on": on])
        let request = try authorizedRequest(path: "api/native/v1/plans/mark", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        if status == 429 {
            throw APIError.http(429, String(localized: "Limite de 2 marcações por dia."))
        }
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func resetReadingPlanMarks(planId: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["planId": planId])
        let request = try authorizedRequest(path: "api/native/v1/plans/reset", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }

    static func createReadingPlanInvite(planId: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["planId": planId])
        let request = try authorizedRequest(path: "api/native/v1/plans/invite", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        struct Resp: Decodable { let ok: Bool?; let id: String? }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data), let id = decoded.id else {
            throw APIError.decoding
        }
        return id
    }

    static func joinReadingPlanGroup(groupId: String) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: ["id": groupId])
        let request = try authorizedRequest(path: "api/native/v1/plans/join", method: "POST", body: body)
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        struct Resp: Decodable { let ok: Bool?; let planId: String? }
        guard let decoded = try? JSONDecoder().decode(Resp.self, from: data), let planId = decoded.planId else {
            throw APIError.decoding
        }
        return planId
    }

}


// MARK: - Fundamentos (KA-25)

extension NativeAPIClient {
    struct FundamentosSourceDTO: Decodable, Equatable {
        /// "pdf" | "edited" | "live"
        var kind: String
        var page: Int?
        var t: Int?
        var url: String
    }

    struct FundamentosLessonDTO: Decodable, Equatable {
        var index: Int
        var lessonKey: String
        var number: Int?
        var title: String
        var cycleNumber: Int?
        var cycleTitle: String?
        var pageUrl: String?
        var sources: [FundamentosSourceDTO]
    }

    struct FundamentosBibleRefDTO: Codable, Equatable {
        /// UTF-16 offsets into `answer` (same units as NSString).
        var start: Int
        var length: Int
        var text: String
        var bookId: String
        var chapter: Int
        var verseStart: Int?
        var verseEnd: Int?
    }

    struct FundamentosAnswerDTO: Decodable, Equatable {
        var covered: Bool
        var answer: String
        var lessons: [FundamentosLessonDTO]
        var suggestions: [FundamentosLessonDTO]
        var bibleRefs: [FundamentosBibleRefDTO]
        var limit: Int?
        var remaining: Int?
        /// KA-26: server-side conversation this answer belongs to (follow-ups send it back).
        var conversationId: String?
        var title: String?
    }

    /// One row of the Fundamentos history list.
    struct FundamentosConversationSummaryDTO: Decodable, Equatable {
        var id: String
        var title: String
        var updatedAt: String

        var updatedDate: Date? {
            ISO8601DateFormatter.fundamentos.date(from: updatedAt) ?? ISO8601DateFormatter().date(from: updatedAt)
        }
    }

    struct FundamentosTurnDTO: Decodable, Equatable {
        var question: String
        var response: FundamentosAnswerDTO
    }

    struct FundamentosConversationDTO: Decodable, Equatable {
        var conversation: FundamentosConversationSummaryDTO
        var turns: [FundamentosTurnDTO]
    }

    enum FundamentosAskResult: Equatable {
        case answer(FundamentosAnswerDTO)
        case limitReached(limit: Int?, resetAt: Date?)
    }

    private struct FundamentosLimitDTO: Decodable {
        var error: String?
        var limit: Int?
        var resetAt: String?
    }

    static func decodeFundamentosResponse(status: Int, data: Data) throws -> FundamentosAskResult {
        if status == 429 {
            let info = try? JSONDecoder().decode(FundamentosLimitDTO.self, from: data)
            let reset = info?.resetAt.flatMap { ISO8601DateFormatter.fundamentos.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
            return .limitReached(limit: info?.limit, resetAt: reset)
        }
        guard status >= 200, status < 300 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
        guard let decoded = try? JSONDecoder().decode(FundamentosAnswerDTO.self, from: data) else {
            throw APIError.decoding
        }
        return .answer(decoded)
    }

    /// Ask the Fundamentos assistant. Answers follow the iPhone language; quotes stay in Portuguese.
    /// `conversationId` = nil starts a new conversation; the server keeps the earlier turns.
    static func askFundamentos(
        question: String,
        conversationId: String? = nil,
        locale: String = AppLocale.apiCode
    ) async throws -> FundamentosAskResult {
        var payload: [String: Any] = ["question": question, "locale": locale]
        if let conversationId { payload["conversationId"] = conversationId }
        let body = try JSONSerialization.data(withJSONObject: payload)
        var request = try authorizedRequest(path: "api/native/v1/fundamentos/ask", method: "POST", body: body)
        request.timeoutInterval = 60
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        return try decodeFundamentosResponse(status: status, data: data)
    }

    /// One line of the streamed ask protocol (NDJSON; see server `ask-stream.ts`).
    enum FundamentosStreamEvent: Equatable {
        /// Next slice of the provisional answer text (citation markers stripped).
        case delta(String)
        /// A retry is replacing the answer: discard the provisional text.
        case reset
        /// Authoritative result: the classic response body, after citation validation.
        case final(status: Int, body: Data)
        case error(String)
    }

    static func parseFundamentosStreamLine(_ line: String) -> FundamentosStreamEvent? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String
        else { return nil }
        switch type {
        case "delta":
            guard let text = obj["text"] as? String else { return nil }
            return .delta(text)
        case "reset":
            return .reset
        case "final":
            guard let status = obj["status"] as? Int, let body = obj["body"],
                  let bodyData = try? JSONSerialization.data(withJSONObject: body)
            else { return nil }
            return .final(status: status, body: bodyData)
        case "error":
            guard let error = obj["error"] as? String else { return nil }
            return .error(error)
        default:
            return nil
        }
    }

    /// Streaming variant of `askFundamentos`: provisional answer text arrives via
    /// `onProvisional` as it is generated; the returned result is the server's
    /// validated final answer (identical to the classic call). Falls back to the
    /// classic whole-body decode whenever the response is not NDJSON — an older
    /// server ignores `stream: true` and answers plain JSON, and pre-stream
    /// errors (401/404/429) are plain JSON in both modes. A stream that closes
    /// without the final event throws instead of re-asking (quota is already spent).
    static func askFundamentosStreaming(
        question: String,
        conversationId: String? = nil,
        locale: String = AppLocale.apiCode,
        onProvisional: @escaping @MainActor (String) -> Void,
        onReset: @escaping @MainActor () -> Void
    ) async throws -> FundamentosAskResult {
        var payload: [String: Any] = ["question": question, "locale": locale, "stream": true]
        if let conversationId { payload["conversationId"] = conversationId }
        let body = try JSONSerialization.data(withJSONObject: payload)
        var request = try authorizedRequest(path: "api/native/v1/fundamentos/ask", method: "POST", body: body)
        request.timeoutInterval = 60
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            _ = AppSite.considerFallback(after: error, for: request.url)
            throw error
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        let status = http.statusCode
        let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        guard status == 200, contentType.contains("ndjson") else {
            var data = Data()
            for try await byte in bytes { data.append(byte) }
            try throwIfUnauthorized(status)
            return try decodeFundamentosResponse(status: status, data: data)
        }
        var provisional = ""
        for try await line in bytes.lines {
            guard let event = parseFundamentosStreamLine(line) else { continue }
            switch event {
            case .delta(let text):
                provisional += text
                await onProvisional(provisional)
            case .reset:
                provisional = ""
                await onReset()
            case .final(let finalStatus, let bodyData):
                try throwIfUnauthorized(finalStatus)
                return try decodeFundamentosResponse(status: finalStatus, data: bodyData)
            case .error(let code):
                throw APIError.http(502, code)
            }
        }
        throw APIError.invalidResponse
    }

    private struct FundamentosConversationListDTO: Decodable {
        var conversations: [FundamentosConversationSummaryDTO]
    }

    static func decodeFundamentosConversations(data: Data) throws -> [FundamentosConversationSummaryDTO] {
        guard let decoded = try? JSONDecoder().decode(FundamentosConversationListDTO.self, from: data) else {
            throw APIError.decoding
        }
        return decoded.conversations
    }

    static func decodeFundamentosConversation(data: Data) throws -> FundamentosConversationDTO {
        guard let decoded = try? JSONDecoder().decode(FundamentosConversationDTO.self, from: data) else {
            throw APIError.decoding
        }
        return decoded
    }

    /// Past Fundamentos conversations of the signed-in user, newest first.
    static func listFundamentosConversations() async throws -> [FundamentosConversationSummaryDTO] {
        let request = try authorizedRequest(path: "api/native/v1/fundamentos/conversations", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
        return try decodeFundamentosConversations(data: data)
    }

    static func fetchFundamentosConversation(id: String) async throws -> FundamentosConversationDTO {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let request = try authorizedRequest(path: "api/native/v1/fundamentos/conversations/\(encoded)", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
        return try decodeFundamentosConversation(data: data)
    }

    static func deleteFundamentosConversation(id: String) async throws {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let request = try authorizedRequest(path: "api/native/v1/fundamentos/conversations/\(encoded)", method: "DELETE")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        // Already gone (another device) counts as deleted.
        guard (status >= 200 && status < 300) || status == 404 else {
            throw APIError.http(status, String(data: data, encoding: .utf8) ?? "")
        }
    }
}

// MARK: - Fundamentos browse catalog (KA-27)

extension NativeAPIClient {
    /// Edited video ("edited") or live ("live") of a lesson.
    struct FundamentosCatalogSourceDTO: Codable, Equatable {
        var kind: String
        var url: String
        var durationS: Int?
    }

    struct FundamentosCatalogLessonDTO: Codable, Equatable {
        var lessonKey: String
        var number: Int?
        var title: String
        var author: String?
        /// Site-relative ("/fundamentos/avatars/x.jpg") or absolute https URL.
        var authorAvatarUrl: String?
        var description: String?
        var thumbUrl: String?
        var pdfUrl: String?
        var pageUrl: String?
        var spotifyUrl: String?
        var cycleNumber: Int?
        var cycleTitle: String?
        var sources: [FundamentosCatalogSourceDTO]

        func source(_ kind: String) -> FundamentosCatalogSourceDTO? {
            sources.first { $0.kind == kind }
        }
    }

    struct FundamentosCycleDTO: Codable, Equatable {
        var number: Int
        var title: String
        var lessons: [FundamentosCatalogLessonDTO]
    }

    struct FundamentosCatalogDTO: Codable, Equatable {
        var version: String
        var cycles: [FundamentosCycleDTO]
        /// Lessons outside the numbered cycles (L1.1, specials).
        var extras: [FundamentosCatalogLessonDTO]
        var lessonCount: Int?
        /// Cycles whose draft quizzes the server serves as pilot content
        /// (stamped on the catalog by the server). Optional: catalogs cached
        /// by older builds predate the field.
        var quizPilotCycles: [Int]?
    }

    static func decodeFundamentosCatalog(data: Data) throws -> FundamentosCatalogDTO {
        guard let decoded = try? JSONDecoder().decode(FundamentosCatalogDTO.self, from: data) else {
            throw APIError.decoding
        }
        return decoded
    }

    /// Public catalog (no sign-in needed): cycles → lessons with PDF, videos and teacher photo.
    /// Locale goes through `query:`, never inline in the path: publicRequest
    /// builds the URL with appendingPathComponent, which percent-encodes "?"
    /// to %3F and the catalog route 404s (build 655: Fundamentos never loaded).
    static func fundamentosCatalogRequest(locale: String = AppLocale.apiCode) throws -> URLRequest {
        var request = try publicRequest(
            path: "api/native/v1/fundamentos/catalog",
            query: [URLQueryItem(name: "locale", value: locale)]
        )
        request.timeoutInterval = 30
        return request
    }

    static func fetchFundamentosCatalog() async throws -> FundamentosCatalogDTO {
        let request = try fundamentosCatalogRequest()
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
        return try decodeFundamentosCatalog(data: data)
    }

    /// Native lesson reading (KA-28): the apostila text as ordered paragraphs.
    /// `heading` marks section headings; `page` is the apostila page the paragraph
    /// came from. `translated` is true when the server machine-translated the
    /// Portuguese original into `locale`; false (with `locale` "pt") means the
    /// requested language is not available yet and the text is the original.
    struct FundamentosLessonContentDTO: Codable, Equatable {
        var ok: Bool?
        var lesson: Lesson
        var paragraphs: [Paragraph]
        /// Formatted reader blocks (heading/subheading/quote/highlight/
        /// paragraph) with Bible refs located for note-style pills. Absent
        /// in payloads cached by older builds — the reader then falls back
        /// to `paragraphs` until the refresh lands.
        var blocks: [Block]? = nil
        /// "pdf" when blocks carry the apostila's own formatting;
        /// "unavailable" when the lesson has no reachable PDF.
        var formatSource: String? = nil
        var locale: String?
        var translationStatus: String?
        var hasText: Bool?
        var translated: Bool? {
            get { translationStatus == "translated" || translationStatus == "partial" }
            set { translationStatus = newValue == true ? "translated" : "original" }
        }

        struct Lesson: Codable, Equatable {
            var key: String
            var title: String
            var teacher: String?
            var cycleNumber: Int?
            var pdfUrl: String?

            enum CodingKeys: String, CodingKey {
                case key = "lessonKey"
                case title
                case teacher = "author"
                case cycleNumber
                case pdfUrl
            }
        }

        struct Paragraph: Codable, Equatable {
            var text: String
            var page: Int?
            var heading: Bool?
        }

        struct Block: Codable, Equatable {
            /// heading | subheading | paragraph | quote | highlight | table | image
            var kind: String
            /// For a table this is the paired-lines fallback ("cell — cell"
            /// per row); the grid itself travels in `table`. For an image
            /// it is the caption/alt; the picture travels in `image`.
            var text: String
            var refs: [FundamentosBibleRefDTO]?
            /// Inline typography from the source PDF, in reading order;
            /// the spans join to `text`. Absent in legacy payloads.
            var spans: [Span]? = nil
            /// Numbered-circle list marker from the PDF ("01"..."07").
            var marker: String? = nil
            /// Vector table from the apostila PDF (filled-rectangle cells).
            /// Absent in payloads cached by older builds.
            var table: Table? = nil
            /// Content image from the apostila PDF (diagram, rasterised
            /// table, illustration), hosted as WebP. Absent in payloads
            /// cached by older builds.
            var image: Image? = nil

            struct Image: Codable, Equatable {
                var url: String
                /// Encoded pixel dimensions; the reader reserves this
                /// aspect ratio before the bytes arrive.
                var width: Int
                var height: Int
                /// Derived from the anchor sentence/title in the PDF
                /// (no formal captions there); translated in en/es with
                /// a note that the picture's own text is Portuguese.
                var caption: String? = nil
                var alt: String
            }

            struct Span: Codable, Equatable {
                var text: String
                /// Subset of ["strong", "emphasis"].
                var marks: [String]? = nil
            }

            struct Table: Codable, Equatable {
                /// First row is a header (green/caps in the source PDF).
                var header: Bool
                /// A row with a single cell in a multi-column table is a
                /// merged title row spanning the full width.
                var rows: [[Cell]]

                struct Cell: Codable, Equatable {
                    var text: String
                    var spans: [FundamentosLessonContentDTO.Block.Span]? = nil
                    /// Bible references inside the cell, for note pills.
                    var refs: [FundamentosBibleRefDTO]? = nil
                }
            }
        }
    }

    static func decodeFundamentosLessonContent(data: Data) throws -> FundamentosLessonContentDTO {
        guard let decoded = try? JSONDecoder().decode(FundamentosLessonContentDTO.self, from: data),
              decoded.ok != false
        else { throw APIError.decoding }
        return decoded
    }

    /// Lesson text for the native reader. Public like the catalog (the bearer is
    /// attached when signed in); answers follow the iPhone language.
    static func fetchFundamentosLessonContent(
        lessonKey: String,
        locale: String = AppLocale.apiCode
    ) async throws -> FundamentosLessonContentDTO {
        let encoded = lessonKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? lessonKey
        var request = try publicRequest(
            path: "api/native/v1/fundamentos/lessons/\(encoded)",
            query: [URLQueryItem(name: "locale", value: locale)]
        )
        request.timeoutInterval = 30
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
        return try decodeFundamentosLessonContent(data: data)
    }

    /// Absolute URL for catalog assets: https URLs as-is, site paths against the API host.
    static func fundamentosAssetURL(_ raw: String?) -> URL? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.hasPrefix("/") {
            return URL(string: raw, relativeTo: baseURL)?.absoluteURL
        }
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }
}

extension ISO8601DateFormatter {
    static let fundamentos: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

// MARK: - Fundamentos lesson quiz (board idea #6 — pilot)

extension NativeAPIClient {
    /// One quiz card as the client may see it BEFORE answering: the payload
    /// never carries the correct index or the justification (the server
    /// reveals both only after the attempt is submitted).
    struct FundamentosQuizQuestionDTO: Codable, Equatable {
        var prompt: String
        var options: [String]
        var blockIndex: Int
        var ref: String?
        var difficulty: String
    }

    struct FundamentosQuizDTO: Codable, Equatable {
        var ok: Bool?
        var lessonKey: String
        var locale: String
        /// "pilot" (draft questions on a pilot-cycle lesson) or "published".
        var status: String
        var questions: [FundamentosQuizQuestionDTO]
    }

    struct FundamentosQuizRevealDTO: Codable, Equatable {
        var correct: Bool
        var correctIndex: Int
        var justification: String
    }

    struct FundamentosQuizProgressDTO: Codable, Equatable {
        var lessonKey: String
        var locale: String
        var bestCorrect: Int
        var bestPoints: Int
        var attempts: Int
        var completed: Bool
    }

    struct FundamentosQuizAttemptDTO: Codable, Equatable {
        var ok: Bool?
        var lessonKey: String
        var locale: String
        var correctCount: Int
        var points: Int
        var completed: Bool
        var perQuestion: [FundamentosQuizRevealDTO]
        var progress: FundamentosQuizProgressDTO
    }

    struct FundamentosQuizProgressResponseDTO: Codable, Equatable {
        var ok: Bool?
        var lessons: [FundamentosQuizProgressDTO]
        var totalPoints: Int
    }

    static func decodeFundamentosQuiz(data: Data) throws -> FundamentosQuizDTO {
        guard let decoded = try? JSONDecoder().decode(FundamentosQuizDTO.self, from: data),
              decoded.ok != false
        else { throw APIError.decoding }
        return decoded
    }

    static func decodeFundamentosQuizAttempt(data: Data) throws -> FundamentosQuizAttemptDTO {
        guard let decoded = try? JSONDecoder().decode(FundamentosQuizAttemptDTO.self, from: data),
              decoded.ok != false
        else { throw APIError.decoding }
        return decoded
    }

    static func decodeFundamentosQuizProgress(data: Data) throws -> FundamentosQuizProgressResponseDTO {
        guard let decoded = try? JSONDecoder().decode(FundamentosQuizProgressResponseDTO.self, from: data),
              decoded.ok != false
        else { throw APIError.decoding }
        return decoded
    }

    /// Public quiz questions for a lesson (no sign-in needed, like the
    /// lesson itself). The first request for a pilot lesson generates the
    /// quiz server-side, so it gets the generous timeout.
    static func fetchFundamentosQuiz(
        lessonKey: String,
        locale: String = AppLocale.apiCode
    ) async throws -> FundamentosQuizDTO {
        let encoded = lessonKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? lessonKey
        var request = try publicRequest(
            path: "api/native/v1/fundamentos/lessons/\(encoded)/quiz",
            query: [URLQueryItem(name: "locale", value: locale)]
        )
        request.timeoutInterval = 120
        let (status, data) = try await perform(request)
        guard status >= 200, status < 300 else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
        return try decodeFundamentosQuiz(data: data)
    }

    /// Score an attempt on the server (it owns the answer key) and persist
    /// it under the signed-in user. `answers` = chosen option per question.
    static func submitFundamentosQuizAttempt(
        lessonKey: String,
        answers: [Int?],
        locale: String = AppLocale.apiCode
    ) async throws -> FundamentosQuizAttemptDTO {
        let encoded = lessonKey.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? lessonKey
        let payload: [String: Any] = [
            "answers": answers.map { $0 as Any? ?? NSNull() },
            "locale": locale,
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        var request = try authorizedRequest(
            path: "api/native/v1/fundamentos/lessons/\(encoded)/quiz/attempts",
            method: "POST",
            body: body
        )
        request.timeoutInterval = 60
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
        let attempt = try decodeFundamentosQuizAttempt(data: data)
        // A scored attempt changes the server-derived badges/points on
        // the profile payloads — drop the cached copies so the Perfil
        // Selos tab revalidates instead of painting the pre-quiz shelf.
        NativeSWR.invalidatePublicProfiles()
        return attempt
    }

    /// Per-lesson quiz progress + points total of the signed-in user.
    static func fetchFundamentosQuizProgress() async throws -> FundamentosQuizProgressResponseDTO {
        let request = try authorizedRequest(path: "api/native/v1/fundamentos/quiz/progress", method: "GET")
        let (status, data) = try await perform(request)
        try throwIfUnauthorized(status)
        guard status >= 200, status < 300 else { throw APIError.http(status, String(data: data, encoding: .utf8) ?? "") }
        return try decodeFundamentosQuizProgress(data: data)
    }
}
