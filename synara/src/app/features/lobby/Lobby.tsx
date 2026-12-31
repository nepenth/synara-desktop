import React, { MouseEventHandler, useCallback, useMemo, useRef, useState } from 'react';
import {
  Icon,
  Icons,
  Box,
  Chip,
  IconButton,
  Line,
  Scroll,
  Spinner,
  Text,
} from '../../components/ui';
import { color, config } from '../../theme';
import { useVirtualizer } from '@tanstack/react-virtual';
import { useAtom, useAtomValue } from 'jotai';
import { useNavigate } from 'react-router-dom';
import type { RoomReading } from '../../utils/room';
import { produce } from 'immer';
import { useSpace } from '../../hooks/useSpace';
import { Page, PageContent, PageContentCenter, PageHeroSection } from '../../components/page';
import {
  HierarchyItem,
  HierarchyItemSpace,
  SpaceHierarchyRoom,
  useSpaceHierarchy,
} from '../../hooks/useSpaceHierarchy';
import { VirtualTile } from '../../components/virtualizer';
import { spaceRoomsAtom } from '../../state/spaceRooms';
import { MembersDrawer } from '../room/MembersDrawer';
import { useSetting } from '../../state/hooks/settings';
import { ScreenSize, useScreenSizeContext } from '../../hooks/useScreenSize';
import { settingsAtom } from '../../state/settings';
import { LobbyHeader } from './LobbyHeader';
import { LobbyHero } from './LobbyHero';
import { ScrollTopContainer } from '../../components/scroll-top-container';
import { useElementSizeObserver } from '../../hooks/useElementSizeObserver';
import {
  IPowerLevels,
  PowerLevelsContextProvider,
  usePowerLevels,
  useRoomsPowerLevels,
} from '../../hooks/usePowerLevels';
import { mDirectAtom } from '../../state/mDirectList';
import { makeLobbyCategoryId } from '../../state/closedLobbyCategories';
import { useCategoryHandler } from '../../hooks/useCategoryHandler';
import { allRoomsAtom } from '../../state/room-list/roomList';
import { getCanonicalAliasOrRoomId, rateLimitedActions } from '../../utils/matrix';
import { bulkFailureMessage } from '../../utils/bulkActions';
import { composerErrorMessage } from '../room/composerSendError';
import { moveLobbyRoom } from './lobbyRoomMove';
import { getSpaceRoomPath } from '../../pages/pathUtils';
import { StateEvent } from '../../../types/matrix/room';
import { CanDropCallback, useDnDMonitor } from './DnD';
import { ASCIILexicalTable, orderKeys } from '../../utils/ASCIILexicalTable';
import { reparentRestrictedJoin, removeSpaceChild, setSpaceChild } from './nativeSpaceChild';
import { useClosedLobbyCategoriesAtom } from '../../state/hooks/closedLobbyCategories';
import {
  makeSynaraSpacesContent,
  saveSynaraSpacesContent,
  sidebarItemWithout,
  useSidebarItems,
} from '../../hooks/useSidebarItems';
import { useOrphanSpaces } from '../../state/hooks/roomList';
import { roomToParentsAtom } from '../../state/room/roomToParents';
import { SpaceHierarchy } from './SpaceHierarchy';
import { useGetRoom } from '../../hooks/useGetRoom';
import { AsyncStatus, useAsyncCallback } from '../../hooks/useAsyncCallback';
import { getRoomPermissionsAPI } from '../../hooks/useRoomPermissions';
import { InlineMessage } from '../../components/inline-message';

