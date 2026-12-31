const MAX_AGENT_APPROVAL_COMMAND_CHARS = 180;
const MAX_AGENT_APPROVAL_COMMAND_BODY_CHARS = 8_000;
/** Bounded original prompt body shown in approval cards for operator context. */
const MAX_AGENT_APPROVAL_SOURCE_CONTEXT_CHARS = 4_000;
const MAX_AGENT_APPROVAL_REPLY_INSTRUCTIONS_CHARS = 600;

export const AGENT_APPROVAL_TTL_MS = 5 * 60 * 1000;
export const AGENT_APPROVAL_MIN_TTL_MS = 5_000;
export const AGENT_APPROVAL_MAX_TTL_MS = 24 * 60 * 60 * 1000;

export const AGENT_APPROVAL_REACTION_APPROVE_ONCE = '✅';
export const AGENT_APPROVAL_REACTION_APPROVE_SESSION = '🌀';
export const AGENT_APPROVAL_REACTION_APPROVE_ALWAYS = '♾️';
export const AGENT_APPROVAL_REACTION_DENY = '❌';
export const AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE = 'agent-approval.approve-once';
export const AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION = 'agent-approval.approve-session';
export const AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS = 'agent-approval.approve-always';
export const AGENT_APPROVAL_NOTIFICATION_ACTION_DENY = 'agent-approval.deny';
export const AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW = 'agent-approval.review';
export const AGENT_APPROVAL_NOTIFICATION_KIND = 'agent-approval';

export const AGENT_APPROVAL_NATIVE_ACTION_DEDUP_STORAGE_KEY =
  'synara.agent-approval.native-action-dedupe.completed-v2';

export const AGENT_APPROVAL_REACTION_KEYS = [
  AGENT_APPROVAL_REACTION_APPROVE_ONCE,
  AGENT_APPROVAL_REACTION_APPROVE_SESSION,
  AGENT_APPROVAL_REACTION_APPROVE_ALWAYS,
  AGENT_APPROVAL_REACTION_DENY,
] as const;

export type AgentApprovalOwnDecision = {
  decision: 'approve_once' | 'approve_session' | 'approve_always' | 'deny';
  /** Epoch milliseconds of this account's terminal reaction, when known. */
  decidedAt?: number;
};

const AGENT_APPROVAL_DECISION_LABELS: Record<AgentApprovalOwnDecision['decision'], string> = {
  approve_once: 'Approved once',
  approve_session: 'Approved for session',
  approve_always: 'Approved always',
  deny: 'Denied',
};

/** Decided-state line for a Core-projected decision, e.g. "Approved once at 3:48 PM." */
export function describeAgentApprovalDecision(
  decision: AgentApprovalOwnDecision,
  formatTime: (ms: number) => string = (ms) =>
    new Date(ms).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })
): string {
  const label = AGENT_APPROVAL_DECISION_LABELS[decision.decision];
  return decision.decidedAt ? `${label} at ${formatTime(decision.decidedAt)}.` : `${label}.`;
}

export type AgentApprovalNotificationActionId =
  | typeof AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW
  | typeof AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE
  | typeof AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION
  | typeof AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS
  | typeof AGENT_APPROVAL_NOTIFICATION_ACTION_DENY;

export const AGENT_APPROVAL_NOTIFICATION_ACTIONS: {
  id: AgentApprovalNotificationActionId;
  label: string;
}[] = [
  {
    id: AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW,
    label: 'Review',
  },
  {
    id: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
    label: 'Approve once',
  },
  {
    id: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION,
    label: 'Approve session',
  },
  {
    id: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS,
    label: 'Approve always',
  },
  {
    id: AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
    label: 'Deny',
  },
];

/**
 * Actions exposed on native OS notifications. Approve-always and approve-session
 * are intentionally excluded so background OS notification buttons stay minimal.
 */
