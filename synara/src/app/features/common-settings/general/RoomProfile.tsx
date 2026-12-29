import { Avatar, Box, Button, Icon, Icons, Input, Text, TextArea } from 'folds';
import React, { FormEventHandler, useCallback, useMemo, useState } from 'react';
import { useAtomValue } from 'jotai';
import classNames from 'classnames';
import { SequenceCard } from '../../../components/sequence-card';
import { SequenceCardStyle } from '../../room-settings/styles.css';
import { SettingsDestructiveButton, SettingsTonalButton } from '../../settings/styles.css';
import { InlineMessage } from '../../../components/inline-message';
import { composerErrorMessage } from '../../room/composerSendError';
import { useRoom } from '../../../hooks/useRoom';
import {
  useRoomAvatar,
  useRoomJoinRule,
  useRoomName,
  useRoomTopic,
} from '../../../hooks/useRoomMeta';
import { mDirectAtom } from '../../../state/mDirectList';
import { BreakWord, LineClamp3 } from '../../../styles/Text.css';
import { NativeLinkifiedText } from '../../room/nativeTimelineFormattedBody';
import { RoomAvatar, RoomIcon } from '../../../components/room-avatar';
import { avatarLadderStyle } from '../../../components/user-avatar';
import { useMediaAuthentication } from '../../../hooks/useMediaAuthentication';
import { StateEvent } from '../../../../types/matrix/room';
import { CompactUploadCardRenderer } from '../../../components/upload-card';
import { useObjectURL } from '../../../hooks/useObjectURL';
import { createUploadAtom, UploadSuccess } from '../../../state/upload';
import { useFilePicker } from '../../../hooks/useFilePicker';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { useAlive } from '../../../hooks/useAlive';
import { RoomPermissionsAPI } from '../../../hooks/useRoomPermissions';
import { resolveMatrixThumbnailUrl, resolveOptionalMatrixMediaUrl } from '../../../matrix/media';
import { setRoomAvatarNative, setRoomNameNative, setRoomTopicNative } from './nativeRoomProfile';
import { normalizeRoomJoinRulePresentation } from '../../matrix-dto/roomJoinRule';

