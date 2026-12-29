import React, { useEffect, useRef, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Button,
  Header,
  IconButton,
  Line,
  Overlay,
  OverlayBackdrop,
  OverlayCenter,
  Spinner,
  Text,
} from '../../components/ui';
import { config } from '../../theme';
import { Dialog } from '../../components/modal-dialog';
import { InlineMessage } from '../../components/inline-message';
import FocusTrap from '../../components/FocusTrap';
import { NativeSecretStorageAction } from '../../components/SecretStorage';
import { useNativeSecretStorage } from '../../hooks/useNativeSecretStorage';
import { NativeStartVerification } from '../verification/NativeDeviceVerification';
import { stopPropagation } from '../../utils/keyboard';
import { IdentityResetDialog } from './IdentityReset';
import {
  dismissDeviceVerificationPrompt,
  IDENTITY_RESET_COPY,
  shouldShowDeviceVerificationPrompt,
  VERIFY_DEVICE_PROMPT_COPY,
} from './nativeIdentityReset';
import { useBlockWhatsNew } from '../../state/whatsNew';

function RecoveryKeyStep() {
  const { status, loading, error, refresh } = useNativeSecretStorage();
  if (loading && !status) return <Spinner size="200" variant="Secondary" />;
  if (error || !status) {
    return (
      <Box direction="Column" gap="200" alignItems="Start">
        <InlineMessage tone="critical">
          Couldn’t check recovery status for this account. Try again.
        </InlineMessage>
        <Button size="300" radii="300" variant="Secondary" fill="Soft" outlined onClick={refresh}>
          <Text size="B300">Retry</Text>
        </Button>
      </Box>
    );
  }
  if (status.unlocked) return <Text size="T300">{VERIFY_DEVICE_PROMPT_COPY.verified}</Text>;
  if (status.action !== 'unlock_required') {
    return <Text size="T300">{VERIFY_DEVICE_PROMPT_COPY.noRecovery}</Text>;
  }
  return <NativeSecretStorageAction status={status} onComplete={refresh} />;
}

type PromptView = 'hidden' | 'choices' | 'recovery' | 'reset';

/**
 * "Verify This Device", once after signing in on a new device of an account
 * that already has an identity. Core decides when (never for the device that
 * created the identity); any choice or "Later" dismisses it for the session.
 */
export function DeviceVerificationPromptRenderer() {
  const [view, setView] = useState<PromptView>('hidden');

  useEffect(() => {
    let disposed = false;
    shouldShowDeviceVerificationPrompt().then((show) => {
      if (!disposed && show) setView('choices');
    });
    return () => {
      disposed = true;
    };
  }, []);

  // The trap deactivates when the prompt gives way to the reset dialog; only
  // an unprompted deactivation (Escape, click outside) means "Later".
  const chosen = useRef<PromptView>('choices');
  const choose = (next: PromptView) => {
    chosen.current = next;
    void dismissDeviceVerificationPrompt();
    setView(next);
  };
  const handleDeactivate = () => {
    if (chosen.current === 'reset' || chosen.current === 'hidden') return;
    choose('hidden');
  };
  // "Verify This Device" (and Reset Identity after it) comes before "What's new".
  useBlockWhatsNew(view !== 'hidden');

  if (view === 'hidden') return null;
  if (view === 'reset') return <IdentityResetDialog onClose={() => setView('hidden')} />;

  return (
    <Overlay open backdrop={<OverlayBackdrop />}>
      <OverlayCenter>
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            // Escape and clicking outside mean "Later", like the close X.
            onDeactivate: handleDeactivate,
            clickOutsideDeactivates: true,
            escapeDeactivates: stopPropagation,
          }}
        >
          <Dialog variant="Surface">
            <Header
              style={{
                padding: `0 ${config.space.S200} 0 ${config.space.S400}`,
                borderBottomWidth: config.borderWidth.B300,
              }}
              variant="Surface"
              size="500"
            >
              <Box grow="Yes">
                <Text as="h2" size="H4">
                  {VERIFY_DEVICE_PROMPT_COPY.title}
                </Text>
              </Box>
              <IconButton
                size="300"
                radii="300"
                onClick={() => choose('hidden')}
                aria-label="Close"
              >
                <Icon src={Icons.Cross} />
              </IconButton>
            </Header>
            <Box style={{ padding: config.space.S400 }} direction="Column" gap="400">
              <Text size="T300">{VERIFY_DEVICE_PROMPT_COPY.description}</Text>
              {view === 'recovery' ? (
                <RecoveryKeyStep />
              ) : (
                <Box direction="Column" gap="200" alignItems="Start">
                  <NativeStartVerification onExit={() => choose('hidden')} />
                  <Button
                    size="300"
                    radii="300"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    onClick={() => choose('recovery')}
                  >
                    <Text size="B300">{VERIFY_DEVICE_PROMPT_COPY.recoveryKey}</Text>
                  </Button>
                </Box>
              )}
              <Line variant="Surface" size="300" />
              <Box direction="Column" gap="200" alignItems="Start">
                <Text size="T200">{VERIFY_DEVICE_PROMPT_COPY.cantVerify}</Text>
                <Button
                  size="300"
                  radii="300"
                  variant="Critical"
                  fill="Soft"
                  outlined
                  onClick={() => choose('reset')}
                >
                  <Text size="B300">{IDENTITY_RESET_COPY.title}</Text>
                </Button>
              </Box>
              <Box justifyContent={view === 'recovery' ? 'SpaceBetween' : 'End'} gap="200">
                {view === 'recovery' && (
                  <Button
                    size="300"
                    radii="300"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    onClick={() => setView('choices')}
                  >
                    <Text size="B300">Back</Text>
                  </Button>
                )}
                <Button
                  size="300"
                  radii="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  onClick={() => choose('hidden')}
                >
                  <Text size="B300">
                    {view === 'recovery' ? 'Done' : VERIFY_DEVICE_PROMPT_COPY.later}
                  </Text>
                </Button>
              </Box>
            </Box>
          </Dialog>
        </FocusTrap>
      </OverlayCenter>
    </Overlay>
  );
}
