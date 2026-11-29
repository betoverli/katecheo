import UIKit

/// Round-trip `NoteDocumentV1` ↔ `NSAttributedString` for the native editor.
///
/// Custom attributes (not serialized to RTF):
/// - `NoteBlockTypeKey` — paragraph | heading | bullet | numbered | check | quote | speakerSection
/// - `NoteBlockIdKey` — stable block id
/// - `NoteCheckedKey` — checklist checked
/// - `NoteBibleRefKey` — BibleRefPayload
/// - `NoteLinkKey` — URL string
enum NoteDocumentCodec {
    static let blockTypeKey = NSAttributedString.Key("katecheo.blockType")
    static let blockIdKey = NSAttributedString.Key("katecheo.blockId")
    static let checkedKey = NSAttributedString.Key("katecheo.checked")
    static let bibleRefKey = NSAttributedString.Key("katecheo.bibleRef")
    static let linkKey = NSAttributedString.Key("katecheo.link")
    static let speakerIdKey = NSAttributedString.Key("katecheo.speakerId")
    /// Optional UI/wire flag for speaker sections (`collapsed` on NoteDocumentV1).
    static let collapsedKey = NSAttributedString.Key("katecheo.collapsed")
    /// Marks a leading "• " / "1. " glyph that is display-only (not part of NoteDocumentV1 text).
    static let listMarkerKey = NSAttributedString.Key("katecheo.listMarker")
    /// Body paragraphs that still belong to the open speaker section (cleared when the user exits).
    static let speakerBodyKey = NSAttributedString.Key("katecheo.speakerBody")
    /// Left inset for speaker-section header + body (matches web `.note-speaker` padding-left).
    static let speakerSectionContentInset: CGFloat = 14
    /// Vertical rail width (matches web `border-left: 2px`).
    static let speakerRailWidth: CGFloat = 2
    /// Quote block leading accent bar width (drawn in the layout manager).
    static let quoteAccentBarWidth: CGFloat = 3
    /// Horizontal inset for quote text inside the block chrome.
    static let quoteContentInset: CGFloat = 14
    /// Corner radius for the continuous quote fill.
    static let quoteBlockCornerRadius: CGFloat = 8
    /// Vertical padding inside the quote fill above/below the text.
    static let quoteBlockVerticalPadding: CGFloat = 8
    /// Chevron prefixes shown on speaker headers (stripped when encoding title).
    static let speakerExpandedChevron = "▾ "
    static let speakerCollapsedChevron = "▸ "

    /// Dynamic quote fill — resolves per trait (never bake a once-resolved CGColor).
    static let quoteBackgroundColor = UIColor { traits in
        if traits.userInterfaceStyle == .dark {
            return UIColor(red: 0.83, green: 0.65, blue: 0.45, alpha: 0.16)
        }
        return UIColor(red: 0.69, green: 0.48, blue: 0.27, alpha: 0.10)
    }

    /// Dynamic leading accent for quote blocks (matches `KCDesign.accent`).
    static var quoteAccentColor: UIColor { KCDesign.accent }

    /// NSObject so it can live in NSAttributedString attribute values.
    final class BibleRefPayload: NSObject {
        let bookId: String
        let chapter: Int
        let verseStart: Int?
        let verseEnd: Int?
        let text: String?

        init(bookId: String, chapter: Int, verseStart: Int?, verseEnd: Int?, text: String?) {
            self.bookId = bookId
            self.chapter = chapter
            self.verseStart = verseStart
            self.verseEnd = verseEnd
            self.text = text
            super.init()
        }
    }

    // MARK: - Document → Attributed

    /// Apple Notes style: first paragraph is the title (large), then body blocks.
    /// - Parameter preferredInterfaceStyle: when the editor already knows its effective
    ///   light/dark style, speaker headers bake against it immediately (insert path).
    static func attributedString(from document: NativeAPIClient.NoteDocument,
                                 speakers: [NativeAPIClient.SpeakerDTO] = [],
                                 preferredInterfaceStyle: UIUserInterfaceStyle = .unspecified) -> NSAttributedString {
        precondition(Thread.isMainThread)
        let speakerMap = Dictionary(uniqueKeysWithValues: speakers.map { ($0.id, $0) })
        let result = NSMutableAttributedString()
        appendLine(
            to: result,
            type: "heading",
            id: "title",
            spans: [.init(type: "text", text: document.title, marks: nil, bookId: nil, chapter: nil, verseStart: nil, verseEnd: nil, href: nil)],
            checked: nil,
            speakerId: nil,
            speakers: speakerMap
        )
        var numberedIndex = 0
        for block in document.body.blocks {
            appendBlock(
                block,
                to: result,
                speakers: speakerMap,
                numberedIndex: &numberedIndex,
                preferredInterfaceStyle: preferredInterfaceStyle
            )
        }
        if result.length == 0 {
            appendLine(to: result, type: "paragraph", id: newId(), spans: [], checked: nil, speakerId: nil, speakers: speakerMap)
        }
        return result
    }

