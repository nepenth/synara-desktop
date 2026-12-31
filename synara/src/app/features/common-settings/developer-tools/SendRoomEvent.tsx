import React, { useCallback, useRef, useState, FormEventHandler, useEffect } from 'react';
import type { MatrixError } from '../../../utils/matrix';
import {
  Icon,
  Icons,
  Box,
  Button,
  IconButton,
  Input,
  Spinner,
  Text,
  TextArea as TextAreaComponent,
} from '../../../components/ui';
import { config } from '../../../theme';
import { InlineMessage } from '../../../components/inline-message';
import { SettingsTonalButton } from '../../settings/styles.css';
import { Page, PageHeader } from '../../../components/page';
import { useRoom } from '../../../hooks/useRoom';
import { useAlive } from '../../../hooks/useAlive';
import { useTextAreaCodeEditor } from '../../../hooks/useTextAreaCodeEditor';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { syntaxErrorPosition } from '../../../utils/dom';
import { Cursor } from '../../../plugins/text-area';
import { sendLeftoverStateEvent } from '../../../components/nativeStateEventOwner';

import { sendNativeEvent, sendNativeStateEvent } from '../../../native/nativeCommands';
import { composerErrorMessage } from '../../room/composerSendError';
const EDITOR_INTENT_SPACE_COUNT = 2;

export type SendRoomEventProps = {
  type?: string;
  stateKey?: string;
  requestClose: () => void;
};
export function SendRoomEvent({ type, stateKey, requestClose }: SendRoomEventProps) {
  const room = useRoom();
  const alive = useAlive();
  const composeStateEvent = typeof stateKey === 'string';

  const textAreaRef = useRef<HTMLTextAreaElement>(null);
  const [jsonError, setJSONError] = useState<SyntaxError>();
  const { handleKeyDown, operations, getTarget } = useTextAreaCodeEditor(
    textAreaRef,
    EDITOR_INTENT_SPACE_COUNT
  );

  const [submitState, submit] = useAsyncCallback<
    object | null,
    MatrixError,
    [string, string | undefined, object]
  >(
    useCallback(
      (evtType, evtStateKey, evtContent) => {
        if (typeof evtStateKey === 'string') {
          return sendLeftoverStateEvent(
            room.roomId,
            evtType,
            evtContent as Record<string, unknown>,
            evtStateKey,
            () =>
              sendNativeStateEvent(
                room.roomId,
                evtType as any,
                evtContent as Record<string, unknown>,
                evtStateKey
              )
          ).then(() => ({}));
        }
        return sendNativeEvent(room.roomId, evtType as any, evtContent as Record<string, unknown>);
      },
      [room]
    )
  );
  const submitting = submitState.status === AsyncStatus.Loading;

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (submitting) return;

    const target = evt.target as HTMLFormElement | undefined;
    const typeInput = target?.typeInput as HTMLInputElement | undefined;
    const stateKeyInput = target?.stateKeyInput as HTMLInputElement | undefined;
    const contentTextArea = target?.contentTextArea as HTMLTextAreaElement | undefined;
    if (!typeInput || !contentTextArea) return;

    const evtType = typeInput.value;
    const evtStateKey = stateKeyInput?.value;
    const contentStr = contentTextArea.value.trim();

    let parsedContent: object;
    try {
      parsedContent = JSON.parse(contentStr);
    } catch (e) {
      setJSONError(e as SyntaxError);
      return;
    }
    setJSONError(undefined);

    if (parsedContent === null) {
      return;
    }

    submit(evtType, evtStateKey, parsedContent).then(() => {
      if (alive()) {
        requestClose();
      }
    });
  };

  useEffect(() => {
    if (jsonError) {
      const errorPosition = syntaxErrorPosition(jsonError) ?? 0;
      const cursor = new Cursor(errorPosition, errorPosition, 'none');
      operations.select(cursor);
      getTarget()?.focus();
    }
  }, [jsonError, operations, getTarget]);

  return (
    <Page>
      <PageHeader outlined={false} balance>
        <Box alignItems="Center" grow="Yes" gap="200">
          <Box alignItems="Inherit" grow="Yes" gap="200">
            <Button
              className={SettingsTonalButton}
              variant="Secondary"
              fill="Soft"
              size="300"
              radii="300"
              outlined
              onClick={requestClose}
              before={<Icon size="100" src={Icons.ArrowLeft} />}
            >
              <Text size="B300">Developer Tools</Text>
            </Button>
          </Box>
          <Box shrink="No">
            <IconButton onClick={requestClose} variant="Surface" aria-label="Close">
              <Icon src={Icons.Cross} />
            </IconButton>
          </Box>
        </Box>
      </PageHeader>
      <Box grow="Yes" direction="Column">
        <Box
          as="form"
          onSubmit={handleSubmit}
          grow="Yes"
          style={{ padding: config.space.S400 }}
          direction="Column"
          gap="400"
          aria-disabled={submitting}
        >
          <Box shrink="No" direction="Column" gap="100">
            <Text as="label" htmlFor="send-room-event-type" size="L400">
              {composeStateEvent ? 'State Event Type' : 'Message Event Type'}
            </Text>
            <Box gap="300">
              <Box grow="Yes" direction="Column">
                <Input
                  id="send-room-event-type"
                  variant="Secondary"
                  name="typeInput"
                  size="400"
                  radii="300"
                  outlined
                  readOnly={submitting}
                  defaultValue={type}
                  required
                />
              </Box>
              <Button
                variant="Primary"
                size="400"
                radii="300"
                type="submit"
                disabled={submitting}
                before={submitting && <Spinner variant="Primary" fill="Solid" size="300" />}
              >
                <Text size="B400">Send</Text>
              </Button>
            </Box>

            {submitState.status === AsyncStatus.Error && (
              <InlineMessage tone="critical">
                {composerErrorMessage(
                  submitState.error,
                  'Synara could not send the event. Try again.'
                )}
              </InlineMessage>
            )}
          </Box>
          {composeStateEvent && (
            <Box shrink="No" direction="Column" gap="100">
              <Text as="label" htmlFor="send-room-event-state-key" size="L400">
                State Key (Optional)
              </Text>
              <Input
                id="send-room-event-state-key"
                variant="Secondary"
                name="stateKeyInput"
                size="400"
                radii="300"
                outlined
                readOnly={submitting}
                defaultValue={stateKey}
              />
            </Box>
          )}
          <Box grow="Yes" direction="Column" gap="100">
            <Box shrink="No">
              <Text as="label" htmlFor="send-room-event-json" size="L400">
                JSON Content
              </Text>
            </Box>
            <TextAreaComponent
              id="send-room-event-json"
              ref={textAreaRef}
              name="contentTextArea"
              variant="Secondary"
              outlined
              radii="300"
              style={{ fontFamily: 'var(--font-mono)' }}
              onKeyDown={handleKeyDown}
              resize="None"
              spellCheck="false"
              required
              readOnly={submitting}
            />
            {jsonError && (
              <InlineMessage tone="critical">
                {jsonError.name}: {jsonError.message}
              </InlineMessage>
            )}
          </Box>
        </Box>
      </Box>
    </Page>
  );
}
