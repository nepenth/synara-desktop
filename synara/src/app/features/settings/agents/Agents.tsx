import React, { useCallback, useEffect, useId, useRef, useState } from 'react';
import { Icon, Icons, Box, Button, Input, Spinner, Switch, Text } from '../../../components/ui';
import { SequenceCard } from '../../../components/sequence-card';
import { SettingTile } from '../../../components/setting-tile';
import { SequenceCardStyle, SettingsDestructiveButton, SettingsTonalButton } from '../styles.css';
import {
  loadAgentNotificationPreferences,
  saveAgentNotificationPreferences,
  subscribeAgentNotificationPreferences,
  type AgentNotificationPreferences,
} from '../notifications/nativeAgentNotificationPreferences';
import { SettingsPage, SettingsSection } from '../../../components/settings-layout';
import { composerErrorMessage } from '../../room/composerSendError';
import { isUserId } from '../../../utils/matrix';
import { InlineMessage } from '../../../components/inline-message';
import { useSetting } from '../../../state/hooks/settings';
import { settingsAtom } from '../../../state/settings';

const categories = [
  [
    'notifyToolActivity',
    'Notify for tool activity',
    'Progress updates when an agent runs tools or commands.',
  ],
  ['notifyCommentary', 'Notify for commentary', 'Intermediate status notes and reasoning updates.'],
  [
    'notifyFinalResponses',
    'Notify for final responses',
    'Completed replies and other messages from listed agents.',
  ],
] as const;

type AgentsProps = {
  requestClose: () => void;
};

