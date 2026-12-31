import React, { useCallback, useContext, useEffect, useRef, useState } from 'react';
import { Icon, IconSrc, Icons, Badge, Box, Spinner, SynaraButton, Text } from '../ui';
import { config, toRem } from '../../theme';
import { InlineMessage } from '../inline-message';
import { ApprovalInboxContext } from '../../features/approvals/ApprovalInboxProvider';
import {
  AGENT_APPROVAL_REACTION_APPROVE_ALWAYS,
  AGENT_APPROVAL_REACTION_APPROVE_ONCE,
  AGENT_APPROVAL_REACTION_APPROVE_SESSION,
  AGENT_APPROVAL_REACTION_DENY,
  AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS,
  AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
  AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION,
  AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
  describeAgentApprovalDecision,
  type AgentApprovalOwnDecision,
  type AgentApprovalPrompt,
} from '../../utils/agentApprovals';
import { decideAgentApprovalWithNativeOwner } from '../../features/room/nativeReactionOwner';
import * as css from './AgentApprovalCard.css';

export type AgentApprovalTarget = {
  roomId: string;
  eventId: string;
  canSendReaction?: boolean;
  /** True only when the Core timeline owner classified this exact event. */
  coreEligible?: boolean;
  /** This account's own decision, projected by Core from its terminal reaction. */
  decision?: AgentApprovalOwnDecision;
  /** Optional UTC expiry timestamp (ms) when projected directly. */
  expiresAt?: number;
};

function formatApprovalCountdown(expiresAt: number, now: number): string {
  const seconds = Math.max(0, Math.ceil((expiresAt - now) / 1000));
  if (seconds === 0) return 'Expired';
  if (seconds < 60) return `${seconds}s left`;
  const minutes = Math.floor(seconds / 60);
  const rem = seconds % 60;
  return rem === 0 ? `${minutes}m left` : `${minutes}m ${rem}s left`;
}

type AgentApprovalCardProps = {
  prompt: AgentApprovalPrompt;
  target?: AgentApprovalTarget;
  onDecision?: () => void;
  appearance?: 'timeline' | 'inbox';
};

type ApprovalAction = {
  actionId: string;
  key: string;
  label: string;
  icon: IconSrc;
  variant: 'Primary' | 'Critical' | 'Secondary';
};

// Rendered left to right: Deny sits apart on the left, approvals on the right
// with Approve once as the primary.
const APPROVAL_ACTIONS: ApprovalAction[] = [
  {
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_DENY,
    key: AGENT_APPROVAL_REACTION_DENY,
    label: 'Deny',
    icon: Icons.Cross,
    variant: 'Critical',
  },
  {
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ALWAYS,
    key: AGENT_APPROVAL_REACTION_APPROVE_ALWAYS,
    label: 'Approve always',
    icon: Icons.CheckTwice,
    variant: 'Secondary',
  },
  {
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION,
    key: AGENT_APPROVAL_REACTION_APPROVE_SESSION,
    label: 'Approve session',
    icon: Icons.Clock,
    variant: 'Secondary',
  },
  {
    actionId: AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE,
    key: AGENT_APPROVAL_REACTION_APPROVE_ONCE,
    label: 'Approve once',
    icon: Icons.Check,
    variant: 'Primary',
  },
];

