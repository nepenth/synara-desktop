import Foundation
import SynaraCore

enum SynaraAgentCardActionError: Error, Equatable {
    case unsupportedKind(String)
    case missingPayload
    case unsafeURL
    case encodingFailure
}

enum SynaraAgentCardActionExecution: Equatable {
    case openURL(URL)
    case copyText(String)
    case submitApproval(SynaraAgentApprovalDecision)
}

enum SynaraAgentApprovalDecision: String, Codable, Equatable {
    case approve
    case reject
}

enum SynaraAgentApprovalError: LocalizedError, Equatable {
    case signedOut
    case unsupportedAction
    case failed

    var errorDescription: String? {
        switch self {
        case .signedOut:
            return String(localized: "Sign in to submit this agent action.")
        case .unsupportedAction:
            return String(localized: "This agent action cannot be submitted.")
        case .failed:
            return String(localized: "Agent action could not be submitted. Try again.")
        }
    }
}

enum SynaraAgentApprovalNotificationActionID: String, Equatable {
    case review = "agent-approval.review"
    case approveOnce = "agent-approval.approve-once"
    case approveSession = "agent-approval.approve-session"
    case approveAlways = "agent-approval.approve-always"
    case deny = "agent-approval.deny"

    var reactionKey: String? {
        switch self {
        case .review:
            return nil
        case .approveOnce:
            return "✅"
        case .approveSession:
            return "🌀"
        case .approveAlways:
            return "♾️"
        case .deny:
            return "❌"
        }
    }
}

enum SynaraAgentApprovalPromptReaction: String, CaseIterable, Equatable, Identifiable {
    case approveOnce
    case approveSession
    case approveAlways
    case deny

    var id: String { rawValue }

    var reactionKey: String {
        switch self {
        case .approveOnce:
            return "✅"
        case .approveSession:
            return "🌀"
        case .approveAlways:
            return "♾️"
        case .deny:
            return "❌"
        }
    }

    var actionIdentifier: String {
        switch self {
        case .approveOnce:
            return SynaraAgentApprovalNotificationActionID.approveOnce.rawValue
        case .approveSession:
            return SynaraAgentApprovalNotificationActionID.approveSession.rawValue
        case .approveAlways:
            return SynaraAgentApprovalNotificationActionID.approveAlways.rawValue
        case .deny:
            return SynaraAgentApprovalNotificationActionID.deny.rawValue
        }
    }

    var title: String {
        switch self {
        case .approveOnce:
            return String(localized: "Approve once")
        case .approveSession:
            return String(localized: "Session")
        case .approveAlways:
            return String(localized: "Always")
        case .deny:
            return String(localized: "Deny")
        }
    }

    var accessibilityIdentifierSuffix: String {
        switch self {
        case .approveOnce:
            return "approveOnce"
        case .approveSession:
            return "approveSession"
        case .approveAlways:
            return "approveAlways"
        case .deny:
            return "deny"
        }
    }
}

/// Core-projected decision this account already made on an approval prompt
/// (its own terminal reaction). The card shows it instead of the buttons.
struct SynaraAgentApprovalCardDecision: Equatable {
    let reaction: SynaraAgentApprovalPromptReaction
    let decidedAt: Date?

    /// Maps the closed Core strings `approve_once`, `approve_session`, `approve_always`, `deny`.
    init?(coreDecision: String?, decidedAtMilliseconds: UInt64?) {
        switch coreDecision {
        case "approve_once":
            reaction = .approveOnce
        case "approve_session":
            reaction = .approveSession
        case "approve_always":
            reaction = .approveAlways
        case "deny":
            reaction = .deny
        default:
            return nil
        }
        decidedAt = decidedAtMilliseconds.flatMap { milliseconds in
            milliseconds > 0 ? Date(timeIntervalSince1970: TimeInterval(milliseconds) / 1000) : nil
        }
    }

    var title: String {
        switch reaction {
        case .approveOnce:
            return String(localized: "Approved once")
        case .approveSession:
            return String(localized: "Approved for session")
        case .approveAlways:
            return String(localized: "Approved always")
        case .deny:
            return String(localized: "Denied")
        }
    }

    func detail(timeStyle: (Date) -> String = SynaraAgentApprovalCardDecision.defaultTime) -> String {
        guard let decidedAt else {
            return String(localized: "Your decision was sent.")
        }
        return String(localized: "You decided at \(timeStyle(decidedAt)).")
    }