export const AGENT_APPROVAL_NATIVE_NOTIFICATION_ACTIONS: {
  id: AgentApprovalNotificationActionId;
  label: string;
}[] = [
  AGENT_APPROVAL_NOTIFICATION_ACTIONS.find(
    (action) => action.id === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE
  )!,
  AGENT_APPROVAL_NOTIFICATION_ACTIONS.find(
    (action) => action.id === AGENT_APPROVAL_NOTIFICATION_ACTION_DENY
  )!,
  AGENT_APPROVAL_NOTIFICATION_ACTIONS.find(
    (action) => action.id === AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW
  )!,
];

export const getAgentApprovalReactionForNotificationAction = (
  actionId: string
): string | undefined => {
  if (actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE) {
    return AGENT_APPROVAL_REACTION_APPROVE_ONCE;
  }
  if (actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION) {
    return AGENT_APPROVAL_REACTION_APPROVE_SESSION;
  }
  if (actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS) {
    return AGENT_APPROVAL_REACTION_APPROVE_ALWAYS;
  }
  if (actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_DENY) {
    return AGENT_APPROVAL_REACTION_DENY;
  }
  return undefined;
};

export const isKnownAgentApprovalNotificationActionId = (
  actionId: string
): actionId is AgentApprovalNotificationActionId =>
  actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW ||
  actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE ||
  actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION ||
  actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS ||
  actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_DENY;

export type AgentApprovalNativeActionPlan =
  | {
      type: 'send-reaction';
      roomId: string;
      eventId: string;
      actionId: AgentApprovalNotificationActionId;
      reaction: string;
      dedupeKey: string;
    }
  | {
      type: 'open-room';
      roomId: string;
      eventId: string;
      reason: string;
    }
  | {
      type: 'reject';
      reason: string;
    };

export type AgentApprovalNativeActionContext = {
  kind?: string;
  roomId?: string;
  eventId?: string;
};

export type PlanAgentApprovalNativeActionInput = {
  actionId: string;
  context?: AgentApprovalNativeActionContext;
  /** True when this client already recorded a successful native action for this target. */
  alreadyActed?: boolean;
  /** True when the current user already has a local approval reaction on the event. */
  alreadyReactedLocally?: boolean;
  /** Core validation result, when available; never inferred from renderer prompt syntax. */
  isApprovalPrompt?: boolean;
  /** When true, the event was resolved (timeline or fetch). Required before send-reaction. */
  eventResolved?: boolean;
};

export const buildAgentApprovalNativeActionDedupeKey = (roomId: string, eventId: string): string =>
  `${roomId}\u0000${eventId}`;

const isNonEmptyId = (value: string | undefined): value is string =>
  typeof value === 'string' && value.trim().length > 0;

/**
 * Presentation planner for OS notification actions.
 * Core independently resolves and validates the Matrix event before any reaction.
 */
export const planAgentApprovalNativeNotificationAction = (
  input: PlanAgentApprovalNativeActionInput
): AgentApprovalNativeActionPlan => {
  const actionId = input.actionId?.trim() ?? '';
  const kind = input.context?.kind?.trim().toLowerCase() ?? '';
  const roomId = input.context?.roomId?.trim() ?? '';
  const eventId = input.context?.eventId?.trim() ?? '';
  if (kind !== AGENT_APPROVAL_NOTIFICATION_KIND) return { type: 'reject', reason: 'invalid-kind' };
  if (!isNonEmptyId(roomId) || !isNonEmptyId(eventId))
    return { type: 'reject', reason: 'missing-room-or-event-id' };
  if (!isKnownAgentApprovalNotificationActionId(actionId))
    return { type: 'reject', reason: 'unknown-action-id' };
  if (actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_REVIEW)
    return { type: 'open-room', roomId, eventId, reason: 'review-requested' };

  if (input.alreadyActed) {
    return { type: 'reject', reason: 'already-acted' };
  }
  if (input.alreadyReactedLocally) {
    return { type: 'reject', reason: 'already-reacted' };
  }

  // Session and permanent approvals must not fire from background OS notification actions.
  if (actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION) {
    return {
      type: 'open-room',
      roomId,
      eventId,
      reason: 'approve-session-requires-in-app-action',
    };
  }
  if (actionId === AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS) {
    return {
      type: 'open-room',
      roomId,
      eventId,
      reason: 'approve-always-requires-in-app-confirmation',
    };
  }

  if (input.eventResolved === false) {
    return { type: 'reject', reason: 'event-unresolved' };
  }
  if (input.isApprovalPrompt === false) {
    return { type: 'reject', reason: 'not-approval-prompt' };
  }

  const reaction = getAgentApprovalReactionForNotificationAction(actionId);
  if (!reaction) {
    return { type: 'reject', reason: 'unknown-action-id' };
  }

  // Before event validation completes, callers should not send. When validation fields are
  // omitted (unit tests of early gates), still return a provisional send plan only if the
  // caller explicitly marked the event resolved and prompt-valid, or left them undefined
  // after passing the early gates for a non-always action that still requires validation.
  if (input.eventResolved !== true || input.isApprovalPrompt !== true) {
    return { type: 'reject', reason: 'event-not-validated' };
  }

  return {
    type: 'send-reaction',
    roomId,
    eventId,
    actionId,
    reaction,
    dedupeKey: buildAgentApprovalNativeActionDedupeKey(roomId, eventId),
  };
};

