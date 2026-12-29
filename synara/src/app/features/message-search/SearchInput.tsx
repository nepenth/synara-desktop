import React, { FormEventHandler, RefObject, useId } from 'react';
import { Icon, Icons, Box, Button, Input, Spinner, Text } from '../../components/ui';
import { config } from '../../theme';
import * as depthCss from '../../styles/Depth.css';

type SearchProps = {
  active?: boolean;
  loading?: boolean;
  disabled?: boolean;
  disabledReason?: string;
  searchInputRef: RefObject<HTMLInputElement | null>;
  onSearch: (term: string) => void;
  onReset: () => void;
};
export function SearchInput({
  active,
  loading,
  disabled,
  disabledReason,
  searchInputRef,
  onSearch,
  onReset,
}: SearchProps) {
  const inputId = useId();
  const handleSearchSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    if (disabled) return;
    const { searchInput } = evt.target as HTMLFormElement & {
      searchInput: HTMLInputElement;
    };

    const searchTerm = searchInput.value.trim() || undefined;
    if (searchTerm) {
      onSearch(searchTerm);
    }
  };

  return (
    <Box as="form" direction="Column" gap="100" onSubmit={handleSearchSubmit}>
      <span data-spacing-node />
      <Text as="label" htmlFor={inputId} size="L400">
        Search
      </Text>
      <Input
        id={inputId}
        ref={searchInputRef}
        style={{ paddingRight: config.space.S300 }}
        name="searchInput"
        autoFocus
        size="500"
        variant="Background"
        outlined
        placeholder="Search for keyword"
        autoComplete="off"
        disabled={disabled}
        before={
          active && loading ? (
            <Spinner variant="Secondary" size="200" />
          ) : (
            <Icon size="200" src={Icons.Search} />
          )
        }
        after={
          active ? (
            <Button
              key="resetButton"
              className={depthCss.quietInteractiveSurface}
              type="reset"
              variant="Secondary"
              fill="Soft"
              size="300"
              radii="300"
              outlined
              after={<Icon size="50" src={Icons.Cross} />}
              onClick={onReset}
            >
              <Text size="B300">Clear</Text>
            </Button>
          ) : (
            <Button
              className={depthCss.quietInteractiveSurface}
              type="submit"
              variant="Primary"
              fill="Solid"
              size="300"
              radii="300"
              disabled={disabled}
            >
              <Text size="B300">Enter</Text>
            </Button>
          )
        }
      />
      {disabled && disabledReason ? (
        <Text size="T200" style={{ opacity: 0.8 }}>
          {disabledReason}
        </Text>
      ) : null}
    </Box>
  );
}