    static func defaultTime(_ date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? SynaraTimeFormatting.clockTime(date)
            : SynaraTimeFormatting.dateTime(date)
    }
}

struct SynaraAgentApprovalPrompt: Equatable {
    let title: String
    let body: String
    let command: String?
    let commandPreview: String?
    /// Bounded original source body for operator context.
    let sourceContext: String?
    let replyInstructions: String?
    let ttlMilliseconds: UInt64
    let offeredReactions: [SynaraAgentApprovalPromptReaction]

    init(
        title: String,
        body: String,
        command: String?,
        commandPreview: String?,
        sourceContext: String? = nil,
        replyInstructions: String? = nil,
        ttlMilliseconds: UInt64 = 300_000,
        offeredReactions: [SynaraAgentApprovalPromptReaction] = [.approveOnce, .approveAlways, .deny]
    ) {
        self.title = title
        self.body = body
        self.command = command
        self.commandPreview = commandPreview
        self.sourceContext = sourceContext
        self.replyInstructions = replyInstructions
        self.ttlMilliseconds = ttlMilliseconds
        self.offeredReactions = offeredReactions
    }
}

enum SynaraAgentApprovalPromptDetector {
    static func detect(in item: TimelineItem) -> SynaraAgentApprovalPrompt? {
        switch item.kind {
        case .text(let body):
            return detect(body: body)
        case .formattedText(let body, let html):
            let markdown = MatrixHTMLRenderer.sanitizedMarkdown(body: body, html: html)
            return mapExtracted(
                SynaraCore.extractAgentApprovalPrompt(candidates: [body, markdown])
            )
        default:
            return nil
        }
    }

    static func detect(body: String) -> SynaraAgentApprovalPrompt? {
        mapExtracted(SynaraCore.extractAgentApprovalPrompt(candidates: [body]))
    }

    private static func mapExtracted(
        _ extracted: AgentApprovalPromptExtractDto?
    ) -> SynaraAgentApprovalPrompt? {
        guard let extracted else {
            return nil
        }
        let offered = extracted.offeredActions.compactMap { actionID in
            SynaraAgentApprovalPromptReaction.allCases.first { $0.actionIdentifier == actionID }
        }
        return SynaraAgentApprovalPrompt(
            title: extracted.title,
            body: extracted.reason ?? "An agent request is waiting for approval.",
            command: extracted.command,
            commandPreview: extracted.commandPreview,
            sourceContext: extracted.sourceContext,
            replyInstructions: extracted.replyInstructions,
            ttlMilliseconds: extracted.ttlMs,
            offeredReactions: offered.isEmpty ? [.approveOnce, .approveAlways, .deny] : offered
        )
    }
}

struct SynaraAgentApprovalRequest: Equatable {
    let roomID: String
    let sourceEventID: String?
    let action: SynaraAgentCardAction
    let decision: SynaraAgentApprovalDecision
}

struct SynaraAgentApprovalPromptDecisionRequest: Equatable {
    let roomID: String
    let sourceEventID: String
    let actionIdentifier: String
}

enum SynaraAgentApprovalPromptDecisionOutcome: Equatable {
    case applied
    case alreadyDecided
}

protocol AgentApprovalServicing {
    var supportsPendingApprovalInbox: Bool { get }
    func submit(_ request: SynaraAgentApprovalRequest) async throws
    func pendingApprovalCount() async -> Int
}

protocol AgentApprovalDecisionServicing {
    func submitDecision(
        _ request: SynaraAgentApprovalPromptDecisionRequest
    ) async throws -> SynaraAgentApprovalPromptDecisionOutcome
}

extension AgentApprovalServicing {
    var supportsPendingApprovalInbox: Bool { false }

    func pendingApprovalCount() async -> Int { 0 }
}

struct SynaraAgentCardActionResolver {
    static let renderableKinds: Set<String> = SynaraAgentCardActionKind.renderableKinds

    static func shouldRender(_ action: SynaraAgentCardAction) -> Bool {
        guard let normalizedKind = SynaraAgentCardActionKind.resolved(from: action.kind) else {
            return action.kind == nil
        }

        return renderableKinds.contains(normalizedKind)
    }

