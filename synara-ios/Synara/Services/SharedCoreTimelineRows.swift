import Foundation
import SynaraCore

/// P4-S16/S29 map of privacy-safe SharedCore timeline rows to product items.
///
/// Skips virtual separators/markers (day headers are derived from the shown
/// rows). Membership and state rows become system lines; poll / call /
/// other rows use the existing body text. Does not load media bytes or
/// invent mxc URLs. This is not iOS-on-engine and not P4 acceptance.
enum SharedCoreTimelineRows {
    static func items(
        from rows: [TimelineViewRowDto],
        visibleTailEventID: String? = nil,
        receiptTailEventID: String? = nil
    ) -> [TimelineItem] {
        withReceiptTail(
            rows.compactMap(item(from:)),
            visibleTailEventID: visibleTailEventID,
            receiptTailEventID: receiptTailEventID
        )
    }

    /// Pairs the painted tail row with Core's receipt frontier.
    static func withReceiptTail(
        _ items: [TimelineItem],
        visibleTailEventID: String?,
        receiptTailEventID: String?
    ) -> [TimelineItem] {
        var items = items
        if let index = items.lastIndex(where: { $0.serverEventID != nil }),
           items[index].serverEventID == visibleTailEventID {
            items[index].readReceiptEventID = receiptTailEventID
        }
        return items
    }

    /// Returns an authoritative product outcome only when the native owner has
    /// either projected a displayable row or proved backward pagination is
    /// exhausted. `nil` means the caller must continue through the owner's
    /// pagination route; it must never be presented as an empty room.
    static func authoritativeOutcome(
        from rows: [TimelineViewRowDto],
        paginationBackward: TimelinePageStateDto,
        visibleTailEventID: String? = nil,
        receiptTailEventID: String? = nil
    ) -> TimelineLoadOutcome? {
        authoritativeOutcome(
            items: items(from: rows, visibleTailEventID: visibleTailEventID,
                         receiptTailEventID: receiptTailEventID),
            paginationBackward: paginationBackward
        )
    }

    /// `authoritativeOutcome(from:)` for rows already converted.
    static func authoritativeOutcome(
        items: [TimelineItem],
        paginationBackward: TimelinePageStateDto
    ) -> TimelineLoadOutcome? {
        if items.isEmpty == false {
            return .loaded(items)
        }
        return paginationBackward == .exhausted ? .empty : nil
    }

    static func backwardPagination(from state: TimelinePageStateDto) -> TimelineBackwardPagination {
        switch state {
        case .available:
            return .available
        case .exhausted:
            return .exhausted
        case .loading, .unavailable:
            return .unknown
        }
    }

