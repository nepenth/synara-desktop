import React from 'react';
import { useNavigate } from 'react-router-dom';
import { Box, Icon, Icons, Scroll } from 'folds';
import {
  Page,
  PageContent,
  PageContentCenter,
  PageHeader,
  PageHero,
  PageHeroSection,
  useHasCollapsibleRoomList,
} from '../../../components/page';
import { ScreenSize, useScreenSizeContext } from '../../../hooks/useScreenSize';
import { BackRouteHandler } from '../../../components/BackRouteHandler';
import { CreateRoomForm } from '../../../features/create-room';
import { useRoomNavigate } from '../../../hooks/useRoomNavigate';
import { getHomePath } from '../../pathUtils';
import { ShowRoomListHeader } from '../../../features/room-list-pane/RoomListToggleButton';
import { IconButton } from '../../../components/ui';

export function HomeCreateRoom() {
  const screenSize = useScreenSizeContext();
  const hasCollapsibleRoomList = useHasCollapsibleRoomList();
  const showMobileBack = screenSize === ScreenSize.Mobile && !hasCollapsibleRoomList;
  const navigate = useNavigate();

  const { navigateRoom } = useRoomNavigate();
  const handleCancel = () => {
    if (typeof window !== 'undefined' && window.history.state?.idx > 0) {
      navigate(-1);
    } else {
      navigate(getHomePath());
    }
  };

  return (
    <Page>
      <ShowRoomListHeader />
      {showMobileBack && (
        <PageHeader balance outlined={false}>
          <Box grow="Yes" alignItems="Center" gap="200">
            <BackRouteHandler>
              {(onBack) => (
                <IconButton onClick={onBack} aria-label="Back">
                  <Icon src={Icons.ArrowLeft} />
                </IconButton>
              )}
            </BackRouteHandler>
          </Box>
        </PageHeader>
      )}
      <Box grow="Yes">
        <Scroll hideTrack visibility="Hover">
          <PageContent>
            <PageContentCenter>
              <PageHeroSection>
                <Box direction="Column" gap="700">
                  <PageHero
                    icon={<Icon size="600" src={Icons.Hash} />}
                    title="Create Room"
                    subTitle="Build a Room for Real-Time Conversations."
                  />
                  <CreateRoomForm onCreate={navigateRoom} onCancel={handleCancel} />
                </Box>
              </PageHeroSection>
            </PageContentCenter>
          </PageContent>
        </Scroll>
      </Box>
    </Page>
  );
}
