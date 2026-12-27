import React, {
  FormEventHandler,
  MouseEventHandler,
  RefObject,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
} from 'react';
import {
  Box,
  Button,
  Icon,
  IconButton,
  Icons,
  Input,
  Line,
  Menu,
  MenuItem,
  PopOut,
  RectCords,
  Scroll,
  Spinner,
  Text,
  config,
  toRem,
} from 'folds';
import { useNavigate, useParams, useSearchParams } from 'react-router-dom';
import FocusTrap from '../../../components/FocusTrap';
import { useAtomValue } from 'jotai';
import { useQuery } from '@tanstack/react-query';
import {
  Page,
  PageContent,
  PageContentCenter,
  PageHeader,
  useHasCollapsibleRoomList,
} from '../../../components/page';
import { RoomTopicViewer } from '../../../components/room-topic-viewer';
import { RoomCard, RoomCardBase, RoomCardGrid } from '../../../components/room-card';
import { ExploreServerPathSearchParams } from '../../paths';
import { getExploreServerPath, withSearchParam } from '../../pathUtils';
import * as css from './style.css';
import { allRoomsAtom } from '../../../state/room-list/roomList';
import { useRoomNavigate } from '../../../hooks/useRoomNavigate';
import { stopPropagation } from '../../../utils/keyboard';
import { ScreenSize, useScreenSizeContext } from '../../../hooks/useScreenSize';
import { BackRouteHandler } from '../../../components/BackRouteHandler';
import * as depthCss from '../../../styles/Depth.css';
import { isSynaraDesktop, invokeDesktopWithAvailability } from '../../../utils/desktop';
import {
  createNativeRoomDirectoryOwner,
  readNativeRoomDirectorySession,
} from './nativeRoomDirectoryOwner';
import type { DirectoryProtocolInstance, DirectoryRoomType } from '../../../features/matrix-dto';
import { ShowRoomListButton } from '../../../features/room-list-pane/RoomListToggleButton';
import { InlineMessage } from '../../../components/inline-message';
import { composerErrorMessage } from '../../../features/room/composerSendError';

const useServerSearchParams = (searchParams: URLSearchParams): ExploreServerPathSearchParams =>
  useMemo(
    () => ({
      limit: searchParams.get('limit') ?? undefined,
      since: searchParams.get('since') ?? undefined,
      term: searchParams.get('term') ?? undefined,
      type: searchParams.get('type') ?? undefined,
      instance: searchParams.get('instance') ?? undefined,
    }),
    [searchParams]
  );

type RoomTypeFilter = {
  title: string;
  value: string | undefined;
};
const useRoomTypeFilters = (): RoomTypeFilter[] =>
  useMemo(
    () => [
      {
        title: 'All',
        value: undefined,
      },
      {
        title: 'Spaces',
        value: 'space',
      },
      {
        title: 'Rooms',
        value: 'room',
      },
    ],
    []
  );

const FALLBACK_ROOMS_LIMIT = 24;

type SearchProps = {
  active?: boolean;
  loading?: boolean;
  searchInputRef: RefObject<HTMLInputElement | null>;
  onSearch: (term: string) => void;
  onReset: () => void;
};
function Search({ active, loading, searchInputRef, onSearch, onReset }: SearchProps) {
  const handleSearchSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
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
      <Text size="L400">Search</Text>
      <Input
        ref={searchInputRef}
        style={{ paddingRight: config.space.S300 }}
        name="searchInput"
        size="500"
        variant="Background"
        outlined
        placeholder="Search for keyword"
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
              className={depthCss.quietInteractiveSurface}
              type="button"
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
            >
              <Text size="B300">Enter</Text>
            </Button>
          )
        }
      />
    </Box>
  );
}