    static func item(from row: TimelineViewRowDto) -> TimelineItem? {
        guard let kind = displayKind(
            rowKind: row.kind,
            body: row.body,
            formattedBody: row.formattedBody,
            agentCardJSON: row.agentCardJson,
            messageType: row.messageType,
            mediaHandleId: row.mediaHandleId,
            mediaMimeType: row.mediaMimeType,
            mediaFilename: row.mediaFilename,
            mediaCaption: row.mediaCaption,
            mediaDurationMs: row.mediaDurationMs,
            mediaIsVoice: row.mediaIsVoice,
            mediaWaveform: row.mediaWaveform
        ) else {
            return nil
        }
        let eventID = row.eventId.isEmpty ? row.itemId : row.eventId
        let timestamp = Date(timeIntervalSince1970: TimeInterval(row.originServerTs) / 1000)
        var item = TimelineItem(
            id: row.itemId,
            eventID: eventID,
            senderID: row.sender,
            senderProfileDisplayName: row.senderName,
            senderAvatarURL: senderAvatarURL(row.senderAvatarUrl),
            timestamp: timestamp,
            kind: kind,
            replyToEventID: row.replyToEventId,
            threadRootEventID: row.threadRootEventId,
            replyPreview: replyPreview(from: row.replyPreview),
            threadSummary: threadSummary(from: row.threadSummary),
            poll: poll(from: row.poll),
            actionCapabilities: actionCapabilities(from: row.capabilities),
            forwardTransport: forwardTransport(row.forwardTransport),
            isEdited: row.edited,
            isAgentApproval: row.isAgentApproval,
            reactions: reactions(from: row.reactions),
            reactionOwnership: reactionOwnership(from: row.reactions),
            reactionSenders: reactionSenders(from: row.reactions),
            isEncrypted: row.kind == .encrypted
        )
        item.encryptionShield = encryptionShield(from: row.encryptionShield)
        item.systemNoticeCategory = systemNoticeCategory(rowKind: row.kind, body: row.body)
        item.transactionID = row.transactionId
        item.localEcho = TimelineLocalEchoState(
            coreState: row.localEchoState,
            cause: row.sendFailure,
            retryable: row.sendFailureRetryable
        )
        if row.eventId.isEmpty {
            // An SDK local echo: its id is the timeline item id, which receipt,
            // read-marker and tail code must never send as an event id.
            item.serverEventID = nil
        }
        if row.isAgentApproval {
            item.agentApprovalDecision = SynaraAgentApprovalCardDecision(
                coreDecision: row.agentApprovalDecision,
                decidedAtMilliseconds: row.agentApprovalDecidedAt
            )
        } else if let question = row.agentQuestion {
            item.agentQuestion = SynaraAgentQuestion(dto: question)
        }
        return item
    }

    static func encryptionShield(
        from dto: TimelineViewEncryptionShieldDto?
    ) -> TimelineEncryptionShield? {
        guard let dto else { return nil }
        return TimelineEncryptionShield(tone: dto.tone, code: dto.code)
    }

    /// Timeline avatars are metadata-only Matrix content URIs. Reject every
    /// other scheme at the Swift boundary before it can reach the media owner.
    static func senderAvatarURL(_ rawValue: String?) -> URL? {
        guard let rawValue,
              rawValue.hasPrefix("mxc://"),
              let url = URL(string: rawValue),
              url.scheme == "mxc",
              url.host?.isEmpty == false,
              url.pathComponents.count > 1
        else {
            return nil
        }
        return url
    }

    static func displayKind(
        rowKind: TimelineRowKindDto,
        body: String,
        formattedBody: String?,
        agentCardJSON: String? = nil,
        messageType: String? = nil,
        mediaHandleId: String? = nil,
        mediaMimeType: String? = nil,
        mediaFilename: String? = nil,
        mediaCaption: String? = nil,
        mediaDurationMs: UInt64? = nil,
        mediaIsVoice: Bool? = nil,
        mediaWaveform: [UInt16]? = nil
    ) -> TimelineItem.Kind? {
        if let agentCard = SynaraAgentCardPayloadParser.parse(payloadJSON: agentCardJSON) {
            return .agentCard(agentCard)
        }
        if let media = mediaPlaceholder(
            rowKind: rowKind,
            messageType: messageType,
            mediaHandleId: mediaHandleId,
            mediaMimeType: mediaMimeType,
            mediaFilename: mediaFilename,
            mediaCaption: mediaCaption,
            formattedCaption: formattedBody,
            mediaDurationMs: mediaDurationMs,
            mediaIsVoice: mediaIsVoice,
            mediaWaveform: mediaWaveform
        ) {
            return .mediaPlaceholder(media)
        }
        switch rowKind {
        case .dateSeparator, .readMarker, .unreadMarker, .timelineStart, .pagination:
            return nil
        case .redacted:
            return .redacted
        case .encrypted:
            return .encryptedPlaceholder
        case .message:
            if let html = formattedBody, html.isEmpty == false {
                return .formattedText(body: body, html: html)
            }
            return .text(body)
        case .call:
            if body == "notification" {
                return .text(String(localized: "Incoming call"))
            }
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty == false {
                return .text(trimmed)
            }
            return .unknown(type: rowKind.wireLabel)
        case .membership, .state:
            // Room changes read as compact system lines, never as a message
            // from their sender.
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .systemNotice(trimmed)
        case .poll, .other, .sticker:
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty == false {
                return .text(trimmed)
            }
            return .unknown(type: rowKind.wireLabel)
        }
    }