export type AgentApprovalNativeActionDedupeStore = {
  has: (key: string) => boolean;
  add: (key: string) => void;
  remove: (key: string) => void;
};

const dedupeStorageKey = (accountScope: string): string =>
  `${AGENT_APPROVAL_NATIVE_ACTION_DEDUP_STORAGE_KEY}.${encodeURIComponent(accountScope)}`;

const readDedupeKeysFromStorage = (storage: Storage, accountScope: string): Set<string> => {
  try {
    const raw = storage.getItem(dedupeStorageKey(accountScope));
    if (!raw) return new Set();
    const parsed = JSON.parse(raw) as unknown;
    if (!Array.isArray(parsed)) return new Set();
    return new Set(parsed.filter((value): value is string => typeof value === 'string'));
  } catch {
    return new Set();
  }
};

const writeDedupeKeysToStorage = (
  storage: Storage,
  accountScope: string,
  keys: Set<string>
): void => {
  try {
    // Bound growth: keep the most recently recorded actions only.
    const values = Array.from(keys).slice(-200);
    storage.setItem(dedupeStorageKey(accountScope), JSON.stringify(values));
  } catch {
    // Storage may be unavailable (private mode, quota); in-memory set still helps in-session.
  }
};

/**
 * Bounded storage-backed dedupe so a successful native approval is not
 * contradicted after the desktop process or renderer restarts.
 */
export const createAgentApprovalNativeActionDedupeStore = (
  storage?: Storage | null,
  accountScope = 'unknown-account',
  memory: Set<string> = new Set()
): AgentApprovalNativeActionDedupeStore => {
  if (storage) {
    for (const key of readDedupeKeysFromStorage(storage, accountScope)) {
      memory.add(key);
    }
  }

  return {
    has: (key) => memory.has(key),
    add: (key) => {
      memory.add(key);
      if (storage) writeDedupeKeysToStorage(storage, accountScope, memory);
    },
    remove: (key) => {
      memory.delete(key);
      if (storage) writeDedupeKeysToStorage(storage, accountScope, memory);
    },
  };
};

export const hasLocalAgentApprovalReactionFromSenders = (
  reactionSendersByKey: Iterable<[string, Iterable<string>]> | undefined,
  userId: string | undefined
): boolean => {
  if (!reactionSendersByKey || !userId) return false;
  for (const [key, senders] of reactionSendersByKey) {
    if (!(AGENT_APPROVAL_REACTION_KEYS as readonly string[]).includes(key)) continue;
    for (const sender of senders) {
      if (sender === userId) return true;
    }
  }
  return false;
};

export type AgentApprovalPrompt = {
  title: string;
  /** Prominent short reason summary (from `Reason:` / `Why it was flagged:` when present). */
  body: string;
  command?: string;
  commandPreview?: string;
  /**
   * Bounded normalized original source body so operators can review the full
   * approval prompt (heading, command, reason, reply/reaction instructions).
   */
  sourceContext?: string;
  /** Reply / reaction instruction section when present in the source body. */
  replyInstructions?: string;
  /** Advertised expiry window parsed from the Hermes deadline line (default 5m). */
  ttlMs: number;
  /** Actions actually offered by this prompt card. */
  offeredActions: AgentApprovalNotificationActionId[];
};