import { sendNativeStateEvent } from '../../../native/nativeCommands';
import { SettingsSection } from '../../../components/settings-layout';
import { Spinner } from '../../../components/ui';
type RoomProfileEditProps = {
  canEditAvatar: boolean;
  canEditName: boolean;
  canEditTopic: boolean;
  avatar?: string;
  name: string;
  topic: string;
  onClose: () => void;
};
export function RoomProfileEdit({
  canEditAvatar,
  canEditName,
  canEditTopic,
  avatar,
  name,
  topic,
  onClose,
}: RoomProfileEditProps) {
  const room = useRoom();
  const alive = useAlive();
  const useAuthentication = useMediaAuthentication();
  const joinRule = useRoomJoinRule(room);
  const joinRulePresentation = normalizeRoomJoinRulePresentation(joinRule?.join_rule);
  const [roomAvatar, setRoomAvatar] = useState(avatar);

  const avatarUrl = resolveOptionalMatrixMediaUrl(roomAvatar, { useAuthentication });

  const [imageFile, setImageFile] = useState<File>();
  const avatarFileUrl = useObjectURL(imageFile);
  const uploadingAvatar = avatarFileUrl ? roomAvatar === avatar : false;
  const uploadAtom = useMemo(() => {
    if (imageFile) return createUploadAtom(imageFile);
    return undefined;
  }, [imageFile]);

  const pickFile = useFilePicker(setImageFile, false);

  const handleRemoveUpload = useCallback(() => {
    setImageFile(undefined);
    setRoomAvatar(avatar);
  }, [avatar]);

  const handleUploaded = useCallback((upload: UploadSuccess) => {
    setRoomAvatar(upload.mxc);
  }, []);

  const [submitState, submit] = useAsyncCallback(
    useCallback(
      async (roomAvatarMxc?: string | null, roomName?: string, roomTopic?: string) => {
        // R-ROOM-PROFILE: native room name/topic/avatar writes are fail-closed
        // on desktop. There is no renderer fallback.
        if (roomAvatarMxc !== undefined) {
          const mxc = roomAvatarMxc || '';
          const result = await setRoomAvatarNative(room.roomId, mxc);
          if (result === 'legacy') {
            await sendNativeStateEvent(room.roomId, StateEvent.RoomAvatar as any, {
              url: roomAvatarMxc,
            });
          }
        }
        if (roomName !== undefined) {
          const result = await setRoomNameNative(room.roomId, roomName);
          if (result === 'legacy') {
            await sendNativeStateEvent(room.roomId, StateEvent.RoomName as any, { name: roomName });
          }
        }
        if (roomTopic !== undefined) {
          const result = await setRoomTopicNative(room.roomId, roomTopic);
          if (result === 'legacy') {
            await sendNativeStateEvent(room.roomId, StateEvent.RoomTopic as any, {
              topic: roomTopic,
            });
          }
        }
      },
      [room.roomId]
    )
  );
  const submitting = submitState.status === AsyncStatus.Loading;

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (uploadingAvatar) return;

    const target = evt.target as HTMLFormElement | undefined;
    const nameInput = target?.nameInput as HTMLInputElement | undefined;
    const topicTextArea = target?.topicTextArea as HTMLTextAreaElement | undefined;
    if (!nameInput || !topicTextArea) return;

    const roomName = nameInput.value.trim();
    const roomTopic = topicTextArea.value.trim();

    if (roomAvatar === avatar && roomName === name && roomTopic === topic) {
      return;
    }

    submit(
      roomAvatar === avatar ? undefined : roomAvatar || null,
      roomName === name ? undefined : roomName,
      roomTopic === topic ? undefined : roomTopic
    ).then(() => {
      if (alive()) {
        onClose();
      }
    });
  };

  return (
    <Box as="form" onSubmit={handleSubmit} direction="Column" gap="400">
      <Box gap="400">
        <Box grow="Yes" direction="Column" gap="100">
          <Text size="L400">Avatar</Text>
          {uploadAtom ? (
            <Box gap="200" direction="Column">
              <CompactUploadCardRenderer
                uploadAtom={uploadAtom}
                onRemove={handleRemoveUpload}
                onComplete={handleUploaded}
              />
            </Box>
          ) : (
            <Box gap="200">
              <Button
                className={SettingsTonalButton}
                type="button"
                size="300"
                variant="Secondary"
                fill="Soft"
                outlined
                radii="300"
                before={<Icon size="100" src={Icons.Photo} />}
                disabled={!canEditAvatar || submitting}
                onClick={() => pickFile('image/*')}
              >
                <Text size="B300">Upload</Text>
              </Button>
              {!roomAvatar && avatar && (
                <Button
                  className={SettingsTonalButton}
                  type="button"
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  before={<Icon size="100" src={Icons.Reload} />}
                  disabled={!canEditAvatar || submitting}
                  onClick={() => setRoomAvatar(avatar)}
                >
                  <Text size="B300">Reset</Text>
                </Button>
              )}
              {roomAvatar && (
                <Button
                  className={SettingsDestructiveButton}
                  type="button"
                  size="300"
                  variant="Critical"
                  fill="Soft"
                  outlined
                  radii="300"
                  before={<Icon size="100" src={Icons.Delete} />}
                  disabled={!canEditAvatar || submitting}
                  onClick={() => setRoomAvatar(undefined)}
                >
                  <Text size="B300">Remove</Text>
                </Button>
              )}
            </Box>
          )}
        </Box>
        <Box shrink="No">
          <Avatar style={avatarLadderStyle('hero')}>
            <RoomAvatar
              roomId={room.roomId}
              src={avatarUrl}
              alt={name}
              renderFallback={() => (
                <RoomIcon
                  roomType={room.getType()}
                  size="400"
                  joinRule={joinRulePresentation}
                  filled
                />
              )}
            />
          </Avatar>
        </Box>
      </Box>
      <Box direction="Inherit" gap="100">
        <Text size="L400">Name</Text>
        <Input
          name="nameInput"
          defaultValue={name}
          variant="Secondary"
          outlined
          radii="300"
          readOnly={!canEditName || submitting}
        />
      </Box>
      <Box direction="Inherit" gap="100">
        <Text size="L400">Topic</Text>
        <TextArea
          name="topicTextArea"
          defaultValue={topic}
          variant="Secondary"
          outlined
          radii="300"
          readOnly={!canEditTopic || submitting}
        />
      </Box>
      {submitState.status === AsyncStatus.Error && (
        <InlineMessage tone="critical">
          {composerErrorMessage(submitState.error, 'Could not update room profile. Try again.')}
        </InlineMessage>
      )}
      <Box gap="300">
        <Button
          type="submit"
          variant="Success"
          size="300"
          radii="300"
          disabled={uploadingAvatar || submitting}
          before={submitting && <Spinner size="100" variant="Success" fill="Solid" />}
        >
          <Text size="B300">Save</Text>
        </Button>
        <Button
          className={SettingsTonalButton}
          type="reset"
          onClick={onClose}
          variant="Secondary"
          fill="Soft"
          outlined
          size="300"
          radii="300"
        >
          <Text size="B300">Cancel</Text>
        </Button>
      </Box>
    </Box>
  );
}