const DEFAULT_INSTANCE_NAME = 'Matrix';
function ThirdPartyProtocolsSelector({
  instanceId,
  onChange,
  instances,
}: {
  instanceId?: string;
  onChange: (instanceId?: string) => void;
  instances?: DirectoryProtocolInstance[];
}) {
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();

  const handleInstanceSelect: MouseEventHandler<HTMLButtonElement> = (evt): void => {
    const insId = evt.currentTarget.getAttribute('data-instance-id') ?? undefined;
    onChange(insId);
    setMenuAnchor(undefined);
  };

  const handleOpenMenu: MouseEventHandler<HTMLElement> = (evt) => {
    setMenuAnchor(evt.currentTarget.getBoundingClientRect());
  };

  if (!instances || instances.length === 0) return null;
  const selectedInstance = instances.find((instance) => instanceId === instance.instanceId);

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
          <Menu variant="Surface" className={depthCss.floatingSurface}>
            <Box
              direction="Column"
              gap="100"
              style={{ padding: config.space.S100, minWidth: toRem(100) }}
            >
              <Text style={{ padding: config.space.S100 }} size="L400" truncate>
                Protocols
              </Text>
              <Box direction="Column">
                <MenuItem
                  className={depthCss.quietInteractiveSurface}
                  size="300"
                  variant="Surface"
                  aria-pressed={instanceId === undefined}
                  radii="300"
                  after={
                    instanceId === undefined ? <Icon size="100" src={Icons.Check} /> : undefined
                  }
                  onClick={handleInstanceSelect}
                >
                  <Text size="T200" truncate>
                    {DEFAULT_INSTANCE_NAME}
                  </Text>
                </MenuItem>
                {instances.map((instance) => (
                  <MenuItem
                    className={depthCss.quietInteractiveSurface}
                    size="300"
                    key={instance.instanceId}
                    data-instance-id={instance.instanceId}
                    variant="Surface"
                    radii="300"
                    aria-pressed={instanceId === instance.instanceId}
                    after={
                      instanceId === instance.instanceId ? (
                        <Icon size="100" src={Icons.Check} />
                      ) : undefined
                    }
                    onClick={handleInstanceSelect}
                  >
                    <Text size="T200" truncate>
                      {instance.description}
                    </Text>
                  </MenuItem>
                ))}
              </Box>
            </Box>
          </Menu>
        </FocusTrap>
      }
    >
      <Button
        className={depthCss.quietInteractiveSurface}
        onClick={handleOpenMenu}
        aria-haspopup="menu"
        aria-expanded={!!menuAnchor}
        radii="300"
        size="300"
        variant="Secondary"
        fill="Soft"
        outlined
        after={<Icon size="100" src={Icons.ArrowUpDown} />}
      >
        <Text size="B300" truncate>
          {selectedInstance?.description ?? DEFAULT_INSTANCE_NAME}
        </Text>
      </Button>
    </PopOut>
  );
}

type LimitButtonProps = {
  limit: number;
  onLimitChange: (limit: string) => void;
};
function LimitButton({ limit, onLimitChange }: LimitButtonProps) {
  const [menuAnchor, setMenuAnchor] = useState<RectCords>();

  const handleLimitSubmit: FormEventHandler<HTMLFormElement> = (evt) => {
    evt.preventDefault();
    const limitInput = evt.currentTarget.limitInput as HTMLInputElement;
    if (!limitInput) return;
    const newLimit = limitInput.value.trim();
    if (!newLimit) return;
    setMenuAnchor(undefined);
    onLimitChange(newLimit);
  };

  const setLimit = (l: string) => {
    setMenuAnchor(undefined);
    onLimitChange(l);
  };
  const handleOpenMenu: MouseEventHandler<HTMLElement> = (evt) => {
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
          <Menu variant="Surface" className={depthCss.floatingSurface}>
            <Box direction="Column" gap="400" style={{ padding: config.space.S300 }}>
              <Box direction="Column" gap="100">
                <Text size="L400">Presets</Text>
                <Box gap="100" wrap="Wrap">
                  <Button
                    className={depthCss.quietInteractiveSurface}
                    size="300"
                    variant={limit === 24 ? 'Primary' : 'Secondary'}
                    fill="Soft"
                    outlined
                    onClick={() => setLimit('24')}
                    aria-pressed={limit === 24}
                    before={limit === 24 ? <Icon size="100" src={Icons.Check} /> : undefined}
                    radii="300"
                  >
                    <Text size="B300">24</Text>
                  </Button>
                  <Button
                    className={depthCss.quietInteractiveSurface}
                    size="300"
                    variant={limit === 48 ? 'Primary' : 'Secondary'}
                    fill="Soft"
                    outlined
                    onClick={() => setLimit('48')}
                    aria-pressed={limit === 48}
                    before={limit === 48 ? <Icon size="100" src={Icons.Check} /> : undefined}
                    radii="300"
                  >
                    <Text size="B300">48</Text>
                  </Button>
                  <Button
                    className={depthCss.quietInteractiveSurface}
                    size="300"
                    variant={limit === 96 ? 'Primary' : 'Secondary'}
                    fill="Soft"
                    outlined
                    onClick={() => setLimit('96')}
                    aria-pressed={limit === 96}
                    before={limit === 96 ? <Icon size="100" src={Icons.Check} /> : undefined}
                    radii="300"
                  >
                    <Text size="B300">96</Text>
                  </Button>
                </Box>
              </Box>
              <Box as="form" onSubmit={handleLimitSubmit} direction="Column" gap="300">
                <Box direction="Column" gap="100">
                  <Text size="L400">Custom Limit</Text>
                  <Input
                    name="limitInput"
                    size="300"
                    variant="Background"
                    defaultValue={limit}
                    min={1}
                    step={1}
                    outlined
                    type="number"
                    radii="400"
                    aria-label="Per Page Item Limit"
                  />
                </Box>
                <Button
                  className={depthCss.quietInteractiveSurface}
                  type="submit"
                  size="300"
                  variant="Primary"
                  fill="Soft"
                  radii="400"
                >
                  <Text size="B300">Change Limit</Text>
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
        aria-haspopup="dialog"
        aria-expanded={!!menuAnchor}
        aria-label={`Page limit: ${limit}`}
        radii="400"
        size="300"
        variant="Secondary"
        fill="Soft"
        outlined
        after={<Icon size="100" src={Icons.ChevronBottom} />}
      >
        <Text size="B300" truncate>{`Page Limit: ${limit}`}</Text>
      </Button>
    </PopOut>
  );
}

