import React, { ChangeEventHandler, useRef } from 'react';
import { Input, Icon, Icons, Text } from 'folds';
import { mobileOrTablet } from '../../../utils/user-agent';
import { Button } from '../../ui';

type SearchInputProps = {
  query?: string;
  onChange: ChangeEventHandler<HTMLInputElement>;
  allowTextCustomEmoji?: boolean;
  onTextCustomEmojiSelect?: (text: string) => void;
};
export function SearchInput({
  query,
  onChange,
  allowTextCustomEmoji,
  onTextCustomEmojiSelect,
}: SearchInputProps) {
  const inputRef = useRef<HTMLInputElement>(null);

  const handleReact = () => {
    const textEmoji = inputRef.current?.value.trim();
    if (!textEmoji) return;
    onTextCustomEmojiSelect?.(textEmoji);
  };

  return (
    <Input
      ref={inputRef}
      variant="Background"
      outlined
      size="400"
      placeholder={allowTextCustomEmoji ? 'Search or Text Reaction' : 'Search'}
      maxLength={50}
      after={
        allowTextCustomEmoji && query ? (
          <Button
            type="button"
            size="300"
            variant="Primary"
            fill="Solid"
            radii="300"
            after={<Icon src={Icons.ArrowRight} size="50" />}
            onClick={handleReact}
          >
            <Text size="B300">React</Text>
          </Button>
        ) : (
          <Icon src={Icons.Search} size="50" />
        )
      }
      onChange={onChange}
      autoFocus={!mobileOrTablet()}
    />
  );
}
