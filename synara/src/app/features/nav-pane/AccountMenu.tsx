import React, { FormEventHandler, ReactNode, forwardRef, useEffect, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Button,
  IconButton,
  Input,
  Line,
  Menu,
  MenuItem,
  Spinner,
  Text,
} from '../../components/ui';
import { config } from '../../theme';
import { Presence } from '../matrix-presence/nativePresence';
import { UserStatusWriteError } from '../matrix-presence/nativeUserStatus';
import {
  OWN_PRESENCE_OPTIONS,
  formatUserStatus,
  ownPresenceStore,
  useOwnPresence,
} from '../matrix-presence/ownPresence';
import * as depthCss from '../../styles/Depth.css';
import * as css from './NavPane.css';

/** The user's own presence dot; nothing while presence is unknown. */
export function OwnPresenceDot({ presence }: { presence: Presence | undefined }) {
  if (!presence) return null;
  return <span className={css.PresenceDot} data-presence={presence} aria-hidden="true" />;
}

type AccountMenuProps = {
  userId: string;
  displayName: string;
  avatar: ReactNode;
  /** The Settings shortcut, as the bar's tooltip shows it. */
  settingsShortcut?: string;
  onOpenSettings: () => void;
  requestClose: () => void;
};

const statusFailure = (error: unknown): string =>
  error instanceof UserStatusWriteError
    ? error.message
    : 'Synara could not update your status. Try again.';

/**
 * What the account avatar opens: who is signed in, their status and presence,
 * and Settings. Presence rows are left out when there is no native session to
 * ask (the web build).
 */