    /// Classifies Core's `.membership` rows as `.membership` and Core's
    /// `.state` rows produced by `TimelineItemContent::ProfileChange`
    /// (`profile_change_summary`) as `.profile`, leaving room state lines
    /// (`Room avatar updated`, room name/topic, encryption, etc.) as `.state`.
    static func systemNoticeCategory(
        rowKind: TimelineRowKindDto,
        body: String
    ) -> TimelineItem.SystemNoticeCategory {
        if rowKind == .membership {
            return .membership
        }
        guard rowKind == .state else { return .state }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(" is now ")
            || trimmed.hasSuffix(" updated their profile")
            || trimmed.hasSuffix(" set a display name")
            || trimmed.hasSuffix(" cleared their display name")
            || trimmed.hasSuffix(" updated their display name")
            || trimmed.hasSuffix(" updated their avatar")
            || trimmed.hasPrefix("Profile updated for ")
        {
            return .profile
        }
        return .state
    }

    static func reactions(from rows: [TimelineViewReactionDto]) -> [String: Int] {
        reactionCounts(rows.map { ($0.key, $0.count) })
    }

    /// Reaction key to the user ids that sent it, in Core's order. Keys with
    /// no named sender are left out; a repeated sender is listed once.
    static func reactionSenders(from rows: [TimelineViewReactionDto]) -> [String: [String]] {
        var senders: [String: [String]] = [:]
        for row in rows where row.key.isEmpty == false {
            var seen = Set<String>()
            let userIDs = row.senders.map(\.userId).filter { $0.isEmpty == false && seen.insert($0).inserted }
            if userIDs.isEmpty == false {
                senders[row.key] = userIDs
            }
        }
        return senders
    }

    static func reactionOwnership(from rows: [TimelineViewReactionDto]) -> TimelineReactionOwnership {
        guard rows.allSatisfy({ $0.own != nil }) else {
            return .unknown
        }
        return .known(Set(rows.compactMap { $0.own == true ? $0.key : nil }))
    }

    static func replyPreview(from dto: TimelineViewReplyPreviewDto?) -> TimelineReplyPreview? {
        guard let dto else { return nil }
        return TimelineReplyPreview(
            eventID: dto.eventId,
            senderID: dto.senderId,
            senderName: dto.senderName,
            snippet: TimelineReplyPreview.truncatedSnippet(dto.body)
        )
    }

    static func threadSummary(from dto: TimelineViewThreadSummaryDto?) -> TimelineThreadSummary? {
        guard let dto else { return nil }
        return TimelineThreadSummary(
            rootEventID: dto.rootEventId,
            replyCount: Int(dto.replyCount),
            latestEventID: dto.latestEventId
        )
    }

    static func poll(from dto: TimelineViewPollDto?) -> TimelinePollPresentation? {
        guard let dto else { return nil }
        return TimelinePollPresentation(
            question: dto.question,
            isClosed: dto.closed,
            maximumSelections: Int(dto.maxSelections),
            answers: dto.answers.map {
                TimelinePollAnswer(
                    id: $0.id,
                    text: $0.text,
                    voteCount: Int($0.voteCount),
                    isOwn: $0.own
                )
            }
        )
    }

    static func actionCapabilities(
        from dto: TimelineViewRowCapabilitiesDto?
    ) -> TimelineRowActionCapabilities? {
        guard let dto else { return nil }
        return TimelineRowActionCapabilities(
            canReact: dto.react,
            canReply: dto.reply,
            canEdit: dto.edit,
            canRedact: dto.redact,
            canReport: dto.report,
            canPin: dto.pin,
            canForward: dto.forward,
            canVote: dto.vote,
            canDeclineCall: dto.declineCall
        )
    }

