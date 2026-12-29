import React, { FormEventHandler, useCallback, useMemo, useState } from 'react';
import {
  Icon,
  Icons,
  Avatar,
  AvatarFallback,
  Box,
  Button,
  IconButton,
  Input,
  Menu,
  Spinner,
  Text,
} from '../../../components/ui';
import { toRem, config } from '../../../theme';
import { ConfirmDialog } from '../../../components/confirm-dialog';
import { InlineMessage } from '../../../components/inline-message';
import type { MatrixError } from '../../../utils/matrix';
import { SequenceCard } from '../../../components/sequence-card';
import {
  ImagePack,
  ImageUsage,
  PackAddress,
  packAddressEqual,
  PackContent,
} from '../../../plugins/custom-emoji';
import { useRoom } from '../../../hooks/useRoom';
import { useRoomImagePacks } from '../../../hooks/useImagePacks';
import { LineClamp2 } from '../../../styles/Text.css';
import { SettingTile } from '../../../components/setting-tile';
import { SequenceCardStyle } from '../styles.css';
import { useMediaAuthentication } from '../../../hooks/useMediaAuthentication';
import { usePowerLevels } from '../../../hooks/usePowerLevels';
import { StateEvent } from '../../../../types/matrix/room';
import { suffixRename } from '../../../utils/common';
import { AsyncStatus, useAsyncCallback } from '../../../hooks/useAsyncCallback';
import { useAlive } from '../../../hooks/useAlive';
import { useRoomPermissions } from '../../../hooks/useRoomPermissions';
import { resolveOptionalMatrixMediaUrl } from '../../../matrix/media';
import { NativeAvatarImage } from '../../../components/NativeAvatarImage';
import { setRoomImagePackNative } from '../../room/nativeImagePack';

import { sendNativeStateEvent } from '../../../native/nativeCommands';
import { SettingsSection } from '../../../components/settings-layout';
import { composerErrorMessage } from '../../room/composerSendError';
type CreatePackTileProps = {
  packs: ImagePack[];
  roomId: string;
};
function CreatePackTile({ packs, roomId }: CreatePackTileProps) {
  const room = useRoom();
  const alive = useAlive();

  const [addState, addPack] = useAsyncCallback<void, MatrixError, [string, string]>(
    useCallback(
      async (stateKey, name) => {
        const content: PackContent = {
          pack: {
            display_name: name,
            usage: [ImageUsage.Emoticon],
          },
        };
        // V-SEND.R-PACK-WRITE: native room-pack create is fail-closed on
        // desktop. The JS sendNativeStateEvent(PoniesRoomEmotes) path is only for
        // non-native web.
        const result = await setRoomImagePackNative(roomId, stateKey, content);
        if (result === 'legacy') {
          await sendNativeStateEvent(roomId, StateEvent.PoniesRoomEmotes as any, content, stateKey);
        }
      },
      [roomId]
    )
  );

  const creating = addState.status === AsyncStatus.Loading;

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (creating) return;

    const target = evt.target as HTMLFormElement | undefined;
    const nameInput = target?.nameInput as HTMLInputElement | undefined;
    if (!nameInput) return;
    const name = nameInput?.value.trim();
    if (!name) return;

    let packKey = name.replace(/\s/g, '-');

    const hasPack = (k: string): boolean => !!packs.find((pack) => pack.address?.stateKey === k);
    if (hasPack(packKey)) {
      packKey = suffixRename(packKey, hasPack);
    }

    addPack(packKey, name).then(() => {
      if (alive()) {
        nameInput.value = '';
      }
    });
  };

  return (
    <SequenceCard
      className={SequenceCardStyle}
      variant="SurfaceVariant"
      direction="Column"
      gap="400"
    >
      <SettingTile
        title="New Pack"
        description={
          room.isSpaceRoom()
            ? 'Add a custom emoji pack to use in this space.'
            : 'Add a custom emoji pack to use in this room.'
        }
      >
        <Box
          style={{ marginTop: config.space.S200 }}
          as="form"
          onSubmit={handleSubmit}
          gap="200"
          alignItems="End"
        >
          <Box direction="Column" gap="100" grow="Yes">
            <Text as="label" htmlFor="room-packs-new-name" size="L400">
              Name
            </Text>
            <Input
              id="room-packs-new-name"
              name="nameInput"
              required
              size="400"
              variant="Secondary"
              radii="300"
              outlined
              readOnly={creating}
            />
            {addState.status === AsyncStatus.Error && (
              <InlineMessage tone="critical">
                {composerErrorMessage(addState.error, 'Synara could not add the pack. Try again.')}
              </InlineMessage>
            )}
          </Box>
          <Button
            variant="Primary"
            radii="300"
            type="submit"
            disabled={creating}
            before={creating && <Spinner size="200" variant="Primary" fill="Solid" />}
          >
            <Text size="B400">Create</Text>
          </Button>
        </Box>
      </SettingTile>
    </SequenceCard>
  );
}