const COMMAND_FENCE_RE = /```(?:[a-z0-9_-]+)?\s*\n([\s\S]*?)```/i;
/**
 * Hermes-style Code/Copy labeled blocks. Capture runs until Reason/Reply so
 * multi-line commands (including heredocs) are preserved intact.
 */
const CODE_BLOCK_LABEL_RE =
  /\bCode\b(?:\s|\n)+(?:Copy\b(?:\s|\n)+)?([\s\S]*?)(?=\n+(?:Reason|Why it was flagged):|\n+Reply\s+[!/](?:approve|deny)\b|$)/i;
const REPLY_INSTRUCTIONS_RE = /(Reply\s+[!/](?:approve|deny)\b[\s\S]*?)(?=\n{3,}|$)/i;
const REASON_LINE_RE = /(?:\bReason|\bWhy it was flagged):\s*([^\n]+)/i;
const normalizeWhitespace = (value: string): string => value.replace(/\s+/g, ' ').trim();

function normalizedApprovalHeading(body: string): string | undefined {
  const firstLine = body.split('\n').find((line) => line.trim().length > 0);
  if (!firstLine) return undefined;
  return firstLine
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase()
    .replace(/^(?:⚠\ufe0f|⚠|\s|\*)+/, '')
    .replace(/[\s*:]+$/, '')
    .trim();
}

function containsSmartDenyOutsideFence(body: string): boolean {
  let inFence = false;
  for (const line of body.split('\n')) {
    const trimmed = line.trimStart();
    if (trimmed.startsWith('```')) {
      inFence = !inFence;
      continue;
    }
    if (!inFence && trimmed.toLowerCase().includes('smart deny')) return true;
  }
  return false;
}

export function agentApprovalPromptTitle(body: string): string {
  switch (normalizedApprovalHeading(body)) {
    case 'hermes wants to schedule a job':
      return 'Approval Required: Scheduled Job';
    case 'hermes wants to schedule these jobs':
      return 'Approval Required: Scheduled Jobs';
    case 'hermes wants to change a scheduled job':
      return 'Approval Required: Schedule Change';
    case 'hermes wants to start a paid video':
      return 'Approval Required: Paid Video';
    case 'smart deny — owner override for one operation':
    case 'smart deny - owner override for one operation':
      return 'Approval Required: Smart DENY Override';
    default:
      if (containsSmartDenyOutsideFence(body)) {
        return 'Approval Required: Smart DENY Override';
      }
      return 'Approval Required: Dangerous Command';
  }
}

export function parseAgentApprovalTtlMs(body: string): number {
  let inFence = false;
  for (const line of body.split('\n')) {
    const trimmed = line.trimStart();
    if (trimmed.startsWith('```')) {
      inFence = !inFence;
      continue;
    }
    if (inFence) continue;
    const lower = trimmed.toLowerCase();
    const mentionsDeadline =
      lower.includes("if you don't answer within ") ||
      lower.includes('if you don\u2019t answer within ');
    if (!mentionsDeadline) continue;
    const match = lower.match(/\bwithin\s+(\d+)\s+(seconds?|secs?|minutes?|mins?|hours?|hrs?)\b/);
    if (!match) continue;
    const amount = Number.parseInt(match[1], 10);
    if (!Number.isFinite(amount) || amount <= 0) continue;
    const unit = match[2];
    const factor = unit.startsWith('h') ? 3_600_000 : unit.startsWith('m') ? 60_000 : 1_000;
    const rawMs = amount * factor;
    return Math.min(Math.max(rawMs, AGENT_APPROVAL_MIN_TTL_MS), AGENT_APPROVAL_MAX_TTL_MS);
  }
  return AGENT_APPROVAL_TTL_MS;
}

