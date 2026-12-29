import React, { FormEventHandler, useCallback, useId, useMemo, useState } from 'react';
import { Icon, Icons } from 'folds';
import { nameInitials } from '../../utils/common';
import { BreakWord } from '../../styles/Text.css';
import { NativeLinkifiedText } from '../../features/room/nativeTimelineFormattedBody';
import { ContainerColor } from '../../styles/ContainerColor.css';
import { useFilePicker } from '../../hooks/useFilePicker';
import { useObjectURL } from '../../hooks/useObjectURL';
import { createUploadAtom, UploadSuccess } from '../../state/upload';
import { CompactUploadCardRenderer } from '../upload-card';
import { useMediaAuthentication } from '../../hooks/useMediaAuthentication';
import { PackMetaReader } from '../../plugins/custom-emoji';
import { resolveOptionalMatrixMediaUrl } from '../../matrix/media';
import { useNativeMatrixMediaSrc } from '../../hooks/useNativeMatrixMediaSrc';
import { Avatar, AvatarFallback, AvatarImage, Box, Button, Input, Text, TextArea } from '../ui';

type ImagePackAvatarProps = {
  url?: string;
  name?: string;
};
function ImagePackAvatar({ url, name }: ImagePackAvatarProps) {
  const resolvedUrl = useNativeMatrixMediaSrc(url);
  return (
    <Avatar size="500" className={ContainerColor({ variant: 'Secondary' })}>
      {resolvedUrl ? (
        <AvatarImage src={resolvedUrl} alt={name ?? 'Unknown'} />
      ) : (
        <AvatarFallback>
          <Text size="H2">{nameInitials(name ?? 'Unknown')}</Text>
        </AvatarFallback>
      )}
    </Avatar>
  );
}

type ImagePackProfileProps = {
  meta: PackMetaReader;
  canEdit?: boolean;
  onEdit?: () => void;
};
export function ImagePackProfile({ meta, canEdit, onEdit }: ImagePackProfileProps) {
  const useAuthentication = useMediaAuthentication();
  const avatarUrl = resolveOptionalMatrixMediaUrl(meta.avatar, { useAuthentication });

  return (
    <Box gap="400">
      <Box grow="Yes" direction="Column" gap="300">
        <Box direction="Column" gap="100">
          <Text className={BreakWord} size="H5">
            {meta.name ?? 'Unknown'}
          </Text>
          {meta.attribution && (
            <Text className={BreakWord} size="T200">
              <NativeLinkifiedText text={meta.attribution} />
            </Text>
          )}
        </Box>
        {canEdit && (
          <Box gap="200">
            <Button
              size="300"
              variant="Secondary"
              fill="Soft"
              radii="300"
              before={<Icon size="50" src={Icons.Pencil} />}
              onClick={onEdit}
              outlined
            >
              <Text size="B300">Edit</Text>
            </Button>
          </Box>
        )}
      </Box>
      <Box shrink="No">
        <ImagePackAvatar url={avatarUrl} name={meta.name} />
      </Box>
    </Box>
  );
}

type ImagePackProfileEditProps = {
  meta: PackMetaReader;
  onCancel: () => void;
  onSave: (meta: PackMetaReader) => void;
};
export function ImagePackProfileEdit({ meta, onCancel, onSave }: ImagePackProfileEditProps) {
  const nameInputId = useId();
  const attributionId = useId();
  const useAuthentication = useMediaAuthentication();
  const [avatar, setAvatar] = useState(meta.avatar);

  const avatarUrl = resolveOptionalMatrixMediaUrl(avatar, { useAuthentication });

  const [imageFile, setImageFile] = useState<File>();
  const avatarFileUrl = useObjectURL(imageFile);
  const uploadingAvatar = avatarFileUrl ? avatar === meta.avatar : false;
  const uploadAtom = useMemo(() => {
    if (imageFile) return createUploadAtom(imageFile);
    return undefined;
  }, [imageFile]);

  const pickFile = useFilePicker(setImageFile, false);

  const handleRemoveUpload = useCallback(() => {
    setImageFile(undefined);
    setAvatar(meta.avatar);
  }, [meta.avatar]);

  const handleUploaded = useCallback((upload: UploadSuccess) => {
    setAvatar(upload.mxc);
  }, []);

  const handleSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (uploadingAvatar) return;

    const target = evt.target as HTMLFormElement | undefined;
    const nameInput = target?.nameInput as HTMLInputElement | undefined;
    const attributionTextArea = target?.attributionTextArea as HTMLTextAreaElement | undefined;
    if (!nameInput || !attributionTextArea) return;

    const name = nameInput.value.trim();
    const attribution = attributionTextArea.value.trim();
    if (!name) return;

    const metaReader = new PackMetaReader({
      ...meta.content,
      avatar_url: avatar,
      display_name: name,
      attribution,
    });
    onSave(metaReader);
  };

  return (
    <Box as="form" onSubmit={handleSubmit} direction="Column" gap="400">
      <Box gap="400">
        <Box grow="Yes" direction="Column" gap="100">
          <Text size="L400">Pack Avatar</Text>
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
                type="button"
                size="300"
                variant="Secondary"
                fill="Soft"
                outlined
                radii="300"
                onClick={() => pickFile('image/*')}
              >
                <Text size="B300">Upload</Text>
              </Button>
              {!avatar && meta.avatar && (
                <Button
                  type="button"
                  size="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  radii="300"
                  onClick={() => setAvatar(meta.avatar)}
                >
                  <Text size="B300">Reset</Text>
                </Button>
              )}
              {avatar && (
                <Button
                  type="button"
                  size="300"
                  variant="Critical"
                  fill="Soft"
                  outlined
                  radii="300"
                  onClick={() => setAvatar(undefined)}
                >
                  <Text size="B300">Remove</Text>
                </Button>
              )}
            </Box>
          )}
        </Box>
        <Box shrink="No">
          <ImagePackAvatar url={avatarFileUrl ?? avatarUrl} name={meta.name} />
        </Box>
      </Box>
      <Box direction="Inherit" gap="100">
        <Text as="label" htmlFor={nameInputId} size="L400">
          Name
        </Text>
        <Input
          id={nameInputId}
          name="nameInput"
          defaultValue={meta.name}
          variant="Background"
          outlined
          radii="300"
          required
        />
      </Box>
      <Box direction="Inherit" gap="100">
        <Text as="label" htmlFor={attributionId} size="L400">
          Attribution
        </Text>
        <TextArea
          id={attributionId}
          name="attributionTextArea"
          defaultValue={meta.attribution}
          variant="Background"
          outlined
          radii="300"
        />
      </Box>
      <Box gap="300">
        <Button
          type="reset"
          onClick={onCancel}
          variant="Secondary"
          fill="Soft"
          outlined
          size="300"
          radii="300"
        >
          <Text size="B300">Cancel</Text>
        </Button>
        <Button
          type="submit"
          variant="Primary"
          fill="Solid"
          size="300"
          radii="300"
          disabled={uploadingAvatar}
        >
          <Text size="B300">Save</Text>
        </Button>
      </Box>
    </Box>
  );
}