export function AgentApprovalCard({
  prompt,
  target,
  onDecision,
  appearance = 'timeline',
}: AgentApprovalCardProps) {
  const inbox = useContext(ApprovalInboxContext);
  const [busyKey, setBusyKey] = useState<string>();
  const [sentKey, setSentKey] = useState<string>();
  const [decisionStatus, setDecisionStatus] = useState<'applied' | 'already_decided'>();
  const [error, setError] = useState<string>();
  const [confirmApproveAlways, setConfirmApproveAlways] = useState(false);
  const [now, setNow] = useState(Date.now);
  const cancelConfirmRef = useRef<HTMLButtonElement>(null);
  const approveAlwaysRef = useRef<HTMLButtonElement>(null);
  const wasConfirming = useRef(false);
  useEffect(() => {
    if (confirmApproveAlways) cancelConfirmRef.current?.focus();
    else if (wasConfirming.current) approveAlwaysRef.current?.focus();
    wasConfirming.current = confirmApproveAlways;
  }, [confirmApproveAlways]);

  const inboxItem =
    target && inbox
      ? (inbox.items.find(
          (item) => item.roomId === target.roomId && item.eventId === target.eventId
        ) ??
        inbox.recentItems.find(
          (item) => item.roomId === target.roomId && item.eventId === target.eventId
        ))
      : undefined;
  const expiresAt = target?.expiresAt ?? inboxItem?.expiresAt;
  const coreDecision = target?.decision;
  const isResolved = Boolean(sentKey || coreDecision);
  const isExpired =
    !isResolved &&
    ((inboxItem && inboxItem.status === 'expired') ||
      (expiresAt !== undefined && now >= expiresAt));

  useEffect(() => {
    if (isResolved || expiresAt === undefined || now >= expiresAt) return undefined;
    const tick = () => setNow(Date.now());
    const id = window.setInterval(tick, 1000);
    return () => window.clearInterval(id);
  }, [expiresAt, isResolved, now]);

  useEffect(() => {
    if (isExpired && confirmApproveAlways) {
      setConfirmApproveAlways(false);
    }
  }, [isExpired, confirmApproveAlways]);

  const canReact = Boolean(target?.coreEligible === true && target.canSendReaction !== false);
  const disabled = !canReact || isExpired || Boolean(busyKey || sentKey || coreDecision);
  const offeredActions = APPROVAL_ACTIONS.filter((action) =>
    prompt.offeredActions.includes(action.actionId as (typeof prompt.offeredActions)[number])
  );
  const offersApproveOnce = prompt.offeredActions.includes(
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_ONCE
  );
  const offersApproveSession = prompt.offeredActions.includes(
    AGENT_APPROVAL_NOTIFICATION_ACTION_APPROVE_SESSION
  );

  const submitDecision = useCallback(
    async (action: ApprovalAction) => {
      if (
        !target?.coreEligible ||
        target.canSendReaction === false ||
        isExpired ||
        busyKey ||
        sentKey ||
        target.decision
      )
        return;

      setBusyKey(action.key);
      setError(undefined);
      try {
        const result = await decideAgentApprovalWithNativeOwner({
          roomId: target.roomId,
          eventId: target.eventId,
          actionId: action.actionId,
        });
        setDecisionStatus(result.status);
        setSentKey(action.key);
        setConfirmApproveAlways(false);
        onDecision?.();
      } catch {
        setError('Approval could not be submitted. The request may be invalid or expired.');
      } finally {
        setBusyKey(undefined);
      }
    },
    [target, isExpired, busyKey, sentKey, onDecision]
  );

  const handleReact = useCallback(
    async (action: ApprovalAction) => {
      if (
        !target?.coreEligible ||
        target.canSendReaction === false ||
        isExpired ||
        busyKey ||
        sentKey
      )
        return;

      // Permanent approval requires an explicit second confirmation step.
      if (action.key === AGENT_APPROVAL_REACTION_APPROVE_ALWAYS && !confirmApproveAlways) {
        setConfirmApproveAlways(true);
        setError(undefined);
        return;
      }

      if (action.key !== AGENT_APPROVAL_REACTION_APPROVE_ALWAYS && confirmApproveAlways) {
        setConfirmApproveAlways(false);
      }

      await submitDecision(action);
    },
    [target, isExpired, busyKey, sentKey, confirmApproveAlways, submitDecision]
  );

  return (
    <Box
      direction="Column"
      gap="300"
      className={appearance === 'inbox' ? css.InboxApprovalCard : css.ApprovalCard}
      style={{
        maxWidth: appearance === 'inbox' ? undefined : toRem(760),
        padding: config.space.S400,
      }}
    >
      <Box direction="Column" gap="100" style={{ minWidth: 0 }}>
        <Box justifyContent="SpaceBetween" alignItems="Center" gap="200" wrap="Wrap">
          {appearance === 'inbox' ? (
            <Text size="T300" className={css.PromptTitle}>
              {prompt.title}
            </Text>
          ) : (
            <Text size="H5">{prompt.title}</Text>
          )}
          {appearance === 'timeline' && !isResolved && expiresAt !== undefined && (
            <Badge variant={isExpired ? 'Secondary' : 'Warning'} fill="Soft" radii="Pill" outlined>
              <Text size="L400">{formatApprovalCountdown(expiresAt, now)}</Text>
            </Badge>
          )}
        </Box>
        <Text priority="400">{prompt.body}</Text>
      </Box>

      {prompt.command && !isResolved && (
        <Box direction="Column" gap="100">
          <Text size="L400" priority="300">
            Command
          </Text>
          <pre className={css.CommandWell}>
            <code>{prompt.command}</code>
          </pre>
        </Box>
      )}

      {!prompt.command && prompt.sourceContext && !isResolved && (
        <Box direction="Column" gap="200">
          <Text size="L400">Full approval request</Text>
          <pre className={css.CommandWell}>
            <code>{prompt.sourceContext}</code>
          </pre>
        </Box>
      )}

      <Box direction="Column" gap="200">
        {confirmApproveAlways && (
          <Box direction="Column" gap="200" className={css.ConfirmAlways}>
            <Box gap="200" alignItems="Start">
              <Icon size="100" src={Icons.Warning} aria-hidden />
              <Text size="T300" priority="400">
                This trusts the command pattern permanently. The agent runs matching commands
                without asking again.
              </Text>
            </Box>
            <Box gap="200" wrap="Wrap" justifyContent="End">
              <SynaraButton
                ref={cancelConfirmRef}
                tone="secondary"
                size="md"
                disabled={Boolean(busyKey || sentKey)}
                onClick={() => setConfirmApproveAlways(false)}
              >
                Cancel
              </SynaraButton>
              <SynaraButton
                tone="critical"
                size="md"
                disabled={disabled}
                before={
                  busyKey === AGENT_APPROVAL_REACTION_APPROVE_ALWAYS ? (
                    <Spinner size="100" variant="Critical" fill="Soft" />
                  ) : undefined
                }
                onClick={() =>
                  handleReact(
                    APPROVAL_ACTIONS.find(
                      (action) => action.key === AGENT_APPROVAL_REACTION_APPROVE_ALWAYS
                    )!
                  )
                }
              >
                Confirm approve always
              </SynaraButton>
            </Box>
          </Box>
        )}

        {!isResolved && !isExpired && (
          <Box gap="200" wrap="Wrap" alignItems="Center">
            {offeredActions.map((action) => {
              const isAlways = action.key === AGENT_APPROVAL_REACTION_APPROVE_ALWAYS;
              const isDeny = action.key === AGENT_APPROVAL_REACTION_DENY;
              const isOnce = action.key === AGENT_APPROVAL_REACTION_APPROVE_ONCE;
              const hideWhileConfirmingAlways = confirmApproveAlways && isAlways;
              if (hideWhileConfirmingAlways) return null;

              return (
                <React.Fragment key={action.key}>
                  <SynaraButton
                    ref={isAlways ? approveAlwaysRef : undefined}
                    tone={isOnce ? 'primary' : isDeny ? 'critical' : 'secondary'}
                    size="md"
                    disabled={disabled}
                    before={
                      busyKey === action.key ? (
                        <Spinner
                          size="100"
                          variant={action.variant}
                          fill={isOnce ? 'Solid' : 'Soft'}
                        />
                      ) : (
                        <Icon size="100" src={action.icon} />
                      )
                    }
                    onClick={() => handleReact(action)}
                  >
                    {action.label}
                  </SynaraButton>
                  {isDeny && offeredActions.length > 1 && (
                    <span className={css.ActionSpacer} aria-hidden />
                  )}
                </React.Fragment>
              );
            })}
          </Box>
        )}

        {!target && (
          <Text size="T200" priority="300">
            Open the room message to approve by reaction.
          </Text>
        )}
        {target && !target.coreEligible && !isResolved && !isExpired && (
          <InlineMessage tone="info" role="status">
            Open this room in the Synara desktop app to approve this request.
          </InlineMessage>
        )}
        {target?.canSendReaction === false && (
          <InlineMessage tone="critical" role="status">
            You do not have permission to react in this room.
          </InlineMessage>
        )}
        {isExpired && (
          <Text size="T300" priority="400" role="status">
            This approval request has expired.
          </Text>
        )}
        {!isResolved &&
          !isExpired &&
          offersApproveOnce &&
          !offersApproveSession &&
          Boolean(prompt.replyInstructions?.toLowerCase().includes('approve session')) && (
            <details className={css.MoreWays}>
              <summary className={css.MoreWaysSummary}>
                <Text as="span" size="T200" priority="300">
                  More ways to approve
                </Text>
              </summary>
              <Text size="T200" priority="300">
                To approve for this session only, open the message and reply{' '}
                <code>!approve session</code>.
              </Text>
            </details>
          )}
        {isResolved && (
          <Box direction="Column" gap="100">
            <Text size="T300" priority="400">
              {coreDecision
                ? describeAgentApprovalDecision(coreDecision)
                : decisionStatus === 'already_decided'
                  ? 'This approval was already decided on this account.'
                  : `Decision sent: ${
                      APPROVAL_ACTIONS.find((action) => action.key === sentKey)?.label ?? sentKey
                    }.`}
            </Text>
            {prompt.commandPreview && (
              <Text size="T200" priority="300">
                Command: {prompt.commandPreview}
              </Text>
            )}
          </Box>
        )}
        {error && <InlineMessage tone="critical">{error}</InlineMessage>}
      </Box>
    </Box>
  );
}