export function offeredAgentApprovalActions(body: string): AgentApprovalNotificationActionId[] {
  const lower = body.toLowerCase();
  if (lower.includes('only deny is offered')) {
    return [AGENT_APPROVAL_NOTIFICATION_ACTION_DENY];
  }
  const isSmartDeny = lower.includes('smart deny');

  let hasOnce = false;
  let hasSession = false;
  let hasAlways = false;
  let hasDeny = false;
  let sawLegend = false;

  for (const line of body.split('\n')) {
    const trimmed = line.trim();
    const lineLower = trimmed.toLowerCase();
    const isLegendLine =
      trimmed.startsWith('✅ =') ||
      trimmed.startsWith('🌀 =') ||
      trimmed.startsWith('♾️ =') ||
      trimmed.startsWith('♾ =') ||
      trimmed.startsWith('❌ =') ||
      trimmed.startsWith('❎ =') ||
      lineLower.startsWith('reactions:');
    if (!isLegendLine) continue;
    sawLegend = true;
    if (trimmed.includes('✅')) hasOnce = true;
    if (trimmed.includes('🌀')) hasSession = true;
    if (trimmed.includes('♾')) hasAlways = true;
    if (trimmed.includes('❌') || trimmed.includes('❎')) hasDeny = true;
  }

  if (sawLegend) {
    const actions: AgentApprovalNotificationActionId[] = [];
    if (hasOnce) actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE);
    if (hasSession && !isSmartDeny) {
      actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION);
    }
    if (hasAlways && !isSmartDeny) {
      actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS);
    }
    if (hasDeny) actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_DENY);
    if (actions.length > 0) return actions;
  }

  if (isSmartDeny) {
    return [
      AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
      AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
    ];
  }

  const hasReplyLine = lower.split('\n').some((line) => {
    const trimmed = line.trim();
    return (
      trimmed.startsWith('reply ') &&
      (trimmed.includes('!approve') ||
        trimmed.includes('/approve') ||
        trimmed.includes('!deny') ||
        trimmed.includes('/deny'))
    );
  });
  if (hasReplyLine) {
    const actions: AgentApprovalNotificationActionId[] = [];
    if (lower.includes('!approve') || lower.includes('/approve')) {
      actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE);
    }
    if (lower.includes('approve session')) {
      actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION);
    }
    if (lower.includes('approve always')) {
      actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS);
    }
    actions.push(AGENT_APPROVAL_NOTIFICATION_ACTION_DENY);
    return actions;
  }

  return [
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS,
    AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
  ];
}

const truncate = (value: string, maxChars: number): string =>
  value.length > maxChars ? `${value.slice(0, maxChars - 1)}...` : value;