    private static func appendBlock(
        _ block: NativeAPIClient.LineBlock,
        to result: NSMutableAttributedString,
        speakers: [String: NativeAPIClient.SpeakerDTO],
        numberedIndex: inout Int,
        preferredInterfaceStyle: UIUserInterfaceStyle = .unspecified
    ) {
        if block.type == "speakerSection" {
            numberedIndex = 0
            let speakerName: String = {
                if let sid = block.speakerId, let speaker = speakers[sid] { return speaker.name }
                if let title = block.title, !title.isEmpty { return title }
                return String(localized: "Speaker")
            }()
            let collapsed = block.collapsed == true
            let children = block.blocks ?? []
            let preview: String = {
                for child in children {
                    let text = (child.spans ?? [])
                        .compactMap { span -> String? in
                            if span.type == "bibleRef" {
                                return NativeAPIClient.NoteDocument.bibleRefPreviewLabel(span)
                            }
                            return span.text
                        }
                        .joined()
                        .replacingOccurrences(of: "\u{200B}", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { return text }
                }
                return ""
            }()
            let header = speakerSectionHeader(
                name: speakerName,
                speakerId: block.speakerId,
                colorHex: block.speakerId.flatMap { speakers[$0]?.color },
                blockId: block.id,
                collapsed: collapsed,
                preview: preview,
                preferredInterfaceStyle: preferredInterfaceStyle
            )
            if result.length > 0 {
                // Separator must NOT carry speakerSection type — that created phantom
                // blank "Speaker" paragraphs when users tapped the gap above a section.
                let sepAttrs = baseAttributes(
                    type: "paragraph",
                    id: newId(),
                    checked: nil,
                    speakerId: nil,
                    speakers: speakers
                )
                result.append(NSAttributedString(string: "\n", attributes: sepAttrs))
            }
            result.append(header)
            if collapsed { return }
            var childNumbered = 0
            let bodyChildren = children.isEmpty
                ? [NativeAPIClient.LineBlock(
                    id: newId(),
                    type: "paragraph",
                    spans: [],
                    speakerId: nil,
                    title: nil,
                    collapsed: nil,
                    checked: nil,
                    blocks: nil
                )]
                : children
            for child in bodyChildren {
                appendBlock(
                    child,
                    to: result,
                    speakers: speakers,
                    numberedIndex: &childNumbered,
                    inSpeakerSection: true,
                    preferredInterfaceStyle: preferredInterfaceStyle
                )
            }
            return
        }
        if block.type == "numbered" {
            numberedIndex += 1
        } else {
            numberedIndex = 0
        }
        appendLine(
            to: result,
            type: block.type,
            id: block.id,
            spans: block.spans ?? [],
            checked: block.checked,
            speakerId: nil,
            speakers: speakers,
            listNumber: max(numberedIndex, 1),
            inSpeakerSection: false
        )
    }

    private static func appendBlock(
        _ block: NativeAPIClient.LineBlock,
        to result: NSMutableAttributedString,
        speakers: [String: NativeAPIClient.SpeakerDTO],
        numberedIndex: inout Int,
        inSpeakerSection: Bool,
        preferredInterfaceStyle: UIUserInterfaceStyle = .unspecified
    ) {
        if block.type == "speakerSection" {
            appendBlock(
                block,
                to: result,
                speakers: speakers,
                numberedIndex: &numberedIndex,
                preferredInterfaceStyle: preferredInterfaceStyle
            )
            return
        }
        if block.type == "numbered" {
            numberedIndex += 1
        } else {
            numberedIndex = 0
        }
        appendLine(
            to: result,
            type: block.type,
            id: block.id,
            spans: block.spans ?? [],
            checked: block.checked,
            speakerId: nil,
            speakers: speakers,
            listNumber: max(numberedIndex, 1),
            inSpeakerSection: inSpeakerSection
        )
    }

    private static func appendLine(
        to result: NSMutableAttributedString,
        type: String,
        id: String,
        spans: [NativeAPIClient.TextSpan],
        checked: Bool?,
        speakerId: String?,
        speakers: [String: NativeAPIClient.SpeakerDTO],
        listNumber: Int = 1,
        inSpeakerSection: Bool = false
    ) {
        var base = baseAttributes(
            type: type,
            id: id,
            checked: checked,
            speakerId: speakerId,
            speakers: speakers,
            listNumber: listNumber
        )
        if inSpeakerSection || type == "speakerSection" {
            base = applyingSpeakerSectionInset(base)
        }
        if result.length > 0 {
            // Keep paragraph separators attributed — bare "\n" leaves UITextView without
            // typingAttributes for the next run (new notes looked like plain SMS).
            result.append(NSAttributedString(string: "\n", attributes: base))
        }
        if let marker = listMarkerString(type: type, checked: checked, number: listNumber) {
            var markerAttrs = base
            markerAttrs[listMarkerKey] = true
            markerAttrs[.foregroundColor] = UIColor.secondaryLabel
            result.append(NSAttributedString(string: marker, attributes: markerAttrs))
        }
        if spans.isEmpty {
            // ZWSP keeps a real attribute run so empty paragraphs / titles stay styled.
            result.append(NSAttributedString(string: "\u{200B}", attributes: base))
            return
        }
        var appended = false
        for span in spans {
            let piece = spanAttributed(span, base: base)
            if piece.length > 0 {
                result.append(piece)
                appended = true
            }
        }
        if !appended {
            result.append(NSAttributedString(string: "\u{200B}", attributes: base))
        }
    }

    /// Indent used so the left rail can sit beside section content (web `.note-speaker` padding).
    /// Preserves any list hanging indent (marker width) relative to the section inset so
    /// wrapped list lines still align under the text after the marker (TF210).
    /// Non-list body lines keep equal first/head indent (TF194 #2).
    static func applyingSpeakerSectionInset(_ attrs: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var next = attrs
        let style = ((attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle)
            ?? NSMutableParagraphStyle()
        let inset = speakerSectionContentInset
        let hang = max(0, style.headIndent - style.firstLineHeadIndent)
        style.firstLineHeadIndent = inset
        style.headIndent = inset + hang
        next[.paragraphStyle] = style
        next[speakerBodyKey] = true
        return next
    }

    /// Flush outside paragraph — web `.note-line` has no text-indent.
    static func clearingParagraphIndent(_ attrs: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var next = attrs
        let style = ((attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle)
            ?? NSMutableParagraphStyle()
        style.firstLineHeadIndent = 0
        style.headIndent = 0
        next[.paragraphStyle] = style
        next.removeValue(forKey: speakerBodyKey)
        return next
    }

    /// True when the paragraph still belongs to a speaker section body (not after double-Enter exit).
    static func isSpeakerBody(_ attrs: [NSAttributedString.Key: Any]) -> Bool {
        (attrs[speakerBodyKey] as? Bool) == true
    }

    static func listMarkerString(type: String, checked: Bool?, number: Int = 1) -> String? {
        switch type {
        case "bullet":
            return "•\u{00A0}"
        case "numbered":
            return "\(number).\u{00A0}"
        case "check":
            return (checked == true ? "☑\u{00A0}" : "☐\u{00A0}")
        default:
            return nil
        }
    }

    /// Measured width of the list marker run — used as hanging indent so wraps align
    /// under the first line’s text (`headIndent = firstLineHeadIndent + markerWidth`).
    static func listMarkerWidth(
        type: String,
        checked: Bool?,
        number: Int = 1,
        font: UIFont = UIFont.preferredFont(forTextStyle: .body)
    ) -> CGFloat {
        guard let marker = listMarkerString(type: type, checked: checked, number: number) else {
            return 0
        }
        let size = (marker as NSString).size(withAttributes: [.font: font])
        return ceil(size.width)
    }

    private static func spanAttributed(_ span: NativeAPIClient.TextSpan, base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var attrs = base
        if span.type == "bibleRef" {
            let payload = BibleRefPayload(
                bookId: span.bookId ?? "?",
                chapter: span.chapter ?? 1,
                verseStart: span.verseStart,
                verseEnd: span.verseEnd,
                text: span.text
            )
            return bibleRefPill(payload: payload, base: attrs)
        }
        if span.type == "link" {
            let text = span.text?.isEmpty == false ? (span.text ?? "") : (span.href ?? "")
            attrs[.foregroundColor] = KCDesign.bookmark
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
            if let href = span.href { attrs[linkKey] = href }
            return NSAttributedString(string: text, attributes: attrs)
        }
        let text = span.text ?? ""
        let marks = Set(span.marks ?? [])
        if let font = attrs[.font] as? UIFont {
            var traits = font.fontDescriptor.symbolicTraits
            if marks.contains("bold") { traits.insert(.traitBold) }
            if marks.contains("italic") { traits.insert(.traitItalic) }
            if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
                attrs[.font] = UIFont(descriptor: descriptor, size: font.pointSize)
            }
        }
        if marks.contains("underline") {
            attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        if marks.contains("strikethrough") {
            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        }
        return NSAttributedString(string: text, attributes: attrs)
    }

    /// Space reserved under the note title for the inline tags strip (TF210).
    /// +8 pt vs the original 40 so the body breathes below the tag row.
    static let titleTagsReservedSpacing: CGFloat = 48

    /// Shared paragraph / typing attributes (load path + live typing must match).
    static func baseAttributes(
        type: String,
        id: String,
        checked: Bool?,
        speakerId: String?,
        speakers: [String: NativeAPIClient.SpeakerDTO],
        listNumber: Int = 1
    ) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        // Breathing room between paragraphs (reading + editing) — not blank lines.
        style.paragraphSpacing = 10
        var font = UIFont.preferredFont(forTextStyle: .body)
        // Dynamic editor ink (light/dark ink tokens) — repaints live on trait changes.
        var foreground: UIColor = KCDesign.editorInkDynamic
        switch type {
        case "heading":
            font = UIFont.preferredFont(forTextStyle: id == "title" ? .title1 : .title2)
            style.paragraphSpacingBefore = id == "title" ? 0 : 10
            // Title keeps room for the editable tags strip directly underneath.
            style.paragraphSpacing = id == "title" ? titleTagsReservedSpacing : 10
        case "speakerSection":
            // Name-only header (no "Speaker" label) — matches original web `.note-speaker-name`.
            font = KCDesign.preferred(.title3, weight: .semibold)
            style.paragraphSpacingBefore = 14
            style.paragraphSpacing = 8
            foreground = KCDesign.editorInkDynamic
            _ = speakers
        case "bullet", "numbered", "check":
            // Marker on first line; wraps hang by the measured marker width (TF210).
            let markerW = listMarkerWidth(type: type, checked: checked, number: max(listNumber, 1), font: font)
            style.firstLineHeadIndent = 0
            style.headIndent = markerW
            style.paragraphSpacing = 8
        case "quote":
            // Indent clears the accent bar + inner padding; fill/bar are drawn by the layout manager.
            let quoteInset = quoteContentInset
            style.headIndent = quoteInset
            style.firstLineHeadIndent = quoteInset
            style.tailIndent = -4
            style.lineSpacing = 2
            // Breathing room around the quote block; consecutive quote paragraphs are
            // tightened to `quoteInnerSpacing` by `normalizeQuoteRunSpacing`.
            style.paragraphSpacingBefore = quoteOuterSpacing
            style.paragraphSpacing = quoteOuterSpacing
            font = UIFont.preferredFont(forTextStyle: .body).italic()
        default:
            // Normal paragraphs: aligned wraps (web `.note-line` — no hanging indent).
            style.firstLineHeadIndent = 0
            style.headIndent = 0
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: foreground,
            .paragraphStyle: style,
            blockTypeKey: type,
            blockIdKey: id,
        ]
        // Quote fill is drawn once by the layout manager (rounded block + accent bar).
        // Do NOT set `.backgroundColor` on the text run — that paints a second inner highlight.
        if type == "check" {
            attrs[checkedKey] = checked ?? false
        }
        if let speakerId {
            attrs[speakerIdKey] = speakerId
        }
        return attrs
    }

    /// Non-editable speaker chrome (web `.note-speaker-head`) as an attachment character.
    static func speakerSectionHeader(
        name: String,
        speakerId: String?,
        colorHex: String?,
        blockId: String,
        collapsed: Bool = false,
        preview: String = "",
        preferredInterfaceStyle: UIUserInterfaceStyle = .unspecified
    ) -> NSAttributedString {
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = stripSpeakerChevron(raw).isEmpty ? String(localized: "Speaker") : stripSpeakerChevron(raw)
        let attachment = SpeakerHeaderAttachment(
            blockId: blockId,
            speakerId: speakerId,
            speakerName: baseName,
            colorHex: colorHex,
            collapsed: collapsed,
            preview: preview,
            preferredInterfaceStyle: preferredInterfaceStyle
        )
        var attrs = baseAttributes(
            type: "speakerSection",
            id: blockId,
            checked: nil,
            speakerId: speakerId,
            speakers: [:]
        )
        attrs = applyingSpeakerSectionInset(attrs)
        attrs[collapsedKey] = collapsed
        // Keep a clear run so layout treats the header as its own paragraph chrome.
        let style = ((attrs[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle)
            ?? NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 14
        style.paragraphSpacing = 4
        attrs[.paragraphStyle] = style
        // Never leave `.label` on the attachment character — TextKit can tint the
        // baked image with the run's foregroundColor (bible pills already use clear).
        attrs[.foregroundColor] = UIColor.clear
        let result = NSMutableAttributedString(attachment: attachment)
        result.addAttributes(attrs, range: NSRange(location: 0, length: result.length))
        return result
    }

    /// True when this run is the non-editable speaker header attachment.
    static func speakerHeaderAttachment(in attrs: [NSAttributedString.Key: Any]) -> SpeakerHeaderAttachment? {
        attrs[.attachment] as? SpeakerHeaderAttachment
    }

    static func stripSpeakerChevron(_ name: String) -> String {
        var text = name
        for prefix in [speakerExpandedChevron, speakerCollapsedChevron, "▾", "▸"] {
            if text.hasPrefix(prefix) {
                text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }

    /// Space before / after a quote block (comfortable, ~Apple Notes).
    static let quoteOuterSpacing: CGFloat = 14
    /// Space between paragraphs inside one quote block.
    static let quoteInnerSpacing: CGFloat = 4

    /// Outer spacing only on the first/last paragraph of each quote run. Returns true if changed.
    @discardableResult
    static func normalizeQuoteRunSpacing(in storage: NSMutableAttributedString) -> Bool {
        var changed = false
        let ns = storage.string as NSString
        for spec in quoteBlockSpecs(in: storage) {
            var paragraphs: [NSRange] = []
            ns.enumerateSubstrings(in: spec, options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
                paragraphs.append(range)
            }
            for (i, range) in paragraphs.enumerated() where range.location < storage.length {
                guard let old = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle else { continue }
                let before = i == 0 ? quoteOuterSpacing : quoteInnerSpacing
                let after = i == paragraphs.count - 1 ? quoteOuterSpacing : quoteInnerSpacing
                if abs(old.paragraphSpacingBefore - before) < 0.01, abs(old.paragraphSpacing - after) < 0.01 { continue }
                let style = (old.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
                style.paragraphSpacingBefore = before
                style.paragraphSpacing = after
                let full = NSRange(location: range.location, length: min(NSMaxRange(range) + 1, storage.length) - range.location)
                storage.addAttribute(.paragraphStyle, value: style, range: full)
                changed = true
            }
        }
        return changed
    }

    /// Merged character ranges for consecutive quote paragraphs (one continuous chrome block).
    static func quoteBlockSpecs(in attributed: NSAttributedString) -> [NSRange] {
        let ns = attributed.string as NSString
        var paragraphRanges: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            paragraphRanges.append(range)
        }
        var specs: [NSRange] = []
        var index = 0
        while index < paragraphRanges.count {
            let range = paragraphRanges[index]
            let attrs = paragraphAttributes(in: attributed, range: range)
            guard (attrs[blockTypeKey] as? String) == "quote" else {
                index += 1
                continue
            }
            let start = range.location
            var end = NSMaxRange(range)
            var look = index + 1
            while look < paragraphRanges.count {
                let next = paragraphRanges[look]
                let nextAttrs = paragraphAttributes(in: attributed, range: next)
                guard (nextAttrs[blockTypeKey] as? String) == "quote" else { break }
                end = NSMaxRange(next)
                look += 1
            }
            specs.append(NSRange(location: start, length: max(0, end - start)))
            index = look
        }
        return specs
    }

    private static func paragraphAttributes(
        in attributed: NSAttributedString,
        range: NSRange
    ) -> [NSAttributedString.Key: Any] {
        if range.length > 0 {
            return attributed.attributes(at: range.location, effectiveRange: nil)
        }
        if attributed.length > range.location {
            return attributed.attributes(at: min(range.location, attributed.length - 1), effectiveRange: nil)
        }
        return [:]
    }

    /// Character ranges + rail colors for every speaker section (header through body until next section).
    static func speakerRailSpecs(
        in attributed: NSAttributedString,
        speakers: [NativeAPIClient.SpeakerDTO]
    ) -> [(range: NSRange, color: UIColor)] {
        let speakerMap = Dictionary(uniqueKeysWithValues: speakers.map { ($0.id, $0) })
        let fallback = UIColor(red: 0.77, green: 0.65, blue: 0.45, alpha: 1)
        var specs: [(NSRange, UIColor)] = []
        let ns = attributed.string as NSString
        var paragraphRanges: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byParagraphs, .substringNotRequired]) { _, range, _, _ in
            paragraphRanges.append(range)
        }
        if paragraphRanges.isEmpty {
            return []
        }
        // Title is paragraph 0 in the Apple Notes–style editor — rails start after it.
        var index = min(1, paragraphRanges.count)
        while index < paragraphRanges.count {
            let range = paragraphRanges[index]
            let attrs: [NSAttributedString.Key: Any]
            if range.length > 0 {
                attrs = attributed.attributes(at: range.location, effectiveRange: nil)
            } else if attributed.length > range.location {
                attrs = attributed.attributes(at: min(range.location, attributed.length - 1), effectiveRange: nil)
            } else {
                attrs = [:]
            }
            let type = attrs[blockTypeKey] as? String
            if type == "speakerSection" {
                let start = range.location
                let sid = attrs[speakerIdKey] as? String
                let color = sid.flatMap { speakerMap[$0].flatMap { UIColor(kcHex: $0.color) } } ?? fallback
                var end = NSMaxRange(range)
                var look = index + 1
                while look < paragraphRanges.count {
                    let next = paragraphRanges[look]
                    let nextAttrs: [NSAttributedString.Key: Any]
                    if next.length > 0 {
                        nextAttrs = attributed.attributes(at: next.location, effectiveRange: nil)
                    } else if attributed.length > next.location {
                        nextAttrs = attributed.attributes(at: min(next.location, attributed.length - 1), effectiveRange: nil)
                    } else {
                        nextAttrs = [:]
                    }
                    if (nextAttrs[blockTypeKey] as? String) == "speakerSection" {
                        break
                    }
                    // Stop before paragraphs that exited the section (double Enter).
                    if !isSpeakerBody(nextAttrs) {
                        break
                    }
                    end = NSMaxRange(next)
                    look += 1
                }
                specs.append((NSRange(location: start, length: max(0, end - start)), color))
                index = look
                continue
            }
            index += 1
        }
        return specs
    }

    static func bibleRefPill(payload: BibleRefPayload, base: [NSAttributedString.Key: Any] = [:]) -> NSAttributedString {
        let label = displayText(for: payload)
        let kind = refKind(bookId: payload.bookId)
        let attachment = BibleRefPillAttachment(payload: payload, label: label, kind: kind)
        let result = NSMutableAttributedString(attachment: attachment)
        var attrs = base
        attrs[bibleRefKey] = payload
        attrs[.foregroundColor] = UIColor.clear
        // Keep block metadata on the attachment character for round-trip.
        result.addAttributes(attrs, range: NSRange(location: 0, length: result.length))
        // Soft spaces around the pill so typing stays readable.
        let pad = NSAttributedString(string: "\u{200B}", attributes: base)
        let out = NSMutableAttributedString()
        out.append(pad)
        out.append(result)
        out.append(pad)
        return out
    }

    static func refKind(bookId: String) -> BibleRefKind {
        switch bookId.uppercased() {
        case "MAT", "MRK", "LUK", "JHN":
            return .gospel
        default:
            // NT books after Malachi id set — Gospels already handled; use testament heuristic via known NT ids.
            let nt: Set<String> = [
                "MAT", "MRK", "LUK", "JHN", "ACT", "ROM", "1CO", "2CO", "GAL", "EPH", "PHP", "COL",
                "1TH", "2TH", "1TI", "2TI", "TIT", "PHM", "HEB", "JAS", "1PE", "2PE", "1JN", "2JN", "3JN", "JUD", "REV",
            ]
            return nt.contains(bookId.uppercased()) ? .nt : .ot
        }
    }

    enum BibleRefKind {
        case gospel, nt, ot
    }

    /// Always formats from `bookId` + chapter/verses using the user's reference language
    /// (`copyLocale`, falling back to the iPhone language) — never trusts stored English labels.
    static func displayText(for ref: BibleRefPayload) -> String {
        BibleBookCatalog.formatPassage(
            bookId: ref.bookId,
            chapter: ref.chapter,
            verseStart: ref.verseStart,
            verseEnd: ref.verseEnd
        )
    }

    // MARK: - Attributed → Document

    static func document(
        from attributed: NSAttributedString,
        base: NativeAPIClient.NoteDocument
    ) -> NativeAPIClient.NoteDocument {
        precondition(Thread.isMainThread)
        let lines = splitParagraphs(attributed)
        var title = base.title
        var bodyBlocks: [NativeAPIClient.LineBlock] = []
        var index = 0
        if let first = lines.first {
            title = String(first.string)
                .replacingOccurrences(of: "\u{200B}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            index = 1
        }
        var currentSpeaker: NativeAPIClient.LineBlock?
        func flushSpeaker() {
            if var speaker = currentSpeaker {
                // Web htmlToBlocks: empty speaker shells keep one empty child line.
                if (speaker.blocks ?? []).isEmpty {
                    speaker.blocks = [
                        NativeAPIClient.LineBlock(
                            id: newId(),
                            type: "paragraph",
                            spans: [],
                            speakerId: nil,
                            title: nil,
                            collapsed: nil,
                            checked: nil,
                            blocks: nil
                        ),
                    ]
                }
                bodyBlocks.append(speaker)
                currentSpeaker = nil
            }
        }
        while index < lines.count {
            let line = lines[index]
            index += 1
            let type = (line.attributes[blockTypeKey] as? String) ?? "paragraph"
            let id = (line.attributes[blockIdKey] as? String) ?? newId()
            if type == "speakerSection" {
                flushSpeaker()
                let attachment = speakerHeaderAttachment(in: line.attributes)
                let collapsed = (line.attributes[collapsedKey] as? Bool)
                    ?? attachment?.collapsed
                    ?? false
                let speakerId = (line.attributes[speakerIdKey] as? String) ?? attachment?.speakerId
                let titleFromAttachment = attachment?.speakerName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let raw = String(line.string)
                    .replacingOccurrences(of: "\u{FFFC}", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let speakerName = titleFromAttachment.isEmpty
                    ? stripSpeakerChevron(raw)
                    : titleFromAttachment
                let preservedChildren = collapsed
                    ? (base.body.blocks.first(where: { $0.id == id && $0.type == "speakerSection" })?.blocks ?? [])
                    : []
                currentSpeaker = NativeAPIClient.LineBlock(
                    id: id,
                    type: "speakerSection",
                    spans: nil,
                    speakerId: speakerId,
                    title: speakerName.isEmpty ? String(localized: "Speaker") : speakerName,
                    collapsed: collapsed ? true : nil,
                    checked: nil,
                    blocks: preservedChildren.isEmpty ? [] : preservedChildren
                )
                // Collapsed sections keep children from `base` — flush so later paragraphs
                // are not absorbed as body of this speaker.
                if collapsed { flushSpeaker() }
                continue
            }
            let block = lineBlock(from: line, type: type, id: id)
            if var speaker = currentSpeaker {
                // Paragraphs after double-Enter exit lose `speakerBodyKey` and must not be absorbed.
                if isSpeakerBody(line.attributes) {
                    var children = speaker.blocks ?? []
                    children.append(block)
                    speaker.blocks = children
                    currentSpeaker = speaker
                } else {
                    flushSpeaker()
                    bodyBlocks.append(block)
                }
            } else {
                bodyBlocks.append(block)
            }
        }
        flushSpeaker()
        if bodyBlocks.isEmpty {
            bodyBlocks = [NativeAPIClient.LineBlock(id: newId(), type: "paragraph", spans: [], speakerId: nil, title: nil, collapsed: nil, checked: nil, blocks: nil)]
        }
        var next = base
        next.title = String(title.prefix(80))
        next.schemaVersion = 1
        next.body = .init(blocks: bodyBlocks)
        next.updatedAt = ISO8601DateFormatter().string(from: Date())
        return next
    }

    private static func lineBlock(from line: ParagraphSlice, type: String, id: String) -> NativeAPIClient.LineBlock {
        let spans = spans(from: line.attributed)
        let checked = type == "check" ? (line.attributes[checkedKey] as? Bool) : nil
        return NativeAPIClient.LineBlock(
            id: id,
            type: normalizedType(type),
            spans: spans,
            speakerId: nil,
            title: nil,
            collapsed: nil,
            checked: checked,
            blocks: nil
        )
    }

    private static func normalizedType(_ type: String) -> String {
        switch type {
        case "heading", "bullet", "numbered", "check", "quote", "speakerSection":
            return type
        default:
            return "paragraph"
        }
    }

    private static func spans(from attributed: NSAttributedString) -> [NativeAPIClient.TextSpan] {
        var out: [NativeAPIClient.TextSpan] = []
        let full = NSRange(location: 0, length: attributed.length)
        attributed.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            let text = (attributed.string as NSString).substring(with: range)
            if text.isEmpty { return }
            if let attachment = attrs[.attachment] as? BibleRefPillAttachment {
                let payload = attachment.payload
                out.append(NativeAPIClient.TextSpan(
                    type: "bibleRef",
                    text: payload.text ?? displayText(for: payload),
                    marks: nil,
                    bookId: payload.bookId,
                    chapter: payload.chapter,
                    verseStart: payload.verseStart,
                    verseEnd: payload.verseEnd,
                    href: nil
                ))
                return
            }
            if let payload = attrs[bibleRefKey] as? BibleRefPayload {
                out.append(NativeAPIClient.TextSpan(
                    type: "bibleRef",
                    text: payload.text ?? displayText(for: payload),
                    marks: nil,
                    bookId: payload.bookId,
                    chapter: payload.chapter,
                    verseStart: payload.verseStart,
                    verseEnd: payload.verseEnd,
                    href: nil
                ))
                return
            }
            // Zero-width pads around pills / empty placeholders
            if text == "\u{200B}" { return }
            // Display-only list markers must not enter NoteDocumentV1 spans.
            if attrs[listMarkerKey] as? Bool == true { return }
            if let href = attrs[linkKey] as? String {
                out.append(NativeAPIClient.TextSpan(
                    type: "link",
                    text: text,
                    marks: nil,
                    bookId: nil,
                    chapter: nil,
                    verseStart: nil,
                    verseEnd: nil,
                    href: href
                ))
                return
            }
            var marks: [String] = []
            if let font = attrs[.font] as? UIFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.traitBold) { marks.append("bold") }
                if traits.contains(.traitItalic) { marks.append("italic") }
            }
            if let underline = attrs[.underlineStyle] as? Int, underline != 0, attrs[bibleRefKey] == nil {
                marks.append("underline")
            }
            if let strike = attrs[.strikethroughStyle] as? Int, strike != 0 {
                marks.append("strikethrough")
            }
            out.append(NativeAPIClient.TextSpan(
                type: "text",
                text: text,
                marks: marks.isEmpty ? nil : marks,
                bookId: nil,
                chapter: nil,
                verseStart: nil,
                verseEnd: nil,
                href: nil
            ))
        }
        return mergeAdjacentText(out)
    }

    private static func mergeAdjacentText(_ spans: [NativeAPIClient.TextSpan]) -> [NativeAPIClient.TextSpan] {
        var out: [NativeAPIClient.TextSpan] = []
        for span in spans {
            if span.type == "text",
               let last = out.last,
               last.type == "text",
               last.marks == span.marks
            {
                var merged = last
                merged.text = (last.text ?? "") + (span.text ?? "")
                out[out.count - 1] = merged
            } else {
                out.append(span)
            }
        }
        return out
    }

    private struct ParagraphSlice {
        var string: String
        var attributed: NSAttributedString
        var attributes: [NSAttributedString.Key: Any]
    }

    private static func splitParagraphs(_ attributed: NSAttributedString) -> [ParagraphSlice] {
        let ns = attributed.string as NSString
        var lines: [ParagraphSlice] = []
        var start = 0
        while start <= ns.length {
            let remaining = NSRange(location: start, length: ns.length - start)
            let found = ns.rangeOfCharacter(from: .newlines, options: [], range: remaining)
            let end = found.location == NSNotFound ? ns.length : found.location
            let range = NSRange(location: start, length: end - start)
            let piece = attributed.attributedSubstring(from: range)
            var attrs: [NSAttributedString.Key: Any] = [:]
            if piece.length > 0 {
                attrs = piece.attributes(at: 0, effectiveRange: nil)
            } else if found.location != NSNotFound, found.location < attributed.length {
                // Empty paragraph before a newline — take attrs from the newline itself
                // (body "\n" carries speakerBodyKey; do not copy the previous header).
                attrs = attributed.attributes(at: found.location, effectiveRange: nil)
            } else if attributed.length > start {
                attrs = attributed.attributes(at: min(start, attributed.length - 1), effectiveRange: nil)
            }
            lines.append(ParagraphSlice(string: piece.string, attributed: piece, attributes: attrs))
            if found.location == NSNotFound { break }
            start = found.location + found.length
            if start >= ns.length, found.location + found.length == ns.length {
                // Trailing newline → extra empty paragraph (Apple Notes behavior).
                // Attributes come from the newline run (speaker body vs outside), not the prior line.
                let emptyAttrs = attributed.attributes(at: found.location, effectiveRange: nil)
                lines.append(ParagraphSlice(string: "", attributed: NSAttributedString(string: ""), attributes: emptyAttrs))
                break
            }
        }
        if lines.isEmpty {
            lines.append(ParagraphSlice(string: "", attributed: NSAttributedString(string: ""), attributes: [:]))
        }
        return lines
    }

    static func newId() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

private extension UIFont {
    func italic() -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(.traitItalic)) else {
            return self
        }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

// MARK: - Bible ref pill attachment

/// Bible reference chrome as a baked `NSTextAttachment` image.
///
/// Same TF222 / build-234 rule as `SpeakerHeaderAttachment`: never re-bake from ambient
/// `UITraitCollection.current` (system Dark + app Light stamped the wrong palette a few
/// seconds after open when `pushNote` rebuilt pills). Colors are hard RGB for an explicit
/// style; `attachmentBounds` / `image(forBounds:)` only return the cached image.
final class BibleRefPillAttachment: NSTextAttachment {
    let payload: NoteDocumentCodec.BibleRefPayload
    let label: String
    let kind: NoteDocumentCodec.BibleRefKind
    private(set) var renderedInterfaceStyle: UIUserInterfaceStyle = .unspecified

    init(payload: NoteDocumentCodec.BibleRefPayload, label: String, kind: NoteDocumentCodec.BibleRefKind) {
        self.payload = payload
        self.label = label
        self.kind = kind
        super.init(data: nil, ofType: nil)
        let seed = SpeakerHeaderAttachment.resolvedBakeStyle(preferred: .unspecified)
        refreshImage(traits: SpeakerHeaderAttachment.bakeTraits(style: seed))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func attachmentBounds(
        for textContainer: NSTextContainer?,
        proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint,
        characterIndex charIndex: Int
    ) -> CGRect {
        // Fixed-size pill — never consult ambient traits here (TF222 / build-234).
        if image == nil {
            let style = SpeakerHeaderAttachment.resolvedBakeStyle(preferred: renderedInterfaceStyle)
            refreshImage(traits: SpeakerHeaderAttachment.bakeTraits(style: style))
        }
        let size = image?.size ?? CGSize(width: 40, height: 18)
        return CGRect(x: 0, y: -4, width: size.width, height: size.height)
    }

    override func image(
        forBounds imageBounds: CGRect,
        textContainer: NSTextContainer?,
        characterIndex charIndex: Int
    ) -> UIImage? {
        image
    }

    /// Hard RGB for `style` — never `UITraitCollection.current` or dynamic accent during draw.
    static func palette(
        kind: NoteDocumentCodec.BibleRefKind,
        style: UIUserInterfaceStyle
    ) -> (bg: UIColor, fg: UIColor) {
        let dark = style == .dark
        switch kind {
        case .gospel:
            let accent = dark
                ? UIColor(red: 0.83, green: 0.65, blue: 0.45, alpha: 1)
                : UIColor(red: 0.69, green: 0.48, blue: 0.27, alpha: 1)
            return (accent, UIColor(white: 1, alpha: 1))
        case .nt:
            return dark
                ? (UIColor(red: 0.24, green: 0.29, blue: 0.36, alpha: 1), UIColor(red: 0.91, green: 0.93, blue: 0.96, alpha: 1))
                : (UIColor(red: 0.84, green: 0.88, blue: 0.93, alpha: 1), UIColor(red: 0.11, green: 0.16, blue: 0.23, alpha: 1))
        case .ot:
            return dark
                ? (UIColor(red: 0.29, green: 0.24, blue: 0.20, alpha: 1), UIColor(red: 0.95, green: 0.93, blue: 0.90, alpha: 1))
                : (UIColor(red: 0.92, green: 0.85, blue: 0.78, alpha: 1), UIColor(red: 0.23, green: 0.16, blue: 0.11, alpha: 1))
        }
    }

    func refreshImage(traits: UITraitCollection? = nil) {
        let resolvedTraits = traits ?? SpeakerHeaderAttachment.bakeTraits(
            style: SpeakerHeaderAttachment.resolvedBakeStyle(preferred: renderedInterfaceStyle)
        )
        let style = SpeakerHeaderAttachment.resolvedBakeStyle(preferred: resolvedTraits.userInterfaceStyle)
        let font = KCDesign.preferred(.footnote, weight: .semibold)
        let (bg, fg) = Self.palette(kind: kind, style: style)
        let text = NSAttributedString(string: label, attributes: [
            .font: font,
            .foregroundColor: fg,
        ])
        let textSize = text.size()
        let padX: CGFloat = 8
        let padY: CGFloat = 3
        let size = CGSize(width: ceil(textSize.width + padX * 2), height: ceil(textSize.height + padY * 2))
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = resolvedTraits.displayScale > 0 ? resolvedTraits.displayScale : UIScreen.main.scale
        format.preferredRange = .standard
        let bakeTraits = SpeakerHeaderAttachment.bakeTraits(style: style, scale: format.scale)
        var baked: UIImage!
        bakeTraits.performAsCurrent {
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            baked = renderer.image { _ in
                let rect = CGRect(origin: .zero, size: size)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: size.height / 2)
                bg.setFill()
                path.fill()
                let textRect = CGRect(
                    x: padX,
                    y: (size.height - textSize.height) / 2,
                    width: textSize.width,
                    height: textSize.height
                )
                text.draw(in: textRect)
            }
        }
        image = baked.withRenderingMode(.alwaysOriginal)
        bounds = CGRect(x: 0, y: font.descender - 2, width: size.width, height: size.height)
        renderedInterfaceStyle = style
    }

    /// Average luma of opaque pill pixels (0…1) — AppTests.
    func testing_averageLuminance() -> CGFloat? {
        guard let image else { return nil }
        let w = max(Int(image.size.width * image.scale), 4)
        let h = max(Int(image.size.height * image.scale), 4)
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        )
        guard let ctx = CGContext(
            data: &data,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ), let cg = image.cgImage
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum: CGFloat = 0
        var count: CGFloat = 0
        for i in stride(from: 0, to: data.count, by: 4) {
            let a = Int(data[i + 3])
            if a < 80 { continue }
            let inv = 255.0 / CGFloat(a)
            let r = min(1, CGFloat(data[i]) / 255 * inv)
            let g = min(1, CGFloat(data[i + 1]) / 255 * inv)
            let b = min(1, CGFloat(data[i + 2]) / 255 * inv)
            sum += 0.2126 * r + 0.7152 * g + 0.0722 * b
            count += 1
        }
        guard count > 0 else { return nil }
        return sum / count
    }
}

extension UIColor {
    /// Parse `#RRGGBB` speaker colors from the notebook API.
    convenience init?(kcHex: String) {
        var hex = kcHex.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xff) / 255
        let g = CGFloat((value >> 8) & 0xff) / 255
        let b = CGFloat(value & 0xff) / 255
        self.init(red: r, green: g, blue: b, alpha: 1)
    }
}