    static func plan(for action: SynaraAgentCardAction) -> Result<SynaraAgentCardActionExecution, SynaraAgentCardActionError> {
        let kind = SynaraAgentCardActionKind.resolved(from: action.kind)
        let actionPayload: Result<SynaraAgentCardActionExecution, SynaraAgentCardActionError>

        switch kind {
        case SynaraAgentCardActionKind.open.rawValue,
             SynaraAgentCardActionKind.openURL.rawValue:
            guard let url = action.url.flatMap(URL.init) else {
                return .failure(.missingPayload)
            }
            guard SynaraContractURLPolicy.isSafeHTTPS(url.absoluteString) else {
                return .failure(.unsafeURL)
            }
            actionPayload = .success(.openURL(url))
        case SynaraAgentCardActionKind.copy.rawValue,
             SynaraAgentCardActionKind.prompt.rawValue,
             SynaraAgentCardActionKind.continueAction.rawValue,
             SynaraAgentCardActionKind.run.rawValue,
             SynaraAgentCardActionKind.agent.rawValue,
             SynaraAgentCardActionKind.export.rawValue:
            guard let prompt = action.prompt else {
                return .failure(.missingPayload)
            }
            actionPayload = .success(.copyText(prompt))
        case SynaraAgentCardActionKind.copyPrompt.rawValue:
            guard let prompt = action.prompt else {
                return .failure(.missingPayload)
            }
            actionPayload = .success(.copyText(prompt))
        case SynaraAgentCardActionKind.copyMarkdown.rawValue:
            guard let markdown = action.markdown else {
                return .failure(.missingPayload)
            }
            actionPayload = .success(.copyText(markdown))
        case SynaraAgentCardActionKind.copyJSON.rawValue:
            guard let json = encodeForClipboard(action) else {
                return .failure(.encodingFailure)
            }
            actionPayload = .success(.copyText(json))
        case SynaraAgentCardActionKind.approve.rawValue,
             SynaraAgentCardActionKind.reject.rawValue:
            let decision: SynaraAgentApprovalDecision = kind == SynaraAgentCardActionKind.approve.rawValue ? .approve : .reject
            actionPayload = .success(.submitApproval(decision))
        case nil where action.kind != nil:
            actionPayload = .failure(.unsupportedKind(action.kind ?? "unknown"))
        case nil:
            if let prompt = action.prompt {
                actionPayload = .success(.copyText(prompt))
            } else if let markdown = action.markdown {
                actionPayload = .success(.copyText(markdown))
            } else if let url = action.url.flatMap(URL.init), SynaraContractURLPolicy.isSafeHTTPS(url.absoluteString) {
                actionPayload = .success(.openURL(url))
            } else if let urlString = action.url, SynaraContractURLPolicy.isSafeHTTPS(urlString) {
                actionPayload = .failure(.unsupportedKind("unsupported no-payload action"))
            } else if action.url != nil {
                actionPayload = .failure(.unsafeURL)
            } else {
                actionPayload = .failure(.missingPayload)
            }
        case .some(let unsupported):
            actionPayload = .failure(.unsupportedKind(unsupported))
        }

        return actionPayload
    }

    private static func encodeForClipboard(_ action: SynaraAgentCardAction) -> String? {
        guard let data = try? JSONEncoder().encode(action) else {
            return nil
        }

        return String(data: data, encoding: .utf8)
    }
}

final class MockAgentApprovalService: AgentApprovalServicing {
    private(set) var submitted: [SynaraAgentApprovalRequest] = []
    var error: SynaraAgentApprovalError?
    var pendingCount = 0
    var supportsPendingApprovalInbox = false

    init(
        error: SynaraAgentApprovalError? = nil,
        pendingCount: Int = 0,
        supportsPendingApprovalInbox: Bool = false
    ) {
        self.error = error
        self.pendingCount = pendingCount
        self.supportsPendingApprovalInbox = supportsPendingApprovalInbox
    }

    func pendingApprovalCount() async -> Int {
        pendingCount
    }

    func submit(_ request: SynaraAgentApprovalRequest) async throws {
        if let error {
            throw error
        }
        submitted.append(request)
    }
}

final class MockAgentApprovalDecisionService: AgentApprovalDecisionServicing {
    private(set) var submitted: [SynaraAgentApprovalPromptDecisionRequest] = []
    var error: SynaraAgentApprovalError?
    var outcome: SynaraAgentApprovalPromptDecisionOutcome

    init(
        error: SynaraAgentApprovalError? = nil,
        outcome: SynaraAgentApprovalPromptDecisionOutcome = .applied
    ) {
        self.error = error
        self.outcome = outcome
    }

    func submitDecision(
        _ request: SynaraAgentApprovalPromptDecisionRequest
    ) async throws -> SynaraAgentApprovalPromptDecisionOutcome {
        if let error {
            throw error
        }
        submitted.append(request)
        return outcome
    }
}
