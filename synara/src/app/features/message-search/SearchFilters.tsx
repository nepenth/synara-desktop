import React, {
  ChangeEventHandler,
  FormEventHandler,
  MouseEventHandler,
  useCallback,
  useEffect,
  useId,
  useMemo,
  useRef,
  useState,
} from 'react';
import {
  Icon,
  Icons,
  Badge,
  Box,
  Button,
  Chip,
  Header,
  Input,
  Line,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Scroll,
  Text,
} from '../../components/ui';
import { config, toRem } from '../../theme';
import { useTranslation } from 'react-i18next';
import FocusTrap from '../../components/FocusTrap';
import { useVirtualizer } from '@tanstack/react-virtual';
import { getRoomIconSrc } from '../../utils/room';
import { factoryRoomIdByAtoZ } from '../../utils/sort';
import {
  SearchItemStrGetter,
  UseAsyncSearchOptions,
  useAsyncSearch,
} from '../../hooks/useAsyncSearch';
import { DebounceOptions, useDebounce } from '../../hooks/useDebounce';
import { VirtualTile } from '../../components/virtualizer';
import { stopPropagation } from '../../utils/keyboard';
import {
  isLastNDaysDateRange,
  lastNDaysDateRange,
  MessageSearchTypeFilter,
  parseSenderFilter,
} from '../../utils/messageSearchFilters';
import { normalizeRoomJoinRulePresentation } from '../matrix-dto/roomJoinRule';
import * as depthCss from '../../styles/Depth.css';

import { getNativeRoom, getNativeRooms, getNativeRoomSummary } from '../../native/nativeSession';
type OrderButtonProps = {
  order?: string;
  onChange: (order?: string) => void;
  recentOnly?: boolean;
};
function OrderButton({ order, onChange, recentOnly }: OrderButtonProps) {
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  const rankOrder = !recentOnly && order === 'rank';

  const setOrder = (o?: string) => {
    setMenuAnchor(undefined);
    onChange(o);
  };
  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  return (
    <PopOut
      anchor={menuAnchor}
      align="End"
      position="Bottom"
      content={
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            onDeactivate: () => setMenuAnchor(undefined),
            clickOutsideDeactivates: true,
            escapeDeactivates: stopPropagation,
          }}
        >
          <Menu className={depthCss.floatingSurface} variant="Surface">
            <Header size="300" variant="Surface" style={{ padding: `0 ${config.space.S300}` }}>
              <Text size="L400">Sort by</Text>
            </Header>
            <Line variant="Surface" size="300" />
            <div style={{ padding: config.space.S100 }}>
              <MenuItem
                className={depthCss.quietInteractiveSurface}
                onClick={() => setOrder()}
                variant="Surface"
                size="300"
                radii="300"
                aria-pressed={!rankOrder}
                after={!rankOrder ? <Icon size="100" src={Icons.Check} /> : undefined}
              >
                <Text size="T300">Recent</Text>
              </MenuItem>
              {!recentOnly && (
                <MenuItem
                  className={depthCss.quietInteractiveSurface}
                  onClick={() => setOrder('rank')}
                  variant="Surface"
                  size="300"
                  radii="300"
                  aria-pressed={rankOrder}
                  after={rankOrder ? <Icon size="100" src={Icons.Check} /> : undefined}
                >
                  <Text size="T300">Relevance</Text>
                </MenuItem>
              )}
            </div>
          </Menu>
        </FocusTrap>
      }
    >
      <Button
        variant="Secondary"
        fill="Soft"
        outlined
        size="300"
        radii="300"
        aria-haspopup="menu"
        aria-expanded={!!menuAnchor}
        after={<Icon size="100" src={Icons.ArrowUpDown} />}
        onClick={handleOpenMenu}
      >
        {rankOrder ? <Text size="B300">Relevance</Text> : <Text size="B300">Recent</Text>}
      </Button>
    </PopOut>
  );
}

const SEARCH_OPTS: UseAsyncSearchOptions = {
  limit: 20,
  matchOptions: {
    contain: true,
  },
};
const SEARCH_DEBOUNCE_OPTS: DebounceOptions = {
  wait: 200,
};