import { getNativeRoom } from '../../native/nativeSession';
const useCanDropLobbyItem = (
  space: RoomReading,
  roomsPowerLevels: Map<string, IPowerLevels>,
  getRoom: (roomId: string) => RoomReading | undefined
): CanDropCallback => {
  const canDropSpace: CanDropCallback = useCallback(
    (item, container) => {
      if (!('space' in container.item)) {
        // can not drop around rooms.
        // space can only be drop around other spaces
        return false;
      }

      const containerSpaceId = space.roomId;

      const powerLevels = roomsPowerLevels.get(containerSpaceId);
      if (!powerLevels) return false;
      const permissions = getRoomPermissionsAPI(powerLevels);

      if (
        getRoom(containerSpaceId) === undefined ||
        !permissions.stateEvent(StateEvent.SpaceChild)
      ) {
        return false;
      }

      return true;
    },
    [space, roomsPowerLevels, getRoom]
  );

  const canDropRoom: CanDropCallback = useCallback(
    (item, container) => {
      const containerSpaceId =
        'space' in container.item ? container.item.roomId : container.item.parentId;

      const draggingOutsideSpace = item.parentId !== containerSpaceId;
      const restrictedItem = getNativeRoom(item.roomId)?.getJoinRule() === 'restricted';

      // check and do not allow restricted room to be dragged outside
      // current space if can't change `m.room.join_rules` `content.allow`
      if (draggingOutsideSpace && restrictedItem) {
        const itemPowerLevels = roomsPowerLevels.get(item.roomId);
        if (!itemPowerLevels) return false;
        const itemPermissions = getRoomPermissionsAPI(itemPowerLevels);

        const canChangeJoinRuleAllow = itemPermissions.stateEvent(StateEvent.RoomJoinRules);
        if (!canChangeJoinRuleAllow) {
          return false;
        }
      }

      const powerLevels = roomsPowerLevels.get(containerSpaceId);
      if (!powerLevels) return false;
      const permissions = getRoomPermissionsAPI(powerLevels);
      if (
        getRoom(containerSpaceId) === undefined ||
        !permissions.stateEvent(StateEvent.SpaceChild)
      ) {
        return false;
      }
      return true;
    },
    [getRoom, roomsPowerLevels]
  );

  const canDrop: CanDropCallback = useCallback(
    (item, container): boolean => {
      if (item.roomId === container.item.roomId || item.roomId === container.nextRoomId) {
        // can not drop before or after itself
        return false;
      }

      // if we are dragging a space
      if ('space' in item) {
        return canDropSpace(item, container);
      }

      return canDropRoom(item, container);
    },
    [canDropSpace, canDropRoom]
  );

  return canDrop;
};