type RoomProfileProps = {
  permissions: RoomPermissionsAPI;
};
export function RoomProfile({ permissions }: RoomProfileProps) {
  const useAuthentication = useMediaAuthentication();
  const room = useRoom();
  const directs = useAtomValue(mDirectAtom);

  const avatar = useRoomAvatar(room, directs.has(room.roomId));
  const name = useRoomName(room);
  const topic = useRoomTopic(room);
  const joinRule = useRoomJoinRule(room);
  const joinRulePresentation = normalizeRoomJoinRulePresentation(joinRule?.join_rule);

  const canEditAvatar = permissions.stateEvent(StateEvent.RoomAvatar);
  const canEditName = permissions.stateEvent(StateEvent.RoomName);
  const canEditTopic = permissions.stateEvent(StateEvent.RoomTopic);
  const canEdit = canEditAvatar || canEditName || canEditTopic;

  const avatarUrl = avatar
    ? resolveMatrixThumbnailUrl(avatar, 96, { useAuthentication })
    : undefined;

  const [edit, setEdit] = useState(false);

  const handleCloseEdit = useCallback(() => setEdit(false), []);

  return (
    <SettingsSection title="Profile">
      <SequenceCard
        className={SequenceCardStyle}
        variant="SurfaceVariant"
        direction="Column"
        gap="400"
      >
        {edit ? (
          <RoomProfileEdit
            canEditAvatar={canEditAvatar}
            canEditName={canEditName}
            canEditTopic={canEditTopic}
            avatar={avatar}
            name={name ?? ''}
            topic={topic ?? ''}
            onClose={handleCloseEdit}
          />
        ) : (
          <Box gap="400">
            <Box grow="Yes" direction="Column" gap="300">
              <Box direction="Column" gap="100">
                <Text className={BreakWord} size="H5">
                  {name ?? 'Unknown'}
                </Text>
                {topic && (
                  <Text className={classNames(BreakWord, LineClamp3)} size="T200">
                    <NativeLinkifiedText text={topic} />
                  </Text>
                )}
              </Box>
              {canEdit && (
                <Box gap="200">
                  <Button
                    className={SettingsTonalButton}
                    size="300"
                    variant="Secondary"
                    fill="Soft"
                    outlined
                    radii="300"
                    before={<Icon size="100" src={Icons.Pencil} />}
                    onClick={() => setEdit(true)}
                  >
                    <Text size="B300">Edit</Text>
                  </Button>
                </Box>
              )}
            </Box>
            <Box shrink="No">
              <Avatar style={avatarLadderStyle('hero')}>
                <RoomAvatar
                  roomId={room.roomId}
                  src={avatarUrl}
                  alt={name}
                  renderFallback={() => (
                    <RoomIcon
                      roomType={room.getType()}
                      size="400"
                      joinRule={joinRulePresentation}
                      filled
                    />
                  )}
                />
              </Avatar>
            </Box>
          </Box>
        )}
      </SequenceCard>
    </SettingsSection>
  );
}