    static func forwardTransport(_ coreValue: String?) -> TimelineForwardTransport {
        switch coreValue {
        case "text": .text
        case "media": .media
        default: .unavailable
        }
    }

    static func reactionCounts(_ rows: [(key: String, count: UInt32)]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for row in rows where row.key.isEmpty == false {
            counts[row.key] = Int(row.count)
        }
        return counts
    }

    static func mediaPlaceholder(
        rowKind: TimelineRowKindDto,
        messageType: String?,
        mediaHandleId: String?,
        mediaMimeType: String?,
        mediaFilename: String?,
        mediaCaption: String?,
        formattedCaption: String?,
        mediaDurationMs: UInt64? = nil,
        mediaIsVoice: Bool? = nil,
        mediaWaveform: [UInt16]? = nil
    ) -> MediaResource? {
        guard let handle = mediaHandleId?.trimmingCharacters(in: .whitespacesAndNewlines),
              handle.isEmpty == false,
              let url = URL(string: "synara-timeline-media://\(handle)") else {
            return nil
        }
        let filename = mediaFilename?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let caption = mediaCaption?.trimmingCharacters(in: .whitespacesAndNewlines)
        return MediaResource(
            id: handle,
            filename: filename.isEmpty ? (messageType ?? rowKind.wireLabel) : filename,
            caption: caption?.isEmpty == false ? caption : nil,
            formattedCaption: formattedCaption,
            authenticatedURL: url,
            requiresAuthentication: true,
            isEncrypted: false,
            mimeType: mediaMimeType,
            durationMilliseconds: mediaDurationMs,
            isVoiceMessage: mediaIsVoice ?? false,
            waveform: mediaWaveform
        )
    }
}

extension TimelineRowKindDto {
    /// Core's stable wire label, for placeholder text and filename fallbacks.
    var wireLabel: String {
        switch self {
        case .message: return "message"
        case .sticker: return "sticker"
        case .poll: return "poll"
        case .membership: return "membership"
        case .state: return "state"
        case .call: return "call"
        case .redacted: return "redacted"
        case .encrypted: return "encrypted"
        case .other: return "other"
        case .dateSeparator: return "date_separator"
        case .readMarker: return "read_marker"
        case .unreadMarker: return "unread_marker"
        case .timelineStart: return "timeline_start"
        case .pagination: return "pagination"
        }
    }
}

/// Converted rows of one native stream, reused while Core's row is unchanged.
///
/// Each refresh receives the stream's whole window, but an update usually
/// changes a few rows. Converting only new or changed rows keeps a refresh
/// from re-parsing every agent card and formatted body in the window.
struct SharedCoreTimelineRowCache {
    private var entries: [String: (row: TimelineViewRowDto, item: TimelineItem?)] = [:]
    /// Rows converted (not reused) so far.
    private(set) var conversionCount = 0

    mutating func items(
        from rows: [TimelineViewRowDto],
        visibleTailEventID: String? = nil,
        receiptTailEventID: String? = nil
    ) -> [TimelineItem] {
        var next: [String: (row: TimelineViewRowDto, item: TimelineItem?)] = [:]
        next.reserveCapacity(rows.count)
        var items: [TimelineItem] = []
        items.reserveCapacity(rows.count)
        for row in rows {
            let item: TimelineItem?
            if let cached = entries[row.itemId], cached.row == row {
                item = cached.item
            } else {
                item = SharedCoreTimelineRows.item(from: row)
                conversionCount += 1
            }
            next[row.itemId] = (row, item)
            if let item {
                items.append(item)
            }
        }
        entries = next
        return SharedCoreTimelineRows.withReceiptTail(
            items,
            visibleTailEventID: visibleTailEventID,
            receiptTailEventID: receiptTailEventID
        )
    }
}