export function Agents({ requestClose }: AgentsProps) {
  const [draft, setDraft] = useState<AgentNotificationPreferences | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [agentId, setAgentId] = useState('');
  const [message, setMessage] = useState<{ tone: 'success' | 'critical'; text: string }>();
  const savingRef = useRef(false);
  const agentIdInput = useId();
  const [showApprovalDetails, setShowApprovalDetails] = useSetting(
    settingsAtom,
    'showApprovalNotificationDetails'
  );

  const refresh = useCallback(async () => {
    if (savingRef.current) return;
    setLoading(true);
    try {
      const next = await loadAgentNotificationPreferences();
      if (!savingRef.current) setDraft(next);
    } catch (error) {
      setMessage({
        tone: 'critical',
        text: composerErrorMessage(error, 'Synara could not load your agent settings. Try again.'),
      });
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
    const onFocus = () => {
      void refresh();
    };
    window.addEventListener('focus', onFocus);
    let disposed = false;
    let unsubscribe: (() => void) | undefined;
    subscribeAgentNotificationPreferences(onFocus)
      .then((stop) => {
        if (disposed) stop();
        else unsubscribe = stop;
      })
      .catch(() => {
        /* Focus refresh remains available. */
      });
    return () => {
      disposed = true;
      unsubscribe?.();
      window.removeEventListener('focus', onFocus);
    };
  }, [refresh]);

  /**
   * Every change saves to the account at once, like the rest of Settings. The
   * controls keep the last saved state when a write fails, so a failed save
   * never looks saved.
   */
  const save = async (next: AgentNotificationPreferences) => {
    if (savingRef.current) return;
    const previous = draft;
    savingRef.current = true;
    setSaving(true);
    setMessage(undefined);
    setDraft(next);
    try {
      setDraft(await saveAgentNotificationPreferences(next));
      setMessage({ tone: 'success', text: 'Saved to your account.' });
      return true;
    } catch (error) {
      setDraft(previous);
      setMessage({
        tone: 'critical',
        text: composerErrorMessage(error, 'Synara could not save your agent settings. Try again.'),
      });
      return false;
    } finally {
      savingRef.current = false;
      setSaving(false);
    }
  };

  const hasAgents = (draft?.agentUserIds.length ?? 0) > 0;

  return (
    <SettingsPage
      title="Agents"
      description="Configure Matrix accounts for AI agents or automated bots. Listed accounts work with approval alerts, notification filters, and Voice assistant."
      requestClose={requestClose}
    >
      <SettingsSection
        title="Agent accounts"
        description="Add each agent’s full Matrix user ID. Listed agents can raise urgent approval alerts even in muted rooms, use custom notification filters below, and work with Voice assistant."
      >
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="400"
        >
          {loading && !draft && <Spinner size="100" />}
          {draft && (
            <Box direction="Column" gap="200">
              {draft.agentUserIds.map((id) => (
                <Box key={id} gap="200" alignItems="Center">
                  <Box grow="Yes">
                    <Text size="T300">{id}</Text>
                  </Box>
                  <Button
                    className={SettingsDestructiveButton}
                    size="300"
                    radii="300"
                    variant="Critical"
                    fill="Soft"
                    outlined
                    before={<Icon size="100" src={Icons.Delete} />}
                    disabled={saving || loading}
                    onClick={() =>
                      void save({
                        ...draft,
                        agentUserIds: draft.agentUserIds.filter((item) => item !== id),
                      })
                    }
                    aria-label={`Remove ${id}`}
                  >
                    <Text size="B300">Remove</Text>
                  </Button>
                </Box>
              ))}
              {draft.agentUserIds.length === 0 && (
                <Text size="T200" priority="300">
                  No agent accounts added yet. Add an agent’s Matrix user ID (for example
                  @agent:example.org) to configure approval alerts and notification filters.
                </Text>
              )}
              <Box
                as="form"
                gap="200"
                alignItems="End"
                onSubmit={(event) => {
                  event.preventDefault();
                  const id = agentId.trim();
                  if (!id) return;
                  if (!isUserId(id)) {
                    setMessage({
                      tone: 'critical',
                      text: 'Enter a full Matrix user ID like @agent:example.org.',
                    });
                    return;
                  }
                  if (draft.agentUserIds.includes(id)) {
                    setAgentId('');
                    return;
                  }
                  void save({ ...draft, agentUserIds: [...draft.agentUserIds, id] }).then((ok) => {
                    if (ok) setAgentId('');
                  });
                }}
              >
                <Box grow="Yes" direction="Column" gap="100">
                  <Text as="label" size="L400" priority="300" htmlFor={agentIdInput}>
                    Agent Matrix user ID
                  </Text>
                  <Input
                    id={agentIdInput}
                    variant="Secondary"
                    radii="300"
                    outlined
                    placeholder="@agent:example.org"
                    value={agentId}
                    onChange={(event) => setAgentId(event.currentTarget.value)}
                    readOnly={saving || loading}
                  />
                </Box>
                <Button
                  className={SettingsTonalButton}
                  size="400"
                  radii="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  before={<Icon size="100" src={Icons.Plus} />}
                  type="submit"
                  disabled={saving || loading || !agentId.trim()}
                >
                  <Text size="B400">Add</Text>
                </Button>
              </Box>
            </Box>
          )}
          {saving && (
            <Box gap="200" alignItems="Center" role="status">
              <Spinner size="100" variant="Secondary" />
              <Text size="T200" priority="300">
                Saving…
              </Text>
            </Box>
          )}
          {!saving && message && <InlineMessage tone={message.tone}>{message.text}</InlineMessage>}
        </SequenceCard>
      </SettingsSection>

      <SettingsSection
        title="Approval alerts"
        description="Control how action approval requests from your configured agents alert you on this device."
      >
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="300"
        >
          <SettingTile
            title="Show approval details"
            description="Include the reason and requested command in approval notifications. When off, approval notifications only name the room."
            after={
              <Switch
                variant="Primary"
                value={showApprovalDetails}
                onChange={setShowApprovalDetails}
              />
            }
          />
          <Text size="T200" priority="300">
            Approval requests from listed agents remain eligible for urgent alerts even when
            standard desktop notifications are off or a room is muted.
          </Text>
        </SequenceCard>
      </SettingsSection>

      <SettingsSection
        title="Message notifications"
        description="Choose which message types from your configured agents trigger notifications across all your Synara clients."
      >
        <SequenceCard
          className={SequenceCardStyle}
          variant="SurfaceVariant"
          direction="Column"
          gap="400"
        >
          {loading && !draft && <Spinner size="100" />}
          {draft && !hasAgents && (
            <Text size="T200" priority="300">
              Add at least one agent account above to filter notifications by message type.
            </Text>
          )}
          {draft &&
            categories.map(([key, title, description]) => (
              <SettingTile
                key={key}
                title={title}
                description={description}
                after={
                  <Switch
                    variant="Primary"
                    aria-label={title}
                    value={draft[key]}
                    disabled={saving || loading || !hasAgents}
                    onChange={(value) => void save({ ...draft, [key]: value })}
                  />
                }
              />
            ))}
          <Text size="T200" priority="300">
            Recognizes compatible agent status updates (“🛠 Tool activity”, “💬 Commentary”). Turning
            a category off mutes its notifications while keeping messages in the room.
          </Text>
        </SequenceCard>
      </SettingsSection>
    </SettingsPage>
  );
}