export function Lobby() {
  const navigate = useNavigate();
  const mDirects = useAtomValue(mDirectAtom);
  const allRooms = useAtomValue(allRoomsAtom);
  const allJoinedRooms = useMemo(() => new Set(allRooms), [allRooms]);
  const space = useSpace();
  const spacePowerLevels = usePowerLevels(space);
  const lex = useMemo(() => new ASCIILexicalTable(' '.charCodeAt(0), '~'.charCodeAt(0), 6), []);

  const scrollRef = useRef<HTMLDivElement>(null);
  const heroSectionRef = useRef<HTMLDivElement>(null);
  const [heroSectionHeight, setHeroSectionHeight] = useState<number>();
  const [spaceRooms, setSpaceRooms] = useAtom(spaceRoomsAtom);
  const [isDrawer] = useSetting(settingsAtom, 'isPeopleDrawer');
  const screenSize = useScreenSizeContext();
  const [onTop, setOnTop] = useState(true);
  const [closedCategories, setClosedCategories] = useAtom(useClosedLobbyCategoriesAtom());
  const [sidebarItems] = useSidebarItems(
    useOrphanSpaces(allRoomsAtom, useAtomValue(roomToParentsAtom))
  );
  const sidebarSpaces = useMemo(() => {
    const sideSpaces = sidebarItems.flatMap((item) => {
      if (typeof item === 'string') return item;
      return item.content;
    });

    return new Set(sideSpaces);
  }, [sidebarItems]);

  const [spacesItems, setSpacesItem] = useState<Map<string, SpaceHierarchyRoom>>(() => new Map());

  useElementSizeObserver(
    useCallback(() => heroSectionRef.current, []),
    useCallback((w, height) => setHeroSectionHeight(height), [])
  );

  const getRoom = useGetRoom(allJoinedRooms);

  const [draggingItem, setDraggingItem] = useState<HierarchyItem>();
  const hierarchy = useSpaceHierarchy(
    space.roomId,
    spaceRooms,
    getRoom,
    useCallback(
      (childId) =>
        closedCategories.has(makeLobbyCategoryId(space.roomId, childId)) ||
        (draggingItem ? 'space' in draggingItem : false),
      [closedCategories, space.roomId, draggingItem]
    )
  );

  const virtualizer = useVirtualizer({
    count: hierarchy.length,
    getScrollElement: () => scrollRef.current,
    estimateSize: () => 1,
    overscan: 2,
    paddingStart: heroSectionHeight ?? 258,
  });
  const vItems = virtualizer.getVirtualItems();

  const powerLevelRooms = useMemo(
    () =>
      hierarchy
        .flatMap((i) => {
          const childRooms = Array.isArray(i.rooms) ? i.rooms.map((r) => getRoom(r.roomId)) : [];

          return [getRoom(i.space.roomId), ...childRooms];
        })
        .filter((r) => !!r) as Array<NonNullable<ReturnType<typeof getRoom>>>,
    [hierarchy, getRoom]
  );
  const roomsPowerLevels = useRoomsPowerLevels(powerLevelRooms);

  const canDrop: CanDropCallback = useCanDropLobbyItem(space, roomsPowerLevels, getRoom);

  const [reorderSpaceState, reorderSpace] = useAsyncCallback(
    useCallback(
      async (item: HierarchyItemSpace, containerItem: HierarchyItem) => {
        if (!item.parentId) return;

        const itemSpaces: HierarchyItemSpace[] = hierarchy
          .map((i) => i.space)
          .filter((i) => i.roomId !== item.roomId);

        const beforeIndex = itemSpaces.findIndex((i) => i.roomId === containerItem.roomId);
        const insertIndex = beforeIndex + 1;

        itemSpaces.splice(insertIndex, 0, {
          ...item,
          content: { ...item.content, order: undefined },
        });

        const currentOrders = itemSpaces.map((i) => {
          if (typeof i.content.order === 'string' && lex.has(i.content.order)) {
            return i.content.order;
          }
          return undefined;
        });

        const newOrders = orderKeys(lex, currentOrders);

        const reorders = newOrders
          ?.map((orderKey, index) => ({
            item: itemSpaces[index],
            orderKey,
          }))
          .filter((reorder, index) => {
            if (!reorder.item.parentId) return false;
            const parentPL = roomsPowerLevels.get(reorder.item.parentId);
            if (!parentPL) return false;

            const permissions = getRoomPermissionsAPI(parentPL);
            const canEdit = permissions.stateEvent(StateEvent.SpaceChild);
            return canEdit && reorder.orderKey !== currentOrders[index];
          });

        if (reorders) {
          const failures = await rateLimitedActions(reorders, async (reorder) => {
            if (!reorder.item.parentId) return;
            await setSpaceChild(reorder.item.parentId, reorder.item.roomId, {
              ...reorder.item.content,
              order: reorder.orderKey,
            });
          });
          if (failures.length > 0) {
            throw new Error(
              bulkFailureMessage(
                reorders.length,
                failures.map(
                  ({ item: reorder }) =>
                    getNativeRoom(reorder.item.roomId)?.name ?? 'Untitled space'
                ),
                { done: 'Saved the position of', verb: 'move', noun: 'spaces' }
              )
            );
          }
        }
      },
      [hierarchy, lex, roomsPowerLevels]
    )
  );
  const reorderingSpace = reorderSpaceState.status === AsyncStatus.Loading;

  const [reorderRoomState, reorderRoom] = useAsyncCallback(
    useCallback(
      async (item: HierarchyItem, containerItem: HierarchyItem) => {
        const itemRoom = getNativeRoom(item.roomId);
        if (!item.parentId) {
          return;
        }
        const containerParentId: string =
          'space' in containerItem ? containerItem.roomId : containerItem.parentId;
        const itemContent = item.content;

        const itemSpaces = Array.from(
          hierarchy?.find((i) => i.space.roomId === containerParentId)?.rooms ?? []
        );

        const beforeItem: HierarchyItem | undefined =
          'space' in containerItem ? undefined : containerItem;
        const beforeIndex = itemSpaces.findIndex((i) => i.roomId === beforeItem?.roomId);
        const insertIndex = beforeIndex + 1;

        itemSpaces.splice(insertIndex, 0, {
          ...item,
          parentId: containerParentId,
          content: { ...itemContent, order: undefined },
        });

        const currentOrders = itemSpaces.map((i) => {
          if (typeof i.content.order === 'string' && lex.has(i.content.order)) {
            return i.content.order;
          }
          return undefined;
        });

        const newOrders = orderKeys(lex, currentOrders);

        const reorders = newOrders
          ?.map((orderKey, index) => ({
            item: itemSpaces[index],
            orderKey,
          }))
          .filter((reorder, index) => reorder.item && reorder.orderKey !== currentOrders[index]);

        // Add to the new space before leaving the old one (and update the
        // restricted join rule in between), so a failure never orphans it.
        await moveLobbyRoom(
          {
            roomId: item.roomId,
            roomName: itemRoom?.name ?? 'Untitled room',
            fromParentId: item.parentId,
            toParentId: containerParentId,
            toParentName: getNativeRoom(containerParentId)?.name ?? 'the space',
            restricted: itemRoom?.getJoinRule() === 'restricted',
            movedContent: { ...itemContent, order: undefined },
            reorders: (reorders ?? []).map((reorder) => ({
              roomId: reorder.item.roomId,
              content: { ...reorder.item.content, order: reorder.orderKey },
            })),
          },
          {
            setSpaceChild,
            removeSpaceChild,
            reparentRestrictedJoin,
            runWrites: rateLimitedActions,
          }
        );
      },
      [hierarchy, lex]
    )
  );
  const reorderingRoom = reorderRoomState.status === AsyncStatus.Loading;
  const reordering = reorderingRoom || reorderingSpace;
  const [lobbyError, setLobbyError] = useState<string>();

  const reportLobbyError = useCallback((error: unknown, fallback: string) => {
    setLobbyError(composerErrorMessage(error, fallback));
  }, []);

  useDnDMonitor(
    scrollRef,
    setDraggingItem,
    useCallback(
      (item, container) => {
        if (!canDrop(item, container)) {
          return;
        }
        setLobbyError(undefined);
        if ('space' in item) {
          reorderSpace(item, container.item).catch((error) =>
            reportLobbyError(error, "Couldn't save the new space order. Try again.")
          );
        } else {
          reorderRoom(item, container.item).catch((error) =>
            reportLobbyError(error, "Couldn't move this room. Try again.")
          );
        }
      },
      [reorderRoom, reorderSpace, canDrop, reportLobbyError]
    )
  );

  const handleSpacesFound = useCallback(
    (sItems: SpaceHierarchyRoom[]) => {
      setSpaceRooms({ type: 'PUT', roomIds: sItems.map((i) => i.room_id) });
      setSpacesItem((current) => {
        const newItems = produce(current, (draft) => {
          sItems.forEach((item) => draft.set(item.room_id, item));
        });
        return current.size === newItems.size ? current : newItems;
      });
    },
    [setSpaceRooms]
  );

  const handleCategoryClick = useCategoryHandler(setClosedCategories, (categoryId) =>
    closedCategories.has(categoryId)
  );

  const handleOpenRoom: MouseEventHandler<HTMLButtonElement> = (evt) => {
    const rId = evt.currentTarget.getAttribute('data-room-id');
    if (!rId) return;
    const pSpaceIdOrAlias = getCanonicalAliasOrRoomId(space.roomId);
    navigate(getSpaceRoomPath(pSpaceIdOrAlias, getCanonicalAliasOrRoomId(rId)));
  };

  const togglePinToSidebar = useCallback(
    (rId: string) => {
      const newItems = sidebarItemWithout(sidebarItems, rId);
      const pinning = !sidebarSpaces.has(rId);
      if (pinning) {
        newItems.push(rId);
      }
      setLobbyError(undefined);
      saveSynaraSpacesContent(makeSynaraSpacesContent(newItems)).catch(() =>
        setLobbyError(
          pinning
            ? "Couldn't pin this space to the sidebar. Try again."
            : "Couldn't unpin this space from the sidebar. Try again."
        )
      );
    },
    [sidebarItems, sidebarSpaces]
  );

  return (
    <PowerLevelsContextProvider value={spacePowerLevels}>
      <Box grow="Yes">
        <Page>
          <LobbyHeader showProfile={!onTop} powerLevels={spacePowerLevels} />
          <Box style={{ position: 'relative' }} grow="Yes">
            <Scroll ref={scrollRef} hideTrack visibility="Hover">
              <PageContent>
                <PageContentCenter>
                  <ScrollTopContainer
                    scrollRef={scrollRef}
                    anchorRef={heroSectionRef}
                    onVisibilityChange={setOnTop}
                  >
                    <IconButton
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
                  <div
                    style={{
                      position: 'relative',
                      height: virtualizer.getTotalSize(),
                    }}
                  >
                    <PageHeroSection ref={heroSectionRef} style={{ paddingTop: 0 }}>
                      <LobbyHero />
                    </PageHeroSection>
                    {vItems.map((vItem) => {
                      const item = hierarchy[vItem.index];
                      if (!item) return null;
                      const nextSpaceId = hierarchy[vItem.index + 1]?.space.roomId;

                      const categoryId = makeLobbyCategoryId(space.roomId, item.space.roomId);

                      return (
                        <VirtualTile
                          virtualItem={vItem}
                          style={{
                            paddingTop: vItem.index === 0 ? 0 : config.space.S500,
                          }}
                          ref={virtualizer.measureElement}
                          key={vItem.index}
                        >
                          <SpaceHierarchy
                            spaceItem={item.space}
                            summary={spacesItems.get(item.space.roomId)}
                            roomItems={item.rooms}
                            allJoinedRooms={allJoinedRooms}
                            mDirects={mDirects}
                            roomsPowerLevels={roomsPowerLevels}
                            categoryId={categoryId}
                            closed={
                              closedCategories.has(categoryId) ||
                              (draggingItem ? 'space' in draggingItem : false)
                            }
                            handleClose={handleCategoryClick}
                            draggingItem={draggingItem}
                            onDragging={setDraggingItem}
                            canDrop={canDrop}
                            disabledReorder={reordering}
                            nextSpaceId={nextSpaceId}
                            getRoom={getRoom}
                            pinned={sidebarSpaces.has(item.space.roomId)}
                            togglePinToSidebar={togglePinToSidebar}
                            onSpacesFound={handleSpacesFound}
                            onOpenRoom={handleOpenRoom}
                            onMoveRoom={(roomItem, afterItem) => {
                              setLobbyError(undefined);
                              reorderRoom(roomItem, afterItem).catch((error) =>
                                reportLobbyError(error, "Couldn't move this room. Try again.")
                              );
                            }}
                            onMoveSpaceUp={
                              vItem.index > 1
                                ? () => {
                                    const targetSpace = hierarchy[vItem.index - 2]?.space;
                                    if (!targetSpace) return;
                                    setLobbyError(undefined);
                                    reorderSpace(item.space, targetSpace).catch((error) =>
                                      reportLobbyError(
                                        error,
                                        "Couldn't save the new space order. Try again."
                                      )
                                    );
                                  }
                                : undefined
                            }
                            onMoveSpaceDown={
                              vItem.index > 0 && vItem.index < hierarchy.length - 1
                                ? () => {
                                    const targetSpace = hierarchy[vItem.index + 1]?.space;
                                    if (!targetSpace) return;
                                    setLobbyError(undefined);
                                    reorderSpace(item.space, targetSpace).catch((error) =>
                                      reportLobbyError(
                                        error,
                                        "Couldn't save the new space order. Try again."
                                      )
                                    );
                                  }
                                : undefined
                            }
                          />
                        </VirtualTile>
                      );
                    })}
                  </div>
                  {reordering && (
                    <Box
                      style={{
                        position: 'absolute',
                        bottom: config.space.S400,
                        left: 0,
                        right: 0,
                        zIndex: 2,
                        pointerEvents: 'none',
                      }}
                      justifyContent="Center"
                    >
                      <Chip
                        as="span"
                        variant="Secondary"
                        outlined
                        radii="Pill"
                        before={<Spinner variant="Secondary" fill="Soft" size="100" />}
                      >
                        <Text size="L400">Reordering</Text>
                      </Chip>
                    </Box>
                  )}
                  {!reordering && lobbyError && (
                    <Box
                      style={{
                        position: 'absolute',
                        bottom: config.space.S400,
                        left: 0,
                        right: 0,
                        zIndex: 2,
                        paddingInline: config.space.S400,
                      }}
                      justifyContent="Center"
                    >
                      <Box
                        alignItems="Center"
                        gap="200"
                        style={{
                          maxWidth: '100%',
                          padding: `${config.space.S100} ${config.space.S300}`,
                          borderRadius: config.radii.R400,
                          backgroundColor: color.Surface.Container,
                          border: `${config.borderWidth.B300} solid ${color.Critical.ContainerLine}`,
                        }}
                      >
                        <InlineMessage tone="critical" role="alert">
                          {lobbyError}
                        </InlineMessage>
                        <IconButton
                          size="300"
                          variant="Critical"
                          fill="None"
                          radii="300"
                          aria-label="Dismiss error"
                          onClick={() => setLobbyError(undefined)}
                        >
                          <Icon size="100" src={Icons.Cross} />
                        </IconButton>
                      </Box>
                    </Box>
                  )}
                </PageContentCenter>
              </PageContent>
            </Scroll>
          </Box>
        </Page>
        {screenSize === ScreenSize.Desktop && isDrawer && (
          <>
            <Line variant="Background" direction="Vertical" size="300" />
            <MembersDrawer room={space} />
          </>
        )}
      </Box>
    </PowerLevelsContextProvider>
  );
}