export const AccountMenu = forwardRef<HTMLDivElement, AccountMenuProps>(
  ({ userId, displayName, avatar, settingsShortcut, onOpenSettings, requestClose }, ref) => {
    const own = useOwnPresence(userId);
    const [editingStatus, setEditingStatus] = useState(false);
    const [emoji, setEmoji] = useState('');
    const [text, setText] = useState('');
    const [busy, setBusy] = useState<'status' | Presence | undefined>();
    const [error, setError] = useState<string>();

    // Another device may have changed either since this session read them.
    useEffect(() => {
      ownPresenceStore.refresh(userId).catch(() => undefined);
    }, [userId]);

    const statusLabel = formatUserStatus(own.status);

    const startEditing = () => {
      setEmoji(own.status?.emoji ?? '');
      setText(own.status?.text ?? '');
      setError(undefined);
      setEditingStatus(true);
    };

    const run = async (kind: 'status' | Presence, action: () => Promise<void>, failure: string) => {
      if (busy) return false;
      setBusy(kind);
      setError(undefined);
      try {
        await action();
        return true;
      } catch (thrown) {
        setError(kind === 'status' ? statusFailure(thrown) : failure);
        return false;
      } finally {
        setBusy(undefined);
      }
    };

    const saveStatus: FormEventHandler<HTMLFormElement> = async (evt) => {
      evt.preventDefault();
      const nextEmoji = emoji.trim();
      const nextText = text.trim();
      const saved = await run(
        'status',
        () =>
          nextEmoji.length === 0 && nextText.length === 0
            ? ownPresenceStore.clearStatus(userId)
            : ownPresenceStore.setStatus(userId, nextEmoji, nextText),
        ''
      );
      if (saved) setEditingStatus(false);
    };

    const clearStatus = async () => {
      const cleared = await run('status', () => ownPresenceStore.clearStatus(userId), '');
      if (cleared) setEditingStatus(false);
    };

    const choosePresence = (state: Presence) => {
      if (state === own.presence) return;
      void run(
        state,
        () => ownPresenceStore.setPresence(userId, state),
        'Synara could not change your presence. Try again.'
      );
    };

    return (
      <Menu
        ref={ref}
        className={`${depthCss.floatingSurface} ${css.AccountMenu}`}
        role="dialog"
        aria-label="Account"
        data-testid="account-menu"
      >
        <div className={css.AccountMenuHeader}>
          <span className={css.AccountMenuAvatar}>
            {avatar}
            <OwnPresenceDot presence={own.presence} />
          </span>
          <span className={css.AccountMenuIdentity}>
            <Text as="span" size="T300" truncate style={{ fontWeight: config.fontWeight.W600 }}>
              {displayName}
            </Text>
            <Text as="span" size="T200" truncate className={css.AccountMenuSecondary}>
              {userId}
            </Text>
          </span>
        </div>

        <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
          {editingStatus ? (
            <form className={css.AccountMenuStatusForm} onSubmit={saveStatus}>
              <Box gap="100" alignItems="Center">
                <Input
                  variant="Secondary"
                  outlined
                  size="300"
                  radii="300"
                  placeholder="😀"
                  value={emoji}
                  disabled={busy === 'status'}
                  onChange={(evt) => setEmoji(evt.currentTarget.value)}
                  style={{ width: '3.25rem', textAlign: 'center' }}
                  aria-label="Status emoji"
                />
                <Input
                  variant="Secondary"
                  outlined
                  size="300"
                  radii="300"
                  placeholder="What are you doing?"
                  value={text}
                  disabled={busy === 'status'}
                  onChange={(evt) => setText(evt.currentTarget.value)}
                  style={{ flex: 1, minWidth: 0 }}
                  aria-label="Status text"
                  autoFocus
                />
              </Box>
              <Box gap="100" alignItems="Center" justifyContent="End">
                {busy === 'status' && <Spinner size="200" variant="Secondary" />}
                <Button
                  type="button"
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  disabled={busy === 'status'}
                  onClick={() => setEditingStatus(false)}
                >
                  <Text size="B300">Cancel</Text>
                </Button>
                <Button
                  type="submit"
                  size="300"
                  variant="Primary"
                  radii="300"
                  disabled={
                    busy === 'status' ||
                    (emoji.trim() === (own.status?.emoji ?? '') &&
                      text.trim() === (own.status?.text ?? ''))
                  }
                >
                  <Text size="B300">Save</Text>
                </Button>
              </Box>
            </form>
          ) : (
            <Box gap="100" alignItems="Center">
              <MenuItem
                variant="Surface"
                fill="None"
                size="300"
                radii="300"
                className={depthCss.quietInteractiveSurface}
                style={{ flexGrow: 1, minWidth: 0 }}
                before={statusLabel ? undefined : <Icon size="100" src={Icons.Smile} />}
                onClick={startEditing}
                data-testid="account-menu-status"
              >
                <Text
                  as="span"
                  size="T300"
                  truncate
                  className={statusLabel ? undefined : css.AccountMenuSecondary}
                >
                  {statusLabel ?? 'Set a status'}
                </Text>
              </MenuItem>
              {statusLabel && (
                <IconButton
                  size="300"
                  variant="Surface"
                  fill="None"
                  radii="300"
                  aria-label="Clear status"
                  disabled={busy === 'status'}
                  onClick={clearStatus}
                >
                  <Icon size="100" src={Icons.Cross} />
                </IconButton>
              )}
            </Box>
          )}
        </Box>

        {!own.presenceUnavailable && (
          <>
            <Line variant="Surface" size="300" />
            <Box
              direction="Column"
              gap="100"
              style={{ padding: config.space.S100 }}
              role="radiogroup"
              aria-label="Presence"
            >
              {OWN_PRESENCE_OPTIONS.map(({ state, label, hint }) => {
                const checked = own.presence === state;
                return (
                  <MenuItem
                    key={state}
                    role="radio"
                    aria-checked={checked}
                    title={hint}
                    variant="Surface"
                    fill="None"
                    size="300"
                    radii="300"
                    className={depthCss.quietInteractiveSurface}
                    disabled={busy !== undefined && busy !== 'status'}
                    before={
                      <span
                        className={css.AccountMenuPresenceMark}
                        data-presence={state}
                        aria-hidden="true"
                      />
                    }
                    after={
                      busy === state ? (
                        <Spinner size="100" variant="Secondary" />
                      ) : (
                        <Icon
                          size="100"
                          src={Icons.Check}
                          aria-hidden
                          style={{ visibility: checked ? 'visible' : 'hidden' }}
                        />
                      )
                    }
                    onClick={() => choosePresence(state)}
                    data-testid={`account-menu-presence-${state}`}
                  >
                    <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
                      {label}
                    </Text>
                  </MenuItem>
                );
              })}
            </Box>
          </>
        )}

        {error && (
          <Text as="p" size="T200" role="alert" style={{ padding: `0 ${config.space.S300}` }}>
            {error}
          </Text>
        )}

        <Line variant="Surface" size="300" />
        <Box direction="Column" gap="100" style={{ padding: config.space.S100 }}>
          <MenuItem
            variant="Surface"
            fill="None"
            size="300"
            radii="300"
            className={depthCss.quietInteractiveSurface}
            before={<Icon size="100" src={Icons.Setting} />}
            after={
              settingsShortcut ? (
                <Text as="span" size="T200" className={css.AccountMenuSecondary}>
                  {settingsShortcut}
                </Text>
              ) : undefined
            }
            onClick={() => {
              requestClose();
              onOpenSettings();
            }}
            data-testid="account-menu-settings"
          >
            <Text style={{ flexGrow: 1 }} as="span" size="T300" truncate>
              Settings
            </Text>
          </MenuItem>
        </Box>
      </Menu>
    );
  }
);