export function PublicRooms() {
  const { server } = useParams();
  const allRooms = useAtomValue(allRoomsAtom);
  const { navigateSpace, navigateRoom } = useRoomNavigate();
  const screenSize = useScreenSizeContext();
  const hasCollapsibleRoomList = useHasCollapsibleRoomList();
  const showMobileBack = screenSize === ScreenSize.Mobile && !hasCollapsibleRoomList;

  const [searchParams] = useSearchParams();
  const serverSearchParams = useServerSearchParams(searchParams);
  const isSearch = !!serverSearchParams.term;
  const scrollRef = useRef<HTMLDivElement>(null);
  const searchInputRef = useRef<HTMLInputElement>(null);
  const navigate = useNavigate();
  const roomTypeFilters = useRoomTypeFilters();
  const selectedRoomType = serverSearchParams.type === 'null' ? 'room' : serverSearchParams.type;
  const desktopAvailable = isSynaraDesktop();
  const directoryOwner = useMemo(
    () => createNativeRoomDirectoryOwner(desktopAvailable, invokeDesktopWithAvailability),
    [desktopAvailable]
  );

  const { data: session } = useQuery({
    queryKey: ['native', 'matrix-session'],
    queryFn: () => readNativeRoomDirectorySession(desktopAvailable, invokeDesktopWithAvailability),
    enabled: desktopAvailable,
    retry: false,
  });
  const userServer = session?.serverName;

  const { data: protocols } = useQuery({
    queryKey: ['native', 'room-directory-protocols'],
    queryFn: directoryOwner.getProtocols,
    enabled: desktopAvailable && userServer === server,
    retry: false,
  });

  const currentLimit: number = useMemo(() => {
    const limitParam = serverSearchParams.limit;
    if (!limitParam) return FALLBACK_ROOMS_LIMIT;
    const parsed = parseInt(limitParam, 10);
    return Number.isSafeInteger(parsed) && parsed > 0
      ? Math.min(parsed, 100)
      : FALLBACK_ROOMS_LIMIT;
  }, [serverSearchParams.limit]);

  const resetScroll = useCallback(() => {
    const scroll = scrollRef.current;
    if (scroll) scroll.scrollTop = 0;
  }, []);

  const { data, isLoading, error, refetch } = useQuery({
    queryKey: [
      server,
      'roomDirectory',
      serverSearchParams.limit,
      serverSearchParams.since,
      serverSearchParams.term,
      serverSearchParams.type,
      serverSearchParams.instance,
    ],
    queryFn: () =>
      directoryOwner.search({
        serverName: server ?? '',
        term: serverSearchParams.term,
        roomType:
          serverSearchParams.type === 'null'
            ? 'room'
            : (serverSearchParams.type as DirectoryRoomType | undefined),
        thirdPartyInstanceId: serverSearchParams.instance,
        limit: currentLimit,
        since: serverSearchParams.since,
      }),
    enabled: !!server,
    retry: false,
  });

  useEffect(() => () => void directoryOwner.dispose(), [directoryOwner]);

  useEffect(() => {
    if (isLoading) resetScroll();
  }, [isLoading, resetScroll]);

  const explore = (newSearchParams: ExploreServerPathSearchParams) => {
    if (!server) return;

    const sParams: Record<string, string> = {
      ...serverSearchParams,
      ...newSearchParams,
    };
    Object.keys(sParams).forEach((key) => {
      if (sParams[key] === undefined) delete sParams[key];
    });
    const path = withSearchParam(getExploreServerPath(server), sParams);
    navigate(path);
  };

  const paginateBack = () => {
    const token = data?.prevBatch;
    explore({ since: token });
  };

  const paginateFront = () => {
    const token = data?.nextBatch;
    explore({ since: token });
  };

  const handleSearch = (term: string) => {
    explore({
      term,
      since: undefined,
    });
  };

  const handleSearchClear = () => {
    if (searchInputRef.current) {
      searchInputRef.current.value = '';
    }
    explore({
      term: undefined,
      since: undefined,
    });
  };

  const handleRoomFilterClick: MouseEventHandler<HTMLButtonElement> = (evt) => {
    const filter = evt.currentTarget.getAttribute('data-room-filter');
    explore({
      type: filter ?? undefined,
      since: undefined,
    });
  };

  const handleLimitChange = (limit: string) => {
    explore({ limit });
  };

  const handleInstanceIdChange = (instanceId?: string) => {
    explore({ instance: instanceId, since: undefined });
  };

  return (
    <Page>
      <PageHeader balance>
        {isSearch ? (
          <>
            <Box grow="Yes" basis="No" alignItems="Center" gap="200">
              <ShowRoomListButton />
              <Button
                className={depthCss.quietInteractiveSurface}
                size="300"
                variant="Secondary"
                fill="Soft"
                outlined
                radii="400"
                before={<Icon size="100" src={Icons.ArrowLeft} />}
                onClick={handleSearchClear}
              >
                <Text size="B300">{server}</Text>
              </Button>
            </Box>

            <Box grow="No" justifyContent="Center" alignItems="Center" gap="200">
              {screenSize !== ScreenSize.Mobile && <Icon size="400" src={Icons.Search} />}
              <Text size="H3" truncate>
                Search
              </Text>
            </Box>
            <Box grow="Yes" basis="No" />
          </>
        ) : (
          <>
            <Box grow="Yes" basis="No">
              {showMobileBack && (
                <BackRouteHandler>
                  {(onBack) => (
                    <IconButton
                      className={depthCss.quietInteractiveSurface}
                      variant="Surface"
                      fill="None"
                      onClick={onBack}
                      aria-label="Back"
                    >
                      <Icon src={Icons.ArrowLeft} />
                    </IconButton>
                  )}
                </BackRouteHandler>
              )}
              <ShowRoomListButton />
            </Box>
            <Box grow="Yes" justifyContent="Center" alignItems="Center" gap="200">
              {screenSize !== ScreenSize.Mobile && <Icon size="400" src={Icons.Server} />}
              <Text size="H3" truncate>
                {server}
              </Text>
            </Box>
            <Box grow="Yes" basis="No" />
          </>
        )}
      </PageHeader>
      <Box grow="Yes">
        <Scroll ref={scrollRef} hideTrack visibility="Hover">
          <PageContent>
            <PageContentCenter>
              <Box direction="Column" gap="600">
                <Search
                  key={server}
                  active={isSearch}
                  loading={isLoading}
                  searchInputRef={searchInputRef}
                  onSearch={handleSearch}
                  onReset={handleSearchClear}
                />
                <Box direction="Column" gap="400">
                  <Box direction="Column" gap="300">
                    {isSearch ? (
                      <Text size="H4">{`Results for "${serverSearchParams.term}"`}</Text>
                    ) : (
                      <Text size="H4">Popular Communities</Text>
                    )}
                    <Box gap="200" wrap="Wrap" style={{ minWidth: 0 }}>
                      {roomTypeFilters.map((filter) => (
                        <Button
                          className={depthCss.quietInteractiveSurface}
                          key={filter.title}
                          size="300"
                          radii="300"
                          onClick={handleRoomFilterClick}
                          data-room-filter={filter.value}
                          variant={filter.value === selectedRoomType ? 'Primary' : 'Secondary'}
                          fill="Soft"
                          aria-pressed={filter.value === selectedRoomType}
                          before={
                            filter.value === selectedRoomType ? (
                              <Icon size="100" src={Icons.Check} />
                            ) : undefined
                          }
                          outlined
                        >
                          <Text size="B300">{filter.title}</Text>
                        </Button>
                      ))}
                      {userServer === server && (
                        <>
                          <Line
                            style={{ margin: `${config.space.S100} 0` }}
                            direction="Vertical"
                            variant="Surface"
                            size="300"
                          />
                          <ThirdPartyProtocolsSelector
                            instanceId={serverSearchParams.instance}
                            instances={protocols?.instances}
                            onChange={handleInstanceIdChange}
                          />
                        </>
                      )}
                      <Box grow="Yes" data-spacing-node />
                      <LimitButton limit={currentLimit} onLimitChange={handleLimitChange} />
                    </Box>
                  </Box>
                  {isLoading && (
                    <RoomCardGrid>
                      {[...Array(currentLimit).keys()].map((item) => (
                        <RoomCardBase key={item} style={{ minHeight: toRem(260) }} />
                      ))}
                    </RoomCardGrid>
                  )}
                  {error && (
                    <Box
                      direction="Column"
                      className={css.PublicRoomsError}
                      gap="200"
                      alignItems="Start"
                    >
                      <InlineMessage tone="critical" role="alert">
                        {composerErrorMessage(
                          error,
                          'Could not load rooms from this server. Try again.'
                        )}
                      </InlineMessage>
                      <Button
                        size="300"
                        radii="300"
                        variant="Secondary"
                        fill="Soft"
                        outlined
                        onClick={() => void refetch()}
                      >
                        <Text size="B300">Retry</Text>
                      </Button>
                    </Box>
                  )}
                  {!error &&
                    data &&
                    (data.chunk.length > 0 ? (
                      <>
                        <RoomCardGrid>
                          {data?.chunk.map((chunkRoom) => (
                            <RoomCard
                              key={chunkRoom.roomId}
                              roomIdOrAlias={chunkRoom.canonicalAlias ?? chunkRoom.roomId}
                              allRooms={allRooms}
                              avatarUrl={chunkRoom.avatarUrl}
                              name={chunkRoom.name}
                              topic={chunkRoom.topic}
                              memberCount={chunkRoom.memberCount}
                              roomType={chunkRoom.roomType === 'space' ? 'm.space' : undefined}
                              onView={chunkRoom.roomType === 'space' ? navigateSpace : navigateRoom}
                              renderTopicViewer={(name, topic, requestClose) => (
                                <RoomTopicViewer
                                  name={name}
                                  topic={topic}
                                  requestClose={requestClose}
                                />
                              )}
                            />
                          ))}
                        </RoomCardGrid>

                        {(data.prevBatch || data.nextBatch) && (
                          <Box justifyContent="Center" gap="200">
                            <Button
                              className={depthCss.quietInteractiveSurface}
                              onClick={paginateBack}
                              size="300"
                              variant="Secondary"
                              fill="None"
                              radii="300"
                              disabled={!data.prevBatch}
                            >
                              <Text size="B300" truncate>
                                Previous Page
                              </Text>
                            </Button>
                            <Box data-spacing-node grow="Yes" />
                            <Button
                              className={depthCss.quietInteractiveSurface}
                              onClick={paginateFront}
                              size="300"
                              variant="Primary"
                              fill="Soft"
                              radii="300"
                              disabled={!data.nextBatch}
                            >
                              <Text size="B300" truncate>
                                Next Page
                              </Text>
                            </Button>
                          </Box>
                        )}
                      </>
                    ) : (
                      <Box
                        className={css.RoomsInfoCard}
                        direction="Column"
                        justifyContent="Center"
                        alignItems="Center"
                        gap="200"
                      >
                        <Icon size="400" src={Icons.Info} />
                        <Text size="T300" align="Center">
                          No communities found!
                        </Text>
                      </Box>
                    ))}
                </Box>
              </Box>
            </PageContentCenter>
          </PageContent>
        </Scroll>
      </Box>
    </Page>
  );
}
