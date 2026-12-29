import React, { RefObject, useEffect, useMemo, useRef } from 'react';
import { Icon, Icons, Box, Button, IconButton, Line, Spinner, Text } from '../../components/ui';
import { config, toRem } from '../../theme';
import { useAtomValue } from 'jotai';
import { useVirtualizer } from '@tanstack/react-virtual';
import { useInfiniteQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router-dom';
import { PageHero, PageHeroEmpty, PageHeroSection } from '../../components/page';
import { _SearchPathSearchParams } from '../../pages/paths';
import { useSetting } from '../../state/hooks/settings';
import { settingsAtom } from '../../state/settings';
import { useOpenAppSettings } from '../../state/appSettings';
import { SettingsPages } from '../settings/settingsPages';
import { isNativeMatrixSession } from '../verification/nativeVerification';
import { SequenceCard } from '../../components/sequence-card';
import { useRoomNavigate } from '../../hooks/useRoomNavigate';
import { ScrollTopContainer } from '../../components/scroll-top-container';
import { ContainerColor } from '../../styles/ContainerColor.css';
import { InlineMessage } from '../../components/inline-message';
import { composerErrorMessage } from '../room/composerSendError';
import * as depthCss from '../../styles/Depth.css';
import { decodeSearchParamValueArray, encodeSearchParamValueArray } from '../../pages/pathUtils';
import { useRooms } from '../../state/hooks/roomList';
import { allRoomsAtom } from '../../state/room-list/roomList';
import { mDirectAtom } from '../../state/mDirectList';
import {
  MessageSearchParams,
  ResultGroup,
  ResultItem,
  type SearchResult,
  useMessageSearch,
} from './useMessageSearch';
import { SearchResultGroup } from './SearchResultGroup';
import { SearchInput } from './SearchInput';
import { SearchFilters } from './SearchFilters';
import { VirtualTile } from '../../components/virtualizer';
import { filterMessageSearchGroups } from '../../utils/messageSearchFilters';
import {
  isRoomAttachmentListingEnabled,
  isRoomAttachmentListingKind,
  listingQueryRange,
  listRoomAttachments,
} from './roomMediaListing';

import { getNativeRoom } from '../../native/nativeSession';
const useSearchPathSearchParams = (searchParams: URLSearchParams): _SearchPathSearchParams =>
  useMemo(
    () => ({
      global: searchParams.get('global') ?? undefined,
      term: searchParams.get('term') ?? undefined,
      order: searchParams.get('order') ?? undefined,
      rooms: searchParams.get('rooms') ?? undefined,
      senders: searchParams.get('senders') ?? undefined,
      type: searchParams.get('type') ?? undefined,
      from: searchParams.get('from') ?? undefined,
      to: searchParams.get('to') ?? undefined,
    }),
    [searchParams]
  );

type MessageSearchProps = {
  defaultRoomsFilterName: string;
  allowGlobal?: boolean;
  rooms: string[];
  senders?: string[];
  scrollRef: RefObject<HTMLDivElement | null>;
};
export function MessageSearch({
  defaultRoomsFilterName,
  allowGlobal,
  rooms,
  senders,
  scrollRef,
}: MessageSearchProps) {
  const mDirects = useAtomValue(mDirectAtom);
  const allRooms = useRooms(allRoomsAtom, mDirects);
  const [mediaAutoLoad] = useSetting(settingsAtom, 'mediaAutoLoad');
  const [legacyUsernameColor] = useSetting(settingsAtom, 'legacyUsernameColor');
  const [indexedMessageSearch] = useSetting(settingsAtom, 'indexedMessageSearch');
  const openAppSettings = useOpenAppSettings();
  const nativeSession = isNativeMatrixSession();

  const [hour24Clock] = useSetting(settingsAtom, 'hour24Clock');
  const [dateFormatString] = useSetting(settingsAtom, 'dateFormatString');

  const searchInputRef = useRef<HTMLInputElement>(null);
  const scrollTopAnchorRef = useRef<HTMLDivElement>(null);
  const [searchParams, setSearchParams] = useSearchParams();
  const searchPathSearchParams = useSearchPathSearchParams(searchParams);
  const { navigateRoom } = useRoomNavigate();

  const searchParamRooms = useMemo(() => {
    if (searchPathSearchParams.rooms) {
      const joinedRoomIds = decodeSearchParamValueArray(searchPathSearchParams.rooms).filter(
        (rId) => allRooms.includes(rId)
      );
      return joinedRoomIds;
    }
    return undefined;
  }, [allRooms, searchPathSearchParams.rooms]);
  const searchParamsSenders = useMemo(() => {
    if (searchPathSearchParams.senders) {
      return decodeSearchParamValueArray(searchPathSearchParams.senders);
    }
    return undefined;
  }, [searchPathSearchParams.senders]);

  const requestedTerm = searchPathSearchParams.term?.trim() || undefined;

  const msgSearchParams: MessageSearchParams = useMemo(() => {
    const isGlobal = searchPathSearchParams.global === 'true';
    const defaultRooms = isGlobal ? undefined : rooms;

    return {
      term: requestedTerm,
      order: nativeSession ? 'recent' : (searchPathSearchParams.order ?? 'recent'),
      rooms: searchParamRooms ?? defaultRooms,
      senders: searchParamsSenders ?? senders,
    };
  }, [
    requestedTerm,
    searchParamRooms,
    searchParamsSenders,
    rooms,
    senders,
    nativeSession,
    searchPathSearchParams.global,
    searchPathSearchParams.order,
  ]);

  const listingActive = isRoomAttachmentListingEnabled({
    term: msgSearchParams.term,
    type: searchPathSearchParams.type,
    rooms: msgSearchParams.rooms,
  });
  const listingRange = listingActive
    ? listingQueryRange(searchPathSearchParams.from, searchPathSearchParams.to)
    : undefined;
  const keywordSearchEnabled = !!msgSearchParams.term && (!nativeSession || indexedMessageSearch);
  const listingSearchEnabled = listingActive && nativeSession && !!listingRange;

  const searchMessages = useMessageSearch(msgSearchParams);

  const { status, data, error, fetchNextPage, hasNextPage, isFetchingNextPage } = useInfiniteQuery({
    enabled: keywordSearchEnabled || listingSearchEnabled,
    queryKey: listingSearchEnabled
      ? [
          'room-attachment-listing',
          msgSearchParams.rooms,
          searchPathSearchParams.type,
          listingRange?.fromTs,
          listingRange?.toTs,
        ]
      : [
          'search',
          msgSearchParams.term,
          msgSearchParams.order,
          msgSearchParams.rooms,
          msgSearchParams.senders,
        ],
    queryFn: ({ pageParam }) => {
      if (
        listingSearchEnabled &&
        listingRange &&
        isRoomAttachmentListingKind(searchPathSearchParams.type)
      ) {
        const roomId = msgSearchParams.rooms?.[0];
        if (!roomId) {
          return Promise.resolve({
            highlights: [],
            groups: [],
            nextToken: undefined,
          } as SearchResult);
        }
        return listRoomAttachments({
          roomId,
          kind: searchPathSearchParams.type,
          fromTs: listingRange.fromTs,
          toTs: listingRange.toTs,
        });
      }
      return searchMessages(pageParam);
    },
    initialPageParam: '',
    getNextPageParam: (lastPage) => lastPage.nextToken,
  });

  const rawGroups = useMemo(() => data?.pages.flatMap((result) => result.groups) ?? [], [data]);
  const groups = useMemo(
    () =>
      filterMessageSearchGroups<ResultItem, ResultGroup>(rawGroups, {
        type: searchPathSearchParams.type,
        fromDate: listingSearchEnabled ? listingRange?.fromDate : searchPathSearchParams.from,
        toDate: listingSearchEnabled ? listingRange?.toDate : searchPathSearchParams.to,
      }),
    [
      rawGroups,
      searchPathSearchParams.type,
      searchPathSearchParams.from,
      searchPathSearchParams.to,
      listingSearchEnabled,
      listingRange?.fromDate,
      listingRange?.toDate,
    ]
  );
  const highlights = useMemo(() => {
    const mixed = data?.pages.flatMap((result) => result.highlights);
    return Array.from(new Set(mixed));
  }, [data]);

  const virtualizer = useVirtualizer({
    count: groups.length,
    getScrollElement: () => scrollRef.current,
    estimateSize: () => 40,
    overscan: 1,
  });
  const vItems = virtualizer.getVirtualItems();

  const handleSearch = (term: string) => {
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('term');
      newParams.append('term', term);
      return newParams;
    });
  };
  const handleSearchClear = () => {
    if (searchInputRef.current) {
      searchInputRef.current.value = '';
    }
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('term');
      return newParams;
    });
  };

  const handleSelectedRoomsChange = (selectedRooms?: string[]) => {
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('rooms');
      if (selectedRooms && selectedRooms.length > 0) {
        newParams.append('rooms', encodeSearchParamValueArray(selectedRooms));
      }
      return newParams;
    });
  };
  const handleGlobalChange = (global?: boolean) => {
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('global');
      if (global) {
        newParams.append('global', 'true');
      }
      return newParams;
    });
  };

  const handleOrderChange = (order?: string) => {
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('order');
      if (order) {
        newParams.append('order', order);
      }
      return newParams;
    });
  };
  const handleTypeChange = (type?: string) => {
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('type');
      if (type && type !== 'all') {
        newParams.append('type', type);
      }
      return newParams;
    });
  };
  const handleSendersChange = (nextSenders?: string[]) => {
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('senders');
      if (nextSenders && nextSenders.length > 0) {
        newParams.append('senders', encodeSearchParamValueArray(nextSenders));
      }
      return newParams;
    });
  };
  const handleDateRangeChange = (fromDate?: string, toDate?: string) => {
    setSearchParams((prevParams) => {
      const newParams = new URLSearchParams(prevParams);
      newParams.delete('from');
      newParams.delete('to');
      if (fromDate) {
        newParams.append('from', fromDate);
      }
      if (toDate) {
        newParams.append('to', toDate);
      }
      return newParams;
    });
  };

  const lastVItem = vItems[vItems.length - 1];
  const lastVItemIndex: number | undefined = lastVItem?.index;
  const lastGroupIndex = groups.length - 1;
  useEffect(() => {
    if (
      lastGroupIndex > -1 &&
      lastGroupIndex === lastVItemIndex &&
      !isFetchingNextPage &&
      hasNextPage
    ) {
      fetchNextPage();
    }
  }, [lastVItemIndex, lastGroupIndex, fetchNextPage, isFetchingNextPage, hasNextPage]);

  return (
    <Box direction="Column" gap="700">
      <ScrollTopContainer scrollRef={scrollRef} anchorRef={scrollTopAnchorRef}>
        <IconButton
          className={depthCss.quietInteractiveSurface}
          onClick={() => virtualizer.scrollToOffset(0)}
          variant="SurfaceVariant"
          radii="Pill"
          outlined
          size="300"
          aria-label="Scroll to Top"
        >
          <Icon src={Icons.ChevronTop} size="300" />
        </IconButton>
      </ScrollTopContainer>
      <Box ref={scrollTopAnchorRef} direction="Column" gap="300">
        <SearchInput
          active={!!requestedTerm || listingSearchEnabled}
          loading={status === 'pending'}
          disabled={nativeSession && !indexedMessageSearch && !listingSearchEnabled}
          disabledReason={
            nativeSession && !indexedMessageSearch && !listingSearchEnabled
              ? 'Indexed message search is off. Turn it on in Settings → Advanced → Experimental and reload the session. There is no homeserver search fallback.'
              : undefined
          }
          searchInputRef={searchInputRef}
          onSearch={handleSearch}
          onReset={handleSearchClear}
        />
        {nativeSession && !indexedMessageSearch && !listingSearchEnabled && (
          <Box>
            <Button
              type="button"
              size="300"
              radii="300"
              variant="Secondary"
              fill="Soft"
              outlined
              onClick={() =>
                openAppSettings({
                  page: SettingsPages.AdvancedPage,
                  setting: 'Indexed message search',
                })
              }
            >
              <Text size="B300">Open settings</Text>
            </Button>
          </Box>
        )}
        <SearchFilters
          defaultRoomsFilterName={defaultRoomsFilterName}
          allowGlobal={allowGlobal}
          roomList={searchPathSearchParams.global === 'true' ? allRooms : rooms}
          selectedRooms={searchParamRooms}
          onSelectedRoomsChange={handleSelectedRoomsChange}
          global={searchPathSearchParams.global === 'true'}
          onGlobalChange={handleGlobalChange}
          order={msgSearchParams.order}
          onOrderChange={handleOrderChange}
          recentOnly={nativeSession}
          type={searchPathSearchParams.type}
          onTypeChange={handleTypeChange}
          senders={searchParamsSenders}
          onSendersChange={handleSendersChange}
          fromDate={searchPathSearchParams.from}
          toDate={searchPathSearchParams.to}
          onDateRangeChange={handleDateRangeChange}
        />
      </Box>

      {!requestedTerm && !listingSearchEnabled && status === 'pending' && (
        <PageHeroEmpty>
          <PageHeroSection>
            <PageHero
              icon={<Icon size="600" src={Icons.Message} />}
              title="Search Messages"
              subTitle="Find messages by keyword, or pick Media or Files in this room (defaults to the last 7 days)."
            />
          </PageHeroSection>
        </PageHeroEmpty>
      )}

      {listingSearchEnabled && groups.length === 0 && status === 'pending' && (
        <Box
          className={ContainerColor({ variant: 'SurfaceVariant' })}
          style={{ padding: config.space.S300, borderRadius: config.radii.R400 }}
          alignItems="Center"
          gap="200"
        >
          <Icon size="200" src={Icons.Search} />
          <Text>Listing attachments in this room…</Text>
        </Box>
      )}

      {(requestedTerm || listingSearchEnabled) && groups.length === 0 && status === 'success' && (
        <Box
          className={ContainerColor({ variant: 'Warning' })}
          style={{ padding: config.space.S300, borderRadius: config.radii.R400 }}
          alignItems="Center"
          gap="200"
        >
          <Icon size="200" src={Icons.Info} />
          <Text>
            {requestedTerm ? (
              <>
                No results found for <b>{`"${requestedTerm}"`}</b>
              </>
            ) : (
              'No matching attachments in the scanned window (this room, this date range, recent history). Adjust From/To or use Last 7 days.'
            )}
          </Text>
        </Box>
      )}

      {((requestedTerm && status === 'pending') || (groups.length > 0 && vItems.length === 0)) && (
        <Box direction="Column" gap="100">
          {[...Array(8).keys()].map((key) => (
            <SequenceCard variant="SurfaceVariant" key={key} style={{ minHeight: toRem(80) }} />
          ))}
        </Box>
      )}

      {vItems.length > 0 && (
        <Box direction="Column" gap="300">
          <Box direction="Column" gap="200">
            <Text size="H5">
              {requestedTerm
                ? `Results for "${requestedTerm}"`
                : searchPathSearchParams.type === 'files'
                  ? 'Files in this room'
                  : 'Media in this room'}
            </Text>
            <Line size="300" variant="Surface" />
          </Box>
          <div
            style={{
              position: 'relative',
              height: virtualizer.getTotalSize(),
            }}
          >
            {vItems.map((vItem) => {
              const group = groups[vItem.index];
              if (!group) return null;
              const groupRoom = getNativeRoom(group.roomId);
              if (!groupRoom) return null;

              return (
                <VirtualTile
                  virtualItem={vItem}
                  style={{ paddingBottom: config.space.S500 }}
                  ref={virtualizer.measureElement}
                  key={vItem.index}
                >
                  <SearchResultGroup
                    room={groupRoom}
                    highlights={highlights}
                    items={group.items}
                    mediaAutoLoad={mediaAutoLoad}
                    onOpen={navigateRoom}
                    legacyUsernameColor={legacyUsernameColor || mDirects.has(groupRoom.roomId)}
                    hour24Clock={hour24Clock}
                    dateFormatString={dateFormatString}
                  />
                </VirtualTile>
              );
            })}
          </div>
          {isFetchingNextPage && (
            <Box justifyContent="Center" alignItems="Center">
              <Spinner size="600" variant="Secondary" />
            </Box>
          )}
        </Box>
      )}

      {error && (
        <Box
          style={{
            padding: config.space.S300,
            borderRadius: config.radii.R400,
          }}
          direction="Column"
          gap="200"
          alignItems="Start"
        >
          <InlineMessage tone="critical">
            {composerErrorMessage(error, 'Could not search messages. Try again.')}
          </InlineMessage>
        </Box>
      )}
    </Box>
  );
}