type SelectRoomButtonProps = {
  roomList: string[];
  selectedRooms?: string[];
  onChange: (rooms?: string[]) => void;
};
function SelectRoomButton({ roomList, selectedRooms, onChange }: SelectRoomButtonProps) {
  const scrollRef = useRef<HTMLDivElement>(null);
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();
  const [localSelected, setLocalSelected] = useState(selectedRooms);

  const getRoomNameStr: SearchItemStrGetter<string> = useCallback(
    (rId) => getNativeRoom(rId)?.name ?? rId,
    []
  );

  const [searchResult, _searchRoom, resetSearch] = useAsyncSearch(
    roomList,
    getRoomNameStr,
    SEARCH_OPTS
  );
  const rooms = Array.from(searchResult?.items ?? roomList).sort(factoryRoomIdByAtoZ());

  const virtualizer = useVirtualizer({
    count: rooms.length,
    getScrollElement: () => scrollRef.current,
    estimateSize: () => 32,
    overscan: 5,
  });
  const vItems = virtualizer.getVirtualItems();

  const searchRoom = useDebounce(_searchRoom, SEARCH_DEBOUNCE_OPTS);
  const handleSearchChange: ChangeEventHandler<HTMLInputElement> = (evt) => {
    const value = evt.currentTarget.value.trim();
    if (!value) {
      resetSearch();
      return;
    }
    searchRoom(value);
  };

  const handleRoomClick: MouseEventHandler<HTMLButtonElement> = (evt) => {
    const roomId = evt.currentTarget.getAttribute('data-room-id');
    if (!roomId) return;
    if (localSelected?.includes(roomId)) {
      setLocalSelected(localSelected?.filter((rId) => rId !== roomId));
      return;
    }
    const addedRooms = [...(localSelected ?? [])];
    addedRooms.push(roomId);
    setLocalSelected(addedRooms);
  };

  const handleSave = () => {
    setMenuAnchor(undefined);
    onChange(localSelected);
  };

  const handleDeselectAll = () => {
    setMenuAnchor(undefined);
    onChange(undefined);
  };

  useEffect(() => {
    setLocalSelected(selectedRooms);
    resetSearch();
  }, [menuAnchor, selectedRooms, resetSearch]);

  const handleOpenMenu: MouseEventHandler<HTMLButtonElement> = (evt) => {
    setMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  return (
    <PopOut
      anchor={menuAnchor}
      align="Center"
      position="Bottom"
      content={
        <FocusTrap
          focusTrapOptions={{
            initialFocus: false,
            onDeactivate: () => setMenuAnchor(undefined),
            clickOutsideDeactivates: true,
            escapeDeactivates: stopPropagation,
          }}
        >
          <Menu
            className={depthCss.floatingSurface}
            variant="Surface"
            style={{ width: toRem(250) }}
          >
            <Box direction="Column" style={{ maxHeight: toRem(450), maxWidth: toRem(300) }}>
              <Box
                shrink="No"
                direction="Column"
                gap="100"
                style={{ padding: config.space.S200, paddingBottom: 0 }}
              >
                <Text size="L400">Search</Text>
                <Input
                  onChange={handleSearchChange}
                  size="300"
                  radii="300"
                  variant="Background"
                  outlined
                  aria-label="Filter rooms"
                  after={
                    searchResult && searchResult.items.length > 0 ? (
                      <Badge variant="Secondary" size="400" radii="Pill">
                        <Text size="L400">{searchResult.items.length}</Text>
                      </Badge>
                    ) : null
                  }
                />
              </Box>
              <Scroll ref={scrollRef} size="300" hideTrack>
                <Box
                  direction="Column"
                  gap="100"
                  style={{
                    padding: config.space.S200,
                    paddingRight: 0,
                  }}
                >
                  {!searchResult && <Text size="L400">Rooms</Text>}
                  {searchResult && <Text size="L400">{`Rooms for "${searchResult.query}"`}</Text>}
                  {searchResult && searchResult.items.length === 0 && (
                    <Text style={{ padding: config.space.S400 }} size="T300" align="Center">
                      No match found!
                    </Text>
                  )}
                  <div
                    style={{
                      position: 'relative',
                      height: virtualizer.getTotalSize(),
                    }}
                  >
                    {vItems.map((vItem) => {
                      const roomId = rooms[vItem.index];
                      const room = getNativeRoom(roomId);
                      if (!room) return null;
                      const selected = localSelected?.includes(roomId);

                      return (
                        <VirtualTile
                          virtualItem={vItem}
                          style={{ paddingBottom: config.space.S100 }}
                          ref={virtualizer.measureElement}
                          key={vItem.index}
                        >
                          <MenuItem
                            className={depthCss.quietInteractiveSurface}
                            data-room-id={roomId}
                            onClick={handleRoomClick}
                            variant={selected ? 'Success' : 'Surface'}
                            size="300"
                            radii="300"
                            aria-pressed={selected}
                            before={
                              <Icon
                                size="50"
                                src={getRoomIconSrc(
                                  Icons,
                                  room.getType(),
                                  normalizeRoomJoinRulePresentation(room.getJoinRule())
                                )}
                              />
                            }
                            after={selected ? <Icon size="100" src={Icons.Check} /> : undefined}
                          >
                            <Text truncate size="T300">
                              {room.name}
                            </Text>
                          </MenuItem>
                        </VirtualTile>
                      );
                    })}
                  </div>
                </Box>
              </Scroll>
              <Line variant="Surface" size="300" />
              <Box shrink="No" direction="Column" gap="100" style={{ padding: config.space.S200 }}>
                <Button
                  className={depthCss.quietInteractiveSurface}
                  size="300"
                  variant="Primary"
                  fill="Solid"
                  radii="300"
                  onClick={handleSave}
                >
                  {localSelected && localSelected.length > 0 ? (
                    <Text size="B300">Save ({localSelected.length})</Text>
                  ) : (
                    <Text size="B300">Save</Text>
                  )}
                </Button>
                <Button
                  className={depthCss.quietInteractiveSurface}
                  size="300"
                  radii="300"
                  variant="Secondary"
                  fill="Soft"
                  outlined
                  onClick={handleDeselectAll}
                  disabled={!localSelected || localSelected.length === 0}
                >
                  <Text size="B300">Deselect All</Text>
                </Button>
              </Box>
            </Box>
          </Menu>
        </FocusTrap>
      }
    >
      <Button
        className={depthCss.quietInteractiveSurface}
        onClick={handleOpenMenu}
        variant="Secondary"
        fill="Soft"
        outlined
        size="300"
        radii="300"
        aria-haspopup="menu"
        aria-expanded={!!menuAnchor}
        before={<Icon size="100" src={Icons.PlusCircle} />}
      >
        <Text size="B300">Select Rooms</Text>
      </Button>
    </PopOut>
  );
}

type SearchFiltersProps = {
  defaultRoomsFilterName: string;
  allowGlobal?: boolean;
  roomList: string[];
  selectedRooms?: string[];
  onSelectedRoomsChange: (selectedRooms?: string[]) => void;
  global?: boolean;
  onGlobalChange: (global?: boolean) => void;
  order?: string;
  onOrderChange: (order?: string) => void;
  type?: string;
  onTypeChange: (type?: string) => void;
  senders?: string[];
  onSendersChange: (senders?: string[]) => void;
  fromDate?: string;
  toDate?: string;
  onDateRangeChange: (fromDate?: string, toDate?: string) => void;
  recentOnly?: boolean;
};
export function SearchFilters({
  defaultRoomsFilterName,
  allowGlobal,
  roomList,
  selectedRooms,
  onSelectedRoomsChange,
  global,
  order,
  type,
  senders,
  fromDate,
  toDate,
  onGlobalChange,
  onOrderChange,
  onTypeChange,
  onSendersChange,
  onDateRangeChange,
  recentOnly,
}: SearchFiltersProps) {
  const { t } = useTranslation();
  const senderListId = useId();
  const senderInputId = useId();
  const fromInputId = useId();
  const toInputId = useId();
  const [senderText, setSenderText] = useState(senders?.join(', ') ?? '');
  const [fromText, setFromText] = useState(fromDate ?? '');
  const [toText, setToText] = useState(toDate ?? '');
  const senderDirty = senderText.trim() !== (senders?.join(', ') ?? '').trim();
  const datesDirty = fromText !== (fromDate ?? '') || toText !== (toDate ?? '');

  useEffect(() => {
    setSenderText(senders?.join(', ') ?? '');
  }, [senders]);

  useEffect(() => {
    setFromText(fromDate ?? '');
    setToText(toDate ?? '');
  }, [fromDate, toDate]);

  // The room facade carries no members (D15); suggest the people Core's room
  // summaries name instead: direct-message peers and room heroes.
  const senderSuggestions = useMemo(() => {
    const suggestions = new Set<string>();
    getNativeRooms().forEach((room) => {
      const summary = getNativeRoomSummary(room.roomId);
      if (summary?.directUserId) suggestions.add(summary.directUserId);
      summary?.heroes?.forEach((hero) => suggestions.add(hero.userId));
    });
    return Array.from(suggestions).sort().slice(0, 250);
  }, []);

  const typeFilters = [
    [MessageSearchTypeFilter.All, t('modernization.search.type_all', 'All')],
    [MessageSearchTypeFilter.Media, t('modernization.search.type_media', 'Media')],
    [MessageSearchTypeFilter.Files, t('modernization.search.type_files', 'Files')],
    [MessageSearchTypeFilter.Audio, t('modernization.search.type_audio', 'Audio')],
    [MessageSearchTypeFilter.Links, t('modernization.search.type_links', 'Links')],
    [MessageSearchTypeFilter.Polls, t('modernization.search.type_polls', 'Polls')],
  ] as const;

  const handleSenderSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    onSendersChange(parseSenderFilter(senderText));
  };
  const handleSenderClear = () => {
    setSenderText('');
    onSendersChange();
  };
  const handleDateSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    onDateRangeChange(fromText || undefined, toText || undefined);
  };
  const handleDateClear = () => {
    setFromText('');
    setToText('');
    onDateRangeChange();
  };
  const hasActiveFilters = Boolean(
    (selectedRooms && selectedRooms.length > 0) ||
    (type && type !== MessageSearchTypeFilter.All) ||
    (senders && senders.length > 0) ||
    fromDate ||
    toDate
  );
  const handleClearAllFilters = () => {
    onSelectedRoomsChange(undefined);
    onTypeChange(MessageSearchTypeFilter.All);
    setSenderText('');
    onSendersChange(undefined);
    setFromText('');
    setToText('');
    onDateRangeChange(undefined, undefined);
  };

  return (
    <Box direction="Column" gap="100">
      <Text size="L400">{t('modernization.search.filter_title', 'Filter')}</Text>
      <Box gap="200" wrap="Wrap">
        <Chip
          className={depthCss.quietInteractiveSurface}
          variant={!global ? 'Success' : 'Surface'}
          aria-pressed={!global}
          before={!global && <Icon size="100" src={Icons.Check} />}
          outlined
          onClick={() => onGlobalChange()}
        >
          <Text size="T200">{defaultRoomsFilterName}</Text>
        </Chip>
        {allowGlobal && (
          <Chip
            className={depthCss.quietInteractiveSurface}
            variant={global ? 'Success' : 'Surface'}
            aria-pressed={global}
            before={global && <Icon size="100" src={Icons.Check} />}
            outlined
            onClick={() => onGlobalChange(true)}
          >
            <Text size="T200">Global</Text>
          </Chip>
        )}
        <Line
          style={{ margin: `${config.space.S100} 0` }}
          direction="Vertical"
          variant="Surface"
          size="300"
        />
        {selectedRooms?.map((roomId) => {
          const room = getNativeRoom(roomId);
          if (!room) return null;

          return (
            <Chip
              key={roomId}
              className={depthCss.quietInteractiveSurface}
              variant="Success"
              outlined
              aria-label={`Remove ${room.name} filter`}
              onClick={() => onSelectedRoomsChange(selectedRooms.filter((rId) => rId !== roomId))}
              radii="Pill"
              before={
                <Icon
                  size="50"
                  src={getRoomIconSrc(
                    Icons,
                    room.getType(),
                    normalizeRoomJoinRulePresentation(room.getJoinRule())
                  )}
                />
              }
              after={<Icon size="50" src={Icons.Cross} />}
            >
              <Text size="T200">{room.name}</Text>
            </Chip>
          );
        })}
        <SelectRoomButton
          roomList={roomList}
          selectedRooms={selectedRooms}
          onChange={onSelectedRoomsChange}
        />
        <Box grow="Yes" data-spacing-node />
        {typeFilters.map(([filterType, label]) => {
          const selected = (!type && filterType === 'all') || type === filterType;
          return (
            <Chip
              key={filterType}
              className={depthCss.quietInteractiveSurface}
              variant={selected ? 'Success' : 'Surface'}
              aria-pressed={selected}
              before={selected && <Icon size="100" src={Icons.Check} />}
              outlined
              onClick={() => onTypeChange(filterType)}
            >
              <Text size="T200">{label}</Text>
            </Chip>
          );
        })}
        <OrderButton order={order} onChange={onOrderChange} recentOnly={recentOnly} />
        {hasActiveFilters && (
          <Button
            type="button"
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            onClick={handleClearAllFilters}
          >
            <Text size="B300">{t('modernization.search.clear_filters', 'Clear filters')}</Text>
          </Button>
        )}
      </Box>
      <Box gap="200" wrap="Wrap" alignItems="End">
        <Box as="form" onSubmit={handleSenderSubmit} gap="100" alignItems="End">
          <Box direction="Column" gap="100">
            <Text as="label" htmlFor={senderInputId} size="L400">
              {t('modernization.search.sender_label', 'Sender')}
            </Text>
            <Input
              id={senderInputId}
              size="300"
              radii="300"
              variant="Background"
              outlined
              list={senderListId}
              value={senderText}
              onChange={(evt) => setSenderText(evt.currentTarget.value)}
              placeholder={t(
                'modernization.search.sender_placeholder',
                '@alice:example.org, @bob:example.org'
              )}
              aria-label={t('modernization.search.sender_aria_label', 'Sender filter')}
            />
            <datalist id={senderListId}>
              {senderSuggestions.map((sender) => (
                <option key={sender} value={sender}>
                  {sender}
                </option>
              ))}
            </datalist>
          </Box>
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            type="submit"
            disabled={!senderDirty}
          >
            <Text size="B300">{t('modernization.search.apply', 'Apply')}</Text>
          </Button>
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            type="button"
            onClick={handleSenderClear}
            disabled={!senderText && !senders}
          >
            <Text size="B300">{t('modernization.search.clear', 'Clear')}</Text>
          </Button>
        </Box>
        <Box as="form" onSubmit={handleDateSubmit} gap="100" alignItems="End">
          <Box direction="Column" gap="100">
            <Text as="label" htmlFor={fromInputId} size="L400">
              {t('modernization.search.from_label', 'From')}
            </Text>
            <Input
              id={fromInputId}
              size="300"
              radii="300"
              variant="Background"
              outlined
              type="date"
              value={fromText}
              onChange={(evt) => setFromText(evt.currentTarget.value)}
              aria-label={t('modernization.search.from_aria_label', 'Search from date')}
            />
          </Box>
          <Box direction="Column" gap="100">
            <Text as="label" htmlFor={toInputId} size="L400">
              {t('modernization.search.to_label', 'To')}
            </Text>
            <Input
              id={toInputId}
              size="300"
              radii="300"
              variant="Background"
              outlined
              type="date"
              value={toText}
              onChange={(evt) => setToText(evt.currentTarget.value)}
              aria-label={t('modernization.search.to_aria_label', 'Search to date')}
            />
          </Box>
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            type="submit"
            disabled={!datesDirty}
          >
            <Text size="B300">{t('modernization.search.apply_dates', 'Apply dates')}</Text>
          </Button>
          <Button
            size="300"
            radii="300"
            variant={isLastNDaysDateRange(fromDate, toDate, 7) ? 'Success' : 'Secondary'}
            fill="Soft"
            outlined
            type="button"
            aria-pressed={isLastNDaysDateRange(fromDate, toDate, 7)}
            onClick={() => {
              const range = lastNDaysDateRange(7);
              setFromText(range.fromDate);
              setToText(range.toDate);
              onDateRangeChange(range.fromDate, range.toDate);
            }}
          >
            <Text size="B300">{t('modernization.search.last_seven_days', 'Last 7 days')}</Text>
          </Button>
          <Button
            size="300"
            radii="300"
            variant="Secondary"
            fill="Soft"
            outlined
            type="button"
            onClick={handleDateClear}
            disabled={!fromText && !toText && !fromDate && !toDate}
          >
            <Text size="B300">{t('modernization.search.clear_dates', 'Clear dates')}</Text>
          </Button>
        </Box>
      </Box>
    </Box>
  );
}