const normalizeSourceBody = (value: string): string =>
  value
    .replace(/\r\n/g, '\n')
    .split('\n')
    .map((line) => line.trimEnd())
    .join('\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim();

const cleanCommand = (value: string): string | undefined => {
  const lines = value
    .replace(/\r\n/g, '\n')
    .split('\n')
    .map((line) => line.trimEnd());

  // Drop leading chrome labels that sometimes land inside the capture group.
  while (lines.length > 0) {
    const head = lines[0]?.trim().toLowerCase() ?? '';
    if (head === '' || head === 'copy' || head === 'code') {
      lines.shift();
      continue;
    }
    break;
  }

  const command = lines.join('\n').trim();
  return command ? truncate(command, MAX_AGENT_APPROVAL_COMMAND_BODY_CHARS) : undefined;
};

/**
 * Extract the full multi-line command body. Prefer fenced blocks, then
 * Code/Copy labeled sections, then a fallback that takes lines between the
 * heading chrome and Reason/Reply markers so heredocs are not truncated to the
 * first line.
 */
const extractCommand = (body: string): string | undefined => {
  const fenced = body.match(COMMAND_FENCE_RE)?.[1];
  if (fenced) {
    const cleaned = cleanCommand(fenced);
    if (cleaned) return cleaned;
  }

  const labeled = body.match(CODE_BLOCK_LABEL_RE)?.[1];
  if (labeled) {
    const cleaned = cleanCommand(labeled);
    if (cleaned) return cleaned;
  }

  // Fallback: lines after Code/Copy chrome until Reason/Reply, without requiring
  // the capture group to stop early on blank lines inside heredocs.
  const lines = body.replace(/\r\n/g, '\n').split('\n');
  let start = -1;
  for (let index = 0; index < lines.length; index += 1) {
    const trimmed = lines[index]?.trim().toLowerCase() ?? '';
    if (trimmed === 'code' || trimmed === 'copy') {
      start = index + 1;
      continue;
    }
    if (start >= 0 && trimmed && trimmed !== 'code' && trimmed !== 'copy') {
      start = index;
      break;
    }
  }
  if (start < 0) return undefined;

  const commandLines: string[] = [];
  for (let index = start; index < lines.length; index += 1) {
    const line = lines[index] ?? '';
    const trimmed = line.trim();
    if (
      /^(?:Reason|Why it was flagged):/i.test(trimmed) ||
      /^Reply\s+[!/](?:approve|deny)\b/i.test(trimmed)
    ) {
      break;
    }
    commandLines.push(line.trimEnd());
  }

  return cleanCommand(commandLines.join('\n'));
};

const extractCommandPreview = (command: string | undefined): string | undefined => {
  if (!command) return undefined;

  const firstUsefulLine = command
    .split('\n')
    .map((line) => line.trim())
    .find(Boolean);

  return firstUsefulLine
    ? truncate(normalizeWhitespace(firstUsefulLine), MAX_AGENT_APPROVAL_COMMAND_CHARS)
    : undefined;
};

const extractReplyInstructions = (body: string): string | undefined => {
  const section = body.match(REPLY_INSTRUCTIONS_RE)?.[1];
  if (!section) return undefined;
  const normalized = normalizeSourceBody(section);
  return normalized ? truncate(normalized, MAX_AGENT_APPROVAL_REPLY_INSTRUCTIONS_CHARS) : undefined;
};

/** Formatting only: the caller must obtain eligibility from Core. */
export const formatCoreAgentApprovalPrompt = (body: string): AgentApprovalPrompt => {
  const title = agentApprovalPromptTitle(body);
  const command = extractCommand(body);
  const commandPreview = extractCommandPreview(command);
  const reason = body.match(REASON_LINE_RE)?.[1];
  const reasonBody = reason ? truncate(normalizeWhitespace(reason), 220) : undefined;
  const sourceContext = normalizeSourceBody(body);
  const replyInstructions = extractReplyInstructions(body);
  const ttlMs = parseAgentApprovalTtlMs(body);
  const offeredActions = offeredAgentApprovalActions(body);

  return {
    title,
    body: reasonBody ?? 'A Hermes Agent request is waiting for approval.',
    command,
    commandPreview,
    sourceContext: sourceContext
      ? truncate(sourceContext, MAX_AGENT_APPROVAL_SOURCE_CONTEXT_CHARS)
      : undefined,
    replyInstructions,
    ttlMs,
    offeredActions,
  };
};

/**
 * OS notification text for a Core-classified prompt. Core supplies the bounded
 * reason/command summary; with details hidden, only the room is disclosed.
 */
export const buildAgentApprovalNotificationText = (options: {
  roomName: string;
  summary?: { reason?: string; command?: string };
  showDetails: boolean;
}): { title: string; body: string } => {
  const { roomName, summary, showDetails } = options;
  const reason = showDetails ? summary?.reason?.trim() : undefined;
  const command = showDetails ? summary?.command?.trim() : undefined;
  if (!reason && !command) {
    return {
      title: 'Approval Required: Dangerous Command',
      body: `${roomName}: Review a request in Synara.`,
    };
  }
  return {
    title: `${roomName}: ${reason || 'Approval required'}`,
    body: command || 'Review the command in Synara.',
  };
};

/** In-flight clicks are volatile; durable memory records successful Core actions only. */
export async function executeAgentApprovalNativeActionOnce(options: {
  key: string;
  completed: AgentApprovalNativeActionDedupeStore;
  inFlight: Set<string>;
  execute: () => Promise<unknown>;
}): Promise<boolean> {
  if (options.completed.has(options.key) || options.inFlight.has(options.key)) return false;
  options.inFlight.add(options.key);
  try {
    await options.execute();
    options.completed.add(options.key);
    return true;
  } finally {
    options.inFlight.delete(options.key);
  }
}