type RoomPacksProps = {
  onViewPack: (imagePack: ImagePack) => void;
};
export function RoomPacks({ onViewPack }: RoomPacksProps) {
  const useAuthentication = useMediaAuthentication();
  const room = useRoom();
  const alive = useAlive();

  const powerLevels = usePowerLevels(room);

  const permissions = useRoomPermissions(powerLevels);
  const canEdit = permissions.stateEvent(StateEvent.PoniesRoomEmotes);

  const unfilteredPacks = useRoomImagePacks(room);
  const packs = useMemo(() => unfilteredPacks.filter((pack) => !pack.deleted), [unfilteredPacks]);

  const [removedPacks, setRemovedPacks] = useState<PackAddress[]>([]);
  const [confirmDeleteOpen, setConfirmDeleteOpen] = useState(false);
  const hasChanges = removedPacks.length > 0;

  const [applyState, applyChanges] = useAsyncCallback(
    useCallback(async () => {
      for (let i = 0; i < removedPacks.length; i += 1) {
        const addr = removedPacks[i];
        // V-SEND.R-PACK-WRITE: native room-pack delete (empty content) is
        // fail-closed on desktop. The JS sendNativeStateEvent(PoniesRoomEmotes)
        // path is only for non-native web.
        // eslint-disable-next-line no-await-in-loop
        const result = await setRoomImagePackNative(room.roomId, addr.stateKey, {});
        if (result === 'legacy') {
          // eslint-disable-next-line no-await-in-loop
          await sendNativeStateEvent(
            room.roomId,
            StateEvent.PoniesRoomEmotes as any,
            {},
            addr.stateKey
          );
        }
      }
    }, [room, removedPacks])
  );
  const applyingChanges = applyState.status === AsyncStatus.Loading;

  const handleRemove = (address: PackAddress) => {
    setRemovedPacks((addresses) => [...addresses, address]);
  };

  const handleUndoRemove = (address: PackAddress) => {
    setRemovedPacks((addresses) => addresses.filter((addr) => !packAddressEqual(addr, address)));
  };

  const handleCancelChanges = () => setRemovedPacks([]);

  const handleApplyChanges = () => {
    applyChanges().then(() => {
      if (alive()) {
        setRemovedPacks([]);
        setConfirmDeleteOpen(false);
      }
    });
  };

  const renderPack = (pack: ImagePack) => {
    const avatarMxc = pack.getAvatarUrl(ImageUsage.Emoticon);
    const avatarUrl = resolveOptionalMatrixMediaUrl(avatarMxc, { useAuthentication });
    const { address } = pack;
    if (!address) return null;
    const removed = !!removedPacks.find((addr) => packAddressEqual(addr, address));

    return (
      <SequenceCard
        key={pack.id}
        className={SequenceCardStyle}
        variant={removed ? 'Critical' : 'SurfaceVariant'}
        direction="Column"
        gap="400"
      >
        <SettingTile
          title={
            <span style={{ textDecoration: removed ? 'line-through' : undefined }}>
              {pack.meta.name ?? 'Unknown'}
            </span>
          }
          description={<span className={LineClamp2}>{pack.meta.attribution}</span>}
          before={
            <Box alignItems="Center" gap="300">
              {canEdit &&
                (removed ? (
                  <IconButton
                    size="300"
                    radii="Pill"
                    variant="Critical"
                    onClick={() => handleUndoRemove(address)}
                    disabled={applyingChanges}
                    aria-label={`Restore ${pack.meta.name ?? 'pack'}`}
                  >
                    <Icon src={Icons.Plus} size="100" />
                  </IconButton>
                ) : (
                  <IconButton
                    size="300"
                    radii="Pill"
                    variant="Secondary"
                    onClick={() => handleRemove(address)}
                    disabled={applyingChanges}
                    aria-label={`Remove ${pack.meta.name ?? 'pack'}`}
                  >
                    <Icon src={Icons.Cross} size="100" />
                  </IconButton>
                ))}
              <Avatar size="300" radii="300">
                {avatarUrl ? (
                  <NativeAvatarImage style={{ objectFit: 'contain' }} src={avatarUrl} />
                ) : (
                  <AvatarFallback>
                    <Icon size="400" src={Icons.Smile} filled />
                  </AvatarFallback>
                )}
              </Avatar>
            </Box>
          }
          after={
            !removed && (
              <Button
                variant="Secondary"
                fill="Soft"
                size="300"
                radii="300"
                outlined
                onClick={() => onViewPack(pack)}
              >
                <Text size="B300">View</Text>
              </Button>
            )
          }
        />
      </SequenceCard>
    );
  };

  return (
    <>
      <SettingsSection title="Packs">
        {canEdit && <CreatePackTile roomId={room.roomId} packs={packs} />}
        {packs.map(renderPack)}
        {packs.length === 0 && (
          <SequenceCard
            className={SequenceCardStyle}
            variant="SurfaceVariant"
            direction="Column"
            gap="400"
          >
            <Box
              justifyContent="Center"
              direction="Column"
              gap="200"
              style={{
                padding: `${config.space.S700} ${config.space.S400}`,
                maxWidth: toRem(300),
                margin: 'auto',
              }}
            >
              <Text size="H5" align="Center">
                No Packs
              </Text>
              <Text size="T200" align="Center">
                There are no custom emoji packs to display at the moment.
              </Text>
            </Box>
          </SequenceCard>
        )}
      </SettingsSection>

      {hasChanges && (
        <Menu
          style={{
            position: 'sticky',
            padding: config.space.S200,
            paddingLeft: config.space.S400,
            bottom: config.space.S400,
            left: config.space.S400,
            right: 0,
            zIndex: 1,
          }}
          variant="Critical"
        >
          <Box alignItems="Center" gap="400">
            <Box grow="Yes" direction="Column">
              {applyState.status === AsyncStatus.Error ? (
                <Text size="T200">
                  <b>Failed to remove packs! Please try again.</b>
                </Text>
              ) : (
                <Text size="T200">
                  <b>Delete selected packs. ({removedPacks.length} selected)</b>
                </Text>
              )}
            </Box>
            <Box shrink="No" gap="200">
              <Button
                size="300"
                variant="Critical"
                fill="Soft"
                outlined
                radii="300"
                disabled={applyingChanges}
                onClick={handleCancelChanges}
              >
                <Text size="B300">Cancel</Text>
              </Button>
              <Button
                size="300"
                variant="Critical"
                fill="Soft"
                outlined
                radii="300"
                disabled={applyingChanges}
                before={applyingChanges && <Spinner variant="Critical" fill="Soft" size="100" />}
                onClick={() => setConfirmDeleteOpen(true)}
              >
                <Text size="B300">Delete</Text>
              </Button>
            </Box>
          </Box>
        </Menu>
      )}
      {confirmDeleteOpen && (
        <ConfirmDialog
          title={`Delete ${removedPacks.length} selected ${removedPacks.length === 1 ? 'pack' : 'packs'}?`}
          description={
            room.isSpaceRoom()
              ? 'Removed emoji packs will no longer be available in this space.'
              : 'Removed emoji packs will no longer be available in this room.'
          }
          confirmLabel="Delete"
          busyLabel="Deleting…"
          tone="critical"
          busy={applyingChanges}
          error={
            applyState.status === AsyncStatus.Error
              ? 'Failed to remove packs! Please try again.'
              : undefined
          }
          onConfirm={handleApplyChanges}
          onCancel={() => setConfirmDeleteOpen(false)}
        />
      )}
    </>
  );
}
